use std::collections::BTreeMap;

use serde_json::{Value, json};

use crate::Fields;

const OUTPUT_RANGE_DB: f64 = 50.0;
const OUTPUT_BOOST_DB: f64 = 6.0;

#[derive(Default)]
pub struct Voice {
    own_user_id: Option<String>,
    pub channel: Option<String>,
    pub guild: Option<String>,
    name: Option<String>,
    pub guild_name: Option<String>,
    region: Option<String>,
    hostname: Option<String>,
    ping: Option<f64>,
    microphone: Option<bool>,
    headphones: Option<bool>,
    mode: Option<String>,
    input: Option<f64>,
    output: Option<f64>,
    members: BTreeMap<String, Participant>,
}

struct Participant {
    name: String,
    avatar: Option<String>,
    default_avatar: Option<u8>,
    muted: bool,
    deaf: bool,
    speaking: bool,
    volume: Option<u64>,
}

impl Voice {
    pub fn for_user(user_id: Option<String>) -> Self {
        Self {
            own_user_id: user_id,
            ..Self::default()
        }
    }

    pub fn reset_channel(&mut self, channel: Option<String>, guild: Option<String>) {
        if self.channel == channel {
            return;
        }
        self.channel = channel;
        self.guild = guild;
        self.name = None;
        self.guild_name = None;
        self.region = None;
        self.members.clear();
        self.hostname = None;
        self.ping = None;
    }

    pub fn snapshot(&mut self, data: &Value) {
        let channel = text(data, "id");
        let guild = text(data, "guild_id").or_else(|| {
            if channel == self.channel {
                self.guild.clone()
            } else {
                None
            }
        });
        self.reset_channel(channel, guild.clone());
        if self.guild != guild {
            self.guild = guild;
            self.guild_name = None;
        }
        self.name = text(data, "name");
        self.region = text(data, "rtc_region");
        let mut previous = std::mem::take(&mut self.members);
        for state in data["voice_states"].as_array().into_iter().flatten() {
            if let Some(user) = user_id(state) {
                let older = previous.remove(user);
                if let Some(member) = Participant::from_value(user, state, older.as_ref()) {
                    self.members.insert(user.into(), member);
                }
            }
        }
    }

    pub fn update_settings(&mut self, data: &Value) {
        self.microphone = data["mute"].as_bool().or(self.microphone);
        self.headphones = data["deaf"].as_bool().or(self.headphones);
        if let Some(mode) = text(&data["mode"], "type") {
            self.mode = Some(mode);
        }
        self.input = data["input"]["volume"].as_f64().or(self.input);
        self.output = data["output"]["volume"]
            .as_f64()
            .map(output_gain_to_percent)
            .or(self.output);
    }

    pub fn ptt_mode(&self) -> Option<bool> {
        if self.headphones != Some(false) || self.channel.is_none() {
            return None;
        }
        match self.mode.as_deref() {
            Some("VOICE_ACTIVITY") if self.microphone == Some(true) => Some(false),
            Some("PUSH_TO_TALK") if self.microphone == Some(false) => Some(true),
            _ => None,
        }
    }

    pub fn connection(&mut self, data: &Value) {
        if self.channel.is_none() {
            return;
        }
        if data["state"] == "VOICE_CONNECTED" {
            self.hostname = text(data, "hostname");
            self.ping = data["last_ping"]
                .as_f64()
                .or_else(|| data["average_ping"].as_f64());
        } else if data.get("state").is_some() {
            self.hostname = None;
            self.ping = None;
        }
    }

    pub fn speaking_event(&mut self, speaking: bool, data: &Value) {
        let Some(channel) = &self.channel else { return };
        if let Some(source) = data["channel_id"]
            .as_str()
            .or_else(|| data["voice_state"]["channel_id"].as_str())
            && source != channel
        {
            return;
        }
        let Some(user) = user_id(data) else { return };
        if let Some(member) = self.members.get_mut(user) {
            member.speaking = speaking;
        }
    }

    pub fn can_adjust_volume(&self, user_id: &str) -> bool {
        self.own_user_id.as_deref() != Some(user_id)
            && self
                .members
                .get(user_id)
                .is_some_and(|member| member.volume.is_some())
    }

    pub fn fields(&self) -> Fields {
        let mut members = self.members.iter().collect::<Vec<_>>();
        members.sort_by(|left, right| left.1.name.cmp(&right.1.name).then(left.0.cmp(right.0)));
        Fields::from_iter([
            ("channelId".into(), json!(self.channel)),
            ("channel".into(), json!(self.name)),
            ("guild".into(), json!(self.guild_name)),
            ("region".into(), json!(self.region)),
            ("hostname".into(), json!(self.hostname)),
            ("ping".into(), json!(self.ping)),
            ("microphoneMuted".into(), json!(self.microphone)),
            ("headphonesMuted".into(), json!(self.headphones)),
            ("inputVolume".into(), json!(self.input)),
            ("outputVolume".into(), json!(self.output)),
            (
                "members".into(),
                Value::Array(
                    members
                        .into_iter()
                        .map(|(id, item)| {
                            let own = self.own_user_id.as_deref() == Some(id);
                            json!({
                                "id": id, "name": item.name, "muted": item.muted, "deaf": item.deaf,
                                "avatar": item.avatar, "defaultAvatar": item.default_avatar,
                                "speaking": item.speaking, "self": own,
                                "volume": if own { None } else { item.volume },
                            })
                        })
                        .collect(),
                ),
            ),
        ])
    }
}

impl Participant {
    fn from_value(id: &str, data: &Value, previous: Option<&Self>) -> Option<Self> {
        let user = &data["user"];
        let name = text(data, "nick")
            .or_else(|| text(user, "global_name"))
            .or_else(|| text(user, "username"))
            .or_else(|| previous.map(|item| item.name.clone()))?;
        let avatar = match user.get("avatar") {
            Some(value) => value
                .as_str()
                .filter(|hash| valid_avatar(hash))
                .map(str::to_owned),
            None => previous.and_then(|item| item.avatar.clone()),
        };
        let default_avatar = match user["discriminator"]
            .as_str()
            .and_then(|value| value.parse::<u16>().ok())
        {
            Some(value) if value != 0 => Some((value % 5) as u8),
            Some(_) => default_avatar_index(id),
            None => previous
                .and_then(|item| item.default_avatar)
                .or_else(|| default_avatar_index(id)),
        };
        let state = &data["voice_state"];
        let muted = if state.is_object() || data["mute"].is_boolean() {
            [
                &state["mute"],
                &state["self_mute"],
                &state["suppress"],
                &data["mute"],
            ]
            .into_iter()
            .any(|value| value.as_bool() == Some(true))
        } else {
            previous.is_some_and(|item| item.muted)
        };
        let deaf = if state.is_object() {
            state["deaf"].as_bool() == Some(true) || state["self_deaf"].as_bool() == Some(true)
        } else {
            previous.is_some_and(|item| item.deaf)
        };
        let volume = match data.get("volume") {
            Some(value) => value
                .as_f64()
                .map(|level| level.clamp(0.0, 200.0).round() as u64),
            None => previous.and_then(|item| item.volume),
        };
        Some(Self {
            name,
            avatar,
            default_avatar,
            muted,
            deaf,
            speaking: previous.is_some_and(|item| item.speaking),
            volume,
        })
    }
}

fn valid_avatar(hash: &str) -> bool {
    let hex = hash.strip_prefix("a_").unwrap_or(hash);
    hex.len() == 32 && hex.bytes().all(|byte| byte.is_ascii_hexdigit())
}

fn default_avatar_index(id: &str) -> Option<u8> {
    id.parse::<u64>().ok().map(|id| ((id >> 22) % 6) as u8)
}

// Discord RPC uses amplitude as a percentage of unity gain. The desktop
// slider expresses the same value on a decibel scale.
fn output_gain_to_percent(gain: f64) -> f64 {
    if gain <= 0.0 {
        return 0.0;
    }
    let range = if gain > 100.0 {
        OUTPUT_BOOST_DB
    } else {
        OUTPUT_RANGE_DB
    };
    let decibels = 20.0 * (gain / 100.0).log10();
    (100.0 + 100.0 * decibels / range).clamp(0.0, 200.0)
}

pub fn output_percent_to_gain(percent: f64) -> f64 {
    let percent = percent.clamp(0.0, 200.0);
    if percent == 0.0 {
        return 0.0;
    }
    let range = if percent > 100.0 {
        OUTPUT_BOOST_DB
    } else {
        OUTPUT_RANGE_DB
    };
    let decibels = (percent / 100.0 - 1.0) * range;
    100.0 * 10.0_f64.powf(decibels / 20.0)
}

pub fn text(value: &Value, key: &str) -> Option<String> {
    value[key]
        .as_str()
        .filter(|text| !text.is_empty())
        .map(str::to_owned)
}

fn user_id(data: &Value) -> Option<&str> {
    data["user"]["id"]
        .as_str()
        .or_else(|| data["user_id"].as_str())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn output_settings_use_the_desktop_slider_scale() {
        let mut voice = Voice::default();
        voice.update_settings(&json!({"output": {"volume": 107.15193052376064}}));
        assert_eq!(
            voice.fields()["outputVolume"].as_f64().unwrap().round(),
            110.0
        );
        for (percent, gain) in [
            (0.0, 0.0),
            (50.0, 5.623413251903491),
            (100.0, 100.0),
            (110.0, 107.15193052376064),
            (200.0, 199.52623149688796),
        ] {
            assert!((output_percent_to_gain(percent) - gain).abs() < 1e-9);
            assert!((output_gain_to_percent(gain) - percent).abs() < 1e-9);
        }
    }

    #[test]
    fn channel_switch_drops_old_members_and_deduplicates_events() {
        let mut voice = Voice::default();
        let alice = json!({"user":{"id":"a","username":"Alice"},"volume":100});
        voice.snapshot(&json!({"id":"one","voice_states":[alice,alice]}));
        assert_eq!(voice.members.len(), 1);
        voice.speaking_event(true, &json!({"user_id":"a"}));
        voice.snapshot(&json!({"id":"one","voice_states":[
            {"user":{"id":"a","username":"Alice"},"volume":65},
        ]}));
        assert!(voice.members["a"].speaking);
        assert_eq!(voice.members["a"].volume, Some(65));
        voice.snapshot(&json!({"id":"one","voice_states":[]}));
        assert!(voice.members.is_empty());
        voice.snapshot(&json!({"id":"two","voice_states":[{"user":{"id":"b","username":"Bob"}}]}));
        voice.speaking_event(true, &json!({"user_id":"a","channel_id":"one"}));
        assert!(!voice.members.contains_key("a"));
        assert!(voice.members.contains_key("b"));
        voice.snapshot(&Value::Null);
        assert!(voice.members.is_empty());
    }

    #[test]
    fn decimal_participant_volume_is_adjustable_but_own_volume_is_not() {
        let mut voice = Voice::for_user(Some("self".into()));
        voice.snapshot(&json!({"id":"one","voice_states":[
            {"user":{"id":"self","username":"Local"},"volume":0},
            {"user":{"id":"remote","username":"Remote"},"volume":73.5},
        ]}));
        assert_eq!(voice.members["remote"].volume, Some(74));
        assert!(voice.can_adjust_volume("remote"));
        assert!(!voice.can_adjust_volume("self"));
        voice.snapshot(&json!({"id":"one","voice_states":[
            {"user":{"id":"remote","username":"Remote"},"volume":null},
        ]}));
        assert!(!voice.can_adjust_volume("remote"));
    }

    #[test]
    fn member_images_survive_partial_snapshots_and_allow_explicit_reset() {
        let mut voice = Voice::default();
        let id = "123456789012345678";
        let hash = "a_123456789012345678901234567890ab";
        voice.snapshot(&json!({"id":"one","voice_states":[
            {"user":{"id":id,"username":"Guest","avatar":hash,"discriminator":"0007"}}
        ]}));
        assert_eq!(voice.fields()["members"][0]["avatar"], hash);
        assert_eq!(voice.fields()["members"][0]["defaultAvatar"], 2);
        voice.snapshot(&json!({"id":"one","voice_states":[{"user_id":id,"volume":84}]}));
        assert_eq!(voice.fields()["members"][0]["avatar"], hash);
        assert_eq!(voice.fields()["members"][0]["defaultAvatar"], 2);
        voice.snapshot(&json!({"id":"one","voice_states":[{"user":{"id":id,"avatar":null}}]}));
        assert_eq!(voice.fields()["members"][0]["avatar"], Value::Null);
        assert_eq!(voice.fields()["members"][0]["defaultAvatar"], 2);
    }
}
