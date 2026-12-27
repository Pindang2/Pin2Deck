use std::io;
use std::path::{Path, PathBuf};
use std::process::{Child, Command};

use windows_sys::Win32::UI::WindowsAndMessaging::{
    FindWindowW, IsIconic, SW_RESTORE, SetForegroundWindow, ShowWindowAsync,
};
use windows_sys::core::w;

const EDITOR_EXE: &str = "pin2deck_editor.exe";
const EDITOR_BUILD_DIR: &str = "client/apps/editor/build/windows/x64/runner/Release";

#[derive(Default)]
pub struct EditorLauncher {
    child: Option<Child>,
}

impl EditorLauncher {
    pub fn open(&mut self) -> io::Result<()> {
        let window = unsafe {
            let class = w!("FLUTTER_RUNNER_WIN32_WINDOW");
            let window = FindWindowW(class, w!("Pin2Deck"));
            if window.is_null() {
                FindWindowW(class, w!("Pin2Deck 편집기"))
            } else {
                window
            }
        };
        if !window.is_null() {
            unsafe {
                if IsIconic(window) != 0 {
                    ShowWindowAsync(window, SW_RESTORE);
                }
                SetForegroundWindow(window);
            }
            return Ok(());
        }
        if let Some(child) = &mut self.child
            && child.try_wait()?.is_none()
        {
            return Ok(());
        }

        let host = std::env::current_exe()?;
        let directory = editor_directory(&host).ok_or_else(|| {
            io::Error::new(
                io::ErrorKind::NotFound,
                "Pin2Deck editor executable not found.",
            )
        })?;
        self.child = Some(
            Command::new(directory.join(EDITOR_EXE))
                .current_dir(&directory)
                .spawn()?,
        );
        Ok(())
    }
}

pub(crate) fn editor_directory(host: &Path) -> Option<PathBuf> {
    let directory = host.parent()?;
    for candidate in [directory.join("editor"), directory.to_path_buf()] {
        if candidate.join(EDITOR_EXE).is_file() {
            return Some(candidate);
        }
    }

    let workspace = directory
        .ancestors()
        .find(|ancestor| ancestor.ends_with("host"))?
        .parent()?;
    let candidate = workspace.join(EDITOR_BUILD_DIR);
    candidate.join(EDITOR_EXE).is_file().then_some(candidate)
}

#[cfg(test)]
mod tests {
    use std::fs;

    use super::*;

    #[test]
    fn finds_the_release_editor_from_a_nested_host_build() {
        let workspace = tempfile::tempdir().unwrap();
        let host = workspace
            .path()
            .join("host/target/test-build/release/pin2deck-server.exe");
        assert_eq!(editor_directory(&host), None);

        let built_editor = workspace.path().join(EDITOR_BUILD_DIR);
        fs::create_dir_all(&built_editor).unwrap();
        fs::write(built_editor.join(EDITOR_EXE), b"").unwrap();
        assert_eq!(editor_directory(&host), Some(built_editor));

        let bundled_editor = host.parent().unwrap().join("editor");
        fs::create_dir_all(&bundled_editor).unwrap();
        fs::write(bundled_editor.join(EDITOR_EXE), b"").unwrap();
        assert_eq!(editor_directory(&host), Some(bundled_editor));
    }
}
