use std::error::Error;
use std::io;
use std::path::Path;
use std::ptr::null_mut;

use crate::language::{editor_catalog, tr};
use tray_icon::menu::{CheckMenuItem, Menu, MenuEvent, MenuItem};
use tray_icon::{Icon, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use windows_sys::Win32::System::Threading::GetCurrentThreadId;
use windows_sys::Win32::UI::WindowsAndMessaging::{
    DispatchMessageW, GetMessageW, MB_ICONWARNING, MB_SETFOREGROUND, MSG, MessageBoxW,
    PostThreadMessageW, TranslateMessage, WM_APP,
};

use crate::devices::Devices;
use crate::editor_launcher::EditorLauncher;
use crate::pairing::HostIdentity;
use crate::qr_window::PairingWindow;
use crate::runtime::HostLog;
use crate::startup;

const EXIT_MESSAGE: u32 = WM_APP + 1;
const STARTUP_MESSAGE: u32 = WM_APP + 3;
const EDITOR_MESSAGE: u32 = WM_APP + 4;
const ICON_SIZE: u32 = 32;
const ICON_RGBA: &[u8; (ICON_SIZE * ICON_SIZE * 4) as usize] =
    include_bytes!("../assets/tray-icon.rgba");

fn editor_labels(directory: &Path) -> impl Fn(&'static str) -> &'static str {
    let messages = editor_catalog(directory);
    move |key| messages.get(key).map(String::as_str).unwrap_or(key)
}

struct TrayItems {
    editor: MenuItem,
    startup: CheckMenuItem,
    exit: MenuItem,
}

impl TrayItems {
    fn refresh(&self, directory: &Path) {
        let label = editor_labels(directory);
        self.editor.set_text(label("Open Pin2Deck"));
        self.startup.set_text(label("Start at Windows sign-in"));
        self.exit.set_text(label("Exit host"));
    }
}

pub fn run(
    directory: &Path,
    log: &HostLog,
    identity: &HostIdentity,
    devices: &Devices,
    start_onboarding: bool,
    show_pairing: bool,
) -> Result<(), Box<dyn Error>> {
    let menu = Menu::new();
    let items = TrayItems {
        editor: MenuItem::new("", true, None),
        startup: CheckMenuItem::new("", true, startup::enabled().unwrap_or(false), None),
        exit: MenuItem::new("", true, None),
    };
    items.refresh(directory);
    menu.append(&items.editor)?;
    menu.append(&items.startup)?;
    menu.append(&items.exit)?;
    let exit_id = items.exit.id().clone();
    let editor_id = items.editor.id().clone();
    let startup_id = items.startup.id().clone();
    let startup_menu = items.startup.clone();
    // tray-icon dispatches button-up synchronously before showing the Windows
    // popup. Keep the non-Send menu handles on their owning UI thread.
    thread_local! {
        static ITEMS: std::cell::OnceCell<TrayItems> = const { std::cell::OnceCell::new() };
    }
    ITEMS
        .with(|cell| cell.set(items))
        .map_err(|_| io::Error::other("Tray already initialized"))?;
    let settings = directory.to_owned();
    TrayIconEvent::set_event_handler(Some(move |event| {
        if matches!(
            event,
            TrayIconEvent::Click {
                button_state: MouseButtonState::Up,
                ..
            }
        ) {
            ITEMS.with(|cell| {
                if let Some(items) = cell.get() {
                    items.refresh(&settings);
                }
            });
        }
    }));
    // 트레이를 만들면 현재 스레드에 Win32 메시지 큐가 생성된다.
    let _tray = TrayIconBuilder::new()
        .with_tooltip("Pin2Deck")
        .with_icon(Icon::from_rgba(ICON_RGBA.to_vec(), ICON_SIZE, ICON_SIZE)?)
        .with_menu(Box::new(menu))
        .build()?;
    log.record(
        "INFO",
        "Added the Pin2Deck host icon to the notification area.",
    );

    let thread_id = unsafe { GetCurrentThreadId() };
    MenuEvent::set_event_handler(Some(move |event: MenuEvent| {
        let message = if event.id() == &editor_id {
            EDITOR_MESSAGE
        } else if event.id() == &exit_id {
            EXIT_MESSAGE
        } else if event.id() == &startup_id {
            STARTUP_MESSAGE
        } else {
            return;
        };
        unsafe { PostThreadMessageW(thread_id, message, 0, 0) };
    }));

    let mut message = MSG::default();
    let mut editor_launcher = EditorLauncher::default();
    if start_onboarding {
        open_editor(directory, log, &mut editor_launcher);
    }
    let _pairing_window = if show_pairing {
        open_pairing(log, identity, devices)
    } else {
        None
    };
    loop {
        match unsafe { GetMessageW(&mut message, null_mut(), 0, 0) } {
            -1 => return Err(io::Error::last_os_error().into()),
            0 => return Ok(()),
            _ if message.hwnd.is_null() && message.message == EXIT_MESSAGE => return Ok(()),
            _ if message.hwnd.is_null() && message.message == EDITOR_MESSAGE => {
                open_editor(directory, log, &mut editor_launcher);
            }
            _ if message.hwnd.is_null() && message.message == STARTUP_MESSAGE => {
                if startup::set(startup_menu.is_checked()).is_err() {
                    log.record("WARN", "Could not change the Windows startup setting.");
                }
                startup_menu.set_checked(startup::enabled().unwrap_or(false));
            }
            _ => unsafe {
                TranslateMessage(&message);
                DispatchMessageW(&message);
            },
        }
    }
}

fn open_editor(directory: &Path, log: &HostLog, launcher: &mut EditorLauncher) {
    if let Err(error) = launcher.open() {
        log.record(
            "WARN",
            &tr("Could not open the editor. {error}").replace("{error}", &error.to_string()),
        );
        let label = editor_labels(directory);
        let description = if error.kind() == io::ErrorKind::NotFound {
            label("Pin2Deck editor executable not found. Build or install the Windows editor.")
        } else {
            label("Could not start the Pin2Deck editor.")
        };
        let wide = |s: &str| s.encode_utf16().chain([0]).collect::<Vec<u16>>();
        let description = wide(description);
        let title = wide(label("Pin2Deck host"));
        unsafe {
            MessageBoxW(
                null_mut(),
                description.as_ptr(),
                title.as_ptr(),
                MB_ICONWARNING | MB_SETFOREGROUND,
            );
        }
    }
}

fn open_pairing(
    log: &HostLog,
    identity: &HostIdentity,
    devices: &Devices,
) -> Option<PairingWindow> {
    match devices
        .invite()
        .map_err(Into::into)
        .and_then(|key| identity.qr_payload(&key))
        .and_then(|payload| PairingWindow::open(&payload))
    {
        Ok(window) => Some(window),
        Err(_) => {
            log.record("WARN", "Could not show pairing QR code.");
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn existing_menu_follows_editor_language_and_keeps_startup_check() {
        let dir = tempfile::tempdir().unwrap();
        let preference = dir.path().join("editor-language");
        let menu = Menu::new();
        let items = TrayItems {
            editor: MenuItem::new("", true, None),
            startup: CheckMenuItem::new("", true, true, None),
            exit: MenuItem::new("", true, None),
        };
        menu.append_items(&[&items.editor, &items.startup, &items.exit])
            .unwrap();
        let system = editor_catalog(dir.path());
        for tag in [
            "ko", "en", "ja", "zh-Hans", "zh-Hant", "pt-BR", "fr", "de", "es", "ru", "id", "vi",
            "it", "th", "tr", "pl", "system", "invalid",
        ] {
            std::fs::write(&preference, tag).unwrap();
            items.refresh(dir.path());
            let expected = match tag {
                "system" | "invalid" => system,
                _ => editor_catalog(dir.path()),
            };
            for (actual, key) in [
                (items.editor.text(), "Open Pin2Deck"),
                (items.startup.text(), "Start at Windows sign-in"),
                (items.exit.text(), "Exit host"),
            ] {
                if tag == "en" {
                    assert_eq!(actual, key);
                } else if expected.is_empty() {
                    assert!(matches!(tag, "system" | "invalid"));
                    assert_eq!(actual, key);
                } else {
                    assert_eq!(actual, expected[key], "{tag}");
                }
            }
            if tag == "ko" {
                assert_eq!(items.editor.text(), "Pin2Deck 열기");
            }
            assert!(items.startup.is_checked());
        }
    }
}
