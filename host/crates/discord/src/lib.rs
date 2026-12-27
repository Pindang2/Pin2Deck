//! Discord 로컬 RPC 연결과 음성 상태 제어.

#[cfg(not(windows))]
use std::path::Path;

use serde_json::{Map, Value};
#[cfg(not(windows))]
use std::sync::Arc;

pub type Fields = Map<String, Value>;

pub enum Action {
    Configure {
        client_id: String,
        client_secret: String,
        redirect_uri: String,
        authorize: bool,
    },
    Microphone(bool),
    Headphones(bool),
    Leave(String),
    InputVolume(f64),
    OutputVolume(f64),
    ParticipantVolume {
        user_id: String,
        volume: u32,
    },
    PushToTalk {
        owner: u64,
        channel: Option<String>,
    },
    ListSounds,
    ListChannels,
    JoinChannel {
        channel: String,
        from: Option<String>,
    },
    ShowChannel(String),
    PlaySound {
        channel: String,
        sound_id: Option<String>,
    },
    FavoriteSound(String),
}

#[cfg(windows)]
mod channels;
#[cfg(windows)]
mod credentials;
#[cfg(windows)]
pub use credentials::crypt as protect_local_data;
#[cfg(windows)]
mod rpc;
#[cfg(windows)]
mod session;
#[cfg(windows)]
mod soundboard;
#[cfg(any(windows, test))]
mod voice;

#[cfg(windows)]
pub use session::Discord;

#[cfg(not(windows))]
pub struct Discord;

#[cfg(not(windows))]
impl Discord {
    pub fn open(_: &Path) -> Self {
        Self
    }
    pub fn update(&mut self) {}
    pub fn apply(&mut self, _: Action) {}
    pub fn dashboard(&self) -> Fields {
        Fields::from_iter([("status".into(), "unsupported".into())])
    }
    pub fn settings(&self) -> Fields {
        self.dashboard()
    }
    pub fn soundboard(&self) -> Arc<Fields> {
        Arc::new(Fields::new())
    }
    pub fn channels(&self) -> Arc<Fields> {
        Arc::new(Fields::new())
    }
}
