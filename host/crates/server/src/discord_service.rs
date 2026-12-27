use std::collections::VecDeque;
use std::io;
use std::path::Path;
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::Duration;

use pin2deck_discord::{Action, Discord};
use pin2deck_server::protocol::{JsonObject, Message, MessageBody};
use serde_json::{Value, json};

pub const FEATURE: &str = "discord";
pub const SETTINGS: &str = "discord.settings";
const CHECK: Duration = Duration::from_millis(175);
const QUEUE_LIMIT: usize = 24;
const SOUNDS_PER_PAGE: usize = 20;

pub struct SoundboardQuery {
    request_id: Option<u64>,
    page: u64,
    term: String,
}

impl SoundboardQuery {
    pub fn new(args: &JsonObject) -> Self {
        Self {
            request_id: args.get("requestId").and_then(Value::as_u64),
            page: args.get("page").and_then(Value::as_u64).unwrap_or(0),
            term: args
                .get("search")
                .and_then(Value::as_str)
                .unwrap_or("")
                .trim()
                .chars()
                .take(80)
                .collect::<String>()
                .to_lowercase(),
        }
    }

    pub fn is_legacy(&self) -> bool {
        self.request_id.is_none()
    }

    pub fn response(&self, catalog: &JsonObject) -> JsonObject {
        let status = catalog
            .get("soundboardStatus")
            .and_then(Value::as_str)
            .unwrap_or("idle");
        let entries = catalog.get("soundboardSounds").and_then(Value::as_array);
        let matches = entries
            .into_iter()
            .flatten()
            .filter(|item| {
                self.term.is_empty()
                    || ["name", "guildName"].into_iter().any(|field| {
                        item[field]
                            .as_str()
                            .is_some_and(|text| text.to_lowercase().contains(&self.term))
                    })
            })
            .collect::<Vec<_>>();
        let page_count = matches.len().div_ceil(SOUNDS_PER_PAGE).max(1);
        let page = self.page.min((page_count - 1) as u64) as usize;
        let offset = page * SOUNDS_PER_PAGE;
        let end = matches.len().min(offset + SOUNDS_PER_PAGE);
        let items = &matches[offset..end];
        JsonObject::from_iter([(
            "soundboardPage".into(),
            json!({
                "requestId": self.request_id,
                "status": status,
                "page": page,
                "pageCount": page_count,
                "sounds": items,
            }),
        )])
    }
}

pub struct DiscordService {
    shared: Mutex<Shared>,
    wake: Condvar,
}

#[derive(Default)]
struct Shared {
    commands: VecDeque<Action>,
    dashboard: Arc<JsonObject>,
    settings: Arc<JsonObject>,
    soundboard: Arc<JsonObject>,
    channels: Arc<JsonObject>,
    channels_requested: bool,
    sounds_requested: bool,
}

impl DiscordService {
    pub fn start(path: &Path) -> io::Result<Arc<Self>> {
        let service = Arc::new(Self {
            shared: Mutex::new(Shared::default()),
            wake: Condvar::new(),
        });
        let worker = Arc::clone(&service);
        let directory = path.to_path_buf();
        thread::Builder::new()
            .name("pin2deck-discord".into())
            .spawn(move || worker.run(&directory))?;
        Ok(service)
    }

    pub fn dashboard(&self) -> Arc<JsonObject> {
        self.shared.lock().unwrap().dashboard.clone()
    }
    pub fn settings(&self) -> Arc<JsonObject> {
        self.shared.lock().unwrap().settings.clone()
    }

    pub fn soundboard(&self) -> Arc<JsonObject> {
        self.shared.lock().unwrap().soundboard.clone()
    }

    pub fn editor_catalog(&self, args: &JsonObject) -> Option<JsonObject> {
        let kind = args.get("kind")?.as_str()?;
        let sounds = kind == "sound";
        if !matches!(kind, "voice" | "text" | "sound") {
            return None;
        }
        let mut state = self.shared.lock().unwrap();
        let connection = state
            .settings
            .get("status")
            .and_then(Value::as_str)
            .unwrap_or("offline");
        if connection != "connected" {
            return Some(JsonObject::from_iter([(
                "status".into(),
                connection.into(),
            )]));
        }
        let load = args.get("load").and_then(Value::as_bool) == Some(true);
        let requested = if sounds {
            state.sounds_requested
        } else {
            state.channels_requested
        };
        if load && !requested {
            if state.commands.len() >= QUEUE_LIMIT {
                return Some(JsonObject::from_iter([(
                    "status".into(),
                    "unavailable".into(),
                )]));
            }
            if sounds {
                state.sounds_requested = true;
                state.commands.push_back(Action::ListSounds);
            } else {
                state.channels_requested = true;
                state.commands.push_back(Action::ListChannels);
            }
            self.wake.notify_one();
        }
        let catalog = if sounds {
            &state.soundboard
        } else {
            &state.channels
        }
        .clone();
        drop(state);
        if requested || load {
            return Some(JsonObject::from_iter([("status".into(), "loading".into())]));
        }
        Some(editor_catalog_page(kind, &catalog, args))
    }

    pub fn trigger(&self, snapshot: &str, args: &JsonObject) {
        if let Some(action) = trigger_action(snapshot, args) {
            self.push(action);
        }
    }

    fn push(&self, action: Action) {
        let mut state = self.shared.lock().unwrap();
        if let Action::PushToTalk { owner, ref channel } = action {
            state.commands.retain(|queued| !matches!(queued, Action::PushToTalk { owner: queued_owner, .. } if *queued_owner == owner));
            if channel.is_none() {
                state.commands.push_front(action);
                self.wake.notify_one();
                return;
            }
        }
        if state.commands.len() < QUEUE_LIMIT {
            if matches!(
                action,
                Action::Configure {
                    authorize: true,
                    ..
                }
            ) && (state.settings.get("status").and_then(Value::as_str) == Some("authorizing")
                || state.commands.iter().any(|pending| {
                    matches!(
                        pending,
                        Action::Configure {
                            authorize: true,
                            ..
                        }
                    )
                }))
            {
                return;
            }
            state.commands.push_back(action);
            self.wake.notify_one();
        }
    }

    pub fn release_talk(&self, owner: u64) {
        self.push(Action::PushToTalk {
            owner,
            channel: None,
        });
    }

    pub fn settings_command(&self, name: &str, args: &JsonObject) {
        if name == "discord.configure" {
            let field = |name| {
                args.get(name)
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned()
            };
            self.push(Action::Configure {
                client_id: field("clientId"),
                client_secret: field("clientSecret"),
                redirect_uri: field("redirectUri"),
                authorize: args
                    .get("authorize")
                    .and_then(Value::as_bool)
                    .unwrap_or(false),
            });
        }
    }

    pub fn voice_command(&self, owner: u64, name: &str, args: &JsonObject) {
        let string = |name| args.get(name).and_then(Value::as_str).map(str::to_owned);
        let flag = || args.get("muted").and_then(Value::as_bool);
        let volume = || args.get("volume").and_then(Value::as_f64);
        let action = match name {
            "discord.microphone" => flag().map(Action::Microphone),
            "discord.headphones" => flag().map(Action::Headphones),
            "discord.leave" => string("channelId").map(Action::Leave),
            "discord.inputVolume" => volume().map(Action::InputVolume),
            "discord.outputVolume" => volume().map(Action::OutputVolume),
            "discord.pushToTalk" => match args.get("held").and_then(Value::as_bool) {
                Some(true) => string("channelId").map(|channel| Action::PushToTalk {
                    owner,
                    channel: Some(channel),
                }),
                Some(false) => Some(Action::PushToTalk {
                    owner,
                    channel: None,
                }),
                None => None,
            },
            "discord.sounds" => Some(Action::ListSounds),
            "discord.playSound" => {
                string("channelId")
                    .zip(string("soundId"))
                    .map(|(channel, sound)| Action::PlaySound {
                        channel,
                        sound_id: Some(sound),
                    })
            }
            "discord.playFavorite" => string("channelId").map(|channel| Action::PlaySound {
                channel,
                sound_id: None,
            }),
            "discord.favoriteSound" => string("soundId").map(Action::FavoriteSound),
            "discord.participantVolume" => string("userId")
                .zip(args.get("volume").and_then(Value::as_u64))
                .map(|(user_id, volume)| Action::ParticipantVolume {
                    user_id,
                    volume: volume.min(200) as u32,
                }),
            _ => None,
        };
        if let Some(action) = action {
            self.push(action);
        }
    }

    fn run(&self, directory: &Path) {
        let mut discord = Discord::open(directory);
        loop {
            let actions = std::mem::take(&mut self.shared.lock().unwrap().commands);
            let mut loaded_channels = false;
            let mut loaded_sounds = false;
            for action in actions {
                loaded_channels |= matches!(action, Action::ListChannels);
                loaded_sounds |= matches!(action, Action::ListSounds);
                if matches!(
                    action,
                    Action::Configure {
                        authorize: true,
                        ..
                    }
                ) {
                    let mut shared = self.shared.lock().unwrap();
                    Arc::make_mut(&mut shared.settings)
                        .insert("status".into(), "authorizing".into());
                }
                discord.apply(action);
            }
            discord.update();
            let dashboard = discord.dashboard();
            let settings = discord.settings();
            let soundboard = discord.soundboard();
            let mut shared = self.shared.lock().unwrap();
            if *shared.dashboard != dashboard {
                shared.dashboard = Arc::new(dashboard);
            }
            if *shared.settings != settings {
                shared.settings = Arc::new(settings);
            }
            shared.soundboard = soundboard;
            shared.channels = discord.channels();
            shared.channels_requested &= !loaded_channels;
            shared.sounds_requested &= !loaded_sounds;
            let interval = match shared.settings.get("status").and_then(Value::as_str) {
                Some("connected") => CHECK,
                Some("offline") => Duration::from_secs(1),
                _ => Duration::from_secs(3),
            };
            let _waited = self
                .wake
                .wait_timeout_while(shared, interval, |state| state.commands.is_empty())
                .unwrap();
        }
    }
}

fn editor_catalog_page(kind: &str, catalog: &JsonObject, args: &JsonObject) -> JsonObject {
    const PER_PAGE: usize = 60;
    let sounds = kind == "sound";
    let (status_key, items_key) = if sounds {
        ("soundboardStatus", "soundboardSounds")
    } else {
        ("status", "items")
    };
    let status = catalog
        .get(status_key)
        .and_then(Value::as_str)
        .unwrap_or("idle");
    let query = SoundboardQuery::new(args);
    let mut items: Vec<_> = catalog
        .get(items_key)
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter(|item| sounds || item["kind"] == kind)
        .filter(|item| {
            query.term.is_empty()
                || ["name", "guildName"].iter().any(|field| {
                    item[*field]
                        .as_str()
                        .is_some_and(|name| name.to_lowercase().contains(&query.term))
                })
        })
        .collect();
    if sounds {
        items.sort_by(|left, right| sound_group(left).cmp(&sound_group(right)));
    }
    let page_count = items.len().div_ceil(PER_PAGE).max(1);
    let page = query.page.min((page_count - 1) as u64) as usize;
    let start = page * PER_PAGE;
    let end = items.len().min(start + PER_PAGE);
    JsonObject::from_iter([
        ("status".into(), status.into()),
        ("page".into(), page.into()),
        ("pageCount".into(), page_count.into()),
        ("items".into(), json!(items[start..end])),
    ])
}

fn sound_group(item: &Value) -> (&str, &str) {
    (
        item["guildName"].as_str().unwrap_or(""),
        item["guild"].as_str().unwrap_or(""),
    )
}

fn trigger_action(snapshot: &str, args: &JsonObject) -> Option<Action> {
    let panel_id = args.get("panelId")?.as_str()?;
    let widget_id = args.get("widgetId")?.as_str()?;
    let MessageBody::LayoutSnapshot(layout) = serde_json::from_str::<Message>(snapshot).ok()?.body
    else {
        return None;
    };
    let widget = layout
        .panels
        .iter()
        .find(|panel| panel.id == panel_id)?
        .widgets
        .iter()
        .find(|widget| widget.id == widget_id && widget.kind == "discordTrigger")?;
    if widget.layer.as_ref().and_then(|layer| layer.hidden) == Some(true) {
        return None;
    }
    let config = widget.style.get("discordAction")?;
    let target = snowflake(config.get("id")?)?;
    match config.get("kind")?.as_str()? {
        "voice" => Some(Action::JoinChannel {
            channel: target,
            from: args.get("fromChannelId").and_then(snowflake),
        }),
        "text" => Some(Action::ShowChannel(target)),
        "sound" => Some(Action::PlaySound {
            channel: snowflake(args.get("channelId")?)?,
            sound_id: Some(target),
        }),
        _ => None,
    }
}

fn snowflake(value: &Value) -> Option<String> {
    let id = value.as_str()?;
    (id.len() <= 20 && !id.is_empty() && id.bytes().all(|unit| unit.is_ascii_digit()))
        .then(|| id.to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn trigger_target_comes_from_the_saved_widget() {
        let mut layout = json!({
            "version": 1,
            "type": "layout.snapshot",
            "payload": {
                "canvas": {"width": 800, "height": 400},
                "panels": [{"id": "discord", "title": "Discord", "widgets": [
                    {"id": "target", "type": "discordTrigger", "bounds": {"x":0,"y":0,"width":150,"height":84},
                     "style": {"discordAction": {"kind": "text", "id":"123", "name":"공지"}}}
                ]}]
            }
        });
        let args = json!({"panelId":"discord", "widgetId":"target", "id":"456"});
        let args = args.as_object().unwrap();
        assert!(
            matches!(trigger_action(&layout.to_string(), args), Some(Action::ShowChannel(id)) if id == "123")
        );
        let widget = &mut layout["payload"]["panels"][0]["widgets"][0];
        widget["layer"] = json!({"hidden":true});
        assert!(trigger_action(&layout.to_string(), args).is_none());
    }

    #[test]
    fn soundboard_pages_limit_the_frame_without_hiding_later_search_results() {
        let sounds: Vec<_> = (0..469)
            .map(
                |index| json!({"id": index, "name": format!("Sound {index}"), "guildName": "서버"}),
            )
            .collect();
        let catalog = JsonObject::from_iter([
            ("soundboardStatus".into(), "ready".into()),
            ("soundboardSounds".into(), json!(sounds)),
        ]);
        let reply =
            |args: Value| SoundboardQuery::new(args.as_object().unwrap()).response(&catalog);
        let first = reply(json!({"requestId": 1, "page": 0}));
        assert_eq!(
            first["soundboardPage"]["sounds"].as_array().unwrap().len(),
            20
        );
        assert_eq!(first["soundboardPage"]["pageCount"], 24);
        let last = reply(json!({"requestId": 2, "page": u64::MAX}));
        assert_eq!(last["soundboardPage"]["page"], 23);
        assert_eq!(
            last["soundboardPage"]["sounds"].as_array().unwrap().len(),
            9
        );
        let search = reply(json!({"requestId": 3, "search": " sOuNd 468 "}));
        let page = &search["soundboardPage"];
        assert_eq!(page["requestId"], 3);
        assert_eq!(page["sounds"][0]["id"], 468);
        assert_eq!(page["pageCount"], 1);
    }
}
