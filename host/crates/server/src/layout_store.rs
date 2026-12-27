use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use base64::{Engine, engine::general_purpose::STANDARD};
use pin2deck_server::protocol::{Layout, Message, MessageBody};
use sha2::{Digest, Sha256};

use crate::runtime::HostLog;

mod profiles;
use profiles::Profiles;
pub use profiles::{ProfileChange, ProfileIndex};

const LANDSCAPE: &[u8] = include_bytes!("../assets/profiles/landscape.json");
const PORTRAIT: &[u8] = include_bytes!("../assets/profiles/portrait.json");
const LIMIT: u64 = 1024 * 1024;
const ASSET_LIMIT: u64 = 256 * LIMIT;
const MAX_ASSETS: usize = 8192;
const CHECK_INTERVAL: Duration = Duration::from_millis(500);

pub struct LayoutStore {
    assets: PathBuf,
    profiles: Mutex<Profiles>,
    asset_lock: Mutex<()>,
}

impl LayoutStore {
    pub fn start(directory: &Path, log: Arc<HostLog>) -> io::Result<Arc<Self>> {
        let assets = directory.join("assets");
        if fs::create_dir_all(&assets).is_err() {
            log.record("WARN", "Could not create the image folder.");
        }
        let store = Arc::new(Self {
            assets,
            profiles: Mutex::new(Profiles::open(directory)?),
            asset_lock: Mutex::new(()),
        });
        let mut failed = false;
        store.refresh(&log, &mut failed);
        let watcher = Arc::clone(&store);
        thread::Builder::new()
            .name("pin2deck-layout".into())
            .spawn(move || {
                loop {
                    thread::sleep(CHECK_INTERVAL);
                    watcher.refresh(&log, &mut failed);
                }
            })?;
        Ok(store)
    }

    pub fn snapshot(&self) -> (Arc<str>, Arc<ProfileIndex>) {
        let profiles = self.profiles.lock().unwrap();
        (profiles.snapshot.clone(), profiles.index.clone())
    }

    pub fn display_language(&self) -> &'static str {
        self.profiles.lock().unwrap().language
    }

    pub fn templates(&self, portrait: bool) -> io::Result<Layout> {
        Ok(serde_json::from_slice(if portrait {
            PORTRAIT
        } else {
            LANDSCAPE
        })?)
    }

    pub fn change_profile(&self, expected: &str, change: ProfileChange) -> io::Result<()> {
        self.profiles.lock().unwrap().change(expected, change)
    }

    pub fn with_actions<T>(
        &self,
        expected: Option<&str>,
        run: impl FnOnce(&pin2deck_actions::ActionWorker) -> T,
    ) -> Option<T> {
        let profiles = self.profiles.lock().unwrap();
        profiles.matches(expected).then(|| run(&profiles.actions))
    }

    pub fn save(&self, expected: Option<&str>, layout: &Layout) -> io::Result<()> {
        let bytes = serde_json::to_vec_pretty(layout)?;
        if bytes.len() as u64 > LIMIT {
            return Err(io::Error::from(io::ErrorKind::InvalidData));
        }
        let snapshot = encode_snapshot(&bytes)?;
        let mut profiles = self.profiles.lock().unwrap();
        if !profiles.matches(expected) {
            return Err(io::Error::from(io::ErrorKind::InvalidInput));
        }
        write_file(&profiles.file(), &bytes)?;
        profiles.snapshot = snapshot;
        profiles.last_read = Some(bytes);
        Ok(())
    }

    pub fn save_asset(&self, data: &str) -> io::Result<String> {
        let invalid = || io::Error::from(io::ErrorKind::InvalidData);
        if data.len() as u64 > LIMIT.div_ceil(3) * 4 {
            return Err(invalid());
        }
        let bytes = STANDARD.decode(data).map_err(|_| invalid())?;
        if bytes.is_empty() || bytes.len() as u64 > LIMIT {
            return Err(invalid());
        }
        let hash = format!("{:x}", Sha256::digest(&bytes));
        let path = self.assets.join(&hash);
        let _lock = self.asset_lock.lock().unwrap();
        if read_limited(&path).is_ok_and(|existing| existing == bytes) {
            return Ok(hash);
        }
        let mut used = bytes.len() as u64;
        let mut count = 1;
        for entry in fs::read_dir(&self.assets)? {
            let entry = entry?;
            if entry.file_name() == hash.as_str() || !entry.file_type()?.is_file() {
                continue;
            }
            used = used.saturating_add(entry.metadata()?.len());
            count += 1;
            if used > ASSET_LIMIT || count > MAX_ASSETS {
                return Err(io::Error::other("Image storage limit exceeded."));
            }
        }
        write_file(&path, &bytes)?;
        Ok(hash)
    }

    pub fn asset(&self, hash: &str) -> Option<String> {
        if hash.len() != 64
            || !hash
                .bytes()
                .all(|byte| matches!(byte, b'0'..=b'9' | b'a'..=b'f'))
        {
            return None;
        }
        let bytes = read_limited(&self.assets.join(hash)).ok()?;
        let actual = format!("{:x}", Sha256::digest(&bytes));
        (hash == actual).then(|| STANDARD.encode(bytes))
    }

    fn refresh(&self, log: &HostLog, failed: &mut bool) {
        let mut profiles = self.profiles.lock().unwrap();
        profiles.language = crate::language::editor_tag(&profiles.root);
        let result = match read_limited(&profiles.file()) {
            Ok(bytes) if Some(&bytes) == profiles.last_read.as_ref() => return,
            Ok(bytes) => {
                let result = encode_snapshot(&bytes);
                profiles.last_read = Some(bytes);
                result
            }
            Err(error) => {
                profiles.last_read = None;
                Err(error)
            }
        };
        match result {
            Ok(snapshot) => {
                if profiles.snapshot != snapshot {
                    profiles.snapshot = snapshot;
                }
                *failed = false;
            }
            Err(_) if !*failed => {
                log.record(
                    "WARN",
                    "Could not read the layout file. Keeping the last loaded layout.",
                );
                *failed = true;
            }
            Err(_) => {}
        }
    }
}

fn write_file(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let directory = path.parent().ok_or(io::ErrorKind::InvalidInput)?;
    let mut file = tempfile::NamedTempFile::new_in(directory)?;
    file.write_all(bytes)?;
    file.as_file().sync_all()?;
    file.persist(path)?;
    Ok(())
}

fn read_limited(path: &Path) -> io::Result<Vec<u8>> {
    let mut bytes = Vec::new();
    File::open(path)?.take(LIMIT + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 > LIMIT {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "File size limit",
        ));
    }
    Ok(bytes)
}

fn encode_snapshot(bytes: &[u8]) -> io::Result<Arc<str>> {
    let bytes = bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(bytes);
    let layout: Layout = serde_json::from_slice(bytes)?;
    let positive = |number: &serde_json::Number| number.as_f64().is_some_and(|n| n > 0.0);
    if !positive(&layout.canvas.width)
        || !positive(&layout.canvas.height)
        || layout
            .panels
            .iter()
            .flat_map(|panel| &panel.widgets)
            .any(|widget| !positive(&widget.bounds.width) || !positive(&widget.bounds.height))
    {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "Layout size"));
    }
    if let Some(theme) = &layout.theme {
        let seed = theme.seed_color.as_bytes();
        if seed.len() != 7 || seed[0] != b'#' || !seed[1..].iter().all(u8::is_ascii_hexdigit) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "Theme base color",
            ));
        }
    }
    Ok(serde_json::to_string(&Message::new(MessageBody::LayoutSnapshot(layout)))?.into())
}
