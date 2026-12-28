#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]

mod admission;
mod audio_service;
mod devices;
mod discord_service;
#[cfg(windows)]
mod editor_launcher;
mod editor_service;
mod language;
mod layout_store;
mod listener;
mod live_feature;
mod macro_run;
mod media_service;
mod nano;
mod obs_action;
mod obs_client;
mod obs_credentials;
mod obs_service;
mod obs_state;
mod onboarding;
mod pairing;
#[cfg(windows)]
mod qr_window;
mod runtime;
#[cfg(windows)]
mod startup;
mod sysinfo_service;
#[cfg(windows)]
mod tray;

use std::error::Error;
use std::path::Path;
use std::sync::Arc;
#[cfg(windows)]
use std::thread;

use pairing::HostIdentity;
use runtime::{HostLog, acquire_instance_lock, data_directory};

fn main() -> Result<(), Box<dyn Error>> {
    #[cfg(windows)]
    if let Some(enabled) = std::env::args_os()
        .nth(1)
        .and_then(|argument| match argument.to_str() {
            Some("--enable-startup") => Some(true),
            Some("--disable-startup") => Some(false),
            _ => None,
        })
    {
        return startup::set(enabled).map_err(Into::into);
    }
    let directory = data_directory()?;
    let Some(_instance) = acquire_instance_lock(&directory)? else {
        #[cfg(windows)]
        if open_editor_requested() {
            editor_launcher::EditorLauncher::default().open()?;
        }
        return Ok(());
    };
    let log = Arc::new(HostLog::open(&directory)?);
    let result = run_host(&directory, Arc::clone(&log));
    match &result {
        Ok(()) => log.record("INFO", "Pin2Deck host stopped."),
        Err(error) => log.record(
            "ERROR",
            &crate::language::tr("Could not start host. {error}")
                .replace("{error}", &error.to_string()),
        ),
    }
    result
}

#[cfg(windows)]
fn open_editor_requested() -> bool {
    std::env::args_os().skip(1).any(|arg| arg == "--open-editor")
}

fn run_host(directory: &Path, log: Arc<HostLog>) -> Result<(), Box<dyn Error>> {
    #[cfg(windows)]
    let show_pairing = std::env::args_os().any(|argument| argument == "--pairing");
    let identity = Arc::new(HostIdentity::load_or_create(directory)?);
    let tls = Arc::new(identity.tls_config()?);
    let listener = listener::bind()?;
    let layouts = layout_store::LayoutStore::start(directory, Arc::clone(&log))?;
    let features = Arc::new(listener::Features {
        devices: devices::Devices::open(directory, &identity.fingerprint()?)?,
        sysinfo: sysinfo_service::SysinfoService::start(Arc::clone(&log))?,
        media: media_service::MediaService::start(Arc::clone(&log))?,
        audio: audio_service::AudioService::start(Arc::clone(&log))?,
        discord: discord_service::DiscordService::start(directory)?,
        obs: obs_service::ObsService::start()?,
        onboarding: onboarding::Onboarding::new(directory),
    });
    let discovery = identity
        .advertise()
        .map_err(|_| {
            log.record("WARN", "Could not register local network discovery.");
        })
        .ok();
    if identity.start_subnet_discovery().is_err() {
        log.record(
            "WARN",
            "Could not start secondary discovery on the same subnet.",
        );
    }
    log.record(
        "INFO",
        &language::tr("Pin2Deck host is waiting for secure connections on {}.")
            .replace("{}", &listener.local_addr()?.to_string()),
    );

    #[cfg(windows)]
    let result = {
        let listener_log = Arc::clone(&log);
        let listener_identity = Arc::clone(&identity);
        let devices = Arc::clone(&features.devices);
        let show_editor = open_editor_requested() || features.onboarding.required(&identity.host_id);
        thread::Builder::new()
            .name("pin2deck-websocket".into())
            .spawn(move || {
                listener::serve(
                    listener,
                    listener_log,
                    listener_identity,
                    tls,
                    layouts,
                    features,
                )
            })?;
        tray::run(
            directory,
            &log,
            &identity,
            &devices,
            show_editor,
            show_pairing,
        )
    };
    #[cfg(not(windows))]
    let result = {
        listener::serve(listener, log, identity, tls, layouts, features);
        Ok(())
    };
    if let Some(discovery) = discovery {
        let _ = discovery.shutdown();
    }
    result
}
