use std::collections::BTreeMap;

use pin2deck_server::protocol::{JsonObject, Layout};
use serde::Deserialize;
use serde_json::{Value, json};

use crate::devices::NanoStreamSettings;
use crate::layout_store::{LayoutStore, ProfileChange};
use crate::listener::Features;
use crate::pairing::HostIdentity;

pub fn command(
    name: &str,
    args: &JsonObject,
    identity: &HostIdentity,
    layouts: &LayoutStore,
    live: &Features,
) -> Option<JsonObject> {
    let mut response = JsonObject::new();
    let profile = args.get("profileId").and_then(Value::as_str);
    let id = args
        .get("buttonId")
        .and_then(Value::as_str)
        .filter(|id| pin2deck_actions::valid_id(id));
    let ok = match name {
        "editor.onboarding.complete" => live.onboarding.complete(&identity.host_id).is_ok(),
        #[cfg(windows)]
        "editor.identity.rotate" => {
            args.get("confirmed") == Some(&Value::Bool(true))
                && crate::runtime::data_directory()
                    .is_ok_and(|directory| identity.schedule_rotation(&directory).is_ok())
        }
        "editor.discord.status" => {
            response = live.discord.settings().as_ref().clone();
            true
        }
        "editor.discord.catalog" => live.discord.editor_catalog(args).is_some_and(|catalog| {
            response = catalog;
            true
        }),
        "editor.obs.status" => {
            response = live.obs.settings();
            true
        }
        "editor.obs.configure" => match live.obs.configure(args) {
            Ok(()) => {
                response = live.obs.settings();
                true
            }
            Err(error) => {
                response.insert("error".into(), error.into());
                false
            }
        },
        "editor.obs.catalog" => {
            response = live.obs.catalog();
            true
        }
        "editor.profiles.change" => profile.is_some_and(|expected| {
            args.get("change")
                .and_then(|value| ProfileChange::deserialize(value).ok())
                .is_some_and(|change| layouts.change_profile(expected, change).is_ok())
        }),
        "editor.layout.templates" => [("layout", false), ("portraitLayout", true)]
            .into_iter()
            .all(|(key, portrait)| {
                layouts.templates(portrait).is_ok_and(|layout| {
                    response.insert(key.into(), json!(layout));
                    true
                })
            }),
        "editor.layout.save" => args
            .get("layout")
            .and_then(|layout| Layout::deserialize(layout).ok())
            .is_some_and(|layout| layouts.save(profile, &layout).is_ok()),
        "editor.asset.put" => args
            .get("data")
            .and_then(Value::as_str)
            .is_some_and(|data| {
                layouts.save_asset(data).is_ok_and(|hash| {
                    response.insert("hash".into(), json!(hash));
                    true
                })
            }),
        "editor.action.get" => id.is_some_and(|id| {
            response.insert("buttonId".into(), json!(id));
            layouts
                .with_actions(profile, |worker| worker.registration(id))
                .is_some_and(|result| {
                    result.is_ok_and(|entry| {
                        response.insert(
                            "action".into(),
                            json!(entry.as_ref().map(pin2deck_actions::Registration::action)),
                        );
                        response.insert(
                            "approvalRequired".into(),
                            json!(matches!(
                                entry,
                                Some(pin2deck_actions::Registration::Pending { .. })
                            )),
                        );
                        true
                    })
                })
        }),
        "editor.action.save" | "editor.action.import" => id.is_some_and(|id| {
            response.insert("buttonId".into(), json!(id));
            args.get("action")
                .and_then(|action| Option::<pin2deck_actions::Action>::deserialize(action).ok())
                .is_some_and(|action| {
                    layouts
                        .with_actions(profile, |worker| {
                            worker
                                .configure_with_review(id, action, name == "editor.action.import")
                                .is_ok()
                        })
                        .unwrap_or(false)
                })
        }),
        "editor.action.approve" => id.is_some_and(|id| {
            args.get("action")
                .and_then(|action| pin2deck_actions::Action::deserialize(action).ok())
                .is_some_and(|action| {
                    layouts
                        .with_actions(profile, |worker| worker.approve(id, &action).is_ok())
                        .unwrap_or(false)
                })
        }),
        "editor.action.copy" => args
            .get("sourcesByCopy")
            .and_then(|copies| BTreeMap::<String, String>::deserialize(copies).ok())
            .is_some_and(|copies| {
                let targets = args.get("widgetCopies").map_or_else(
                    || Ok(BTreeMap::new()),
                    BTreeMap::<String, String>::deserialize,
                );
                targets.is_ok_and(|targets| {
                    layouts
                        .with_actions(profile, |worker| {
                            worker.copy_configurations(&copies, &targets).is_ok()
                        })
                        .unwrap_or(false)
                })
            }),
        "editor.devices.list" => {
            response.insert("devices".into(), live.devices.list());
            true
        }
        "editor.devices.nano.save" => args
            .get("id")
            .and_then(Value::as_str)
            .zip(
                args.get("settings")
                    .and_then(|value| NanoStreamSettings::deserialize(value).ok()),
            )
            .is_some_and(|(id, settings)| live.devices.update_nano_stream(id, settings).is_ok()),
        "editor.devices.revoke" => args
            .get("id")
            .and_then(Value::as_str)
            .is_some_and(|id| live.devices.revoke(id).is_ok()),
        #[cfg(windows)]
        "editor.devices.adb" => live
            .devices
            .invite()
            .ok()
            .and_then(|key| identity.qr_payload(&key).ok())
            .is_some_and(|payload| {
                response.insert("payload".into(), Value::String(payload));
                true
            }),
        "editor.devices.qr" => pairing_qr(identity, live).is_some_and(|rows| {
            response.insert("rows".into(), json!(rows));
            true
        }),
        _ => return None,
    };
    response.insert("ok".into(), Value::Bool(ok));
    if let Some(request) = args.get("requestId").and_then(Value::as_u64) {
        response.insert("requestId".into(), json!(request));
    }
    Some(response)
}

#[cfg(windows)]
fn pairing_qr(identity: &HostIdentity, live: &Features) -> Option<Vec<String>> {
    let key = live.devices.invite().ok()?;
    let payload = identity.qr_payload(&key).ok()?;
    let qr = qrcode::QrCode::new(payload.as_bytes()).ok()?;
    Some(
        qr.to_colors()
            .chunks(qr.width())
            .map(|row| {
                row.iter()
                    .map(|color| {
                        if *color == qrcode::Color::Dark {
                            '1'
                        } else {
                            '0'
                        }
                    })
                    .collect()
            })
            .collect(),
    )
}

#[cfg(not(windows))]
fn pairing_qr(_: &HostIdentity, _: &Features) -> Option<Vec<String>> {
    None
}
