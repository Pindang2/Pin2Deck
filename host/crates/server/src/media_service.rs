use std::time::Duration;

use pin2deck_media::{Control, MediaRuntime, MediaSession};
use pin2deck_server::protocol::JsonObject;
use serde_json::Value;

use crate::live_feature::{Backend, FeatureUpdate, LiveFeature};

pub const FEATURE: &str = "media";
pub type MediaService = LiveFeature<MediaSession>;
pub type Subscription = crate::live_feature::Subscription<MediaSession>;

impl Backend for MediaSession {
    type Action = Control;
    type WorkerContext = Option<MediaRuntime>;
    const NAME: &str = FEATURE;
    const INTERVAL: Duration = Duration::from_millis(350);
    const OPEN_ERROR: &str = "Could not open Windows media sessions.";

    fn open(runtime: &mut Self::WorkerContext) -> Option<Self> {
        // The Windows bindings cache WinRT factories across subscriptions.
        // Keep their apartment alive when the last viewer leaves.
        if runtime.is_none() {
            *runtime = MediaRuntime::open();
        }
        Self::open(runtime.as_ref()?)
    }

    fn sample(&mut self) -> FeatureUpdate {
        let snapshot = self.update();
        (
            snapshot.fields,
            snapshot
                .artwork
                .into_iter()
                .map(|art| (art.hash, art.bytes))
                .collect(),
        )
    }

    fn unavailable() -> JsonObject {
        JsonObject::from_iter([("sessions".into(), Value::Array(Vec::new()))])
    }

    fn apply(&mut self, action: Control) {
        self.control(action);
    }
}

impl Subscription {
    pub fn media_command(&self, name: &str, args: &JsonObject) {
        let session = args.get("sessionId");
        let control = match (name, session.and_then(Value::as_u64)) {
            ("media.select", id) if id.is_some() || session.is_some_and(Value::is_null) => {
                Control::Select(id)
            }
            ("media.play", Some(id)) => Control::Play(id),
            ("media.pause", Some(id)) => Control::Pause(id),
            ("media.next", Some(id)) => Control::Next(id),
            ("media.previous", Some(id)) => Control::Previous(id),
            ("media.seek", Some(id)) => {
                let Some(ms) = args.get("positionMs").and_then(Value::as_i64) else {
                    return;
                };
                Control::Seek(id, ms)
            }
            _ => return,
        };
        self.queue(control);
    }
}
