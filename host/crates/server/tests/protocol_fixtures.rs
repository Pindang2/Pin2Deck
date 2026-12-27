use pin2deck_server::protocol::{Layout, Message, PROTOCOL_VERSION};
use serde_json::{Value, from_str, from_value, json, to_string};

const LAYOUT: &str = include_str!("../../../../protocol/examples/layout.json");
const MESSAGES: &str = include_str!("../../../../protocol/examples/messages.json");

#[test]
fn layout_round_trips() {
    let expected: Value = from_str(LAYOUT).unwrap();
    let layout: Layout = from_value(expected.clone()).unwrap();
    let written: Value = from_str(&to_string(&layout).unwrap()).unwrap();
    assert_eq!(written, expected);
}

#[test]
fn layout_layer_metadata_round_trips() {
    let mut expected: Value = from_str(LAYOUT).unwrap();
    let widgets = expected["panels"][0]["widgets"].as_array_mut().unwrap();
    widgets[0]["layer"] = json!({"groupId": "voice", "hidden": true, "locked": true});
    widgets[1]["layer"] = json!({"groupId": "voice"});
    widgets.swap(0, 1);
    let layout: Layout = from_value(expected.clone()).unwrap();
    let written: Value = from_str(&to_string(&layout).unwrap()).unwrap();
    assert_eq!(written, expected);
}

#[test]
fn editable_theme_round_trips() {
    let mut expected: Value = from_str(LAYOUT).unwrap();
    expected["theme"] = json!({"seedColor": "#6750A4", "dark": false});
    let layout: Layout = from_value(expected.clone()).unwrap();
    let written: Value = from_str(&to_string(&layout).unwrap()).unwrap();
    assert_eq!(written, expected);
}

#[test]
fn audio_device_display_order_round_trips() {
    let mut expected: Value = from_str(LAYOUT).unwrap();
    expected["audioDevices"] = json!({
        "outputs": [
            {"id":"speakers", "systemName":"USB Speakers", "label":"Speakers"},
            {"id":"headphones", "systemName":"Headphones"}
        ],
        "inputs": [{"id":"microphone", "systemName":"USB Microphone", "label":"Mic"}]
    });
    let layout: Layout = from_value(expected.clone()).unwrap();
    let written: Value = from_str(&to_string(&layout).unwrap()).unwrap();
    assert_eq!(written, expected);
}

#[test]
fn messages_round_trip() {
    let messages: Vec<Value> = from_str(MESSAGES).unwrap();
    for expected in messages {
        let message: Message = from_value(expected.clone()).unwrap();
        assert_eq!(message.version, PROTOCOL_VERSION);
        let written: Value = from_str(&to_string(&message).unwrap()).unwrap();
        assert_eq!(written, expected);
    }
}
