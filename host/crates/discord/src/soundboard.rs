use std::collections::BTreeMap;
use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use serde_json::json;

use crate::Fields;
use crate::channels::guilds;
use crate::rpc::{Rpc, RpcError};

const CACHE_FOR: Duration = Duration::from_secs(15);
const QUERY_TIMEOUT: Duration = Duration::from_millis(1500);

#[derive(Clone, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Sound {
    id: String,
    guild: Option<String>,
    guild_name: Option<String>,
    name: String,
    emoji: Option<String>,
}

pub struct Soundboard {
    path: PathBuf,
    favorite: Option<Sound>,
    refresh: Option<Instant>,
    listed: BTreeMap<String, Sound>,
    fields: Arc<Fields>,
}

impl Soundboard {
    pub fn open(directory: &Path) -> Self {
        let path = directory.join("discord-soundboard.json");
        let favorite = fs::read(&path)
            .ok()
            .and_then(|bytes| serde_json::from_slice(&bytes).ok());
        Self {
            path,
            favorite,
            refresh: None,
            listed: BTreeMap::new(),
            fields: Arc::new(Fields::new()),
        }
    }

    pub fn fields(&self) -> Arc<Fields> {
        Arc::clone(&self.fields)
    }

    pub fn favorite(&self) -> Option<&Sound> {
        self.favorite.as_ref()
    }

    pub fn reset(&mut self) {
        self.refresh = None;
        self.listed.clear();
        self.publish("idle");
    }

    pub fn load(&mut self, rpc: &mut Rpc) -> Result<(), RpcError> {
        if self.refresh.is_some_and(|last| last.elapsed() < CACHE_FOR) {
            return Ok(());
        }
        let response = match rpc.command("GET_SOUNDBOARD_SOUNDS", json!({}), None, QUERY_TIMEOUT) {
            Ok(response) => response,
            Err(error) => {
                self.listed.clear();
                self.publish("unavailable");
                return Err(error);
            }
        };
        let Some(sounds) = response.as_array() else {
            self.listed.clear();
            self.publish("unavailable");
            return Err(RpcError::Rejected);
        };
        let names = guilds(rpc, QUERY_TIMEOUT).unwrap_or_default();
        self.listed = sounds
            .iter()
            .filter_map(|sound| {
                if sound["available"].as_bool() == Some(false) {
                    return None;
                }
                let id = sound["sound_id"].as_str()?;
                let guild = sound["guild_id"].as_str().filter(|guild| *guild != "0");
                Some((
                    id.into(),
                    Sound {
                        id: id.into(),
                        guild: guild.map(str::to_owned),
                        guild_name: guild.and_then(|id| names.get(id)).cloned(),
                        name: sound["name"].as_str()?.into(),
                        emoji: sound["emoji_name"].as_str().map(str::to_owned),
                    },
                ))
            })
            .collect();
        self.refresh = Some(Instant::now());
        self.publish("ready");
        Ok(())
    }

    pub fn play(&mut self, rpc: &mut Rpc, sound_id: Option<&str>) -> Result<(), RpcError> {
        if sound_id.is_none() && self.favorite.is_none() {
            return Err(RpcError::Rejected);
        }
        self.load(rpc)?;
        let id = sound_id.or_else(|| self.favorite.as_ref().map(|sound| sound.id.as_str()));
        let sound = id
            .and_then(|id| self.listed.get(id))
            .ok_or(RpcError::Rejected)?;
        let mut args = json!({"sound_id": sound.id});
        if let Some(guild) = &sound.guild {
            args["guild_id"] = json!(guild);
        }
        rpc.command("PLAY_SOUNDBOARD_SOUND", args, None, QUERY_TIMEOUT)?;
        Ok(())
    }

    pub fn set_favorite(&mut self, id: &str) -> Result<(), RpcError> {
        let sound = self.listed.get(id).ok_or(RpcError::Rejected)?;
        let parent = self.path.parent().ok_or(RpcError::Rejected)?;
        let saved = (|| -> std::io::Result<()> {
            let mut file = tempfile::NamedTempFile::new_in(parent)?;
            serde_json::to_writer(&mut file, sound)?;
            file.flush()?;
            file.as_file().sync_all()?;
            file.persist(&self.path)?;
            Ok(())
        })();
        if saved.is_err() {
            return Err(RpcError::Rejected);
        }
        self.favorite = Some(sound.clone());
        Ok(())
    }

    fn publish(&mut self, status: &str) {
        let mut sounds: Vec<_> = self.listed.values().collect();
        sounds.sort_unstable_by(|left, right| {
            left.name
                .cmp(&right.name)
                .then_with(|| left.id.cmp(&right.id))
        });
        self.fields = Arc::new(Fields::from_iter([
            ("soundboardStatus".into(), status.into()),
            ("soundboardSounds".into(), json!(sounds)),
        ]));
    }
}
