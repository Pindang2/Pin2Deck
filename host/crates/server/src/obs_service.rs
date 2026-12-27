use std::collections::VecDeque;
use std::io;
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use pin2deck_server::protocol::JsonObject;
use serde_json::{Value, json};

use crate::obs_action::Action;
use crate::obs_client::{Client, Error};
use crate::obs_credentials::{self, Settings};
use crate::obs_state::{Snapshot, preview};

pub const FEATURE: &str = "obs";
pub const PREVIEW: &str = "obs.preview";
pub const RESULT: &str = "obs.result";
const DEFAULT_PORT: u16 = 4455;
const MAX_QUEUE: usize = 24;
const RECONNECT: Duration = Duration::from_secs(3);
const REFRESH: Duration = Duration::from_secs(1);
const PREVIEW_INTERVAL: Duration = Duration::from_millis(1500);
const CATALOG_INTERVAL: Duration = Duration::from_secs(12);

pub type ActionResult = Result<(), String>;
type Pending = (Action, Sender<ActionResult>);

pub struct ObsService {
    shared: Mutex<Shared>,
    wake: Condvar,
}

struct Shared {
    settings: Option<Arc<Settings>>,
    revision: u64,
    dashboard: Arc<JsonObject>,
    preview: Arc<JsonObject>,
    commands: VecDeque<Pending>,
    assets: VecDeque<(String, String)>,
    viewers: usize,
    preview_viewers: usize,
    catalog_until: Option<Instant>,
}

impl ObsService {
    pub fn start() -> io::Result<Arc<Self>> {
        let loaded = obs_credentials::load();
        let status = match &loaded {
            Ok(Some(_)) => "connecting",
            Ok(None) => "unconfigured",
            Err(_) => "credentials",
        };
        let service = Arc::new(Self {
            shared: Mutex::new(Shared {
                settings: loaded.ok().flatten().map(Arc::new),
                revision: 0,
                dashboard: Arc::new(status_fields(status)),
                preview: Arc::new(preview_fields(status, None, None)),
                commands: VecDeque::new(),
                assets: VecDeque::new(),
                viewers: 0,
                preview_viewers: 0,
                catalog_until: None,
            }),
            wake: Condvar::new(),
        });
        let worker = service.clone();
        thread::Builder::new()
            .name("pin2deck-obs".into())
            .spawn(move || worker.run())?;
        Ok(service)
    }

    pub fn configure(&self, args: &JsonObject) -> Result<(), &'static str> {
        let mut shared = self.shared.lock().unwrap();
        let settings = if args.get("enabled").and_then(Value::as_bool) == Some(false) {
            None
        } else {
            let port = args
                .get("port")
                .and_then(Value::as_u64)
                .and_then(|port| u16::try_from(port).ok())
                .filter(|port| *port != 0)
                .ok_or("Enter a port between 1 and 65535.")?;
            let entered = args
                .get("password")
                .and_then(Value::as_str)
                .unwrap_or_default();
            if entered.len() > 512 {
                return Err("The OBS password is too long.");
            }
            let password = if entered.is_empty() {
                shared
                    .settings
                    .as_ref()
                    .map(|settings| settings.password.clone())
                    .unwrap_or_default()
            } else {
                entered.to_owned()
            };
            Some(Settings { port, password })
        };
        obs_credentials::save(settings.as_ref())
            .map_err(|_| "Could not save OBS connection settings.")?;
        shared.settings = settings.map(Arc::new);
        shared.revision += 1;
        shared.commands.clear();
        shared.assets.clear();
        let status = if shared.settings.is_some() {
            "connecting"
        } else {
            "unconfigured"
        };
        shared.dashboard = Arc::new(status_fields(status));
        shared.preview = Arc::new(preview_fields(status, None, None));
        self.wake.notify_one();
        Ok(())
    }

    pub fn settings(&self) -> JsonObject {
        let shared = self.shared.lock().unwrap();
        json!({
            "port": shared.settings.as_ref().map(|settings| settings.port).unwrap_or(DEFAULT_PORT),
            "configured": shared.settings.is_some(),
            "passwordSaved": shared.settings.as_ref().is_some_and(|settings| !settings.password.is_empty()),
            "status": shared.dashboard.get("status"),
            "version": shared.dashboard.get("version"),
            "websocketVersion": shared.dashboard.get("websocketVersion"),
        }).as_object().unwrap().clone()
    }

    pub fn catalog(&self) -> JsonObject {
        let mut shared = self.shared.lock().unwrap();
        shared.catalog_until = Some(Instant::now() + Duration::from_secs(8));
        shared.dashboard.as_ref().clone()
    }

    pub fn subscribe(self: &Arc<Self>, preview: bool) -> Subscription {
        let mut shared = self.shared.lock().unwrap();
        if preview {
            shared.preview_viewers += 1;
        } else {
            shared.viewers += 1;
        }
        Subscription {
            service: self.clone(),
            preview,
        }
    }

    pub fn asset(&self, hash: &str) -> Option<String> {
        self.shared
            .lock()
            .unwrap()
            .assets
            .iter()
            .find_map(|(id, data)| (id == hash).then(|| data.clone()))
    }

    pub fn request(
        &self,
        layout: &str,
        args: &JsonObject,
    ) -> Result<(String, Receiver<ActionResult>), &'static str> {
        let mut shared = self.shared.lock().unwrap();
        if shared.dashboard.get("status").and_then(Value::as_str) != Some("connected") {
            return Err("Check the OBS WebSocket connection.");
        }
        let (widget_id, action) = Action::from_widget(layout, args, &shared.dashboard)
            .ok_or("Check saved OBS widgets and actions.")?;
        Ok((widget_id, enqueue(&mut shared, action)?))
    }

    pub fn select_scene(
        &self,
        scene: String,
        collection: String,
        preview: bool,
    ) -> Result<Receiver<ActionResult>, &'static str> {
        let mut shared = self.shared.lock().unwrap();
        if shared.dashboard.get("status").and_then(Value::as_str) != Some("connected") {
            return Err("Check the OBS WebSocket connection.");
        }
        enqueue(
            &mut shared,
            Action::checked_scene(scene, collection, preview),
        )
    }

    fn run(&self) {
        loop {
            let (revision, settings) = {
                let shared = self
                    .wake
                    .wait_while(self.shared.lock().unwrap(), |shared| {
                        shared.settings.is_none()
                    })
                    .unwrap();
                (shared.revision, shared.settings.as_ref().unwrap().clone())
            };
            let outcome = Client::connect(settings.port, &settings.password)
                .and_then(|mut client| self.run_connected(&mut client, revision));
            if let Err(error) = outcome {
                let mut shared = self.shared.lock().unwrap();
                if shared.revision != revision {
                    continue;
                }
                let status = error.status();
                shared.dashboard = Arc::new(status_fields(status));
                shared.preview = Arc::new(preview_fields(status, None, None));
                shared.assets.clear();
                for (_, reply) in shared.commands.drain(..) {
                    let _ = reply.send(Err(error.message()));
                }
                drop(
                    self.wake
                        .wait_timeout_while(shared, RECONNECT, |shared| shared.revision == revision)
                        .unwrap(),
                );
            }
        }
    }

    fn run_connected(&self, client: &mut Client, revision: u64) -> Result<(), Error> {
        let mut snapshot = Snapshot::new(client);
        let mut next_refresh = Instant::now();
        let mut next_catalog = next_refresh;
        let mut next_preview = next_refresh;
        let mut initial = true;
        loop {
            let now = Instant::now();
            let (command, viewing, previewing) = {
                let mut shared = self.shared.lock().unwrap();
                if shared.revision != revision {
                    return Ok(());
                }
                let previewing = shared.preview_viewers != 0;
                let viewing = previewing
                    || shared.viewers != 0
                    || shared.catalog_until.is_some_and(|end| end > now);
                (shared.commands.pop_front(), viewing, previewing)
            };
            if let Some((action, reply)) = command {
                let result = action.run(client);
                let _ = reply.send(result.as_ref().map(|_| ()).map_err(Error::message));
                if let Err(error) = result
                    && error.disconnected()
                {
                    return Err(error);
                }
                client.dirty = true;
            }
            if !client.switching_collection
                && (initial || viewing)
                && (now >= next_refresh
                    || client.dirty && next_refresh - now <= Duration::from_millis(850))
            {
                client.dirty = false;
                let refresh_catalog = now >= next_catalog;
                let fields = snapshot.refresh(client, refresh_catalog)?;
                let mut shared = self.shared.lock().unwrap();
                if shared.revision != revision {
                    return Ok(());
                }
                if shared.dashboard.as_ref() != &fields {
                    shared.dashboard = Arc::new(fields);
                }
                next_refresh = Instant::now() + REFRESH;
                if refresh_catalog {
                    next_catalog = Instant::now() + CATALOG_INTERVAL;
                }
                initial = false;
            }
            if previewing && now >= next_preview && !client.switching_collection {
                self.refresh_preview(client, revision)?;
                next_preview = Instant::now() + PREVIEW_INTERVAL;
            }
            if !previewing {
                next_preview = now;
            }
            client.poll()?;
        }
    }

    fn refresh_preview(&self, client: &mut Client, revision: u64) -> Result<(), Error> {
        let name = self
            .shared
            .lock()
            .unwrap()
            .dashboard
            .get("program")
            .and_then(Value::as_str)
            .map(str::to_owned);
        let image = if let Some(name) = &name {
            match preview(client, name) {
                Ok(image) => image,
                Err(error) if error.disconnected() => return Err(error),
                Err(_) => None,
            }
        } else {
            None
        };
        let mut shared = self.shared.lock().unwrap();
        if shared.revision != revision || shared.preview_viewers == 0 {
            return Ok(());
        }
        let hash = image.as_ref().map(|(hash, _)| hash.as_str());
        let status = if !client.requests.contains("GetSourceScreenshot") {
            "unsupported"
        } else if name.is_some() && hash.is_none() {
            "previewUnavailable"
        } else {
            "connected"
        };
        let fields = preview_fields(status, name.as_deref(), hash);
        if let Some((hash, data)) = image
            && !shared.assets.iter().any(|(key, _)| *key == hash)
        {
            shared.assets.push_front((hash, data));
            shared.assets.truncate(4);
        }
        if shared.preview.as_ref() != &fields {
            shared.preview = Arc::new(fields);
        }
        Ok(())
    }
}

fn enqueue(shared: &mut Shared, action: Action) -> Result<Receiver<ActionResult>, &'static str> {
    if shared.commands.len() >= MAX_QUEUE {
        return Err("OBS is processing the previous request.");
    }
    let (send, recv) = mpsc::channel();
    shared.commands.push_back((action, send));
    Ok(recv)
}

pub struct Subscription {
    service: Arc<ObsService>,
    preview: bool,
}

impl Subscription {
    pub fn latest(&self) -> Arc<JsonObject> {
        let shared = self.service.shared.lock().unwrap();
        if self.preview {
            shared.preview.clone()
        } else {
            shared.dashboard.clone()
        }
    }
}

impl Drop for Subscription {
    fn drop(&mut self) {
        let mut shared = self.service.shared.lock().unwrap();
        if self.preview {
            shared.preview_viewers -= 1;
            if shared.preview_viewers == 0 {
                shared.assets.clear();
                let status = shared
                    .dashboard
                    .get("status")
                    .and_then(Value::as_str)
                    .unwrap_or("offline");
                shared.preview = Arc::new(preview_fields(status, None, None));
            }
        } else {
            shared.viewers -= 1;
        }
    }
}

fn status_fields(status: &str) -> JsonObject {
    JsonObject::from_iter([("status".into(), status.into())])
}

fn preview_fields(status: &str, name: Option<&str>, hash: Option<&str>) -> JsonObject {
    JsonObject::from_iter([
        ("status".into(), status.into()),
        ("program".into(), name.into()),
        ("image".into(), hash.into()),
    ])
}
