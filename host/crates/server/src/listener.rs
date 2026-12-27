use std::cell::Cell;
use std::collections::HashMap;
use std::error::Error;
use std::io;
use std::net::{IpAddr, Ipv6Addr, TcpListener};
use std::sync::Arc;
use std::sync::mpsc::{Receiver, TryRecvError};
use std::thread;
use std::time::{Duration, Instant};

use pin2deck_server::protocol::{
    ClientRole, Hello, HostHello, JsonObject, Message, MessageBody, PROTOCOL_VERSION,
};
use rustls::{ServerConfig, ServerConnection, StreamOwned};
use serde_json::{Value, json};
use socket2::{Domain, Protocol, Socket, Type};
use tungstenite::handshake::server::{Request, Response};
use tungstenite::protocol::WebSocketConfig;
use tungstenite::{Message as Frame, WebSocket, accept_hdr_with_config};

use crate::admission::{Admission, Connection, HandshakeStream, MAX_AUTHENTICATED};
use crate::audio_service::{self, AudioService};
use crate::devices::{Devices, DisplayMetrics};
use crate::discord_service::{self, DiscordService};
use crate::editor_service;
use crate::layout_store::{LayoutStore, ProfileIndex};
use crate::macro_run::{self, Run, Tick};
use crate::media_service::{self, MediaService};
use crate::nano::{DashboardPeer, NanoRelay, json_frame};
use crate::obs_service::{self, ObsService};
use crate::onboarding::Onboarding;
use crate::pairing::{HostIdentity, PORT};
use crate::runtime::HostLog;
use crate::sysinfo_service::{self, SysinfoService};

const PEER_TIMEOUT: Duration = Duration::from_secs(30);
const UPDATE_INTERVAL: Duration = Duration::from_millis(250);
pub(crate) type Peer = WebSocket<StreamOwned<ServerConnection, HandshakeStream>>;

pub struct Features {
    pub devices: Arc<Devices>,
    pub sysinfo: Arc<SysinfoService>,
    pub media: Arc<MediaService>,
    pub audio: Arc<AudioService>,
    pub discord: Arc<DiscordService>,
    pub obs: Arc<ObsService>,
    pub onboarding: Onboarding,
}

pub fn bind() -> io::Result<TcpListener> {
    let socket = Socket::new(Domain::IPV6, Type::STREAM, Some(Protocol::TCP))?;
    socket.set_only_v6(false)?;
    socket.bind(&std::net::SocketAddr::from((Ipv6Addr::UNSPECIFIED, PORT)).into())?;
    socket.listen(MAX_AUTHENTICATED as i32)?;
    Ok(socket.into())
}

pub fn serve(
    listener: TcpListener,
    log: Arc<HostLog>,
    identity: Arc<HostIdentity>,
    tls: Arc<ServerConfig>,
    layouts: Arc<LayoutStore>,
    features: Arc<Features>,
) {
    let admission = Arc::new(Admission::default());
    for stream in listener.incoming() {
        let stream = match stream {
            Ok(stream) => stream,
            Err(_) => {
                log.record("WARN", "Could not accept connection.");
                continue;
            }
        };
        let accepted = Instant::now();
        let Ok(address) = stream.peer_addr().map(|peer| peer.ip().to_canonical()) else {
            continue;
        };
        let Some(mut slot) = admission.accept(address) else {
            continue;
        };
        let connection_log = Arc::clone(&log);
        let identity = Arc::clone(&identity);
        let tls = Arc::clone(&tls);
        let layouts = Arc::clone(&layouts);
        let features = Arc::clone(&features);
        if thread::Builder::new()
            .name("pin2deck-connection".into())
            .spawn(move || {
                let stream = HandshakeStream::new(stream, accepted);
                if handle(
                    stream, address, &mut slot, identity, tls, &layouts, &features,
                )
                .is_err()
                {
                    connection_log.record(
                        "WARN",
                        &crate::language::tr("Connection failed ({address}).")
                            .replace("{address}", &address.to_string()),
                    );
                }
            })
            .is_err()
        {
            log.record("WARN", "Could not start the connection thread.");
        }
    }
}

struct TalkRelease<'a> {
    service: &'a DiscordService,
    owner: u64,
    armed: Cell<bool>,
}

impl TalkRelease<'_> {
    fn release(&self) {
        if self.armed.replace(false) {
            self.service.release_talk(self.owner);
        }
    }
}

impl Drop for TalkRelease<'_> {
    fn drop(&mut self) {
        self.release();
    }
}

fn read_message(peer: &mut Peer) -> Result<MessageBody, Box<dyn Error>> {
    let Frame::Text(text) = peer.read()? else {
        return Err("A JSON text message is required.".into());
    };
    decode_message(&text)
}

fn decode_message(text: &str) -> Result<MessageBody, Box<dyn Error>> {
    let message: Message = serde_json::from_str(text)?;
    if message.version != PROTOCOL_VERSION {
        return Err("A supported protocol version is required.".into());
    }
    Ok(message.body)
}

fn send_message(peer: &mut DashboardPeer, body: MessageBody) -> Result<(), Box<dyn Error>> {
    peer.send(json_frame(body)?)?;
    Ok(())
}

fn send_profiles(peer: &mut DashboardPeer, catalog: &ProfileIndex) -> Result<(), Box<dyn Error>> {
    send_message(
        peer,
        MessageBody::StateUpdate {
            feature: "editor.profiles".into(),
            changes: JsonObject::from_iter([("catalog".into(), json!(catalog))]),
        },
    )
}

fn handle(
    stream: HandshakeStream,
    address: IpAddr,
    slot: &mut Connection,
    identity: Arc<HostIdentity>,
    tls: Arc<ServerConfig>,
    layouts: &LayoutStore,
    live: &Features,
) -> Result<(), Box<dyn Error>> {
    let loopback = address.is_loopback();
    let config = WebSocketConfig::default()
        .read_buffer_size(4096)
        .max_message_size(Some(4096))
        .max_frame_size(Some(4096));
    let stream = StreamOwned::new(ServerConnection::new(tls)?, stream);
    let verify = |request: &Request, response: Response| {
        if request
            .headers()
            .contains_key(tungstenite::http::header::ORIGIN)
        {
            Err(tungstenite::http::Response::builder()
                .status(403)
                .body(None)
                .expect("valid response"))
        } else {
            Ok(response)
        }
    };
    let mut peer = accept_hdr_with_config(stream, verify, Some(config))
        .map_err(|_| "Could not open a secure WebSocket.")?;

    let MessageBody::Hello(Hello::Client(client)) = read_message(&mut peer)? else {
        return Err("Client hello required.".into());
    };
    let editor = matches!(client.role, ClientRole::Editor);
    let nano = matches!(client.role, ClientRole::Nano);
    if editor && !loopback {
        return Err("The editor can only connect from the host PC.".into());
    }
    peer.send(json_frame(MessageBody::Hello(Hello::Host(HostHello {
        host_id: identity.host_id.clone(),
    })))?)?;
    let MessageBody::Auth { auth_key } = read_message(&mut peer)? else {
        return Err("Authentication message required.".into());
    };
    if editor && !identity.matches_key(&auth_key) {
        return Err("Invalid authentication key.".into());
    }
    let (device, mobile_key) = if editor {
        slot.authenticate()?;
        peer.set_config(|config| {
            config.max_message_size = Some(2 * 1024 * 1024);
            config.max_frame_size = config.max_message_size;
        });
        (None, None)
    } else {
        let name = client
            .device_name
            .as_deref()
            .ok_or("An updated phone app is required.")?;
        let (device, key) =
            live.devices
                .connect_verified(&auth_key, name, address, nano, || slot.authenticate())?;
        (Some(device), key)
    };
    peer.send(json_frame(MessageBody::AuthOk { mobile_key })?)?;
    peer.get_mut().sock.finish(UPDATE_INTERVAL)?;
    let renderer = if nano {
        match NanoRelay::start(&peer) {
            Ok(renderer) => Some(renderer),
            Err(_) => {
                peer.send(json_frame(MessageBody::StateUpdate {
                    feature: "nano.status".into(),
                    changes: JsonObject::from_iter([(
                        "error".into(),
                        Value::String("Could not start the Nano renderer on Windows.".into()),
                    )]),
                })?)?;
                let _ = peer.close(None);
                return Ok(());
            }
        }
    } else {
        None
    };
    let mut peer = DashboardPeer::new(peer, renderer);
    if editor && live.onboarding.required(&identity.host_id) {
        send_message(
            &mut peer,
            MessageBody::StateUpdate {
                feature: "editor.onboarding".into(),
                changes: JsonObject::from_iter([("required".into(), Value::Bool(true))]),
            },
        )?;
    }
    let talk = device.as_ref().map(|device| TalkRelease {
        service: &live.discord,
        owner: device.owner(),
        armed: Cell::new(false),
    });

    let mut last_received = Instant::now();
    let (mut sent, mut profiles) = layouts.snapshot();
    let mut sent_language = None;
    let mut system: Option<sysinfo_service::Subscription> = None;
    let mut media_session: Option<media_service::Subscription> = None;
    let mut audio: Option<audio_service::Subscription> = None;
    let mut last_system = None;
    let mut last_media = None;
    let mut last_audio = None;
    let mut discord_view = false;
    let mut discord_settings = false;
    let mut discord_soundboard: Option<discord_service::SoundboardQuery> = None;
    let mut last_discord = None;
    let mut last_discord_settings = None;
    let mut last_soundboard = None;
    let mut obs = None;
    let mut obs_preview = None;
    let mut last_obs = None;
    let mut last_obs_preview = None;
    let mut obs_actions = Vec::<(String, Receiver<obs_service::ActionResult>)>::new();
    let mut actions = HashMap::<String, Receiver<bool>>::new();
    let mut running_macro: Option<Run> = None;
    let mut supports_macros = false;
    let mut last_viewports = Vec::new();
    let mut next_viewport_check = Instant::now();
    if editor {
        send_profiles(&mut peer, &profiles)?;
    }
    peer.send(Frame::text(sent.as_ref()))?;
    if !editor
        && let Ok(name) = std::env::var("COMPUTERNAME")
        && !name.is_empty()
    {
        send_message(
            &mut peer,
            MessageBody::StateUpdate {
                feature: "host.info".into(),
                changes: JsonObject::from_iter([("name".into(), Value::String(name))]),
            },
        )?;
    }
    loop {
        if device.as_ref().is_some_and(|device| !device.allowed()) {
            let _ = peer.close();
            break;
        }
        if editor && Instant::now() >= next_viewport_check {
            next_viewport_check = Instant::now() + UPDATE_INTERVAL;
            let viewports = live.devices.preview_viewports();
            if viewports != last_viewports {
                send_message(
                    &mut peer,
                    MessageBody::StateUpdate {
                        feature: "editor.viewports".into(),
                        changes: JsonObject::from_iter([("displays".into(), json!(viewports))]),
                    },
                )?;
                last_viewports = viewports;
            }
        }
        let mut completed = Vec::new();
        actions.retain(|id, result| match result.try_recv() {
            Err(TryRecvError::Empty) => true,
            outcome => {
                completed.push((id.clone(), outcome.unwrap_or(false)));
                false
            }
        });
        for (id, ok) in completed {
            send_action_result(&mut peer, id, ok)?;
        }
        let mut completed = Vec::new();
        obs_actions.retain(|(id, reply)| match reply.try_recv() {
            Err(TryRecvError::Empty) => true,
            outcome => {
                completed.push((
                    id.clone(),
                    outcome.unwrap_or_else(|_| Err("OBS connection changed.".into())),
                ));
                false
            }
        });
        for (id, outcome) in completed {
            send_obs_result(&mut peer, id, outcome)?;
        }
        if !editor {
            let language = layouts.display_language();
            if sent_language != Some(language) {
                send_message(
                    &mut peer,
                    MessageBody::StateUpdate {
                        feature: "profile.language".into(),
                        changes: JsonObject::from_iter([("tag".into(), json!(language))]),
                    },
                )?;
                sent_language = Some(language);
            }
        }
        let (current, catalog) = layouts.snapshot();
        if !Arc::ptr_eq(&catalog, &profiles) {
            if editor {
                send_profiles(&mut peer, &catalog)?;
            }
            profiles = catalog;
        }
        if !Arc::ptr_eq(&current, &sent) {
            peer.send(Frame::text(current.as_ref()))?;
            sent = current;
        }
        if let Some(run) = &mut running_macro {
            match run.tick(&sent, live, layouts) {
                Tick::Waiting => {}
                Tick::Step { progress, change } => {
                    if let Some((widget, value)) = change {
                        send_message(
                            &mut peer,
                            MessageBody::StateUpdate {
                                feature: macro_run::FEATURE.into(),
                                changes: JsonObject::from_iter([(widget, value)]),
                            },
                        )?;
                    }
                    send_button_state(&mut peer, run.button.clone(), progress)?;
                }
                Tick::Done(result) => {
                    send_button_state(&mut peer, run.button.clone(), result)?;
                    running_macro = None;
                    peer.set_read_timeout(UPDATE_INTERVAL)?;
                }
            }
        }
        push_state(
            &mut peer,
            sysinfo_service::FEATURE,
            &mut last_system,
            system
                .as_ref()
                .and_then(sysinfo_service::Subscription::latest),
        )?;
        push_state(
            &mut peer,
            media_service::FEATURE,
            &mut last_media,
            media_session
                .as_ref()
                .and_then(media_service::Subscription::latest),
        )?;
        push_state(
            &mut peer,
            audio_service::FEATURE,
            &mut last_audio,
            audio.as_ref().and_then(audio_service::Subscription::latest),
        )?;
        push_state(
            &mut peer,
            discord_service::FEATURE,
            &mut last_discord,
            discord_view.then(|| live.discord.dashboard()),
        )?;
        push_state(
            &mut peer,
            discord_service::SETTINGS,
            &mut last_discord_settings,
            discord_settings.then(|| live.discord.settings()),
        )?;
        push_state(
            &mut peer,
            obs_service::FEATURE,
            &mut last_obs,
            obs.as_ref().map(obs_service::Subscription::latest),
        )?;
        push_state(
            &mut peer,
            obs_service::PREVIEW,
            &mut last_obs_preview,
            obs_preview.as_ref().map(obs_service::Subscription::latest),
        )?;
        if let Some(query) = &discord_soundboard {
            let catalog = live.discord.soundboard();
            if query.is_legacy() {
                push_state(
                    &mut peer,
                    discord_service::FEATURE,
                    &mut last_soundboard,
                    Some(catalog),
                )?;
            } else if last_soundboard
                .as_ref()
                .is_none_or(|last| !Arc::ptr_eq(last, &catalog))
            {
                send_message(
                    &mut peer,
                    MessageBody::StateUpdate {
                        feature: discord_service::FEATURE.into(),
                        changes: query.response(&catalog),
                    },
                )?;
                last_soundboard = Some(catalog);
            }
        }
        match peer.read(device.as_ref()) {
            Ok(frame) => {
                if device.as_ref().is_some_and(|device| !device.allowed()) {
                    let _ = peer.close();
                    break;
                }
                last_received = Instant::now();
                if let Frame::Text(text) = frame {
                    match decode_message(&text)? {
                        MessageBody::AssetGet { hash } => {
                            let data = layouts
                                .asset(&hash)
                                .or_else(|| live.media.asset(&hash))
                                .or_else(|| live.audio.asset(&hash))
                                .or_else(|| {
                                    obs_preview.as_ref().and_then(|_| live.obs.asset(&hash))
                                });
                            send_message(&mut peer, MessageBody::AssetData { hash, data })?;
                        }
                        MessageBody::StateSubscribe { features } => {
                            let wants = |name: &str| features.iter().any(|feature| feature == name);
                            supports_macros = !editor && wants(macro_run::FEATURE);
                            set_subscription(
                                &mut obs,
                                &mut last_obs,
                                wants(obs_service::FEATURE),
                                || live.obs.subscribe(false),
                            );
                            set_subscription(
                                &mut obs_preview,
                                &mut last_obs_preview,
                                wants(obs_service::PREVIEW),
                                || live.obs.subscribe(true),
                            );
                            set_subscription(
                                &mut system,
                                &mut last_system,
                                wants(sysinfo_service::FEATURE),
                                || live.sysinfo.subscribe(),
                            );
                            set_subscription(
                                &mut media_session,
                                &mut last_media,
                                wants(media_service::FEATURE),
                                || live.media.subscribe(),
                            );
                            set_subscription(
                                &mut audio,
                                &mut last_audio,
                                wants(audio_service::FEATURE),
                                || live.audio.subscribe(),
                            );
                            let discord_wanted = wants(discord_service::FEATURE);
                            if discord_view
                                && !discord_wanted
                                && let Some(talk) = &talk
                            {
                                talk.release();
                            }
                            discord_view = discord_wanted;
                            discord_settings = matches!(client.role, ClientRole::Editor)
                                && features
                                    .iter()
                                    .any(|feature| feature == discord_service::SETTINGS);
                            if !discord_view {
                                last_discord = None;
                                last_soundboard = None;
                                discord_soundboard = None;
                            }
                            if !discord_settings {
                                last_discord_settings = None;
                            }
                        }
                        MessageBody::Command { name, args } => {
                            if name == "device.viewport" {
                                if let Some(device) = &device
                                    && let (Some(width), Some(height)) = (
                                        args.get("width").and_then(Value::as_u64),
                                        args.get("height").and_then(Value::as_u64),
                                    )
                                {
                                    device.report_viewport(
                                        width,
                                        height,
                                        DisplayMetrics::from_report(&args),
                                    );
                                }
                                continue;
                            }
                            if editor && name.starts_with("editor.") {
                                if let Some(changes) =
                                    editor_service::command(&name, &args, &identity, layouts, live)
                                {
                                    send_message(
                                        &mut peer,
                                        MessageBody::StateUpdate {
                                            feature: name,
                                            changes,
                                        },
                                    )?;
                                }
                                continue;
                            }
                            if name == "action.run"
                                && !editor
                                && let Some(id) = args
                                    .get("buttonId")
                                    .and_then(Value::as_str)
                                    .filter(|id| pin2deck_actions::valid_id(id))
                                && !actions.contains_key(id)
                            {
                                let entry = (args.len() == 1)
                                    .then(|| {
                                        layouts.with_actions(Some(&profiles.active), |worker| {
                                            worker.registration(id)
                                        })
                                    })
                                    .flatten()
                                    .and_then(Result::ok)
                                    .flatten();
                                let action = match entry {
                                    Some(pin2deck_actions::Registration::Approved(action)) => {
                                        Some(action)
                                    }
                                    Some(pin2deck_actions::Registration::Pending { .. }) => {
                                        send_button_state(
                                            &mut peer,
                                            id.into(),
                                            macro_run::failed(
                                                0,
                                                "Approve the imported actions in the button macro in the Windows editor.",
                                            ),
                                        )?;
                                        continue;
                                    }
                                    None => None,
                                };
                                match action {
                                    Some(pin2deck_actions::Action::Macro { steps })
                                        if supports_macros =>
                                    {
                                        if let Some(run) = &running_macro {
                                            if run.button != id {
                                                send_button_state(
                                                    &mut peer,
                                                    id.into(),
                                                    macro_run::failed(
                                                        0,
                                                        "Another macro is running.",
                                                    ),
                                                )?;
                                            }
                                        } else {
                                            match Run::start(id.into(), steps, sent.clone()) {
                                                Ok(run) => {
                                                    peer.set_read_timeout(Duration::from_millis(
                                                        50,
                                                    ))?;
                                                    running_macro = Some(run);
                                                }
                                                Err(error) => {
                                                    send_button_state(&mut peer, id.into(), error)?
                                                }
                                            }
                                        }
                                    }
                                    Some(pin2deck_actions::Action::Macro { .. }) => {
                                        send_button_state(
                                            &mut peer,
                                            id.into(),
                                            macro_run::failed(0, "Update Pin2Deck on your phone."),
                                        )?
                                    }
                                    Some(action) => {
                                        if let Some(result) = layouts
                                            .with_actions(Some(&profiles.active), |worker| {
                                                worker.request_action(action)
                                            })
                                            .flatten()
                                        {
                                            actions.insert(id.to_owned(), result);
                                        } else {
                                            send_action_result(&mut peer, id.into(), false)?;
                                        }
                                    }
                                    None => send_action_result(&mut peer, id.into(), false)?,
                                }
                            }
                            if !editor {
                                if name == "obs.run"
                                    && obs.is_some()
                                    && let Some(id) = args
                                        .get("widgetId")
                                        .and_then(Value::as_str)
                                        .filter(|id| !id.is_empty() && id.len() <= 512)
                                {
                                    let requested = if obs_actions.len() < 24 {
                                        live.obs.request(&sent, &args)
                                    } else {
                                        Err("OBS is processing the previous request.")
                                    };
                                    match requested {
                                        Ok((id, receiver)) => {
                                            obs_actions.push((id, receiver));
                                        }
                                        Err(error) => send_obs_result(
                                            &mut peer,
                                            id.to_owned(),
                                            Err(error.into()),
                                        )?,
                                    }
                                }
                                if let Some(media) = &media_session {
                                    media.media_command(&name, &args);
                                }
                                if let Some(audio) = &audio {
                                    audio.audio_command(&name, &args);
                                }
                                if discord_view && let Some(talk) = &talk {
                                    if name == "discord.trigger" {
                                        live.discord.trigger(&sent, &args);
                                        continue;
                                    }
                                    if name == "discord.sounds" {
                                        discord_soundboard =
                                            Some(discord_service::SoundboardQuery::new(&args));
                                        last_soundboard = None;
                                    }
                                    if name == "discord.pushToTalk"
                                        && let Some(held) =
                                            args.get("held").and_then(Value::as_bool)
                                    {
                                        talk.armed.set(held);
                                    }
                                    live.discord.voice_command(talk.owner, &name, &args);
                                }
                            }
                            if editor {
                                live.discord.settings_command(&name, &args);
                            }
                        }
                        _ => break,
                    }
                } else if peer.flush().is_err() || !peer.can_read() {
                    break;
                }
            }
            Err(tungstenite::Error::Io(error))
                if matches!(
                    error.kind(),
                    io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock
                ) && last_received.elapsed() < PEER_TIMEOUT => {}
            _ => break,
        }
    }
    Ok(())
}

fn send_action_result(
    peer: &mut DashboardPeer,
    id: String,
    ok: bool,
) -> Result<(), Box<dyn Error>> {
    send_button_state(peer, id, json!({"ok": ok}))
}

fn send_button_state(
    peer: &mut DashboardPeer,
    id: String,
    state: Value,
) -> Result<(), Box<dyn Error>> {
    send_message(
        peer,
        MessageBody::StateUpdate {
            feature: "actions".into(),
            changes: JsonObject::from_iter([(id, state)]),
        },
    )
}

fn send_obs_result(
    peer: &mut DashboardPeer,
    id: String,
    result: obs_service::ActionResult,
) -> Result<(), Box<dyn Error>> {
    send_message(
        peer,
        MessageBody::StateUpdate {
            feature: obs_service::RESULT.into(),
            changes: JsonObject::from_iter([(
                id,
                json!({"ok": result.is_ok(), "error": result.err()}),
            )]),
        },
    )
}

fn set_subscription<T>(
    subscription: &mut Option<T>,
    last: &mut Option<Arc<JsonObject>>,
    wanted: bool,
    subscribe: impl FnOnce() -> T,
) {
    if !wanted {
        *subscription = None;
        *last = None;
    } else if subscription.is_none() {
        *subscription = Some(subscribe());
    }
}

fn push_state(
    peer: &mut DashboardPeer,
    feature: &str,
    previous: &mut Option<Arc<JsonObject>>,
    latest: Option<Arc<JsonObject>>,
) -> Result<(), Box<dyn Error>> {
    if let Some(latest) = latest
        && !previous
            .as_ref()
            .is_some_and(|current| Arc::ptr_eq(current, &latest))
    {
        let changes = state_changes(previous.as_deref(), &latest);
        if !changes.is_empty() {
            send_message(
                peer,
                MessageBody::StateUpdate {
                    feature: feature.into(),
                    changes,
                },
            )?;
        }
        *previous = Some(latest);
    }
    Ok(())
}

fn state_changes(previous: Option<&JsonObject>, current: &JsonObject) -> JsonObject {
    let mut changes = JsonObject::new();
    for (field, value) in current {
        if previous.and_then(|state| state.get(field)) != Some(value) {
            changes.insert(field.clone(), value.clone());
        }
    }
    if let Some(previous) = previous {
        for field in previous
            .keys()
            .filter(|field| !current.contains_key(*field))
        {
            changes.insert(field.clone(), serde_json::Value::Null);
        }
    }
    changes
}
