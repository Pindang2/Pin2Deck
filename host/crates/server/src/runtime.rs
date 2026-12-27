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

    let directory = base
        .ok_or_else(|| io::Error::other("User data folder not found."))?
        .join("Pin2Deck");
    fs::create_dir_all(&directory)?;
    Ok(directory)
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
