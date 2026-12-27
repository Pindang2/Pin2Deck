use serde::{Deserialize, Serialize};
use serde_json::{Map, Number, Value};

pub const PROTOCOL_VERSION: u32 = 1;
pub type JsonObject = Map<String, Value>;

#[derive(Serialize, Deserialize)]
pub struct Message {
    pub version: u32,
    #[serde(flatten)]
    pub body: MessageBody,
}

impl Message {
    pub fn new(body: MessageBody) -> Self {
        Self {
            version: PROTOCOL_VERSION,
            body,
        }
    }
}

#[derive(Serialize, Deserialize)]
#[serde(tag = "type", content = "payload")]
pub enum MessageBody {
    #[serde(rename = "hello")]
    Hello(Hello),
    #[serde(rename = "auth")]
    Auth {
        #[serde(rename = "authKey")]
        auth_key: String,
    },
    #[serde(rename = "auth.ok")]
    AuthOk {
        #[serde(rename = "mobileKey", default, skip_serializing_if = "Option::is_none")]
        mobile_key: Option<String>,
    },
    #[serde(rename = "layout.snapshot")]
    LayoutSnapshot(Layout),
    #[serde(rename = "state.subscribe")]
    StateSubscribe { features: Vec<String> },
    #[serde(rename = "state.update")]
    StateUpdate {
        feature: String,
        changes: JsonObject,
    },
    #[serde(rename = "command")]
    Command { name: String, args: JsonObject },
    #[serde(rename = "asset.get")]
    AssetGet { hash: String },
    #[serde(rename = "asset.data")]
    AssetData { hash: String, data: Option<String> },
}

#[derive(Serialize, Deserialize)]
#[serde(untagged)]
pub enum Hello {
    Client(ClientHello),
    Host(HostHello),
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ClientHello {
    pub role: ClientRole,
    #[serde(
        rename = "deviceName",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub device_name: Option<String>,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ClientRole {
    Mobile,
    Editor,
    Nano,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct HostHello {
    pub host_id: String,
}

#[derive(Serialize, Deserialize)]
pub struct Layout {
    pub canvas: CanvasSize,
    pub panels: Vec<Panel>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub theme: Option<LayoutTheme>,
    #[serde(rename = "audioDevices", skip_serializing_if = "Option::is_none")]
    pub audio_devices: Option<AudioDeviceLayout>,
}

#[derive(Serialize, Deserialize)]
pub struct AudioDeviceLayout {
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub outputs: Vec<AudioDevicePreference>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub inputs: Vec<AudioDevicePreference>,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AudioDevicePreference {
    pub id: String,
    pub system_name: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub label: Option<String>,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LayoutTheme {
    pub seed_color: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub dark: Option<bool>,
}

#[derive(Serialize, Deserialize)]
pub struct CanvasSize {
    pub width: Number,
    pub height: Number,
}

#[derive(Serialize, Deserialize)]
pub struct Panel {
    pub id: String,
    pub title: String,
    #[serde(rename = "customTitle", skip_serializing_if = "Option::is_none")]
    pub custom_title: Option<bool>,
    pub widgets: Vec<WidgetLayout>,
}

#[derive(Serialize, Deserialize)]
pub struct WidgetLayout {
    pub id: String,
    #[serde(rename = "type")]
    pub kind: String,
    pub bounds: Bounds,
    pub style: JsonObject,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub binding: Option<JsonObject>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub layer: Option<WidgetLayer>,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct WidgetLayer {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub group_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub hidden: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub locked: Option<bool>,
}

#[derive(Serialize, Deserialize)]
pub struct Bounds {
    pub x: Number,
    pub y: Number,
    pub width: Number,
    pub height: Number,
}
