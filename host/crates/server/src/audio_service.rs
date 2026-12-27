use std::time::Duration;

use pin2deck_audio::{Control, Mixer};
use pin2deck_server::protocol::JsonObject;
use serde_json::{Value, json};

use crate::live_feature::{Backend, FeatureUpdate, LiveFeature};

pub const FEATURE: &str = "audio";
pub type AudioService = LiveFeature<Mixer>;
pub type Subscription = crate::live_feature::Subscription<Mixer>;

impl Backend for Mixer {
    type Action = Control;
    type WorkerContext = ();
    const NAME: &str = FEATURE;
    const INTERVAL: Duration = Duration::from_millis(500);
    const OPEN_ERROR: &str = "Could not open the Windows audio mixer.";

    fn open(_: &mut Self::WorkerContext) -> Option<Self> {
        Self::open()
    }

    fn sample(&mut self) -> FeatureUpdate {
        let snapshot = self.sample();
        (snapshot.fields, snapshot.icons)
    }

    fn unavailable() -> JsonObject {
        JsonObject::from_iter([
            ("outputError".into(), json!(Self::OPEN_ERROR)),
            ("inputError".into(), json!(Self::OPEN_ERROR)),
        ])
    }

    fn apply(&mut self, action: Control) {
        self.control(action);
    }
}

impl Subscription {
    pub fn audio_command(&self, name: &str, args: &JsonObject) {
        let Some(id) = args.get("id").and_then(Value::as_str) else {
            return;
        };
        let id = id.to_owned();
        let control = match name {
            "audio.volume" => {
                let Some(volume) = args.get("volume").and_then(Value::as_f64) else {
                    return;
                };
                Control::Volume {
                    id,
                    volume: volume.clamp(0.0, 1.0) as f32,
                }
            }
            "audio.mute" => {
                let Some(muted) = args.get("muted").and_then(Value::as_bool) else {
                    return;
                };
                Control::Mute { id, muted }
            }
            "audio.output" => Control::Output { id },
            "audio.input" => Control::Input { id },
            _ => return,
        };
        self.queue(control);
    }
}
