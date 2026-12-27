//! Windows 오디오 세션과 입출력 기기 제어.

#[cfg(windows)]
mod default_endpoint;
#[cfg(windows)]
mod icon;
#[cfg(windows)]
mod windows;

#[cfg(windows)]
pub use windows::Mixer;

pub struct MixerState {
    pub fields: serde_json::Map<String, serde_json::Value>,
    pub icons: Vec<(String, Vec<u8>)>,
}

pub enum Control {
    Volume { id: String, volume: f32 },
    Mute { id: String, muted: bool },
    Output { id: String },
    Input { id: String },
}

#[cfg(not(windows))]
pub struct Mixer;

#[cfg(not(windows))]
impl Mixer {
    pub fn open() -> Option<Self> {
        None
    }
    pub fn sample(&mut self) -> MixerState {
        unreachable!()
    }
    pub fn control(&mut self, _: Control) {}
}
