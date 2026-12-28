use std::env;
use std::fs::{self, File, OpenOptions, TryLockError};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};

pub fn data_directory() -> io::Result<PathBuf> {
    #[cfg(windows)]
    let base = env::var_os("APPDATA").map(PathBuf::from);
    #[cfg(not(windows))]
    let base = env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .or_else(|| env::var_os("HOME").map(|home| PathBuf::from(home).join(".local/state")));

    let base = base.ok_or_else(|| io::Error::other("User data folder not found."))?;
    #[cfg(windows)]
    let directory = windows_data_directory(&base)?;
    #[cfg(not(windows))]
    let directory = base.join("Pin2Deck");
    fs::create_dir_all(&directory)?;
    Ok(directory)
}

#[cfg(windows)]
fn windows_data_directory(base: &Path) -> io::Result<PathBuf> {
    let old = base.join("Pin2Deck");
    let vendor = base.join("pindang2");
    let new = vendor.join("Pin2Deck");
    if !old.try_exists()? || (new.try_exists()? && fs::read_dir(&new)?.next().is_some()) {
        return Ok(new);
    }
    // Never move a live host's files or initialize an empty profile after a failed move.
    let guard = acquire_instance_lock(&old)?
        .ok_or_else(|| io::Error::other("Close the previous Pin2Deck host before migrating."))?;
    fs::create_dir_all(vendor)?;
    if new.try_exists()? {
        fs::remove_dir(&new)?; // Only succeeds for an empty directory.
    }
    // Windows cannot rename a directory while its lock file is open.
    drop(guard);
    fs::rename(old, &new)?;
    Ok(new)
}

#[cfg(all(test, windows))]
mod migration_tests {
    use super::*;

    #[test]
    fn migrates_once_without_overwriting_and_respects_host_lock() -> io::Result<()> {
        let tmp = tempfile::tempdir()?;
        let base = tmp.path();
        let old = base.join("Pin2Deck");
        let new = base.join("pindang2/Pin2Deck");
        assert_eq!(windows_data_directory(base)?, new);
        fs::create_dir_all(&new)?;
        fs::create_dir_all(old.join("profiles/test"))?;
        let files = [
            "host.json",
            "devices.json",
            "profiles.json",
            "profiles/test/layout.json",
            "editor-theme",
        ];
        for file in files {
            fs::write(old.join(file), file)?;
        }
        let lock = acquire_instance_lock(&old)?.unwrap();
        assert!(windows_data_directory(base).is_err());
        drop(lock);
        assert_eq!(windows_data_directory(base)?, new);
        assert!(!old.exists());
        fs::create_dir(&old)?;
        fs::write(old.join("host.json"), "other")?;
        assert_eq!(windows_data_directory(base)?, new);
        for file in files {
            assert_eq!(fs::read_to_string(new.join(file))?, file);
        }
        assert_eq!(fs::read_to_string(old.join("host.json"))?, "other");
        Ok(())
    }
}

pub fn acquire_instance_lock(directory: &Path) -> io::Result<Option<File>> {
    let file = OpenOptions::new()
        .create(true)
        .truncate(false)
        .read(true)
        .write(true)
        .open(directory.join("host.lock"))?;
    match file.try_lock() {
        Ok(()) => Ok(Some(file)),
        Err(TryLockError::WouldBlock) => Ok(None),
        Err(TryLockError::Error(error)) => Err(error),
    }
}

pub struct HostLog {
    file: Mutex<LogFile>,
}

const LOG_BYTES: u64 = 1024 * 1024;

struct LogFile {
    path: PathBuf,
    current: Option<File>,
    size: u64,
}

impl LogFile {
    fn append(&mut self, entry: &str) -> io::Result<()> {
        if self.size + entry.len() as u64 > LOG_BYTES {
            drop(self.current.take());
            std::fs::rename(&self.path, self.path.with_extension("log.1"))?;
            self.size = 0;
        }
        if self.current.is_none() {
            self.current = Some(
                OpenOptions::new()
                    .create(true)
                    .append(true)
                    .open(&self.path)?,
            );
        }
        self.current.as_mut().unwrap().write_all(entry.as_bytes())?;
        self.size += entry.len() as u64;
        Ok(())
    }
}

impl HostLog {
    pub fn open(directory: &Path) -> io::Result<Self> {
        let path = directory.join("host.log");
        let file = OpenOptions::new().create(true).append(true).open(&path)?;
        let size = file.metadata()?.len();
        Ok(Self {
            file: Mutex::new(LogFile {
                path,
                current: Some(file),
                size,
            }),
        })
    }

    pub fn record(&self, level: &str, message: &str) {
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_secs();
        let message = crate::language::tr(message);
        let entry = format!("{now} [{level}] {message}\n");
        match self.file.lock().ok().map(|mut file| file.append(&entry)) {
            Some(Ok(())) => {}
            _ => eprint!("{entry}"),
        }
    }
}
