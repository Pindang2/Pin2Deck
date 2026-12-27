//! Windows 시스템 성능 정보 수집.

#[cfg(windows)]
mod windows;

#[cfg(windows)]
pub use windows::Sampler;

#[cfg(not(windows))]
#[derive(Default)]
pub struct Sampler;

#[cfg(not(windows))]
impl Sampler {
    pub fn sample(&mut self) -> serde_json::Map<String, serde_json::Value> {
        serde_json::Map::new()
    }
}
