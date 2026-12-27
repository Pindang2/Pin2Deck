use std::collections::{BTreeMap, VecDeque};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, Instant};

use serde::Serialize;
use serde_json::json;

use crate::Fields;
use crate::rpc::{Rpc, RpcError};

const CACHE_FOR: Duration = Duration::from_secs(15);
const QUERY_TIMEOUT: Duration = Duration::from_millis(900);
const MAX_RECENT: usize = 100;

pub struct Channels {
    path: Option<PathBuf>,
    recent: Vec<String>,
    observed: Option<String>,
    refreshed: Option<Instant>,
    pending: VecDeque<(String, String)>,
    entries: Vec<Channel>,
    failed: usize,
    fields: Arc<Fields>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Channel {
    id: String,
    name: String,
    guild: String,
    guild_name: String,
    kind: &'static str,
}

impl Channels {
    pub fn open(directory: &Path, user: Option<&str>) -> Self {
        let path = user
            .filter(|id| !id.is_empty() && id.len() <= 20 && id.bytes().all(|v| v.is_ascii_digit()))
            .map(|id| directory.join(format!("discord-recent-voice-{id}.json")));
        let recent = path
            .as_ref()
            .and_then(|path| fs::read(path).ok())
            .and_then(|bytes| serde_json::from_slice::<Vec<String>>(&bytes).ok())
            .unwrap_or_default()
            .into_iter()
            .take(MAX_RECENT)
            .collect();
        Self {
            path,
            recent,
            observed: None,
            refreshed: None,
            pending: VecDeque::new(),
            entries: Vec::new(),
            failed: 0,
            fields: Arc::default(),
        }
    }

    pub fn fields(&self) -> Arc<Fields> {
        Arc::clone(&self.fields)
    }

    pub fn observe(&mut self, channel: Option<&str>) {
        if self.observed.as_deref() == channel {
            return;
        }
        self.observed = channel.map(str::to_owned);
        let Some(channel) = channel else { return };
        if self.recent.first().is_some_and(|id| id == channel) {
            return;
        }
        self.recent.retain(|id| id != channel);
        self.recent.insert(0, channel.to_owned());
        self.recent.truncate(MAX_RECENT);
        if let Some(path) = &self.path {
            let _ = (|| -> std::io::Result<()> {
                let mut file = tempfile::NamedTempFile::new_in(path.parent().unwrap())?;
                serde_json::to_writer(&mut file, &self.recent)?;
                file.persist(path)?;
                Ok(())
            })();
        }
        if self.pending.is_empty() && !self.entries.is_empty() {
            self.publish(if self.failed == 0 { "ready" } else { "partial" });
        }
    }

    pub fn load(&mut self, rpc: &mut Rpc) {
        if !self.pending.is_empty()
            || self
                .refreshed
                .is_some_and(|last| last.elapsed() < CACHE_FOR)
        {
            return;
        }
        self.entries.clear();
        self.failed = 0;
        let Ok(guilds) = guilds(rpc, QUERY_TIMEOUT) else {
            self.publish("unavailable");
            return;
        };
        self.pending = guilds.into_iter().collect();
        if self.pending.is_empty() {
            self.finish();
        } else {
            self.publish("loading");
        }
    }

    pub fn step(&mut self, rpc: &mut Rpc) {
        let Some((guild, guild_name)) = self.pending.pop_front() else {
            return;
        };
        let result = rpc.command(
            "GET_CHANNELS",
            json!({"guild_id": guild}),
            None,
            QUERY_TIMEOUT,
        );
        match result
            .as_ref()
            .ok()
            .and_then(|data| data["channels"].as_array())
        {
            Some(channels) => {
                self.entries.extend(channels.iter().filter_map(|entry| {
                    let kind = match entry["type"].as_u64()? {
                        2 | 13 => "voice",
                        0 | 5 | 15 | 16 => "text",
                        _ => return None,
                    };
                    Some(Channel {
                        id: entry["id"].as_str()?.into(),
                        name: entry["name"].as_str()?.into(),
                        guild: guild.clone(),
                        guild_name: guild_name.clone(),
                        kind,
                    })
                }));
            }
            _ => self.failed += 1,
        }
        if self.pending.is_empty() {
            self.finish();
        }
    }

    fn finish(&mut self) {
        self.refreshed = Some(Instant::now());
        self.publish(if self.failed == 0 {
            "ready"
        } else if self.entries.is_empty() {
            "unavailable"
        } else {
            "partial"
        });
    }

    fn publish(&mut self, status: &str) {
        let ranks: BTreeMap<_, _> = self
            .recent
            .iter()
            .enumerate()
            .map(|(i, id)| (id, i))
            .collect();
        let rank = |channel: &Channel| ranks.get(&channel.id).copied().unwrap_or(usize::MAX);
        self.entries.sort_unstable_by(|left, right| {
            left.kind
                .cmp(right.kind)
                .then_with(|| {
                    if left.kind == "voice" {
                        rank(left).cmp(&rank(right))
                    } else {
                        std::cmp::Ordering::Equal
                    }
                })
                .then_with(|| left.guild_name.cmp(&right.guild_name))
                .then_with(|| left.guild.cmp(&right.guild))
                .then_with(|| left.name.cmp(&right.name))
                .then_with(|| left.id.cmp(&right.id))
        });
        self.fields = Arc::new(Fields::from_iter([
            ("status".into(), status.into()),
            ("items".into(), json!(self.entries)),
        ]));
    }
}

pub fn guilds(rpc: &mut Rpc, timeout: Duration) -> Result<BTreeMap<String, String>, RpcError> {
    let data = rpc.command("GET_GUILDS", json!({}), None, timeout)?;
    let guilds = data["guilds"]
        .as_array()
        .or_else(|| data.as_array())
        .ok_or(RpcError::Rejected)?;
    Ok(guilds
        .iter()
        .filter_map(|guild| Some((guild["id"].as_str()?.into(), guild["name"].as_str()?.into())))
        .collect())
}
