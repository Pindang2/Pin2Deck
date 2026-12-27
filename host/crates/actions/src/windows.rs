use std::ffi::OsStr;
use std::mem::size_of;
use std::os::windows::ffi::OsStrExt;
use std::os::windows::fs::MetadataExt;
use std::path::{Component, Path, PathBuf, Prefix};
use std::process::Command;
use std::ptr::null;

use windows_sys::Win32::Storage::FileSystem::{FILE_ATTRIBUTE_REPARSE_POINT, GetDriveTypeW};
use windows_sys::Win32::System::Com::{
    COINIT_APARTMENTTHREADED, COINIT_DISABLE_OLE1DDE, CoInitializeEx, CoUninitialize,
};
use windows_sys::Win32::System::WindowsProgramming::{
    DRIVE_CDROM, DRIVE_FIXED, DRIVE_RAMDISK, DRIVE_REMOVABLE,
};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::*;
use windows_sys::Win32::UI::Shell::{
    SEE_MASK_FLAG_NO_UI, SEE_MASK_NOASYNC, SHELLEXECUTEINFOW, ShellExecuteExW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;

use crate::Action;

pub fn execute(action: Action) -> bool {
    match action {
        Action::Macro { .. } => false,
        Action::Launch { path, args } => {
            local_path(&path)
                && path.extension().is_some_and(|extension| {
                    extension.eq_ignore_ascii_case("exe") || extension.eq_ignore_ascii_case("com")
                })
                && path.is_file()
                && Command::new(path).args(args).spawn().is_ok()
        }
        Action::Shortcut { keys } => shortcut(&keys),
        Action::Open { target } => {
            let path = Path::new(&target);
            if path.is_absolute() {
                allowed_open_file(path) && local_path(path) && open_shell(path.as_os_str())
            } else {
                url::Url::parse(&target).is_ok_and(|url| {
                    matches!(url.scheme(), "http" | "https")
                        && url.has_host()
                        && url.username().is_empty()
                        && url.password().is_none()
                        && open_shell(OsStr::new(url.as_str()))
                })
            }
        }
    }
}

fn allowed_open_file(path: &Path) -> bool {
    let Some(extension) = path.extension().and_then(OsStr::to_str) else {
        return true;
    };
    !matches!(
        extension.to_ascii_lowercase().as_str(),
        "ade"
            | "adp"
            | "appinstaller"
            | "application"
            | "appref-ms"
            | "appx"
            | "appxbundle"
            | "bat"
            | "cmd"
            | "com"
            | "cpl"
            | "dll"
            | "exe"
            | "hta"
            | "inf"
            | "ins"
            | "isp"
            | "jar"
            | "js"
            | "jse"
            | "lnk"
            | "msc"
            | "msi"
            | "msix"
            | "msixbundle"
            | "msp"
            | "mst"
            | "pif"
            | "ps1"
            | "ps1xml"
            | "ps2"
            | "psc1"
            | "psc2"
            | "reg"
            | "scf"
            | "scr"
            | "sct"
            | "shb"
            | "shs"
            | "url"
            | "vb"
            | "vbe"
            | "vbs"
            | "website"
            | "ws"
            | "wsc"
            | "wsf"
            | "wsh"
    )
}

fn local_path(path: &Path) -> bool {
    let mut components = path.components();
    let (Some(Component::Prefix(prefix)), Some(Component::RootDir)) =
        (components.next(), components.next())
    else {
        return false;
    };
    let Prefix::Disk(letter) = prefix.kind() else {
        return false;
    };
    let root = [u16::from(letter), b':' as u16, b'\\' as u16, 0];
    if !matches!(
        unsafe { GetDriveTypeW(root.as_ptr()) },
        DRIVE_FIXED | DRIVE_REMOVABLE | DRIVE_CDROM | DRIVE_RAMDISK
    ) {
        return false;
    }
    let mut current = PathBuf::from(format!("{}:\\", char::from(letter)));
    for component in components {
        let Component::Normal(name) = component else {
            return false;
        };
        let text = name.to_string_lossy();
        if text.contains([':', '\0']) || text.ends_with([' ', '.']) {
            return false;
        }
        current.push(name);
        if !current
            .symlink_metadata()
            .is_ok_and(|info| info.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT == 0)
        {
            return false;
        }
    }
    true
}

fn open_shell(target: &OsStr) -> bool {
    let mut wide: Vec<u16> = target.encode_wide().collect();
    if wide.contains(&0) {
        return false;
    }
    wide.push(0);
    let initialized = unsafe {
        CoInitializeEx(
            null(),
            (COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE) as u32,
        )
    } >= 0;
    if !initialized {
        return false;
    }
    let mut info = SHELLEXECUTEINFOW {
        cbSize: size_of::<SHELLEXECUTEINFOW>() as u32,
        fMask: SEE_MASK_FLAG_NO_UI | SEE_MASK_NOASYNC,
        lpFile: wide.as_ptr(),
        nShow: SW_SHOWNORMAL,
        ..Default::default()
    };
    let opened = unsafe { ShellExecuteExW(&mut info) } != 0;
    unsafe { CoUninitialize() };
    opened
}

fn shortcut(keys: &[String]) -> bool {
    let Some((last, modifiers)) = keys.split_last() else {
        return false;
    };
    let Some(key) = key_code(&last.to_ascii_uppercase()) else {
        return false;
    };
    let mut sequence = Vec::with_capacity(5);
    for modifier in modifiers {
        let code = match modifier.to_ascii_uppercase().as_str() {
            "CTRL" => VK_CONTROL,
            "ALT" => VK_MENU,
            "SHIFT" => VK_SHIFT,
            "WIN" => VK_LWIN,
            _ => return false,
        };
        if sequence.contains(&code) {
            return false;
        }
        sequence.push(code);
    }
    sequence.push(key);
    // A held key can change the shortcut and must never be released here.
    if sequence
        .iter()
        .chain(&[VK_CONTROL, VK_MENU, VK_SHIFT, VK_LWIN, VK_RWIN])
        .any(|&code| unsafe { GetAsyncKeyState(i32::from(code)) } < 0)
    {
        return false;
    }
    let inputs: Vec<_> = sequence
        .iter()
        .map(|&code| keyboard_event(code, false))
        .chain(
            sequence
                .iter()
                .rev()
                .map(|&code| keyboard_event(code, true)),
        )
        .collect();
    let inserted = send(&inputs);
    if inserted == inputs.len() {
        return true;
    }
    let held = inserted.min(inputs.len() - inserted);
    let release: Vec<_> = sequence[..held]
        .iter()
        .rev()
        .map(|&code| keyboard_event(code, true))
        .collect();
    if !release.is_empty() {
        send(&release);
    }
    false
}

fn send(events: &[INPUT]) -> usize {
    unsafe {
        SendInput(
            events.len() as u32,
            events.as_ptr(),
            size_of::<INPUT>() as i32,
        ) as usize
    }
}

fn keyboard_event(code: VIRTUAL_KEY, release: bool) -> INPUT {
    let extended = matches!(
        code,
        VK_LEFT
            | VK_RIGHT
            | VK_UP
            | VK_DOWN
            | VK_HOME
            | VK_END
            | VK_INSERT
            | VK_DELETE
            | VK_PRIOR
            | VK_NEXT
            | VK_LWIN
    );
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: code,
                dwFlags: if extended { KEYEVENTF_EXTENDEDKEY } else { 0 }
                    | if release { KEYEVENTF_KEYUP } else { 0 },
                ..Default::default()
            },
        },
    }
}

fn key_code(value: &str) -> Option<VIRTUAL_KEY> {
    if let [code @ (b'A'..=b'Z' | b'0'..=b'9')] = value.as_bytes() {
        return Some(u16::from(*code));
    }
    if let Some(function) = value
        .strip_prefix('F')
        .and_then(|value| value.parse::<u16>().ok())
    {
        return (1..=24).contains(&function).then(|| VK_F1 + function - 1);
    }
    Some(match value {
        "ENTER" => VK_RETURN,
        "ESC" => VK_ESCAPE,
        "TAB" => VK_TAB,
        "SPACE" => VK_SPACE,
        "BACKSPACE" => VK_BACK,
        "DELETE" => VK_DELETE,
        "INSERT" => VK_INSERT,
        "HOME" => VK_HOME,
        "END" => VK_END,
        "PAGEUP" => VK_PRIOR,
        "PAGEDOWN" => VK_NEXT,
        "LEFT" => VK_LEFT,
        "RIGHT" => VK_RIGHT,
        "UP" => VK_UP,
        "DOWN" => VK_DOWN,
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_open_policy_rejects_script_and_remote_paths() {
        assert!(!allowed_open_file(Path::new(r"C:\folder\fixture.Ps1")));
        assert!(!allowed_open_file(Path::new(r"C:\folder\fixture.LNK")));
        assert!(!local_path(Path::new(r"\\server\share\file.txt")));
        assert!(!local_path(Path::new(r"\\?\UNC\server\share\file.txt")));
        let directory = tempfile::tempdir().unwrap();
        let document = directory.path().join("fixture.txt");
        std::fs::write(&document, "fixture").unwrap();
        assert!(allowed_open_file(&document));
        assert!(local_path(&document));
    }
}
