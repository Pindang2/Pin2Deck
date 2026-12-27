//! Windows 미디어 세션 조회와 제어.

#[cfg(windows)]
mod windows;

#[cfg(windows)]
pub use windows::{MediaRuntime, MediaSession};

pub struct Artwork {
    pub hash: String,
    pub bytes: Vec<u8>,
}

pub struct Snapshot {
    pub fields: serde_json::Map<String, serde_json::Value>,
    pub artwork: Option<Artwork>,
}

pub enum Control {
    Select(Option<u64>),
    Play(u64),
    Pause(u64),
    Next(u64),
    Previous(u64),
    Seek(u64, i64),
}

#[cfg(not(windows))]
pub struct MediaSession;

#[cfg(not(windows))]
pub struct MediaRuntime;

#[cfg(not(windows))]
impl MediaRuntime {
    pub fn open() -> Option<Self> {
        None
    }
}

#[cfg(not(windows))]
impl MediaSession {
    pub fn open(_: &MediaRuntime) -> Option<Self> {
        None
    }
    pub fn update(&mut self) -> Snapshot {
        unreachable!()
    }
    pub fn control(&mut self, _: Control) -> bool {
        false
    }
}
