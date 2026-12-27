use std::collections::BTreeSet;

use base64::{Engine, engine::general_purpose::STANDARD};
use pin2deck_server::protocol::JsonObject;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

use crate::obs_action::Kind;
use crate::obs_client::{Client, Error};

pub struct Snapshot {
    fields: JsonObject,
    items: Vec<Value>,
    filters: Vec<Value>,
    audio: Vec<String>,
    media: Vec<String>,
}

impl Snapshot {
    pub fn new(client: &Client) -> Self {
        Self {
            fields: json!({
                "status": "connected",
                "version": client.version,
                "websocketVersion": client.websocket_version,
                "capabilities": Kind::ALL.into_iter()
                    .filter(|kind| kind.supported(client)).collect::<Vec<_>>(),
            })
            .as_object()
            .unwrap()
            .clone(),
            items: Vec::new(),
            filters: Vec::new(),
            audio: Vec::new(),
            media: Vec::new(),
        }
    }

    pub fn refresh(&mut self, client: &mut Client, details: bool) -> Result<JsonObject, Error> {
        let mut a = Batch::default();
        let scenes = a.add("GetSceneList", json!({}));
        let collections = a.add("GetSceneCollectionList", json!({}));
        let profiles = a.add("GetProfileList", json!({}));
        let transitions = a.add("GetSceneTransitionList", json!({}));
        let studio = a.add("GetStudioModeEnabled", json!({}));
        let recording = a.add("GetRecordStatus", json!({}));
        let stream = a.add("GetStreamStatus", json!({}));
        let camera = a.add("GetVirtualCamStatus", json!({}));
        let replay = a.add("GetReplayBufferStatus", json!({}));
        let stats = a.add("GetStats", json!({}));
        let answers = a.run(client)?;
        let scene = &answers[scenes];
        let names = array(&scene["scenes"])
            .iter()
            .rev()
            .filter_map(|item| item["sceneName"].as_str())
            .collect::<Vec<_>>();
        let collection = &answers[collections]["currentSceneCollectionName"];
        let collection_changed = self.fields.get("collection") != Some(collection);
        self.fields.extend([
            ("scenes".into(), json!(names)),
            ("collection".into(), collection.clone()),
            (
                "collections".into(),
                string_array(&answers[collections]["sceneCollections"]),
            ),
            (
                "profile".into(),
                answers[profiles]["currentProfileName"].clone(),
            ),
            (
                "profiles".into(),
                string_array(&answers[profiles]["profiles"]),
            ),
            (
                "transition".into(),
                answers[transitions]["currentSceneTransitionName"].clone(),
            ),
            (
                "transitions".into(),
                json!(
                    array(&answers[transitions]["transitions"])
                        .iter()
                        .filter_map(|item| item["transitionName"].as_str())
                        .collect::<Vec<_>>()
                ),
            ),
            (
                "studio".into(),
                answers[studio]["studioModeEnabled"].clone(),
            ),
            ("program".into(), scene["currentProgramSceneName"].clone()),
            ("preview".into(), scene["currentPreviewSceneName"].clone()),
            (
                "recording".into(),
                answers[recording]["outputActive"].clone(),
            ),
            (
                "recordPaused".into(),
                answers[recording]["outputPaused"].clone(),
            ),
            (
                "recordTime".into(),
                answers[recording]["outputTimecode"].clone(),
            ),
            ("streaming".into(), answers[stream]["outputActive"].clone()),
            (
                "streamTime".into(),
                answers[stream]["outputTimecode"].clone(),
            ),
            (
                "streamReconnect".into(),
                answers[stream]["outputReconnecting"].clone(),
            ),
            (
                "virtualCamera".into(),
                answers[camera]["outputActive"].clone(),
            ),
            (
                "replayBuffer".into(),
                answers[replay]["outputActive"].clone(),
            ),
            ("cpu".into(), answers[stats]["cpuUsage"].clone()),
            ("fps".into(), answers[stats]["activeFps"].clone()),
            (
                "droppedFrames".into(),
                answers[stream]["outputSkippedFrames"].clone(),
            ),
        ]);
        if details || collection_changed || client.topology_changed {
            client.topology_changed = false;
            self.refresh_catalog(client, &names)?;
        }
        self.refresh_controls(client, &names)?;
        Ok(self.fields.clone())
    }

    fn refresh_catalog(&mut self, client: &mut Client, scenes: &[&str]) -> Result<(), Error> {
        let mut batch = Batch::default();
        let inputs = batch.add("GetInputList", json!({}));
        let groups = batch.add("GetGroupList", json!({}));
        let answers = batch.run(client)?;
        let group_names = array(&answers[groups]["groups"])
            .iter()
            .filter_map(Value::as_str)
            .collect::<Vec<_>>();

        let input_names = array(&answers[inputs]["inputs"])
            .iter()
            .filter_map(|input| input["inputName"].as_str())
            .collect::<Vec<_>>();
        let mut batch = Batch::default();
        let checked = input_names
            .iter()
            .map(|name| {
                (
                    *name,
                    batch.add("GetInputVolume", json!({"inputName": name})),
                    batch.add("GetMediaInputStatus", json!({"inputName": name})),
                )
            })
            .collect::<Vec<_>>();
        let answers = batch.run(client)?;
        self.audio = checked
            .iter()
            .filter(|(_, volume, _)| answers[*volume]["inputVolumeMul"].is_number())
            .map(|(name, _, _)| (*name).to_owned())
            .collect();
        self.media = checked
            .iter()
            .filter(|(_, _, media)| answers[*media]["mediaState"].is_string())
            .map(|(name, _, _)| (*name).to_owned())
            .collect();

        let mut batch = Batch::default();
        let locations = scenes
            .iter()
            .map(|name| (*name, false))
            .chain(group_names.iter().map(|name| (*name, true)))
            .map(|(name, group)| {
                let request = if group {
                    "GetGroupSceneItemList"
                } else {
                    "GetSceneItemList"
                };
                (name, group, batch.add(request, json!({"sceneName": name})))
            })
            .collect::<Vec<_>>();
        let answers = batch.run(client)?;
        let mut source_names: BTreeSet<&str> = input_names
            .into_iter()
            .chain(scenes.iter().copied())
            .chain(group_names.iter().copied())
            .collect();
        let mut items = Vec::new();
        for (name, group, index) in locations {
            for item in array(&answers[index]["sceneItems"]) {
                if let (Some(source), Some(id)) =
                    (item["sourceName"].as_str(), item["sceneItemId"].as_i64())
                {
                    source_names.insert(source);
                    items.push(
                        json!({"scene": name, "target": source, "itemId": id, "group": group,
                        "enabled": item["sceneItemEnabled"]}),
                    );
                }
            }
        }
        let mut batch = Batch::default();
        let requests = source_names
            .into_iter()
            .map(|name| {
                (
                    name,
                    batch.add("GetSourceFilterList", json!({"sourceName": name})),
                )
            })
            .collect::<Vec<_>>();
        let answers = batch.run(client)?;
        self.items = items;
        self.filters = requests
            .into_iter()
            .flat_map(|(source, index)| {
                array(&answers[index]["filters"]).iter().filter_map(move |filter| {
                let name = filter["filterName"].as_str()?;
                Some(json!({"scene": source, "target": name, "enabled": filter["filterEnabled"]}))
            })
            })
            .collect();
        Ok(())
    }

    fn refresh_controls(&mut self, client: &mut Client, scenes: &[&str]) -> Result<(), Error> {
        let mut batch = Batch::default();
        let audio = self
            .audio
            .iter()
            .map(|name| {
                let args = json!({"inputName": name});
                (
                    name,
                    batch.add("GetInputVolume", args.clone()),
                    batch.add("GetInputMute", args),
                )
            })
            .collect::<Vec<_>>();
        let media = self
            .media
            .iter()
            .map(|name| {
                (
                    name,
                    batch.add("GetMediaInputStatus", json!({"inputName": name})),
                )
            })
            .collect::<Vec<_>>();
        let overrides = scenes
            .iter()
            .map(|name| {
                (
                    name,
                    batch.add(
                        "GetSceneSceneTransitionOverride",
                        json!({"sceneName": name}),
                    ),
                )
            })
            .collect::<Vec<_>>();
        let answers = batch.run(client)?;
        let scene_overrides = overrides.into_iter().filter_map(|(name, index)| {
            let transition = answers[index]["transitionName"].as_str()?;
            Some(json!({"scene": name, "target": transition, "durationMs": answers[index]["transitionDuration"]}))
        }).collect::<Vec<_>>();
        let audio = audio
            .into_iter()
            .filter_map(|(name, volume, mute)| {
                let vol = answers[volume]["inputVolumeMul"].as_f64()?;
                Some(json!({"name": name, "volume": vol, "muted": answers[mute]["inputMuted"]}))
            })
            .collect::<Vec<_>>();
        let media = media
            .into_iter()
            .filter_map(|(name, index)| {
                let status = answers[index]["mediaState"].as_str()?;
                Some(
                    json!({"name": name, "state": status, "cursor": answers[index]["mediaCursor"],
                "duration": answers[index]["mediaDuration"]}),
                )
            })
            .collect::<Vec<_>>();
        self.fields.extend([
            ("audio".into(), json!(audio)),
            ("media".into(), json!(media)),
            ("items".into(), json!(self.items)),
            ("filters".into(), json!(self.filters)),
            ("sceneOverrides".into(), json!(scene_overrides)),
        ]);
        Ok(())
    }
}

pub fn preview(client: &mut Client, scene: &str) -> Result<Option<(String, String)>, Error> {
    let reply = client.call(
        "GetSourceScreenshot",
        json!({
            "sourceName": scene, "imageFormat": "png", "imageWidth": 360,
        }),
    )?;
    let Some(encoded) = reply["imageData"]
        .as_str()
        .and_then(|text| text.strip_prefix("data:image/png;base64,"))
    else {
        return Ok(None);
    };
    if encoded.len() > 1024 * 1024 {
        return Ok(None);
    }
    let bytes = STANDARD.decode(encoded).map_err(|_| Error::Protocol)?;
    let hash = format!("{:x}", Sha256::digest(bytes));
    Ok(Some((hash, encoded.to_owned())))
}

pub fn array(value: &Value) -> &[Value] {
    value.as_array().map(Vec::as_slice).unwrap_or_default()
}

fn string_array(value: &Value) -> Value {
    json!(
        array(value)
            .iter()
            .filter_map(Value::as_str)
            .collect::<Vec<_>>()
    )
}

#[derive(Default)]
struct Batch<'a>(Vec<(&'a str, Value)>);

impl<'a> Batch<'a> {
    fn add(&mut self, name: &'a str, args: Value) -> usize {
        let index = self.0.len();
        self.0.push((name, args));
        index
    }

    fn run(self, client: &mut Client) -> Result<Vec<Value>, Error> {
        client
            .batch(&self.0)
            .map(|results| results.into_iter().map(Option::unwrap_or_default).collect())
    }
}
