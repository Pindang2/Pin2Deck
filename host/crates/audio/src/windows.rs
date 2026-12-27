use std::collections::{BTreeMap, BTreeSet};
use std::ffi::OsString;
use std::os::windows::ffi::OsStringExt;
use std::path::{Path, PathBuf};
use std::ptr::null;

use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};
use windows::ApplicationModel::AppInfo;
use windows::Win32::Devices::FunctionDiscovery::PKEY_Device_FriendlyName;
use windows::Win32::Foundation::{CloseHandle, ERROR_SUCCESS};
use windows::Win32::Media::Audio::*;
use windows::Win32::Storage::Packaging::Appx::GetApplicationUserModelId;
use windows::Win32::System::Com::StructuredStorage::{PropVariantClear, PropVariantToStringAlloc};
use windows::Win32::System::Com::{
    CLSCTX_ALL, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx, CoTaskMemFree,
    CoUninitialize, STGM_READ,
};
use windows::Win32::System::Threading::{
    OpenProcess, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION, QueryFullProcessImageNameW,
};
use windows::core::{HSTRING, Interface, PWSTR};

use crate::{Control, MixerState, default_endpoint, icon};

pub struct Mixer {
    endpoints: BTreeMap<String, Endpoint>,
    inputs: BTreeMap<String, String>,
    sessions: BTreeMap<String, Vec<ISimpleAudioVolume>>,
    apps: BTreeMap<u32, App>,
    known_icons: BTreeMap<PathBuf, Option<String>>,
    output_error: Option<&'static str>,
    input_error: Option<&'static str>,
    devices: IMMDeviceEnumerator,
    _com: ComRuntime,
}

impl Mixer {
    pub fn open() -> Option<Self> {
        let com = ComRuntime::open()?;
        let devices = unsafe { CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL) }.ok()?;
        Some(Self {
            endpoints: BTreeMap::new(),
            inputs: BTreeMap::new(),
            sessions: BTreeMap::new(),
            apps: BTreeMap::new(),
            known_icons: BTreeMap::new(),
            output_error: None,
            input_error: None,
            devices,
            _com: com,
        })
    }

    pub fn sample(&mut self) -> MixerState {
        self.refresh_devices();
        let current = self.default_id(eRender, eMultimedia);
        let input = self.default_id(eCapture, eMultimedia);
        let mut icons = Vec::new();
        let mut apps = BTreeMap::<String, Value>::new();
        let mut handles = BTreeMap::<String, Vec<ISimpleAudioVolume>>::new();
        let mut observed_pids = BTreeSet::new();
        for (device_id, endpoint) in &self.endpoints {
            for session in endpoint.sessions() {
                let Some((pid, volume, amount, muted)) = session_volume(&session) else {
                    continue;
                };
                observed_pids.insert(pid);
                let app = self
                    .apps
                    .entry(pid)
                    .or_insert_with(|| describe_app(pid, &session));
                let icon_hash = match &app.file {
                    Some(file) => self
                        .known_icons
                        .entry(file.clone())
                        .or_insert_with(|| {
                            let bytes = icon::for_executable(file.as_os_str())?;
                            let hash = format!("{:x}", Sha256::digest(&bytes));
                            icons.push((hash.clone(), bytes));
                            Some(hash)
                        })
                        .as_deref(),
                    None => None,
                };
                let mut hash = Sha256::new();
                hash.update(device_id.as_bytes());
                hash.update([0]);
                hash.update(app.identity.as_bytes());
                let group = format!("{:x}", hash.finalize());
                apps.entry(group.clone()).or_insert_with(|| {
                    json!({
                        "id": group, "name": app.name, "iconHash": icon_hash,
                        "volume": amount, "muted": muted, "outputId": device_id,
                    })
                });
                handles.entry(group).or_default().push(volume);
            }
        }
        self.sessions = handles;
        self.apps.retain(|pid, _| observed_pids.contains(pid));
        self.known_icons.retain(|file, _| {
            self.apps
                .values()
                .any(|app| app.file.as_ref() == Some(file))
        });
        let mut sessions = apps.into_values().collect::<Vec<_>>();
        sessions.sort_by(|left, right| left["name"].as_str().cmp(&right["name"].as_str()));
        let outputs = device_fields(self.endpoints.iter().map(|(id, device)| (id, &device.name)));
        let inputs = device_fields(self.inputs.iter());
        let fields = Map::from_iter([
            ("outputId".into(), json!(current)),
            ("outputs".into(), outputs),
            ("inputId".into(), json!(input)),
            ("inputs".into(), inputs),
            ("sessions".into(), Value::Array(sessions)),
            ("outputError".into(), json!(self.output_error)),
            ("inputError".into(), json!(self.input_error)),
        ]);
        MixerState { fields, icons }
    }

    pub fn control(&mut self, control: Control) {
        match control {
            Control::Volume { id, volume } if volume.is_finite() => {
                for session in self.sessions.get(&id).into_iter().flatten() {
                    let _ = unsafe { session.SetMasterVolume(volume.clamp(0.0, 1.0), null()) };
                }
            }
            Control::Mute { id, muted } => {
                for session in self.sessions.get(&id).into_iter().flatten() {
                    let _ = unsafe { session.SetMute(muted, null()) };
                }
            }
            Control::Output { id } => {
                self.output_error = if self.endpoints.contains_key(&id) {
                    self.set_default(eRender, &id)
                        .err()
                        .map(|_| "Could not change the default Windows output device.")
                } else {
                    Some("The selected output device is unavailable.")
                };
            }
            Control::Input { id } => {
                self.input_error = if self.inputs.contains_key(&id) {
                    self.set_default(eCapture, &id)
                        .err()
                        .map(|_| "Could not change the default Windows input device.")
                } else {
                    Some("The selected input device is unavailable.")
                };
            }
            _ => {}
        }
    }

    fn set_default(&self, flow: EDataFlow, id: &str) -> windows::core::Result<()> {
        let previous = self.default_id(flow, eConsole);
        default_endpoint::set_default(id, previous.as_deref())
    }

    fn default_id(&self, flow: EDataFlow, role: ERole) -> Option<String> {
        let device = unsafe { self.devices.GetDefaultAudioEndpoint(flow, role) }.ok()?;
        device_id(&device)
    }

    fn refresh_devices(&mut self) {
        if let Some(outputs) = active_devices(&self.devices, eRender) {
            let mut previous = std::mem::take(&mut self.endpoints);
            self.endpoints = outputs
                .map(|(id, device)| {
                    let endpoint = previous
                        .remove(&id)
                        .unwrap_or_else(|| Endpoint::new(&device));
                    (id, endpoint)
                })
                .collect();
        }
        if let Some(inputs) = active_devices(&self.devices, eCapture) {
            let mut previous = std::mem::take(&mut self.inputs);
            self.inputs = inputs
                .map(|(id, device)| {
                    let name = previous
                        .remove(&id)
                        .or_else(|| device_name(&device))
                        .unwrap_or_else(|| "Input device".into());
                    (id, name)
                })
                .collect();
        }
    }
}

fn active_devices(
    enumerator: &IMMDeviceEnumerator,
    flow: EDataFlow,
) -> Option<impl Iterator<Item = (String, IMMDevice)> + use<>> {
    let devices = unsafe { enumerator.EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE) }.ok()?;
    let count = unsafe { devices.GetCount() }.ok()?;
    Some((0..count).filter_map(move |index| {
        let device = unsafe { devices.Item(index) }.ok()?;
        Some((device_id(&device)?, device))
    }))
}

fn device_fields<'a>(devices: impl Iterator<Item = (&'a String, &'a String)>) -> Value {
    let mut devices: Vec<_> = devices.collect();
    devices.sort_by(|(left_id, left_name), (right_id, right_name)| {
        left_name
            .cmp(right_name)
            .then_with(|| left_id.cmp(right_id))
    });
    Value::Array(
        devices
            .into_iter()
            .map(|(id, name)| json!({"id": id, "name": name}))
            .collect(),
    )
}

struct ComRuntime;

impl ComRuntime {
    fn open() -> Option<Self> {
        unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) }
            .ok()
            .ok()
            .map(|()| Self)
    }
}

impl Drop for ComRuntime {
    fn drop(&mut self) {
        unsafe { CoUninitialize() };
    }
}

struct Endpoint {
    name: String,
    manager: Option<IAudioSessionManager2>,
}

impl Endpoint {
    fn new(device: &IMMDevice) -> Self {
        let name = device_name(device).unwrap_or_else(|| "Output device".into());
        let manager = unsafe { device.Activate(CLSCTX_ALL, None) }.ok();
        Self { name, manager }
    }

    fn sessions(&self) -> impl Iterator<Item = IAudioSessionControl2> + use<> {
        let sessions = self
            .manager
            .as_ref()
            .and_then(|manager| unsafe { manager.GetSessionEnumerator() }.ok());
        let count = sessions
            .as_ref()
            .and_then(|sessions| unsafe { sessions.GetCount() }.ok())
            .unwrap_or(0);
        (0..count).filter_map(move |i| {
            let control = unsafe { sessions.as_ref()?.GetSession(i) }.ok()?;
            control.cast::<IAudioSessionControl2>().ok()
        })
    }
}

fn device_id(device: &IMMDevice) -> Option<String> {
    owned_string(unsafe { device.GetId() }.ok()?)
}

fn device_name(device: &IMMDevice) -> Option<String> {
    let properties = unsafe { device.OpenPropertyStore(STGM_READ) }.ok()?;
    let mut value = unsafe { properties.GetValue(&PKEY_Device_FriendlyName) }.ok()?;
    let text = unsafe { PropVariantToStringAlloc(&value) }
        .ok()
        .and_then(owned_string);
    let _ = unsafe { PropVariantClear(&mut value) };
    text
}

fn owned_string(text: PWSTR) -> Option<String> {
    if text.is_null() {
        return None;
    }
    let result = unsafe { text.to_string() }
        .ok()
        .filter(|text| !text.is_empty());
    unsafe { CoTaskMemFree(Some(text.0.cast())) };
    result
}

fn session_volume(session: &IAudioSessionControl2) -> Option<(u32, ISimpleAudioVolume, f32, bool)> {
    if unsafe { session.GetState() }.ok()? == AudioSessionStateExpired {
        return None;
    }
    let volume = session.cast::<ISimpleAudioVolume>().ok()?;
    let amount = unsafe { volume.GetMasterVolume() }.ok()?;
    let muted = unsafe { volume.GetMute() }.ok()?.as_bool();
    let pid = unsafe { session.GetProcessId() }.ok()?;
    let shown = (amount.clamp(0.0, 1.0) * 100.0).round() / 100.0;
    Some((pid, volume, shown, muted))
}

struct App {
    identity: String,
    name: String,
    file: Option<PathBuf>,
}

fn describe_app(pid: u32, session: &IAudioSessionControl2) -> App {
    if unsafe { session.IsSystemSoundsSession() }.0 == 0 {
        return App {
            identity: "system".into(),
            name: "System sounds".into(),
            file: None,
        };
    }
    let (file, app_id) = process_details(pid);
    let name = app_id
        .as_ref()
        .and_then(|id| AppInfo::GetFromAppUserModelId(id).ok())
        .and_then(|app| app.DisplayInfo().ok())
        .and_then(|display| display.DisplayName().ok())
        .map(|name| name.to_string_lossy())
        .or_else(|| {
            unsafe { session.GetDisplayName() }
                .ok()
                .and_then(owned_string)
                .filter(|name| !name.starts_with('@'))
        })
        .or_else(|| {
            file.as_deref().and_then(Path::file_stem).map(|stem| {
                match stem.to_string_lossy().as_ref() {
                    "msedge" => "Microsoft Edge".into(),
                    "chrome" => "Google Chrome".into(),
                    "Microsoft.Media.Player" => "Media Player".into(),
                    other => other.into(),
                }
            })
        })
        .unwrap_or_else(|| format!("App {pid}"));
    let identity = app_id
        .map(|id| id.to_string_lossy())
        .or_else(|| {
            file.as_ref()
                .map(|path| path.to_string_lossy().into_owned())
        })
        .unwrap_or_else(|| pid.to_string());
    App {
        identity,
        name,
        file,
    }
}

fn process_details(pid: u32) -> (Option<PathBuf>, Option<HSTRING>) {
    let Ok(process) = (unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) })
    else {
        return (None, None);
    };
    let mut path = [0u16; 1024];
    let mut path_len = path.len() as u32;
    let file = unsafe {
        QueryFullProcessImageNameW(
            process,
            PROCESS_NAME_WIN32,
            PWSTR(path.as_mut_ptr()),
            &mut path_len,
        )
    }
    .ok()
    .map(|()| PathBuf::from(OsString::from_wide(&path[..path_len as usize])));
    let mut id = [0u16; 256];
    let mut id_len = id.len() as u32;
    let app_id =
        (unsafe { GetApplicationUserModelId(process, &mut id_len, Some(PWSTR(id.as_mut_ptr()))) }
            == ERROR_SUCCESS)
            .then(|| HSTRING::from_wide(&id[..id_len.saturating_sub(1) as usize]));
    let _ = unsafe { CloseHandle(process) };
    (file, app_id)
}
