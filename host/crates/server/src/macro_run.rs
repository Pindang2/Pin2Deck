use std::sync::Arc;
use std::sync::mpsc::{Receiver, TryRecvError};
use std::time::{Duration, Instant};

use pin2deck_actions::MacroStep;
use pin2deck_server::protocol::{Layout, Message, MessageBody, WidgetLayout};
use serde_json::{Value, json};

use crate::layout_store::LayoutStore;
use crate::listener::Features;
use crate::obs_service::ActionResult;

pub const FEATURE: &str = "widget.overrides";
const TIME_LIMIT: Duration = Duration::from_secs(90);
const STEP_LIMIT: Duration = Duration::from_secs(12);

pub struct Run {
    pub button: String,
    snapshot: Arc<str>,
    steps: std::vec::IntoIter<MacroStep>,
    number: usize,
    total: usize,
    started: Instant,
    pending: Option<(Instant, WaitFor)>,
}

enum WaitFor {
    Delay,
    Windows(Receiver<bool>),
    Obs(Receiver<ActionResult>),
}

pub enum Tick {
    Waiting,
    Step {
        progress: Value,
        change: Option<(String, Value)>,
    },
    Done(Value),
}

impl Run {
    pub fn start(button: String, steps: Vec<MacroStep>, snapshot: Arc<str>) -> Result<Self, Value> {
        let Some(layout) = read_layout(&snapshot) else {
            return Err(failed(0, "Could not read the saved layout."));
        };
        if !find_widget(&layout, &button).is_some_and(|item| {
            item.kind == "button"
                && item.layer.as_ref().and_then(|layer| layer.hidden) != Some(true)
        }) {
            return Err(failed(0, "Button not found in the saved layout."));
        }
        for (index, step) in steps.iter().enumerate() {
            if let Some((id, kind)) = step.widget_target() {
                let valid = id
                    .as_deref()
                    .and_then(|id| find_widget(&layout, id))
                    .is_some_and(|item| {
                        kind.map_or(matches!(item.kind.as_str(), "webView" | "image"), |kind| {
                            item.kind == kind
                        })
                    });
                if !valid {
                    return Err(failed(
                        index + 1,
                        "Reconnect the target widget and save the layout.",
                    ));
                }
            }
        }
        Ok(Self {
            button,
            snapshot,
            total: steps.len(),
            steps: steps.into_iter(),
            number: 0,
            started: Instant::now(),
            pending: None,
        })
    }

    pub fn tick(&mut self, snapshot: &Arc<str>, live: &Features, layouts: &LayoutStore) -> Tick {
        let now = Instant::now();
        if !Arc::ptr_eq(snapshot, &self.snapshot) {
            return Tick::Done(failed(
                self.number,
                "Macro stopped because the layout was saved.",
            ));
        }
        if now.duration_since(self.started) >= TIME_LIMIT {
            return Tick::Done(failed(self.number, "Macro timed out."));
        }
        if let Some((until, wait)) = &self.pending {
            let ready = match wait {
                WaitFor::Delay if now < *until => return Tick::Waiting,
                WaitFor::Delay => Ok(()),
                WaitFor::Windows(reply) => match reply.try_recv() {
                    Ok(true) => Ok(()),
                    Ok(false) | Err(TryRecvError::Disconnected) => {
                        Err("Could not run the Windows action.".into())
                    }
                    Err(TryRecvError::Empty) if now < *until => return Tick::Waiting,
                    Err(TryRecvError::Empty) => Err("Windows response timed out.".into()),
                },
                WaitFor::Obs(reply) => match reply.try_recv() {
                    Ok(result) => result,
                    Err(TryRecvError::Empty) if now < *until => return Tick::Waiting,
                    Err(_) => Err("No response from OBS.".into()),
                },
            };
            if let Err(error) = ready {
                return Tick::Done(failed(self.number, &error));
            }
            self.pending = None;
        }
        let Some(step) = self.steps.next() else {
            return Tick::Done(json!({"ok": true, "macro": true}));
        };
        self.number += 1;
        match self.step(step, now, live, layouts) {
            Ok(change) => Tick::Step {
                progress: json!({"running": true, "step": self.number, "total": self.total}),
                change,
            },
            Err(error) => Tick::Done(failed(self.number, error)),
        }
    }

    fn step(
        &mut self,
        step: MacroStep,
        now: Instant,
        live: &Features,
        layouts: &LayoutStore,
    ) -> Result<Option<(String, Value)>, &'static str> {
        self.pending = Some(match step {
            MacroStep::Windows { action } => (
                now + STEP_LIMIT,
                WaitFor::Windows(
                    layouts
                        .with_actions(None, |worker| worker.request_action(*action))
                        .flatten()
                        .ok_or("The Windows action queue is full.")?,
                ),
            ),
            MacroStep::Wait { milliseconds } => {
                (now + Duration::from_millis(milliseconds), WaitFor::Delay)
            }
            MacroStep::ObsScene {
                scene,
                collection,
                preview,
            } => (
                now + STEP_LIMIT,
                WaitFor::Obs(live.obs.select_scene(scene, collection, preview)?),
            ),
            MacroStep::WebUrl { widget_id, url } => {
                return Ok(Some(change(
                    widget_id,
                    json!({"type": "webUrl", "url": url}),
                )?));
            }
            MacroStep::ImageUrl { widget_id, url } => {
                return Ok(Some(change(
                    widget_id,
                    json!({"type": "imageUrl", "url": url}),
                )?));
            }
            MacroStep::ImageAsset { widget_id, hash } => {
                if layouts.asset(&hash).is_none() {
                    return Err("Image file not found on the host.");
                }
                return Ok(Some(change(
                    widget_id,
                    json!({"type": "imageAsset", "hash": hash}),
                )?));
            }
            MacroStep::ResetWidget { widget_id } => {
                return Ok(Some(change(widget_id, Value::Null)?));
            }
        });
        Ok(None)
    }
}

fn change(id: Option<String>, value: Value) -> Result<(String, Value), &'static str> {
    Ok((id.ok_or("Target widget not connected.")?, value))
}

fn read_layout(snapshot: &str) -> Option<Layout> {
    match serde_json::from_str::<Message>(snapshot).ok()?.body {
        MessageBody::LayoutSnapshot(layout) => Some(layout),
        _ => None,
    }
}

fn find_widget<'a>(layout: &'a Layout, id: &str) -> Option<&'a WidgetLayout> {
    let mut matches = layout
        .panels
        .iter()
        .flat_map(|panel| &panel.widgets)
        .filter(|widget| widget.id == id);
    let first = matches.next()?;
    matches.next().is_none().then_some(first)
}

pub fn failed(step: usize, error: &str) -> Value {
    json!({"ok": false, "macro": true, "step": step, "error": error})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_unlinked_or_incompatible_widget_stops_the_macro_before_the_first_step() {
        let bounds = json!({"x": 0, "y": 0, "width": 100, "height": 100});
        let layout: Arc<str> = json!({
            "version": 1, "type": "layout.snapshot",
            "payload": {"canvas": {"width": 100, "height": 100}, "panels": [{
                "id": "test", "title": "test", "widgets": [
                    {"id": "button", "type": "button", "bounds": bounds, "style": {}},
                    {"id": "image", "type": "image", "bounds": bounds, "style": {}}
                ]
            }]}
        })
        .to_string()
        .into();
        for widget_id in [None, Some("image".to_owned())] {
            let run = Run::start(
                "button".into(),
                vec![
                    MacroStep::Wait { milliseconds: 500 },
                    MacroStep::WebUrl {
                        widget_id,
                        url: "https://example.com/".into(),
                    },
                ],
                layout.clone(),
            );
            let Err(error) = run else {
                panic!("invalid target was accepted")
            };
            assert_eq!(error["step"], 2);
        }
    }
}
