use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, Instant};

use serde_json::{Value, json};

use crate::channels::Channels;
use crate::credentials::{Credentials, ExchangeFailure, SCOPES};
use crate::rpc::{COMMAND_TIMEOUT, Rpc, RpcError};
use crate::soundboard::Soundboard;
use crate::voice::{Voice, output_percent_to_gain, text};
use crate::{Action, Fields};

const RETRY: Duration = Duration::from_secs(3);
const RESYNC: Duration = Duration::from_secs(12);
const CHANNEL_RECHECK: Duration = Duration::from_secs(2);
const TRANSITION_RECHECK: Duration = Duration::from_millis(250);
const SELECTION_GRACE: Duration = Duration::from_millis(1500);
const TALK_LEASE: Duration = Duration::from_millis(1200);
const TALK_TIMEOUT: Duration = Duration::from_millis(600);
const GLOBAL_EVENTS: [&str; 3] = [
    "VOICE_CHANNEL_SELECT",
    "VOICE_SETTINGS_UPDATE",
    "VOICE_CONNECTION_STATUS",
];
const CHANNEL_EVENTS: [&str; 5] = [
    "VOICE_STATE_CREATE",
    "VOICE_STATE_UPDATE",
    "VOICE_STATE_DELETE",
    "SPEAKING_START",
    "SPEAKING_STOP",
];

pub struct Discord {
    path: PathBuf,
    credentials: Option<Credentials>,
    active: Option<Connection>,
    soundboard: Soundboard,
    pending_sounds: bool,
    status: &'static str,
    command_error: bool,
    retry_at: Instant,
}

impl Discord {
    pub fn open(directory: &Path) -> Self {
        let path = directory.join("discord.dat");
        let (credentials, status) = match Credentials::load(&path) {
            Ok(Some(saved)) if saved.token.is_some() => (Some(saved), "offline"),
            Ok(Some(saved)) => (Some(saved), "needsAuthorization"),
            Ok(None) => (None, "notConfigured"),
            Err(_) => (None, "configError"),
        };
        Self {
            path,
            credentials,
            active: None,
            soundboard: Soundboard::open(directory),
            pending_sounds: false,
            status,
            command_error: false,
            retry_at: Instant::now(),
        }
    }

    pub fn update(&mut self) {
        if let Some(connection) = &mut self.active {
            if self
                .credentials
                .as_ref()
                .and_then(|saved| saved.token.as_ref())
                .is_some_and(|token| token.expires_soon())
                || connection.update().is_err()
            {
                self.disconnect();
            } else if connection.talk.is_none() {
                if std::mem::take(&mut self.pending_sounds) {
                    let _ = self.soundboard.load(&mut connection.rpc);
                }
                if std::mem::take(&mut connection.pending_channels) {
                    connection.channels.load(&mut connection.rpc);
                }
                connection.channels.step(&mut connection.rpc);
            }
            return;
        }
        if self.status != "offline" || Instant::now() < self.retry_at {
            return;
        }
        self.retry_at = Instant::now() + RETRY;
        let Some(saved) = self.credentials.as_ref() else {
            return;
        };
        let Some(token) = saved.token.as_ref() else {
            return;
        };
        let Ok(rpc) = Rpc::connect(&saved.client_id) else {
            return;
        };
        if token.expires_soon() && !self.refresh_token() {
            return;
        }
        self.authenticate(rpc, true);
    }

    pub fn apply(&mut self, action: Action) {
        match action {
            Action::Configure {
                client_id,
                client_secret,
                redirect_uri,
                authorize,
            } => {
                if self.configure(client_id, client_secret, redirect_uri) && authorize {
                    self.authorize();
                }
            }
            voice => {
                if let Some(connection) = &mut self.active {
                    let result = match voice {
                        Action::ListSounds => {
                            self.pending_sounds = true;
                            return;
                        }
                        Action::ListChannels => {
                            connection.pending_channels = true;
                            return;
                        }
                        Action::PlaySound { channel, sound_id }
                            if connection.talk.is_none()
                                && connection.voice.channel.as_deref() == Some(&channel) =>
                        {
                            self.soundboard
                                .play(&mut connection.rpc, sound_id.as_deref())
                        }
                        Action::FavoriteSound(id) => self.soundboard.set_favorite(&id),
                        _ => connection.apply(voice),
                    };
                    match result {
                        Ok(()) => self.command_error = false,
                        Err(RpcError::Rejected) => self.command_error = true,
                        Err(RpcError::Offline) => self.disconnect(),
                    }
                }
            }
        }
    }

    pub fn dashboard(&self) -> Fields {
        let mut fields = self
            .active
            .as_ref()
            .map_or_else(Fields::new, |connection| connection.voice.fields());
        fields.insert(
            "status".into(),
            if self.active.is_some() {
                "connected"
            } else {
                self.status
            }
            .into(),
        );
        fields.insert("commandError".into(), self.command_error.into());
        fields.insert("favoriteSound".into(), json!(self.soundboard.favorite()));
        if let Some(active) = &self.active {
            fields.insert(
                "pushToTalkEnabled".into(),
                (active.talk.is_some() || active.voice.ptt_mode().is_some()).into(),
            );
            fields.insert("pushToTalkActive".into(), active.talk.is_some().into());
        }
        fields
    }

    pub fn soundboard(&self) -> Arc<Fields> {
        self.soundboard.fields()
    }

    pub fn channels(&self) -> Arc<Fields> {
        self.active
            .as_ref()
            .map_or_else(Arc::default, |connection| connection.channels.fields())
    }

    pub fn settings(&self) -> Fields {
        Fields::from_iter([
            ("status".into(), self.status.into()),
            (
                "clientId".into(),
                json!(self.credentials.as_ref().map(|saved| &saved.client_id)),
            ),
            (
                "redirectUri".into(),
                json!(self.credentials.as_ref().map(|saved| &saved.redirect_uri)),
            ),
        ])
    }

    fn configure(
        &mut self,
        client_id: String,
        client_secret: String,
        redirect_uri: String,
    ) -> bool {
        let client_id = client_id.trim().to_owned();
        let redirect_uri = redirect_uri.trim().to_owned();
        let secret = client_secret.trim();
        let secret = if secret.is_empty() {
            self.credentials
                .as_ref()
                .filter(|saved| saved.client_id == client_id)
                .map(|saved| saved.client_secret.clone())
        } else {
            Some(secret.to_owned())
        };
        if !(16..=20).contains(&client_id.len())
            || !client_id.bytes().all(|unit| unit.is_ascii_digit())
            || secret
                .as_ref()
                .is_none_or(|secret| secret.is_empty() || secret.len() > 512)
            || redirect_uri.len() > 1024
        {
            self.status = "invalidSettings";
            return false;
        }
        let client_secret = secret.unwrap();
        if self.credentials.as_ref().is_some_and(|saved| {
            (
                saved.client_id.as_str(),
                saved.client_secret.as_str(),
                saved.redirect_uri.as_str(),
            ) == (
                client_id.as_str(),
                client_secret.as_str(),
                redirect_uri.as_str(),
            )
        }) {
            if self.active.is_some() {
                self.status = "connected";
            } else if self
                .credentials
                .as_ref()
                .is_some_and(|saved| saved.token.is_some())
            {
                self.status = "offline";
            } else {
                self.status = "needsAuthorization";
            }
            return true;
        }
        let saved = Credentials {
            client_id,
            client_secret,
            redirect_uri,
            token: None,
        };
        if saved.save(&self.path).is_err() {
            self.status = "configError";
            return false;
        }
        self.disconnect();
        self.credentials = Some(saved);
        self.status = "needsAuthorization";
        self.command_error = false;
        true
    }

    fn authorize(&mut self) {
        let Some(saved) = self.credentials.as_mut() else {
            return;
        };
        let Ok(mut rpc) = Rpc::connect(&saved.client_id) else {
            self.status = "discordUnavailable";
            return;
        };
        let args = json!({"client_id":saved.client_id, "scopes":SCOPES});
        match rpc.command("AUTHORIZE", args, None, Duration::from_secs(120)) {
            Ok(data) => {
                let Some(code) = data["code"].as_str() else {
                    self.status = "permissionDenied";
                    return;
                };
                match saved.exchange_code(code) {
                    Ok(token) => {
                        saved.token = Some(token);
                        if saved.save(&self.path).is_err() {
                            self.status = "configError";
                            return;
                        }
                        self.authenticate(rpc, false);
                    }
                    Err(ExchangeFailure::Rejected) => self.status = "tokenRejected",
                    Err(ExchangeFailure::Unavailable) => self.status = "tokenUnavailable",
                }
            }
            Err(RpcError::Rejected) => self.status = "permissionDenied",
            Err(RpcError::Offline) => self.status = "discordUnavailable",
        }
    }

    fn refresh_token(&mut self) -> bool {
        let Some(saved) = self.credentials.as_mut() else {
            return false;
        };
        match saved.refresh() {
            Ok(token) => {
                saved.token = Some(token);
                if saved.save(&self.path).is_ok() {
                    return true;
                }
                self.status = "configError";
            }
            Err(ExchangeFailure::Rejected) => self.status = "needsAuthorization",
            Err(ExchangeFailure::Unavailable) => self.status = "offline",
        }
        false
    }

    fn authenticate(&mut self, mut rpc: Rpc, retry_token: bool) {
        let Some(token) = self
            .credentials
            .as_ref()
            .and_then(|saved| saved.token.as_ref())
        else {
            return;
        };
        let auth = rpc.command(
            "AUTHENTICATE",
            json!({"access_token": token.access_token}),
            None,
            COMMAND_TIMEOUT,
        );
        match auth {
            Ok(data) => {
                if !data["scopes"].as_array().is_some_and(|actual| {
                    SCOPES
                        .iter()
                        .all(|needed| actual.iter().any(|scope| scope.as_str() == Some(needed)))
                }) {
                    self.status = "permissionDenied";
                    return;
                }
                match Connection::open(rpc, text(&data["user"], "id"), self.path.parent().unwrap())
                {
                    Ok(connection) => {
                        self.active = Some(connection);
                        self.status = "connected";
                        self.command_error = false;
                    }
                    Err(RpcError::Offline) => self.disconnect(),
                    Err(RpcError::Rejected) => self.status = "permissionDenied",
                }
            }
            Err(RpcError::Rejected) if retry_token => {
                if self.refresh_token() {
                    self.authenticate(rpc, false);
                }
            }
            Err(RpcError::Rejected) => self.status = "needsAuthorization",
            Err(RpcError::Offline) => self.disconnect(),
        }
    }

    fn disconnect(&mut self) {
        if let Some(mut connection) = self.active.take() {
            let _ = connection.release_talk();
        }
        self.soundboard.reset();
        self.pending_sounds = false;
        self.command_error = false;
        self.status = "offline";
        self.retry_at = Instant::now() + RETRY;
    }
}

struct Connection {
    rpc: Rpc,
    voice: Voice,
    channels: Channels,
    pending_channels: bool,
    subscribed: Option<String>,
    next_settings: Instant,
    next_channel: Instant,
    selection: Option<(Option<String>, Instant)>,
    voice_transport: Option<String>,
    talk: Option<TalkLease>,
}

struct TalkLease {
    owner: u64,
    expires: Instant,
    native: bool,
}

impl Connection {
    fn open(mut rpc: Rpc, own_user_id: Option<String>, directory: &Path) -> Result<Self, RpcError> {
        for event in GLOBAL_EVENTS {
            rpc.command("SUBSCRIBE", json!({}), Some(event), COMMAND_TIMEOUT)?;
        }
        let mut connection = Self {
            rpc,
            channels: Channels::open(directory, own_user_id.as_deref()),
            pending_channels: false,
            voice: Voice::for_user(own_user_id),
            subscribed: None,
            next_settings: Instant::now(),
            next_channel: Instant::now(),
            selection: None,
            voice_transport: None,
            talk: None,
        };
        connection.refresh_settings()?;
        connection.refresh_channel()?;
        Ok(connection)
    }

    fn update(&mut self) -> Result<(), RpcError> {
        if self
            .talk
            .as_ref()
            .is_some_and(|talk| Instant::now() >= talk.expires)
        {
            self.release_talk()?;
        }
        let events = self.rpc.events()?;
        let channel_change = events
            .iter()
            .rev()
            .find(|event| event["evt"] == "VOICE_CHANNEL_SELECT");
        if let Some(event) = channel_change {
            self.release_talk()?;
            self.select(
                text(&event["data"], "channel_id"),
                text(&event["data"], "guild_id"),
            );
        }
        let changed = channel_change.is_some();
        let mut reconcile = false;
        for event in events {
            let data = &event["data"];
            match event["evt"].as_str() {
                Some("VOICE_SETTINGS_UPDATE") => self.voice.update_settings(data),
                Some("VOICE_CONNECTION_STATUS") => {
                    let transport = text(data, "state");
                    if transport != self.voice_transport {
                        self.release_talk()?;
                        self.voice_transport = transport;
                        reconcile = true;
                    }
                    self.voice.connection(data);
                }
                // Some Discord participant events omit channel_id. An old
                // subscription's event may arrive during a channel change.
                Some("VOICE_STATE_CREATE" | "VOICE_STATE_UPDATE" | "VOICE_STATE_DELETE") => {
                    reconcile = true
                }
                Some("SPEAKING_START") if !changed => self.voice.speaking_event(true, data),
                Some("SPEAKING_STOP") if !changed => self.voice.speaking_event(false, data),
                _ => {}
            }
        }
        if reconcile || Instant::now() >= self.next_channel {
            self.refresh_channel()?;
        }
        if Instant::now() >= self.next_settings {
            self.refresh_settings()?;
        }
        Ok(())
    }

    fn select(&mut self, channel: Option<String>, guild: Option<String>) {
        let now = Instant::now();
        self.voice.reset_channel(channel.clone(), guild);
        self.selection = Some((channel, now + SELECTION_GRACE));
        self.next_channel = now;
    }

    fn accept_channel(&mut self, snapshot: &Value) -> bool {
        if let Some((expected, deadline)) = &self.selection
            && Instant::now() < *deadline
            && snapshot["id"].as_str() != expected.as_deref()
        {
            self.next_channel = Instant::now() + TRANSITION_RECHECK;
            return false;
        }
        if snapshot["id"].as_str() != self.voice.channel.as_deref() {
            let _ = self.release_talk();
        }
        self.selection = None;
        self.voice.snapshot(snapshot);
        self.channels.observe(
            self.voice
                .channel
                .as_deref()
                .filter(|_| self.voice.guild.is_some()),
        );
        true
    }

    fn refresh_settings(&mut self) -> Result<(), RpcError> {
        let settings = self
            .rpc
            .command("GET_VOICE_SETTINGS", json!({}), None, COMMAND_TIMEOUT)?;
        self.voice.update_settings(&settings);
        self.next_settings = Instant::now() + RESYNC;
        Ok(())
    }

    fn refresh_channel(&mut self) -> Result<(), RpcError> {
        self.next_channel = Instant::now() + CHANNEL_RECHECK;
        let channel = self.rpc.command(
            "GET_SELECTED_VOICE_CHANNEL",
            json!({}),
            None,
            COMMAND_TIMEOUT,
        )?;
        if !self.accept_channel(&channel) {
            return Ok(());
        }
        if self.subscribed != self.voice.channel {
            if let Some(id) = self.subscribed.take() {
                for event in CHANNEL_EVENTS {
                    let result = self.rpc.command(
                        "UNSUBSCRIBE",
                        json!({"channel_id": id}),
                        Some(event),
                        COMMAND_TIMEOUT,
                    );
                    if matches!(result, Err(RpcError::Offline)) {
                        return Err(RpcError::Offline);
                    }
                }
            }
            if let Some(id) = self.voice.channel.clone() {
                for event in CHANNEL_EVENTS {
                    self.rpc.command(
                        "SUBSCRIBE",
                        json!({"channel_id": id}),
                        Some(event),
                        COMMAND_TIMEOUT,
                    )?;
                }
                self.subscribed = Some(id);
                // Reconcile changes that happened while the channel subscriptions were registered.
                let channel = self.rpc.command(
                    "GET_SELECTED_VOICE_CHANNEL",
                    json!({}),
                    None,
                    COMMAND_TIMEOUT,
                )?;
                if !self.accept_channel(&channel) {
                    return Ok(());
                }
            }
        }
        if self.voice.guild_name.is_none()
            && let Some(guild) = &self.voice.guild
        {
            match self.rpc.command(
                "GET_GUILD",
                json!({"guild_id":guild}),
                None,
                COMMAND_TIMEOUT,
            ) {
                Ok(data) => self.voice.guild_name = text(&data, "name"),
                Err(RpcError::Offline) => return Err(RpcError::Offline),
                Err(RpcError::Rejected) => {}
            }
        }
        if self.subscribed != self.voice.channel {
            self.next_channel = Instant::now();
        }
        Ok(())
    }

    fn apply(&mut self, action: Action) -> Result<(), RpcError> {
        let (name, args) = match action {
            Action::PushToTalk { owner, channel } => {
                return self.push_to_talk(owner, channel.as_deref());
            }
            Action::Microphone(value) => {
                self.release_talk()?;
                ("SET_VOICE_SETTINGS", json!({"mute":value}))
            }
            Action::Headphones(value) => {
                self.release_talk()?;
                ("SET_VOICE_SETTINGS", json!({"deaf":value}))
            }
            Action::InputVolume(volume) if volume.is_finite() => (
                "SET_VOICE_SETTINGS",
                json!({"input":{"volume":volume.clamp(0.0,100.0)}}),
            ),
            Action::OutputVolume(volume) if volume.is_finite() => (
                "SET_VOICE_SETTINGS",
                json!({"output":{"volume":output_percent_to_gain(volume)}}),
            ),
            Action::Leave(channel) if self.voice.channel.as_ref() == Some(&channel) => {
                self.release_talk()?;
                ("SELECT_VOICE_CHANNEL", json!({"channel_id":null}))
            }
            Action::JoinChannel { channel, from } => {
                if self.voice.channel.as_ref() == Some(&channel) {
                    return Ok(());
                }
                if self.voice.channel.is_some() && self.voice.channel != from {
                    return Err(RpcError::Rejected);
                }
                self.release_talk()?;
                let mut args = json!({"channel_id":channel, "navigate":true});
                if self.voice.channel.is_some() {
                    args["force"] = true.into();
                }
                ("SELECT_VOICE_CHANNEL", args)
            }
            Action::ShowChannel(channel) => ("SELECT_TEXT_CHANNEL", json!({"channel_id":channel})),
            Action::ParticipantVolume { user_id, volume }
                if self.voice.can_adjust_volume(&user_id) =>
            {
                (
                    "SET_USER_VOICE_SETTINGS",
                    json!({"user_id":user_id, "volume":volume.min(200)}),
                )
            }
            _ => return Err(RpcError::Rejected),
        };
        let response = self.rpc.command(name, args, None, COMMAND_TIMEOUT)?;
        match name {
            "SET_VOICE_SETTINGS" => self.voice.update_settings(&response),
            "SELECT_VOICE_CHANNEL" => {
                self.select(text(&response, "id"), text(&response, "guild_id"))
            }
            _ => {}
        }
        self.next_channel = Instant::now();
        Ok(())
    }

    fn push_to_talk(&mut self, owner: u64, channel: Option<&str>) -> Result<(), RpcError> {
        if self
            .talk
            .as_ref()
            .is_some_and(|talk| Instant::now() >= talk.expires)
        {
            self.release_talk()?;
        }
        let Some(channel) = channel else {
            if self.talk.as_ref().is_some_and(|talk| talk.owner == owner) {
                self.release_talk()?;
            }
            return Ok(());
        };
        if self.voice.channel.as_deref() != Some(channel) {
            return Err(RpcError::Rejected);
        }
        if let Some(talk) = &mut self.talk {
            if talk.owner != owner {
                return Err(RpcError::Rejected);
            }
            talk.expires = Instant::now() + TALK_LEASE;
            return Ok(());
        }
        let native = self.voice.ptt_mode().ok_or(RpcError::Rejected)?;
        // Record the lease before sending in case Discord acts but the reply is lost.
        self.talk = Some(TalkLease {
            owner,
            expires: Instant::now() + TALK_LEASE,
            native,
        });
        let result = self.set_talk(native, true);
        if matches!(result, Err(RpcError::Rejected)) {
            self.talk = None;
        }
        result
    }

    fn release_talk(&mut self) -> Result<(), RpcError> {
        if let Some(talk) = &self.talk {
            self.set_talk(talk.native, false)?;
            self.talk = None;
        }
        Ok(())
    }

    fn set_talk(&mut self, native: bool, active: bool) -> Result<(), RpcError> {
        if native {
            self.rpc
                .command("PUSH_TO_TALK", json!({"active":active}), None, TALK_TIMEOUT)?;
        } else {
            let settings = self.rpc.command(
                "SET_VOICE_SETTINGS",
                json!({"mute":!active}),
                None,
                TALK_TIMEOUT,
            )?;
            self.voice.update_settings(&settings);
        }
        Ok(())
    }
}
