use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use pin2deck_server::protocol::{JsonObject, Message, MessageBody};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::obs_client::{Client, Error};

#[derive(Clone, Copy, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum Kind {
    Record,
    RecordPause,
    Chapter,
    VirtualCamera,
    Profile,
    Scene,
    Mute,
    Stream,
    Studio,
    Visibility,
    ReplayBuffer,
    SaveReplay,
    Collection,
    Media,
    PreviewToProgram,
    Filter,
    Screenshot,
    Transition,
    SceneTransition,
}

impl Kind {
    pub const ALL: [Self; 19] = [
        Self::Record,
        Self::RecordPause,
        Self::Chapter,
        Self::VirtualCamera,
        Self::Profile,
        Self::Scene,
        Self::Mute,
        Self::Stream,
        Self::Studio,
        Self::Visibility,
        Self::ReplayBuffer,
        Self::SaveReplay,
        Self::Collection,
        Self::Media,
        Self::PreviewToProgram,
        Self::Filter,
        Self::Screenshot,
        Self::Transition,
        Self::SceneTransition,
    ];

    pub fn supported(self, client: &Client) -> bool {
        let required: &[&str] = match self {
            Self::Record => &["ToggleRecord"],
            Self::RecordPause => &["ToggleRecordPause"],
            Self::Chapter => &["CreateRecordChapter"],
            Self::VirtualCamera => &["ToggleVirtualCam"],
            Self::Profile => &["SetCurrentProfile"],
            Self::Scene => &["SetCurrentProgramScene", "SetCurrentPreviewScene"],
            Self::Mute => &["ToggleInputMute"],
            Self::Stream => &["ToggleStream"],
            Self::Studio => &["GetStudioModeEnabled", "SetStudioModeEnabled"],
            Self::Visibility => &[
                "GetSceneItemEnabled",
                "SetSceneItemEnabled",
                "GetSceneItemList",
            ],
            Self::ReplayBuffer => &["ToggleReplayBuffer"],
            Self::SaveReplay => &["SaveReplayBuffer"],
            Self::Collection => &["SetCurrentSceneCollection"],
            Self::Media => &["GetMediaInputStatus", "TriggerMediaInputAction"],
            Self::PreviewToProgram => &["TriggerStudioModeTransition"],
            Self::Filter => &["GetSourceFilter", "SetSourceFilterEnabled"],
            Self::Screenshot => &[
                "GetCurrentProgramScene",
                "GetRecordDirectory",
                "SaveSourceScreenshot",
            ],
            Self::Transition => &[
                "SetCurrentSceneTransition",
                "SetCurrentSceneTransitionDuration",
            ],
            Self::SceneTransition => &["SetSceneSceneTransitionOverride"],
        };
        required.iter().all(|name| client.requests.contains(*name))
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Button {
    kind: Kind,
    target: Option<String>,
    scene: Option<String>,
    item_id: Option<i64>,
    group: Option<bool>,
    collection: Option<String>,
    duration_ms: Option<u64>,
    mode: Option<String>,
    hold: Option<bool>,
    chapter_name: Option<String>,
}

pub enum Action {
    Button(Button),
    Scene { target: String, preview: bool },
    Volume { target: String, multiplier: f64 },
    Mute(String),
}

impl Action {
    pub fn checked_scene(target: String, collection: String, preview: bool) -> Self {
        Self::Button(Button {
            kind: Kind::Scene,
            target: Some(target),
            collection: Some(collection),
            mode: preview.then(|| "preview".into()),
            scene: None,
            item_id: None,
            group: None,
            duration_ms: None,
            hold: None,
            chapter_name: None,
        })
    }

    pub fn from_widget(
        snapshot: &str,
        args: &JsonObject,
        state: &JsonObject,
    ) -> Option<(String, Self)> {
        let panel_id = bounded_text(args.get("panelId")?)?;
        let id = bounded_text(args.get("widgetId")?)?;
        let MessageBody::LayoutSnapshot(layout) =
            serde_json::from_str::<Message>(snapshot).ok()?.body
        else {
            return None;
        };
        let widget = layout
            .panels
            .iter()
            .find(|panel| panel.id == panel_id)?
            .widgets
            .iter()
            .find(|widget| widget.id == id)?;
        if widget.layer.as_ref().and_then(|layer| layer.hidden) == Some(true) {
            return None;
        }
        let action = match widget.kind.as_str() {
            "obsButton" => {
                let button = Button::deserialize(widget.style.get("obsAction")?).ok()?;
                if matches!(button.kind, Kind::Stream | Kind::Record)
                    && button.hold == Some(true)
                    && args.get("heldMs").and_then(Value::as_u64).unwrap_or(0) < 5000
                {
                    return None;
                }
                Self::Button(button)
            }
            "obsScenes" => {
                let target = bounded_text(args.get("target")?)?;
                if !state
                    .get("scenes")?
                    .as_array()?
                    .iter()
                    .any(|item| item.as_str() == Some(target))
                {
                    return None;
                }
                Self::Scene {
                    target: target.to_owned(),
                    preview: widget.style.get("obsSceneMode").and_then(Value::as_str)
                        == Some("preview"),
                }
            }
            "obsMixer" => {
                let target = bounded_text(args.get("target")?)?;
                if !state
                    .get("audio")?
                    .as_array()?
                    .iter()
                    .any(|item| item["name"].as_str() == Some(target))
                {
                    return None;
                }
                match args.get("volume") {
                    None => Self::Mute(target.to_owned()),
                    Some(volume) => {
                        let multiplier = volume.as_f64().filter(|x| (0.0..=2.0).contains(x))?;
                        Self::Volume {
                            target: target.to_owned(),
                            multiplier,
                        }
                    }
                }
            }
            _ => return None,
        };
        Some((id.to_owned(), action))
    }

    pub fn run(self, client: &mut Client) -> Result<(), Error> {
        if client.switching_collection {
            return Err(failure("Switching scene collections."));
        }
        match self {
            Self::Button(button) => button.run(client),
            Self::Scene { target, preview } => select_scene(client, &target, preview),
            Self::Volume { target, multiplier } => invoke(
                client,
                "SetInputVolume",
                json!({"inputName": target, "inputVolumeMul": multiplier}),
            ),
            Self::Mute(target) => invoke(client, "ToggleInputMute", json!({"inputName": target})),
        }
    }
}

impl Button {
    fn run(self, client: &mut Client) -> Result<(), Error> {
        if !self.kind.supported(client) {
            return Err(Error::Unsupported);
        }
        if let Some(collection) = self.collection.as_deref() {
            let current = client.call("GetSceneCollectionList", json!({}))?;
            if current["currentSceneCollectionName"].as_str() != Some(collection) {
                return Err(failure(
                    "Open the OBS scene collection configured for this action first.",
                ));
            }
        }
        let target = self.target.as_deref().filter(|name| valid_name(name));
        let target = || target.ok_or_else(|| failure("Select an OBS action target."));
        let duration = self.duration_ms.filter(|ms| (50..=20000).contains(ms));
        let (request, args) = match self.kind {
            Kind::Record => ("ToggleRecord", json!({})),
            Kind::RecordPause => ("ToggleRecordPause", json!({})),
            Kind::Chapter => (
                "CreateRecordChapter",
                match self.chapter_name.filter(|name| valid_name(name)) {
                    Some(name) => json!({"chapterName": name}),
                    None => json!({}),
                },
            ),
            Kind::VirtualCamera => ("ToggleVirtualCam", json!({})),
            Kind::Profile => ("SetCurrentProfile", json!({"profileName": target()?})),
            Kind::Scene => {
                return select_scene(client, target()?, self.mode.as_deref() == Some("preview"));
            }
            Kind::Mute => ("ToggleInputMute", json!({"inputName": target()?})),
            Kind::Stream => ("ToggleStream", json!({})),
            Kind::Studio => {
                let mode = client.call("GetStudioModeEnabled", json!({}))?;
                let enabled = mode["studioModeEnabled"].as_bool().ok_or(Error::Protocol)?;
                (
                    "SetStudioModeEnabled",
                    json!({"studioModeEnabled": !enabled}),
                )
            }
            Kind::Visibility => {
                let scene = self
                    .scene
                    .as_deref()
                    .filter(|name| valid_name(name))
                    .ok_or_else(|| failure("Select the scene containing the OBS source."))?;
                let item_id = self
                    .item_id
                    .ok_or_else(|| failure("Select an OBS source."))?;
                let list = if self.group == Some(true) {
                    "GetGroupSceneItemList"
                } else {
                    "GetSceneItemList"
                };
                let items = client.call(list, json!({"sceneName": scene}))?;
                let source = target()?;
                if !items["sceneItems"].as_array().is_some_and(|items| {
                    items.iter().any(|item| {
                        item["sceneItemId"].as_i64() == Some(item_id)
                            && item["sourceName"].as_str() == Some(source)
                    })
                }) {
                    return Err(failure(
                        "OBS source changed. Select it again in the editor.",
                    ));
                }
                let args = json!({"sceneName": scene, "sceneItemId": item_id});
                let current = client.call("GetSceneItemEnabled", args.clone())?;
                let enabled = current["sceneItemEnabled"]
                    .as_bool()
                    .ok_or(Error::Protocol)?;
                let mut args = args;
                args["sceneItemEnabled"] = (!enabled).into();
                ("SetSceneItemEnabled", args)
            }
            Kind::ReplayBuffer => ("ToggleReplayBuffer", json!({})),
            Kind::SaveReplay => ("SaveReplayBuffer", json!({})),
            Kind::Collection => (
                "SetCurrentSceneCollection",
                json!({"sceneCollectionName": target()?}),
            ),
            Kind::Media => {
                let input = target()?;
                let current = client.call("GetMediaInputStatus", json!({"inputName": input}))?;
                let playing = matches!(
                    current["mediaState"].as_str(),
                    Some(
                        "OBS_MEDIA_STATE_PLAYING"
                            | "OBS_MEDIA_STATE_OPENING"
                            | "OBS_MEDIA_STATE_BUFFERING"
                    )
                );
                let action = if playing {
                    match self.mode.as_deref() {
                        Some("stop") => "OBS_WEBSOCKET_MEDIA_INPUT_ACTION_STOP",
                        Some("restart") => "OBS_WEBSOCKET_MEDIA_INPUT_ACTION_RESTART",
                        _ => "OBS_WEBSOCKET_MEDIA_INPUT_ACTION_PAUSE",
                    }
                } else if current["mediaState"].as_str() == Some("OBS_MEDIA_STATE_PAUSED") {
                    "OBS_WEBSOCKET_MEDIA_INPUT_ACTION_PLAY"
                } else {
                    "OBS_WEBSOCKET_MEDIA_INPUT_ACTION_RESTART"
                };
                (
                    "TriggerMediaInputAction",
                    json!({"inputName": input, "mediaAction": action}),
                )
            }
            Kind::PreviewToProgram => ("TriggerStudioModeTransition", json!({})),
            Kind::Filter => {
                let source = self
                    .scene
                    .as_deref()
                    .filter(|name| valid_name(name))
                    .ok_or_else(|| failure("Select the OBS filter source."))?;
                let filter = target()?;
                let mut args = json!({"sourceName": source, "filterName": filter});
                let current = client.call("GetSourceFilter", args.clone())?;
                let enabled = current["filterEnabled"].as_bool().ok_or(Error::Protocol)?;
                args["filterEnabled"] = (!enabled).into();
                ("SetSourceFilterEnabled", args)
            }
            Kind::Screenshot => return screenshot(client),
            Kind::Transition => {
                invoke(
                    client,
                    "SetCurrentSceneTransition",
                    json!({"transitionName": target()?}),
                )?;
                let Some(duration) = duration else {
                    return Ok(());
                };
                let current = client.call("GetCurrentSceneTransition", json!({}))?;
                if current["transitionFixed"].as_bool() == Some(true) {
                    return Ok(());
                }
                (
                    "SetCurrentSceneTransitionDuration",
                    json!({"transitionDuration": duration}),
                )
            }
            Kind::SceneTransition => {
                let scene = self
                    .scene
                    .as_deref()
                    .filter(|name| valid_name(name))
                    .ok_or_else(|| failure("Select an OBS scene for the transition."))?;
                let mut args = json!({"sceneName": scene});
                if self.mode.as_deref() == Some("clear") {
                    args["transitionName"] = Value::Null;
                    args["transitionDuration"] = Value::Null;
                } else {
                    args["transitionName"] = target()?.into();
                    if let Some(duration) = duration {
                        args["transitionDuration"] = duration.into();
                    }
                }
                ("SetSceneSceneTransitionOverride", args)
            }
        };
        invoke(client, request, args)
    }
}

fn select_scene(client: &mut Client, name: &str, preview: bool) -> Result<(), Error> {
    let request = if preview {
        "SetCurrentPreviewScene"
    } else {
        "SetCurrentProgramScene"
    };
    invoke(client, request, json!({"sceneName": name}))
}

fn screenshot(client: &mut Client) -> Result<(), Error> {
    let scene = client.call("GetCurrentProgramScene", json!({}))?;
    let name = scene["sceneName"]
        .as_str()
        .or_else(|| scene["currentProgramSceneName"].as_str())
        .filter(|name| valid_name(name))
        .ok_or(Error::Protocol)?;
    let directory = client.call("GetRecordDirectory", json!({}))?;
    let directory = directory["recordDirectory"]
        .as_str()
        .filter(|path| Path::new(path).is_absolute())
        .ok_or_else(|| failure("Check the OBS recording folder."))?;
    let timestamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis();
    let path = Path::new(directory).join(format!("Pin2Deck-OBS-{timestamp}.png"));
    invoke(
        client,
        "SaveSourceScreenshot",
        json!({
            "sourceName": name, "imageFormat": "png", "imageFilePath": path,
        }),
    )
}

fn invoke(client: &mut Client, name: &str, args: Value) -> Result<(), Error> {
    client.call(name, args).map(|_| ())
}

fn failure(message: &str) -> Error {
    Error::Request {
        code: 0,
        comment: message.to_owned(),
    }
}

fn bounded_text(value: &Value) -> Option<&str> {
    value.as_str().filter(|name| valid_name(name))
}

fn valid_name(name: &str) -> bool {
    !name.is_empty() && name.len() <= 512
}

#[cfg(test)]
mod tests {
    use super::*;

    fn layout(widget_type: &str, style: Value, hidden: bool) -> String {
        json!({
            "version": 1, "type": "layout.snapshot",
            "payload": {
                "canvas": {"width": 1280, "height": 632},
                "panels": [{"id": "test", "title": "OBS", "widgets": [{
                    "id": "control", "type": widget_type, "style": style, "layer": {"hidden": hidden},
                    "bounds": {"x": 0, "y": 0, "width": 140, "height": 100}
                }]}]
            }
        }).to_string()
    }

    #[test]
    fn mobile_can_only_run_the_visible_saved_action_and_hold_is_required() {
        let style = json!({"obsAction": {"kind": "record", "hold": true}});
        let mut args = json!({"panelId": "test", "widgetId": "control", "kind": "stream"})
            .as_object()
            .unwrap()
            .clone();
        let state = JsonObject::new();
        assert!(
            Action::from_widget(&layout("obsButton", style.clone(), false), &args, &state)
                .is_none()
        );
        args.insert("heldMs".into(), 5000.into());
        assert!(
            Action::from_widget(&layout("obsButton", style.clone(), true), &args, &state).is_none()
        );
        assert!(matches!(
            Action::from_widget(&layout("obsButton", style, false), &args, &state),
            Some((
                _,
                Action::Button(Button {
                    kind: Kind::Record,
                    ..
                })
            ))
        ));
    }

    #[test]
    fn mixer_checks_the_catalog_and_volume_range() {
        let layout = layout("obsMixer", json!({}), false);
        let state = json!({"audio": [{"name": "Test Audio"}]})
            .as_object()
            .unwrap()
            .clone();
        let mut args = json!({"panelId": "test", "widgetId": "control", "target": "Test Audio", "volume": 3.0})
            .as_object().unwrap().clone();
        assert!(Action::from_widget(&layout, &args, &state).is_none());
        args.insert("volume".into(), 0.4.into());
        assert!(matches!(
            Action::from_widget(&layout, &args, &state),
            Some((
                _,
                Action::Volume {
                    multiplier: 0.4,
                    ..
                }
            ))
        ));
        args.insert("target".into(), "Missing Audio".into());
        assert!(Action::from_widget(&layout, &args, &state).is_none());
    }
}
