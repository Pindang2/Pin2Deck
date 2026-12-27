use serde::{Deserialize, Serialize};
use zeroize::Zeroize;

#[derive(Deserialize, Serialize)]
pub struct Settings {
    pub port: u16,
    pub password: String,
}

impl Drop for Settings {
    fn drop(&mut self) {
        self.password.zeroize();
    }
}

#[cfg(windows)]
pub use windows::{load, save};

#[cfg(windows)]
mod windows {
    use std::io;
    use std::ptr::null_mut;

    use windows_sys::Win32::Foundation::ERROR_NOT_FOUND;
    use windows_sys::Win32::Security::Credentials::{
        CRED_PERSIST_LOCAL_MACHINE, CRED_TYPE_GENERIC, CREDENTIALW, CredDeleteW, CredFree,
        CredReadW, CredWriteW,
    };
    use zeroize::{Zeroize, Zeroizing};

    use super::Settings;

    fn target() -> Vec<u16> {
        "Pin2Deck/OBS WebSocket".encode_utf16().chain([0]).collect()
    }

    pub fn load() -> io::Result<Option<Settings>> {
        let mut credential: *mut CREDENTIALW = null_mut();
        if unsafe { CredReadW(target().as_ptr(), CRED_TYPE_GENERIC, 0, &mut credential) } == 0 {
            let error = io::Error::last_os_error();
            return if error.raw_os_error() == Some(ERROR_NOT_FOUND as i32) {
                Ok(None)
            } else {
                Err(error)
            };
        }
        let result = unsafe {
            let credential = &*credential;
            if credential.CredentialBlob.is_null() || credential.CredentialBlobSize == 0 {
                Err(io::ErrorKind::InvalidData.into())
            } else {
                let bytes = std::slice::from_raw_parts_mut(
                    credential.CredentialBlob,
                    credential.CredentialBlobSize as usize,
                );
                let result = serde_json::from_slice(bytes)
                    .map(Some)
                    .map_err(io::Error::other);
                bytes.zeroize();
                result
            }
        };
        unsafe { CredFree(credential.cast()) };
        result
    }

    pub fn save(settings: Option<&Settings>) -> io::Result<()> {
        let mut target = target();
        let Some(settings) = settings else {
            if unsafe { CredDeleteW(target.as_ptr(), CRED_TYPE_GENERIC, 0) } != 0 {
                return Ok(());
            }
            let error = io::Error::last_os_error();
            return if error.raw_os_error() == Some(ERROR_NOT_FOUND as i32) {
                Ok(())
            } else {
                Err(error)
            };
        };
        let mut bytes = Zeroizing::new(serde_json::to_vec(settings).map_err(io::Error::other)?);
        let credential = CREDENTIALW {
            Type: CRED_TYPE_GENERIC,
            TargetName: target.as_mut_ptr(),
            CredentialBlobSize: bytes.len() as u32,
            CredentialBlob: bytes.as_mut_ptr(),
            Persist: CRED_PERSIST_LOCAL_MACHINE,
            ..CREDENTIALW::default()
        };
        if unsafe { CredWriteW(&credential, 0) } == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(())
    }
}

#[cfg(not(windows))]
pub fn load() -> std::io::Result<Option<Settings>> {
    Ok(None)
}

#[cfg(not(windows))]
pub fn save(_: Option<&Settings>) -> std::io::Result<()> {
    // OBS settings are session-only where the Windows credential store is unavailable.
    Ok(())
}
