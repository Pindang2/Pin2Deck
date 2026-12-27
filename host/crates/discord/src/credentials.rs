use std::fs::File;
use std::io::{self, Read, Write};
use std::path::Path;
use std::ptr::{null, null_mut};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde::{Deserialize, Serialize};
use tempfile::NamedTempFile;
use windows_sys::Win32::Foundation::LocalFree;
use windows_sys::Win32::Security::Cryptography::{
    CRYPT_INTEGER_BLOB, CRYPTPROTECT_UI_FORBIDDEN, CryptProtectData, CryptUnprotectData,
};
use zeroize::{Zeroize, Zeroizing};

pub const SCOPES: [&str; 3] = ["rpc", "rpc.voice.read", "rpc.voice.write"];
const TOKEN_URL: &str = "https://discord.com/api/oauth2/token";
const MAX_BYTES: u64 = 64 * 1024;

#[derive(Serialize, Deserialize)]
pub struct Credentials {
    pub client_id: String,
    pub client_secret: String,
    pub redirect_uri: String,
    pub token: Option<Token>,
}

#[derive(Serialize, Deserialize)]
pub struct Token {
    pub access_token: String,
    refresh_token: String,
    valid_until: u64,
}

#[derive(Deserialize)]
struct TokenReply {
    access_token: String,
    refresh_token: Option<String>,
    expires_in: u64,
}

#[derive(PartialEq, Eq)]
pub enum ExchangeFailure {
    Rejected,
    Unavailable,
}

impl Token {
    pub fn expires_soon(&self) -> bool {
        self.valid_until <= unix_seconds().saturating_add(60)
    }
}

impl Credentials {
    pub fn load(path: &Path) -> io::Result<Option<Self>> {
        let file = match File::open(path) {
            Ok(file) => file,
            Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
            Err(error) => return Err(error),
        };
        let mut data = Vec::new();
        file.take(MAX_BYTES + 1).read_to_end(&mut data)?;
        if data.len() as u64 > MAX_BYTES {
            return Err(io::ErrorKind::InvalidData.into());
        }
        let clear = crypt(&mut data, false)?;
        Ok(Some(serde_json::from_slice(&clear)?))
    }

    pub fn save(&self, path: &Path) -> io::Result<()> {
        let mut clear = Zeroizing::new(serde_json::to_vec(self)?);
        let ciphertext = crypt(&mut clear, true)?;
        let directory = path.parent().ok_or(io::ErrorKind::InvalidInput)?;
        let mut file = NamedTempFile::new_in(directory)?;
        file.write_all(&ciphertext)?;
        file.as_file().sync_all()?;
        file.persist(path).map_err(|error| error.error)?;
        Ok(())
    }

    pub fn exchange_code(&self, code: &str) -> Result<Token, ExchangeFailure> {
        let mut args = vec![("grant_type", "authorization_code"), ("code", code)];
        if !self.redirect_uri.is_empty() {
            args.push(("redirect_uri", &self.redirect_uri));
        }
        self.exchange(args, None)
    }

    pub fn refresh(&self) -> Result<Token, ExchangeFailure> {
        let refresh = self
            .token
            .as_ref()
            .ok_or(ExchangeFailure::Rejected)?
            .refresh_token
            .as_str();
        self.exchange(
            vec![("grant_type", "refresh_token"), ("refresh_token", refresh)],
            Some(refresh),
        )
    }

    fn exchange<'a>(
        &'a self,
        mut args: Vec<(&'a str, &'a str)>,
        previous_refresh: Option<&str>,
    ) -> Result<Token, ExchangeFailure> {
        args.push(("client_id", &self.client_id));
        args.push(("client_secret", &self.client_secret));
        let response = ureq::AgentBuilder::new()
            .timeout_connect(Duration::from_secs(5))
            .timeout(Duration::from_secs(12))
            .redirects(0)
            .try_proxy_from_env(false)
            .build()
            .post(TOKEN_URL)
            .send_form(&args)
            .map_err(|error| match error {
                ureq::Error::Status(400..=403, _) => ExchangeFailure::Rejected,
                _ => ExchangeFailure::Unavailable,
            })?;
        let reply: TokenReply = serde_json::from_reader(response.into_reader().take(MAX_BYTES))
            .map_err(|_| ExchangeFailure::Unavailable)?;
        let refresh_token = reply
            .refresh_token
            .or_else(|| previous_refresh.map(str::to_owned))
            .ok_or(ExchangeFailure::Rejected)?;
        Ok(Token {
            access_token: reply.access_token,
            refresh_token,
            valid_until: unix_seconds().saturating_add(reply.expires_in),
        })
    }
}

fn unix_seconds() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

pub fn crypt(data: &mut [u8], encrypt: bool) -> io::Result<Zeroizing<Vec<u8>>> {
    let input = CRYPT_INTEGER_BLOB {
        cbData: data
            .len()
            .try_into()
            .map_err(|_| io::ErrorKind::InvalidInput)?,
        pbData: data.as_mut_ptr(),
    };
    let mut output = CRYPT_INTEGER_BLOB::default();
    let result = unsafe {
        if encrypt {
            CryptProtectData(
                &input,
                null(),
                null(),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut output,
            )
        } else {
            CryptUnprotectData(
                &input,
                null_mut(),
                null(),
                null(),
                null(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut output,
            )
        }
    };
    if result == 0 {
        return Err(io::Error::last_os_error());
    }
    if output.pbData.is_null() {
        return Err(io::ErrorKind::InvalidData.into());
    }
    let bytes = unsafe { std::slice::from_raw_parts_mut(output.pbData, output.cbData as usize) };
    let copy = Zeroizing::new(bytes.to_vec());
    bytes.zeroize();
    unsafe {
        LocalFree(output.pbData.cast());
    }
    Ok(copy)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dpapi_file_round_trips_without_plaintext_credentials() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("discord.dat");
        assert!(Credentials::load(&path).unwrap().is_none());
        let secret = "fixture-client-secret-for-dpapi";
        let access = "fixture-access-token-for-dpapi";
        let refresh = "fixture-refresh-token-for-dpapi";
        Credentials {
            client_id: "123456789012345678".into(),
            client_secret: secret.into(),
            redirect_uri: String::new(),
            token: Some(Token {
                access_token: access.into(),
                refresh_token: refresh.into(),
                valid_until: unix_seconds() + 3600,
            }),
        }
        .save(&path)
        .unwrap();
        let protected = std::fs::read(&path).unwrap();
        for marker in [secret, access, refresh] {
            assert!(
                !protected
                    .windows(marker.len())
                    .any(|bytes| bytes == marker.as_bytes())
            );
        }
        let stored = Credentials::load(&path).unwrap().unwrap();
        assert!(stored.client_secret == secret);
        let token = stored.token.unwrap();
        assert!(token.access_token == access && token.refresh_token == refresh);
        assert!(!token.expires_soon());
    }
}
