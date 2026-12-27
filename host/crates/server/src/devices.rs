use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::io::{self, Write};
use std::net::IpAddr;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;

#[cfg(windows)]
const TICKET_LIFETIME: Duration = Duration::from_secs(180);

#[derive(Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Saved {
    devices: BTreeMap<String, Device>,
    #[serde(default)]
    certificate: Option<String>,
}

#[derive(Deserialize, Serialize)]
struct Device {
    name: String,
    key_hash: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    nano_stream: Option<NanoStreamSettings>,
}

#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NanoStreamSettings {
    pub resolution_percent: u8,
    pub fps: u8,
}

impl NanoStreamSettings {
    pub fn valid(self) -> bool {
        (25..=100).contains(&self.resolution_percent)
            && self.resolution_percent.is_multiple_of(5)
            && (1..=20).contains(&self.fps)
    }
}

impl Default for NanoStreamSettings {
    fn default() -> Self {
        Self {
            resolution_percent: 75,
            fps: 8,
        }
    }
}

struct State {
    saved: Saved,
    invitation: Option<(String, Instant)>,
    online: HashMap<String, OnlineDevice>,
    next_session: u64,
}

struct OnlineDevice {
    connections: usize,
    address: IpAddr,
    latest_session: u64,
    viewports: BTreeMap<u64, Viewport>,
    nano_viewports: BTreeMap<u64, Viewport>,
}

#[derive(Clone, Copy, PartialEq, Serialize)]
pub struct Viewport {
    width: u64,
    height: u64,
    #[serde(flatten)]
    metrics: Option<DisplayMetrics>,
}

#[derive(Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DisplayMetrics {
    device_pixel_ratio: f64,
    text_scale: f64,
    panel_zoom: f64,
}

impl DisplayMetrics {
    pub fn from_report(args: &serde_json::Map<String, Value>) -> Option<Self> {
        let device_pixel_ratio = args.get("devicePixelRatio")?.as_f64()?;
        let text_scale = args.get("textScale")?.as_f64()?;
        let panel_zoom = args.get("panelZoom")?.as_f64()?;
        ((0.5..=8.0).contains(&device_pixel_ratio)
            && (0.5..=3.0).contains(&text_scale)
            && (0.75..=2.0).contains(&panel_zoom))
        .then_some(Self {
            device_pixel_ratio,
            text_scale,
            panel_zoom,
        })
    }
}

pub struct Devices {
    path: PathBuf,
    state: Mutex<State>,
}

pub struct DeviceSession {
    devices: Arc<Devices>,
    id: String,
    owner: u64,
}

impl Devices {
    pub fn open(directory: &Path, certificate: &str) -> io::Result<Arc<Self>> {
        let path = directory.join("devices.json");
        let mut saved: Saved = match fs::read(&path) {
            Ok(bytes) => serde_json::from_slice(&bytes)?,
            Err(error) if error.kind() == io::ErrorKind::NotFound => Saved::default(),
            Err(error) => return Err(error),
        };
        if saved.certificate.as_deref() != Some(certificate) {
            if saved.certificate.is_some() {
                saved.devices.clear();
            }
            saved.certificate = Some(certificate.to_owned());
            Self::persist(&path, &saved)?;
        }
        Ok(Arc::new(Self {
            path,
            state: Mutex::new(State {
                saved,
                invitation: None,
                online: HashMap::new(),
                next_session: 1,
            }),
        }))
    }

    #[cfg(windows)]
    pub fn invite(&self) -> io::Result<String> {
        let key = random_key()?;
        self.state.lock().unwrap().invitation =
            Some((hash_key(&key), Instant::now() + TICKET_LIFETIME));
        Ok(key)
    }

    #[cfg(test)]
    pub fn connect(
        self: &Arc<Self>,
        key: &str,
        name: &str,
        address: IpAddr,
        nano: bool,
    ) -> io::Result<(DeviceSession, Option<String>)> {
        self.connect_verified(key, name, address, nano, || Ok(()))
    }

    pub fn connect_verified(
        self: &Arc<Self>,
        key: &str,
        name: &str,
        address: IpAddr,
        nano: bool,
        on_verified: impl FnOnce() -> io::Result<()>,
    ) -> io::Result<(DeviceSession, Option<String>)> {
        if key.len() != 43 || name.trim().is_empty() || name.len() > 80 {
            return Err(io::Error::from(io::ErrorKind::PermissionDenied));
        }
        let hash = hash_key(key);
        let mut state = self.state.lock().unwrap();
        let existing = state
            .saved
            .devices
            .iter()
            .find_map(|(id, device)| equal_hash(&device.key_hash, &hash).then(|| id.clone()));
        let invitation = state.invitation.as_ref().is_some_and(|(expected, expiry)| {
            *expiry > Instant::now() && equal_hash(expected, &hash)
        });
        if existing.is_none() && !invitation {
            return Err(io::Error::from(io::ErrorKind::PermissionDenied));
        }
        on_verified()?;
        let (id, mobile_key) = if let Some(id) = existing {
            // Older registrations did not record which Android client had paired.
            if nano && state.saved.devices[&id].nano_stream.is_none() {
                self.save_nano_stream(&mut state, &id, NanoStreamSettings::default())?;
            }
            (id, None)
        } else {
            let id = random_key()?;
            let new_key = random_key()?;
            state.saved.devices.insert(
                id.clone(),
                Device {
                    name: name.into(),
                    key_hash: hash_key(&new_key),
                    nano_stream: nano.then(NanoStreamSettings::default),
                },
            );
            if let Err(error) = Self::persist(&self.path, &state.saved) {
                state.saved.devices.remove(&id);
                return Err(error);
            }
            state.invitation = None;
            (id, Some(new_key))
        };
        let latest_session = state.next_session;
        state.next_session += 1;
        let online = state.online.entry(id.clone()).or_insert(OnlineDevice {
            connections: 0,
            address,
            latest_session,
            viewports: BTreeMap::new(),
            nano_viewports: BTreeMap::new(),
        });
        online.connections += 1;
        online.address = address;
        online.latest_session = latest_session;
        Ok((
            DeviceSession {
                devices: Arc::clone(self),
                id,
                owner: latest_session,
            },
            mobile_key,
        ))
    }

    // Only display geometry is needed for the editor. Prefer newer connections
    // when two clients report the same size.
    pub fn preview_viewports(&self) -> Vec<Viewport> {
        let state = self.state.lock().unwrap();
        let mut displays: Vec<_> = state
            .online
            .values()
            .filter_map(|online| online.viewports.last_key_value())
            .filter(|(_, viewport)| viewport.metrics.is_some())
            .collect();
        displays.sort_unstable_by_key(|(id, _)| std::cmp::Reverse(**id));
        displays
            .into_iter()
            .map(|(_, viewport)| *viewport)
            .collect()
    }

    pub fn list(&self) -> Value {
        let state = self.state.lock().unwrap();
        Value::Array(
            state
                .saved
                .devices
                .iter()
                .map(|(id, device)| {
                    let online = state.online.get(id);
                    json!({
                        "id": id, "name": device.name, "connected": online.is_some(),
                        "address": online.map(|device| device.address.to_string()),
                        "session": online.map(|device| device.latest_session),
                        "viewport": online.and_then(|device| device.viewports.values().next_back()),
                        "nanoStream": device.nano_stream,
                        "nanoViewport": online.and_then(|device| device.nano_viewports.values().next_back()),
                    })
                })
                .collect(),
        )
    }

    pub fn update_nano_stream(&self, id: &str, settings: NanoStreamSettings) -> io::Result<()> {
        if !settings.valid() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "Nano stream settings",
            ));
        }
        let mut state = self.state.lock().unwrap();
        if state
            .saved
            .devices
            .get(id)
            .and_then(|device| device.nano_stream)
            .is_none()
        {
            return Err(io::Error::new(io::ErrorKind::NotFound, "Nano device"));
        }
        self.save_nano_stream(&mut state, id, settings)
    }

    fn save_nano_stream(
        &self,
        state: &mut State,
        id: &str,
        settings: NanoStreamSettings,
    ) -> io::Result<()> {
        let device = state.saved.devices.get_mut(id).unwrap();
        if device.nano_stream == Some(settings) {
            return Ok(());
        }
        let previous = device.nano_stream.replace(settings);
        if let Err(error) = Self::persist(&self.path, &state.saved) {
            state.saved.devices.get_mut(id).unwrap().nano_stream = previous;
            return Err(error);
        }
        Ok(())
    }

    pub fn revoke(&self, id: &str) -> io::Result<()> {
        let mut state = self.state.lock().unwrap();
        if let Some(device) = state.saved.devices.remove(id)
            && let Err(error) = Self::persist(&self.path, &state.saved)
        {
            state.saved.devices.insert(id.to_owned(), device);
            return Err(error);
        }
        state.online.remove(id);
        Ok(())
    }

    fn persist(path: &Path, saved: &Saved) -> io::Result<()> {
        let directory = path.parent().ok_or(io::ErrorKind::InvalidInput)?;
        let mut file = tempfile::NamedTempFile::new_in(directory)?;
        serde_json::to_writer(&mut file, saved)?;
        file.flush()?;
        file.as_file().sync_all()?;
        file.persist(path)?;
        Ok(())
    }
}

impl DeviceSession {
    pub fn owner(&self) -> u64 {
        self.owner
    }

    pub fn allowed(&self) -> bool {
        self.devices
            .state
            .lock()
            .unwrap()
            .saved
            .devices
            .contains_key(&self.id)
    }

    pub fn nano_stream(&self) -> Option<NanoStreamSettings> {
        self.devices
            .state
            .lock()
            .unwrap()
            .saved
            .devices
            .get(&self.id)?
            .nano_stream
    }

    pub fn report_nano_viewport(&self, width: u64, height: u64) {
        let mut state = self.devices.state.lock().unwrap();
        if let Some(online) = state.online.get_mut(&self.id) {
            online.nano_viewports.insert(
                self.owner,
                Viewport {
                    width,
                    height,
                    metrics: None,
                },
            );
        }
    }

    pub fn report_viewport(&self, width: u64, height: u64, metrics: Option<DisplayMetrics>) {
        if !(1..=16384).contains(&width) || !(1..=16384).contains(&height) {
            return;
        }
        let mut state = self.devices.state.lock().unwrap();
        if let Some(online) = state.online.get_mut(&self.id) {
            online.viewports.insert(
                self.owner,
                Viewport {
                    width,
                    height,
                    metrics,
                },
            );
        }
    }
}

impl Drop for DeviceSession {
    fn drop(&mut self) {
        let mut state = self.devices.state.lock().unwrap();
        if let Some(online) = state.online.get_mut(&self.id) {
            online.viewports.remove(&self.owner);
            online.nano_viewports.remove(&self.owner);
            online.connections -= 1;
            if online.connections == 0 {
                state.online.remove(&self.id);
            }
        }
    }
}

fn random_key() -> io::Result<String> {
    let mut bytes = [0; 32];
    getrandom::fill(&mut bytes)
        .map_err(|_| io::Error::other("Could not generate a random pairing value"))?;
    Ok(URL_SAFE_NO_PAD.encode(bytes))
}

fn hash_key(key: &str) -> String {
    format!("{:x}", Sha256::digest(key.as_bytes()))
}

fn equal_hash(a: &str, b: &str) -> bool {
    bool::from(a.as_bytes().ct_eq(b.as_bytes()))
}

#[cfg(all(test, windows))]
mod tests {
    use super::*;

    #[test]
    fn viewport_is_reported_only_by_connected_sessions() {
        let directory = tempfile::tempdir().unwrap();
        let devices = Devices::open(directory.path(), "certificate").unwrap();
        let address = IpAddr::from([127, 0, 0, 1]);
        let (first, key) = devices
            .connect(&devices.invite().unwrap(), "phone", address, false)
            .unwrap();
        let (second, _) = devices
            .connect(&key.unwrap(), "phone", address, false)
            .unwrap();

        first.report_viewport(1280, 632, None);
        second.report_viewport(0, 99999, None);
        assert_eq!(
            devices.list()[0]["viewport"],
            json!({"width": 1280, "height": 632})
        );
        assert!(devices.preview_viewports().is_empty());
        let mut report = json!({"devicePixelRatio":1.625, "textScale":1.15, "panelZoom":1.0});
        let metrics = DisplayMetrics::from_report(report.as_object().unwrap()).unwrap();
        second.report_viewport(1920, 992, Some(metrics));
        assert_eq!(devices.list()[0]["viewport"]["width"], 1920);
        assert_eq!(
            json!(devices.preview_viewports()),
            json!([{
                "width":1920, "height":992, "devicePixelRatio":1.625, "textScale":1.15, "panelZoom":1.0
            }])
        );
        for key in ["devicePixelRatio", "textScale", "panelZoom"] {
            let valid = report[key].take();
            report[key] = json!(0);
            assert!(DisplayMetrics::from_report(report.as_object().unwrap()).is_none());
            report[key] = valid;
        }
        drop(second);
        assert!(devices.preview_viewports().is_empty());
        assert_eq!(devices.list()[0]["viewport"]["width"], 1280);
        drop(first);
        assert!(devices.list()[0]["viewport"].is_null());
    }

    #[test]
    fn a_pairing_ticket_is_single_use_and_a_revoked_phone_cannot_reconnect() {
        let directory = tempfile::tempdir().unwrap();
        let devices = Devices::open(directory.path(), "certificate").unwrap();
        let address = IpAddr::from([127, 0, 0, 1]);
        let ticket = devices.invite().unwrap();
        let (session, key) = devices.connect(&ticket, "phone", address, false).unwrap();
        let key = key.unwrap();
        assert!(devices.connect(&ticket, "phone", address, false).is_err());
        let (second, key_change) = devices.connect(&key, "phone", address, false).unwrap();
        assert!(key_change.is_none());
        assert!(second.allowed());
        assert!(session.allowed());
        devices.revoke(&session.id).unwrap();
        assert!(!session.allowed());
        assert!(!second.allowed());
        let restarted = Devices::open(directory.path(), "certificate").unwrap();
        assert!(restarted.connect(&key, "phone", address, false).is_err());
        assert!(
            restarted
                .connect(&ticket, "legacy phone", address, false)
                .is_err()
        );
    }

    #[test]
    fn nano_settings_migrate_existing_pairings_and_survive_reconnect() {
        let directory = tempfile::tempdir().unwrap();
        let devices = Devices::open(directory.path(), "certificate").unwrap();
        let address = IpAddr::from([127, 0, 0, 1]);
        let (older, key) = devices
            .connect(&devices.invite().unwrap(), "phone", address, false)
            .unwrap();
        let id = older.id.clone();
        drop(older);
        let key = key.unwrap();
        let changed = NanoStreamSettings {
            resolution_percent: 50,
            fps: 12,
        };
        assert!(devices.update_nano_stream(&id, changed).is_err());
        let (nano, new_key) = devices.connect(&key, "phone", address, true).unwrap();
        assert!(new_key.is_none());
        assert_eq!(nano.nano_stream(), Some(NanoStreamSettings::default()));
        nano.report_nano_viewport(1280, 720);
        nano.report_viewport(1280, 632, None);
        assert_eq!(
            devices.list()[0]["nanoViewport"],
            json!({"width": 1280, "height": 720})
        );
        assert_eq!(devices.list()[0]["viewport"]["height"], 632);
        assert!(
            devices
                .update_nano_stream(&id, NanoStreamSettings { fps: 21, ..changed })
                .is_err()
        );
        assert!(
            devices
                .update_nano_stream(
                    &id,
                    NanoStreamSettings {
                        resolution_percent: 52,
                        ..changed
                    }
                )
                .is_err()
        );
        devices.update_nano_stream(&id, changed).unwrap();
        assert_eq!(nano.nano_stream(), Some(changed));
        drop(nano);
        assert!(devices.list()[0]["nanoViewport"].is_null());
        let restarted = Devices::open(directory.path(), "certificate").unwrap();
        let (nano, _) = restarted.connect(&key, "phone", address, true).unwrap();
        assert_eq!(nano.nano_stream(), Some(changed));
    }

    #[test]
    fn changing_the_certificate_revokes_every_previous_mobile_key() {
        let directory = tempfile::tempdir().unwrap();
        let current = Devices::open(directory.path(), "before").unwrap();
        let address = IpAddr::from([127, 0, 0, 1]);
        let (_, old_key) = current
            .connect(&current.invite().unwrap(), "phone", address, true)
            .unwrap();
        let key = old_key.unwrap();
        assert!(
            Devices::open(directory.path(), "before")
                .unwrap()
                .connect(&key, "phone", address, true)
                .is_ok()
        );
        let rotated = Devices::open(directory.path(), "after").unwrap();
        assert!(rotated.list().as_array().unwrap().is_empty());
        assert!(rotated.connect(&key, "phone", address, true).is_err());
        assert!(
            rotated
                .connect(&rotated.invite().unwrap(), "phone", address, true)
                .is_ok()
        );
    }
}
