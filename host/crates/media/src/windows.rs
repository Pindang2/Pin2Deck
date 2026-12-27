use std::marker::PhantomData;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};
use windows::ApplicationModel::AppInfo;
use windows::Foundation::TypedEventHandler;
use windows::Media::Control::{
    GlobalSystemMediaTransportControlsSession as Session,
    GlobalSystemMediaTransportControlsSessionManager as Manager,
    GlobalSystemMediaTransportControlsSessionMediaProperties as Properties,
    GlobalSystemMediaTransportControlsSessionPlaybackStatus as PlaybackStatus,
};
use windows::Storage::Streams::DataReader;
use windows::Win32::System::WinRT::{RO_INIT_MULTITHREADED, RoInitialize, RoUninitialize};

use crate::{Artwork, Control, Snapshot};

const WINDOWS_EPOCH_MS: i64 = 11_644_473_600_000;
const TICKS_PER_MS: i64 = 10_000;
const MAX_ART_BYTES: u64 = 1024 * 1024;
const DRIFT_MS: i64 = 1200;

pub struct MediaSession {
    selected: Option<u64>,
    active: Option<ActiveSession>,
    sessions: Vec<IdentifiedSession>,
    next_id: u64,
    manager: Manager,
}

impl MediaSession {
    pub fn open(_runtime: &MediaRuntime) -> Option<Self> {
        let manager = Manager::RequestAsync().ok()?.join().ok()?;
        Some(Self {
            selected: None,
            active: None,
            sessions: Vec::new(),
            next_id: 1,
            manager,
        })
    }

    pub fn update(&mut self) -> Snapshot {
        self.refresh_sessions();
        let current = self.manager.GetCurrentSession().ok();
        let selected = self
            .selected
            .and_then(|id| self.sessions.iter().find(|item| item.id == id));
        if selected.is_none() {
            self.selected = None;
        }
        let active = selected
            .or_else(|| {
                self.sessions
                    .iter()
                    .find(|item| current.as_ref() == Some(&item.session))
            })
            .or_else(|| self.sessions.first());
        if self.active.as_ref().map(|item| item.id) != active.map(|item| item.id) {
            self.active = active.map(ActiveSession::new);
        }

        let mut fields = Map::from_iter([
            (
                "sessions".into(),
                Value::Array(
                    self.sessions
                        .iter()
                        .map(|item| json!({"id": item.id, "name": item.name}))
                        .collect(),
                ),
            ),
            ("selectedSession".into(), json!(self.selected)),
        ]);
        let artwork = self
            .active
            .as_mut()
            .and_then(|item| item.update(&mut fields));
        Snapshot { fields, artwork }
    }

    fn refresh_sessions(&mut self) {
        let Ok(sessions) = self.manager.GetSessions() else {
            return;
        };
        let mut previous = std::mem::take(&mut self.sessions);
        self.sessions = sessions
            .into_iter()
            .map(|session| {
                if let Some(index) = previous.iter().position(|item| item.session == session) {
                    return previous.remove(index);
                }
                let id = self.next_id;
                self.next_id += 1;
                IdentifiedSession {
                    id,
                    name: session_name(&session),
                    session,
                }
            })
            .collect();
    }

    pub fn control(&mut self, control: Control) -> bool {
        if let Control::Select(id) = control {
            if id.is_none() || self.sessions.iter().any(|item| Some(item.id) == id) {
                self.selected = id;
                return true;
            }
            return false;
        }
        self.active
            .as_mut()
            .is_some_and(|session| session.control(control))
    }
}

pub struct MediaRuntime(PhantomData<*mut ()>);

impl MediaRuntime {
    pub fn open() -> Option<Self> {
        unsafe { RoInitialize(RO_INIT_MULTITHREADED) }
            .ok()
            .map(|()| Self(PhantomData))
    }
}

impl Drop for MediaRuntime {
    fn drop(&mut self) {
        unsafe { RoUninitialize() };
    }
}

struct IdentifiedSession {
    id: u64,
    name: String,
    session: Session,
}

fn session_name(session: &Session) -> String {
    let Ok(source) = session.SourceAppUserModelId() else {
        return "Media app".into();
    };
    if let Ok(display) = AppInfo::GetFromAppUserModelId(&source)
        .and_then(|app| app.DisplayInfo())
        .and_then(|display| display.DisplayName())
    {
        return display.to_string_lossy();
    }
    let source = source.to_string_lossy();
    match source.as_str() {
        "MSEdge" => "Microsoft Edge".into(),
        "Chrome" => "Google Chrome".into(),
        _ => source,
    }
}

struct ActiveSession {
    id: u64,
    session: Session,
    dirty: Arc<AtomicBool>,
    properties_event: Option<i64>,
    title: String,
    artist: String,
    art_hash: Option<String>,
    anchor: Option<Anchor>,
    seek_range: (i64, i64),
}

impl ActiveSession {
    fn new(item: &IdentifiedSession) -> Self {
        let dirty = Arc::new(AtomicBool::new(true));
        let changed = Arc::clone(&dirty);
        let event = TypedEventHandler::new(move |_, _| {
            changed.store(true, Ordering::Relaxed);
            Ok(())
        });
        Self {
            id: item.id,
            session: item.session.clone(),
            dirty,
            properties_event: item.session.MediaPropertiesChanged(&event).ok(),
            title: String::new(),
            artist: String::new(),
            art_hash: None,
            anchor: None,
            seek_range: (0, 0),
        }
    }

    fn update(&mut self, fields: &mut Map<String, Value>) -> Option<Artwork> {
        let artwork =
            if self.dirty.swap(false, Ordering::Relaxed) || self.properties_event.is_none() {
                self.refresh_metadata()
            } else {
                None
            };
        fields.insert("sessionId".into(), json!(self.id));
        fields.insert("title".into(), json!(self.title));
        fields.insert("artist".into(), json!(self.artist));
        fields.insert("artHash".into(), json!(self.art_hash));

        let playback = self.session.GetPlaybackInfo().ok();
        let playing = playback
            .as_ref()
            .and_then(|info| info.PlaybackStatus().ok())
            == Some(PlaybackStatus::Playing);
        let rate = playback
            .as_ref()
            .and_then(|info| info.PlaybackRate().ok())
            .and_then(|rate| rate.Value().ok())
            .filter(|rate| rate.is_finite() && *rate > 0.0)
            .unwrap_or(1.0);
        let anchor = self.timeline(playing, rate);
        if self
            .anchor
            .as_ref()
            .is_none_or(|previous| previous.needs_update(&anchor))
        {
            self.anchor = Some(anchor);
        }
        if let Some(anchor) = &self.anchor {
            fields.insert(
                "timeline".into(),
                json!({
                    "positionMs": anchor.position, "durationMs": anchor.duration,
                    "anchorAtMs": anchor.time, "playing": anchor.playing, "rate": anchor.rate,
                }),
            );
        }
        if let Some(controls) = playback.and_then(|info| info.Controls().ok()) {
            fields.insert("controls".into(), json!({
                "play": controls.IsPlayEnabled().unwrap_or(false),
                "pause": controls.IsPauseEnabled().unwrap_or(false),
                "next": controls.IsNextEnabled().unwrap_or(false),
                "previous": controls.IsPreviousEnabled().unwrap_or(false),
                "seek": self.seek_range.1 > self.seek_range.0 && controls.IsPlaybackPositionEnabled().unwrap_or(false),
            }));
        }
        artwork
    }

    fn refresh_metadata(&mut self) -> Option<Artwork> {
        let properties = self
            .session
            .TryGetMediaPropertiesAsync()
            .ok()?
            .join()
            .ok()?;
        let title = properties
            .Title()
            .map(|title| title.to_string_lossy())
            .unwrap_or_default();
        let artist = properties
            .Artist()
            .map(|artist| artist.to_string_lossy())
            .unwrap_or_default();
        let artwork = read_artwork(&properties);
        let hash = artwork.as_ref().map(|image| image.hash.clone());
        if (title.as_str(), artist.as_str(), &hash)
            != (self.title.as_str(), self.artist.as_str(), &self.art_hash)
        {
            self.anchor = None;
        }
        let artwork = (hash != self.art_hash).then_some(artwork).flatten();
        self.title = title;
        self.artist = artist;
        self.art_hash = hash;
        artwork
    }

    fn timeline(&mut self, playing: bool, rate: f64) -> Anchor {
        let now = unix_ms();
        let Ok(timeline) = self.session.GetTimelineProperties() else {
            self.seek_range = (0, 0);
            return Anchor {
                time: now,
                position: 0,
                duration: 0,
                playing,
                rate,
            };
        };
        let start = timeline
            .StartTime()
            .map(|time| time.Duration)
            .unwrap_or(0)
            .max(0);
        let end = timeline
            .EndTime()
            .map(|time| time.Duration)
            .unwrap_or(start)
            .max(start);
        let min = timeline
            .MinSeekTime()
            .map(|time| time.Duration)
            .unwrap_or(start)
            .clamp(start, end);
        let max = timeline
            .MaxSeekTime()
            .map(|time| time.Duration)
            .unwrap_or(end)
            .clamp(min, end);
        self.seek_range = (min, max);
        let base = timeline
            .Position()
            .map(|time| time.Duration)
            .unwrap_or(start)
            .saturating_sub(start)
            .max(0)
            / TICKS_PER_MS;
        let updated = timeline
            .LastUpdatedTime()
            .map(|time| time.UniversalTime / TICKS_PER_MS - WINDOWS_EPOCH_MS)
            .unwrap_or(now);
        let elapsed = if playing {
            now.saturating_sub(updated).max(0)
        } else {
            0
        };
        let duration = (end - start) / TICKS_PER_MS;
        let position = base.saturating_add((elapsed as f64 * rate) as i64);
        let position = if duration > 0 {
            position.min(duration)
        } else {
            base
        };
        Anchor {
            time: now,
            position,
            duration,
            playing,
            rate,
        }
    }

    fn control(&mut self, control: Control) -> bool {
        let Ok(controls) = self
            .session
            .GetPlaybackInfo()
            .and_then(|info| info.Controls())
        else {
            return false;
        };
        let id = self.id;
        let operation = match control {
            Control::Play(session)
                if session == id && controls.IsPlayEnabled().unwrap_or(false) =>
            {
                self.session.TryPlayAsync()
            }
            Control::Pause(session)
                if session == id && controls.IsPauseEnabled().unwrap_or(false) =>
            {
                self.session.TryPauseAsync()
            }
            Control::Next(session)
                if session == id && controls.IsNextEnabled().unwrap_or(false) =>
            {
                self.session.TrySkipNextAsync()
            }
            Control::Previous(session)
                if session == id && controls.IsPreviousEnabled().unwrap_or(false) =>
            {
                self.session.TrySkipPreviousAsync()
            }
            Control::Seek(session, ms)
                if session == id
                    && self.seek_range.1 > self.seek_range.0
                    && controls.IsPlaybackPositionEnabled().unwrap_or(false) =>
            {
                let start = self
                    .session
                    .GetTimelineProperties()
                    .and_then(|timeline| timeline.StartTime())
                    .map(|time| time.Duration)
                    .unwrap_or(0);
                let position = start
                    .saturating_add(ms.saturating_mul(TICKS_PER_MS))
                    .clamp(self.seek_range.0, self.seek_range.1);
                self.session.TryChangePlaybackPositionAsync(position)
            }
            _ => return false,
        };
        operation.and_then(|result| result.join()).unwrap_or(false)
    }
}

impl Drop for ActiveSession {
    fn drop(&mut self) {
        if let Some(token) = self.properties_event {
            let _ = self.session.RemoveMediaPropertiesChanged(token);
        }
    }
}

struct Anchor {
    time: i64,
    position: i64,
    duration: i64,
    playing: bool,
    rate: f64,
}

impl Anchor {
    fn needs_update(&self, current: &Self) -> bool {
        if (self.duration, self.playing, self.rate)
            != (current.duration, current.playing, current.rate)
        {
            return true;
        }
        let elapsed = if self.playing {
            current.time.saturating_sub(self.time).max(0)
        } else {
            0
        };
        let expected = self
            .position
            .saturating_add((elapsed as f64 * self.rate) as i64);
        let expected = if self.duration > 0 {
            expected.min(self.duration)
        } else {
            self.position
        };
        current.position.abs_diff(expected) > DRIFT_MS as u64
    }
}

fn unix_ms() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis() as i64
}

fn read_artwork(properties: &Properties) -> Option<Artwork> {
    let image = properties
        .Thumbnail()
        .ok()?
        .OpenReadAsync()
        .ok()?
        .join()
        .ok()?;
    let length = image.Size().ok()?;
    if length == 0 || length > MAX_ART_BYTES {
        return None;
    }
    let reader = DataReader::CreateDataReader(&image.GetInputStreamAt(0).ok()?).ok()?;
    if reader.LoadAsync(length as u32).ok()?.join().ok()? != length as u32 {
        return None;
    }
    let mut bytes = vec![0; length as usize];
    reader.ReadBytes(&mut bytes).ok()?;
    let hash = format!("{:x}", Sha256::digest(&bytes));
    Some(Artwork { hash, bytes })
}
