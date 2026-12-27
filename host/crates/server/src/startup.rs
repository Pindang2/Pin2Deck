use std::ffi::OsStr;
use std::io;
use std::mem::size_of_val;
use std::os::windows::ffi::OsStrExt;
use std::path::Path;
use std::ptr::null_mut;

use windows_sys::Win32::Foundation::{ERROR_FILE_NOT_FOUND, ERROR_SUCCESS};
use windows_sys::Win32::System::Registry::{
    HKEY_CURRENT_USER, REG_SZ, RRF_RT_REG_SZ, RegDeleteKeyValueW, RegGetValueW, RegSetKeyValueW,
};
use windows_sys::core::w;

const RUN_KEY: *const u16 = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Run");
const ENTRY: *const u16 = w!("Pin2Deck");

fn command(executable: &Path) -> io::Result<Vec<u16>> {
    let value: Vec<u16> = OsStr::new("\"")
        .encode_wide()
        .chain(executable.as_os_str().encode_wide())
        .chain(OsStr::new("\"").encode_wide())
        .chain([0])
        .collect();
    if value.len() > 261 {
        return Err(io::Error::other("Startup path is too long."));
    }
    Ok(value)
}

pub fn enabled() -> io::Result<bool> {
    let expected = command(&std::env::current_exe()?)?;
    let mut value = [0u16; 261];
    let mut size = size_of_val(&value) as u32;
    let result = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            RUN_KEY,
            ENTRY,
            RRF_RT_REG_SZ,
            null_mut(),
            value.as_mut_ptr().cast(),
            &mut size,
        )
    };
    match result {
        ERROR_FILE_NOT_FOUND => Ok(false),
        ERROR_SUCCESS => Ok(expected == value[..size as usize / size_of::<u16>()]),
        error => Err(io::Error::from_raw_os_error(error as i32)),
    }
}

pub fn set(enabled: bool) -> io::Result<()> {
    let result = if enabled {
        let command = command(&std::env::current_exe()?)?;
        unsafe {
            RegSetKeyValueW(
                HKEY_CURRENT_USER,
                RUN_KEY,
                ENTRY,
                REG_SZ,
                command.as_ptr().cast(),
                size_of_val(command.as_slice()) as u32,
            )
        }
    } else {
        unsafe { RegDeleteKeyValueW(HKEY_CURRENT_USER, RUN_KEY, ENTRY) }
    };
    if result == ERROR_SUCCESS || (!enabled && result == ERROR_FILE_NOT_FOUND) {
        Ok(())
    } else {
        Err(io::Error::from_raw_os_error(result as i32))
    }
}
