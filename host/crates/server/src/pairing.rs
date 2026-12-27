use std::error::Error;
use std::fs;
use std::io::{self, Write};
#[cfg(windows)]
use std::net::IpAddr;
use std::net::{Ipv4Addr, UdpSocket};
use std::path::Path;
use std::thread;

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use mdns_sd::{ServiceDaemon, ServiceInfo};
use rcgen::generate_simple_self_signed;
use rustls::ServerConfig;
use rustls::pki_types::{CertificateDer, PrivatePkcs8KeyDer};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;
use zeroize::{Zeroize, Zeroizing};

pub const PORT: u16 = 41520;
const SERVICE_TYPE: &str = "_pin2deck._tcp.local.";

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HostIdentity {
    pub host_id: String,
    auth_key: String,
    certificate: String,
    private_key: String,
}

impl Drop for HostIdentity {
    fn drop(&mut self) {
        self.auth_key.zeroize();
        self.private_key.zeroize();
    }
}

#[cfg(windows)]
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct ProtectedIdentity {
    host_id: String,
    certificate: String,
    auth_key_protected: String,
    private_key_protected: String,
}

impl HostIdentity {
    pub fn load_or_create(directory: &Path) -> Result<Self, Box<dyn Error>> {
        let path = directory.join("host.json");
        #[cfg(windows)]
        {
            let next = directory.join("host.next.json");
            match fs::read(&next) {
                Ok(bytes) => {
                    let identity = Self::decode_protected(&bytes)?;
                    identity.tls_config()?;
                    Self::write_identity(&path, &bytes, false)?;
                    fs::remove_file(next)?;
                    return Ok(identity);
                }
                Err(error) if error.kind() == io::ErrorKind::NotFound => {}
                Err(error) => return Err(error.into()),
            }
        }
        match fs::read(&path) {
            Ok(bytes) => {
                let bytes = Zeroizing::new(bytes);
                #[cfg(windows)]
                if let Ok(protected) = serde_json::from_slice::<ProtectedIdentity>(&bytes) {
                    return Self::unprotect(protected);
                }
                let identity: Self = serde_json::from_slice(&bytes)
                    .map_err(|_| io::Error::other("Cannot read the host authentication file."))?;
                #[cfg(windows)]
                {
                    identity.tls_config()?;
                    Self::write_identity(&path, &identity.encode()?, false)?;
                }
                Ok(identity)
            }
            Err(error) if error.kind() == io::ErrorKind::NotFound => {
                let mut id = [0; 16];
                getrandom::fill(&mut id).map_err(|_| io::Error::other("Cannot create host ID."))?;
                let identity =
                    Self::generate(id.iter().map(|byte| format!("{byte:02x}")).collect())?;
                Self::write_identity(&path, &identity.encode()?, true)?;
                Ok(identity)
            }
            Err(error) => Err(error.into()),
        }
    }

    fn generate(host_id: String) -> Result<Self, Box<dyn Error>> {
        let mut secret = Zeroizing::new([0; 32]);
        getrandom::fill(secret.as_mut())
            .map_err(|_| io::Error::other("Cannot create authentication key."))?;
        let signed = generate_simple_self_signed(vec!["pin2deck.local".into()])?;
        let private = Zeroizing::new(signed.signing_key.serialize_der());
        Ok(Self {
            host_id,
            auth_key: URL_SAFE_NO_PAD.encode(secret.as_ref()),
            certificate: URL_SAFE_NO_PAD.encode(signed.cert.der()),
            private_key: URL_SAFE_NO_PAD.encode(private.as_slice()),
        })
    }

    fn write_identity(path: &Path, bytes: &[u8], create: bool) -> io::Result<()> {
        let directory = path.parent().ok_or(io::ErrorKind::InvalidInput)?;
        let mut file = tempfile::NamedTempFile::new_in(directory)?;
        file.write_all(bytes)?;
        file.as_file().sync_all()?;
        if create {
            file.persist_noclobber(path)?;
        } else {
            file.persist(path)?;
        }
        Ok(())
    }

    #[cfg(windows)]
    pub fn schedule_rotation(&self, directory: &Path) -> Result<(), Box<dyn Error>> {
        let identity = Self::generate(self.host_id.clone())?;
        Self::write_identity(
            &directory.join("host.next.json"),
            &identity.encode()?,
            false,
        )?;
        Ok(())
    }

    #[cfg(windows)]
    fn encode(&self) -> Result<Zeroizing<Vec<u8>>, Box<dyn Error>> {
        fn encrypt(secret: &str) -> io::Result<String> {
            let mut clear = Zeroizing::new(secret.as_bytes().to_vec());
            let encrypted = pin2deck_discord::protect_local_data(&mut clear, true)?;
            Ok(URL_SAFE_NO_PAD.encode(encrypted.as_slice()))
        }
        Ok(Zeroizing::new(serde_json::to_vec(&ProtectedIdentity {
            host_id: self.host_id.clone(),
            certificate: self.certificate.clone(),
            auth_key_protected: encrypt(&self.auth_key)?,
            private_key_protected: encrypt(&self.private_key)?,
        })?))
    }

    #[cfg(not(windows))]
    fn encode(&self) -> Result<Zeroizing<Vec<u8>>, Box<dyn Error>> {
        Ok(Zeroizing::new(serde_json::to_vec(self)?))
    }

    #[cfg(windows)]
    fn decode_protected(bytes: &[u8]) -> Result<Self, Box<dyn Error>> {
        Self::unprotect(serde_json::from_slice(bytes)?)
    }

    #[cfg(windows)]
    fn unprotect(protected: ProtectedIdentity) -> Result<Self, Box<dyn Error>> {
        fn decrypt(secret: &str) -> io::Result<String> {
            let mut encrypted = URL_SAFE_NO_PAD
                .decode(secret)
                .map_err(|_| io::Error::from(io::ErrorKind::InvalidData))?;
            let clear = pin2deck_discord::protect_local_data(&mut encrypted, false)?;
            std::str::from_utf8(&clear)
                .map(str::to_owned)
                .map_err(|_| io::Error::from(io::ErrorKind::InvalidData))
        }
        Ok(Self {
            host_id: protected.host_id,
            certificate: protected.certificate,
            auth_key: decrypt(&protected.auth_key_protected)?,
            private_key: decrypt(&protected.private_key_protected)?,
        })
    }

    pub fn fingerprint(&self) -> io::Result<String> {
        Ok(format!("{:x}", Sha256::digest(self.certificate_der()?)))
    }

    fn certificate_der(&self) -> io::Result<Vec<u8>> {
        URL_SAFE_NO_PAD
            .decode(&self.certificate)
            .map_err(|_| io::Error::other("Cannot read host certificate."))
    }

    pub fn tls_config(&self) -> Result<ServerConfig, Box<dyn Error>> {
        let certificate = CertificateDer::from(self.certificate_der()?);
        let key = URL_SAFE_NO_PAD
            .decode(&self.private_key)
            .map_err(|_| io::Error::other("Cannot read host private key."))?;
        Ok(ServerConfig::builder()
            .with_no_client_auth()
            .with_single_cert(vec![certificate], PrivatePkcs8KeyDer::from(key).into())?)
    }

    pub fn matches_key(&self, key: &str) -> bool {
        bool::from(self.auth_key.as_bytes().ct_eq(key.as_bytes()))
    }

    #[cfg(windows)]
    pub fn qr_payload(&self, pairing_key: &str) -> Result<String, Box<dyn Error>> {
        #[derive(Serialize)]
        #[serde(rename_all = "camelCase")]
        struct Payload<'a> {
            version: u32,
            addresses: Vec<IpAddr>,
            port: u16,
            host_id: &'a str,
            auth_key: &'a str,
            certificate_sha256: String,
        }

        let mut addresses: Vec<IpAddr> = if_addrs::get_if_addrs()?
            .into_iter()
            .map(|interface| interface.ip())
            .filter(|ip| !ip.is_unspecified() && !ip.is_multicast())
            .collect();
        addresses.sort_unstable();
        addresses.dedup();
        Ok(serde_json::to_string(&Payload {
            version: pin2deck_server::protocol::PROTOCOL_VERSION,
            addresses,
            port: PORT,
            host_id: &self.host_id,
            auth_key: pairing_key,
            certificate_sha256: self.fingerprint()?,
        })?)
    }

    pub fn advertise(&self) -> Result<ServiceDaemon, Box<dyn Error>> {
        let daemon = ServiceDaemon::new()?;
        let name = format!("Pin2Deck-{}", self.host_id);
        let hostname = format!("{name}.local.");
        let service =
            ServiceInfo::new(SERVICE_TYPE, &name, &hostname, "", PORT, None)?.enable_addr_auto();
        daemon.register(service)?;
        Ok(daemon)
    }

    pub fn start_subnet_discovery(&self) -> io::Result<()> {
        let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, PORT))?;
        let request = format!("Pin2Deck:discover:1:{}", self.host_id);
        let reply = format!("Pin2Deck:host:1:{}", self.host_id);
        thread::Builder::new()
            .name("pin2deck-discovery".into())
            .spawn(move || {
                let mut buffer = [0; 96];
                while let Ok((length, source)) = socket.recv_from(&mut buffer) {
                    if &buffer[..length] == request.as_bytes() {
                        let _ = socket.send_to(reply.as_bytes(), source);
                    }
                }
            })?;
        Ok(())
    }
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    #[test]
    fn legacy_identity_is_protected_in_place_and_rotation_changes_both_keys() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("host.json");
        let legacy = HostIdentity::generate("abc".to_owned()).unwrap();
        fs::write(&path, serde_json::to_vec(&legacy).unwrap()).unwrap();
        let migrated = HostIdentity::load_or_create(folder.path()).unwrap();
        assert_eq!(legacy.certificate, migrated.certificate);
        assert!(migrated.matches_key(&legacy.auth_key));
        let persisted = fs::read_to_string(path).unwrap();
        assert!(!persisted.contains(&legacy.auth_key));
        assert!(!persisted.contains(&legacy.private_key));
        assert!(persisted.contains("authKeyProtected"));
        migrated.schedule_rotation(folder.path()).unwrap();
        let rotated = HostIdentity::load_or_create(folder.path()).unwrap();
        assert_eq!(rotated.host_id, migrated.host_id);
        assert_ne!(rotated.certificate, migrated.certificate);
        assert!(!rotated.matches_key(&legacy.auth_key));
        assert!(!folder.path().join("host.next.json").exists());
    }

    #[test]
    fn qr_payload_uses_the_persisted_host_identity_and_encodes() {
        let directory = tempfile::tempdir().unwrap();
        let first = HostIdentity::load_or_create(directory.path()).unwrap();
        let restored = HostIdentity::load_or_create(directory.path()).unwrap();
        assert_eq!(first.host_id, restored.host_id);
        assert!(first.matches_key(&restored.auth_key));

        let payload = restored.qr_payload(&first.auth_key).unwrap();
        let object: serde_json::Value = serde_json::from_str(&payload).unwrap();
        let certificate = first.certificate_der().unwrap();
        let fingerprint = format!("{:x}", Sha256::digest(certificate));
        assert_eq!(
            object["certificateSha256"].as_str(),
            Some(fingerprint.as_str())
        );
        assert_eq!(object["hostId"].as_str(), Some(first.host_id.as_str()));
        assert_eq!(object["port"].as_u64(), Some(u64::from(PORT)));
        assert!(first.matches_key(object["authKey"].as_str().unwrap()));
        let addresses = object["addresses"].as_array().unwrap();
        assert!(!addresses.is_empty());
        assert!(addresses.iter().all(|address| {
            address
                .as_str()
                .is_some_and(|value| value.parse::<IpAddr>().is_ok())
        }));
        assert!(object.get("privateKey").is_none());
        assert!(qrcode::QrCode::new(payload.as_bytes()).is_ok());
    }
}
