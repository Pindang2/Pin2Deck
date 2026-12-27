use std::collections::HashMap;
use std::sync::OnceLock;

#[cfg(windows)]
fn system_tag() -> String {
    use windows_sys::Win32::Globalization::{GetUserDefaultUILanguage, LCIDToLocaleName};
    let mut buffer = [0u16; 85];
    // Use the display language even when regional formatting differs.
    let len = unsafe {
        LCIDToLocaleName(
            GetUserDefaultUILanguage().into(),
            buffer.as_mut_ptr(),
            buffer.len() as i32,
            0,
        )
    };
    if len <= 1 {
        return String::new();
    }
    String::from_utf16_lossy(&buffer[..len as usize - 1])
}

#[cfg(not(windows))]
fn system_tag() -> String {
    std::env::var("LANG").unwrap_or_default()
}

type Catalog = HashMap<String, String>;

fn catalogs() -> &'static HashMap<String, Catalog> {
    static ALL: OnceLock<HashMap<String, Catalog>> = OnceLock::new();
    ALL.get_or_init(|| {
        let mut all: HashMap<String, Catalog> =
            serde_json::from_str(include_str!("../assets/languages.json"))
                .expect("invalid bundled Pin2Deck translations");
        all.entry("en".into()).or_default();
        all
    })
}

fn resolved_tag(tag: &str) -> &'static str {
    let tag = tag.to_ascii_lowercase().replace('_', "-");
    let parts: Vec<_> = tag.split(['-', '.']).collect();
    let key = match parts[0] {
        "zh" if parts.contains(&"hans") => "zh-Hans",
        "zh" if parts
            .iter()
            .any(|p| matches!(*p, "hant" | "tw" | "hk" | "mo")) =>
        {
            "zh-Hant"
        }
        "zh" => "zh-Hans",
        "pt" => "pt-BR",
        "in" => "id",
        language => language,
    };
    catalogs().get_key_value(key).map_or("en", |(tag, _)| tag)
}

fn catalog(tag: &str) -> &'static Catalog {
    &catalogs()[resolved_tag(tag)]
}

pub fn editor_tag(directory: &std::path::Path) -> &'static str {
    std::fs::read_to_string(directory.join("editor-language"))
        .ok()
        .and_then(|tag| catalogs().get_key_value(tag.trim()))
        .map_or_else(|| resolved_tag(&system_tag()), |(tag, _)| tag)
}

#[cfg(windows)]
pub fn editor_catalog(directory: &std::path::Path) -> &'static Catalog {
    &catalogs()[editor_tag(directory)]
}

pub fn tr(english: &str) -> &str {
    static MESSAGES: OnceLock<&Catalog> = OnceLock::new();
    MESSAGES
        .get_or_init(|| catalog(&system_tag()))
        .get(english)
        .map(String::as_str)
        .unwrap_or(english)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn localized_tray_and_fallback() {
        assert_eq!(catalog("ko-KR")["Open Pin2Deck"], "Pin2Deck 열기");
        assert!(catalog("unknown").is_empty());
        assert_eq!(catalog("zh-TW"), catalog("zh-Hant"));
        assert_eq!(catalog("zh-Hans-HK"), catalog("zh-CN"));
        assert_eq!(catalog("pt-PT"), catalog("pt-BR"));
        assert_eq!(tr("unknown key"), "unknown key");
    }
}
