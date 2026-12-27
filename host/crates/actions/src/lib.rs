//! 호스트에 등록한 사용자 버튼 동작 실행.

use std::collections::BTreeMap;
use std::fs::File;
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::sync::mpsc::{self, Receiver, SyncSender};
use std::thread;

use serde::{Deserialize, Serialize};

#[cfg(windows)]
mod windows;

const MAX_REGISTRY_SIZE: u64 = 1024 * 1024;

type ActionRegistry = BTreeMap<String, Registration>;

#[derive(Clone, PartialEq, Eq, Deserialize, Serialize)]
#[serde(tag = "type", rename_all = "camelCase", deny_unknown_fields)]
pub enum Action {
    Launch {
        path: PathBuf,
        #[serde(default)]
        args: Vec<String>,
    },
    Shortcut {
        keys: Vec<String>,
    },
    Open {
        target: String,
    },
    Macro {
        steps: Vec<MacroStep>,
    },
}

#[derive(Clone, PartialEq, Eq, Deserialize, Serialize)]
#[serde(
    tag = "type",
    rename_all = "camelCase",
    rename_all_fields = "camelCase",
    deny_unknown_fields
)]
pub enum MacroStep {
    Windows {
        action: Box<Action>,
    },
    Wait {
        milliseconds: u64,
    },
    WebUrl {
        widget_id: Option<String>,
        url: String,
    },
    ImageUrl {
        widget_id: Option<String>,
        url: String,
    },
    ImageAsset {
        widget_id: Option<String>,
        hash: String,
    },
    ResetWidget {
        widget_id: Option<String>,
    },
    ObsScene {
        scene: String,
        collection: String,
        preview: bool,
    },
}

#[derive(Clone, Deserialize, Serialize)]
#[serde(untagged)]
pub enum Registration {
    Pending { pending: Action },
    Approved(Action),
}

impl Registration {
    pub fn action(&self) -> &Action {
        match self {
            Self::Pending { pending } | Self::Approved(pending) => pending,
        }
    }
}

impl MacroStep {
    pub fn widget_target(&self) -> Option<(&Option<String>, Option<&'static str>)> {
        match self {
            Self::WebUrl { widget_id, .. } => Some((widget_id, Some("webView"))),
            Self::ImageUrl { widget_id, .. } | Self::ImageAsset { widget_id, .. } => {
                Some((widget_id, Some("image")))
            }
            Self::ResetWidget { widget_id } => Some((widget_id, None)),
            _ => None,
        }
    }

    fn remap(&mut self, targets: &BTreeMap<String, String>) {
        let slot = match self {
            Self::WebUrl { widget_id, .. }
            | Self::ImageUrl { widget_id, .. }
            | Self::ImageAsset { widget_id, .. }
            | Self::ResetWidget { widget_id } => widget_id,
            _ => return,
        };
        if let Some(new) = slot.as_ref().and_then(|old| targets.get(old)) {
            *slot = Some(new.clone());
        }
    }
}

impl Action {
    fn valid(&self) -> bool {
        let Self::Macro { steps } = self else {
            return true;
        };
        let mut waiting = 0;
        !steps.is_empty()
            && steps.len() <= 32
            && steps.iter().all(|step| {
                if let Some((id, _)) = step.widget_target()
                    && id.as_ref().is_some_and(|id| !valid_target(id))
                {
                    return false;
                }
                match step {
                    MacroStep::Windows { action } => !matches!(**action, Self::Macro { .. }),
                    MacroStep::Wait { milliseconds } => {
                        waiting += milliseconds.min(&60_001);
                        *milliseconds > 0 && *milliseconds <= 30_000 && waiting <= 60_000
                    }
                    MacroStep::WebUrl { url, .. } | MacroStep::ImageUrl { url, .. } => web_url(url),
                    MacroStep::ImageAsset { hash, .. } => {
                        hash.len() == 64
                            && hash
                                .bytes()
                                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
                    }
                    MacroStep::ObsScene {
                        scene, collection, ..
                    } => [scene, collection]
                        .iter()
                        .all(|s| !s.is_empty() && s.len() <= 512),
                    MacroStep::ResetWidget { .. } => true,
                }
            })
    }
}

fn web_url(address: &str) -> bool {
    address.len() <= 2048
        && url::Url::parse(address).is_ok_and(|address| {
            matches!(address.scheme(), "http" | "https")
                && address.has_host()
                && address.username().is_empty()
                && address.password().is_none()
        })
}

struct Request {
    action: Action,
    reply: mpsc::Sender<bool>,
}

pub struct ActionWorker {
    sender: SyncSender<Request>,
    path: PathBuf,
    write_lock: Mutex<()>,
}

impl ActionWorker {
    pub fn start(directory: &Path) -> io::Result<Self> {
        let path = directory.join("actions.json");
        let (sender, receiver) = mpsc::sync_channel::<Request>(8);
        thread::Builder::new()
            .name("pin2deck-actions".into())
            .spawn(move || {
                for request in receiver {
                    let successful = execute(request.action);
                    let _ = request.reply.send(successful);
                }
            })?;
        Ok(Self {
            sender,
            path,
            write_lock: Mutex::new(()),
        })
    }

    pub fn request_action(&self, action: Action) -> Option<Receiver<bool>> {
        if matches!(action, Action::Macro { .. }) {
            return None;
        }
        let (reply, receiver) = mpsc::channel();
        self.sender.try_send(Request { action, reply }).ok()?;
        Some(receiver)
    }

    pub fn configuration(&self, id: &str) -> io::Result<Option<Action>> {
        Ok(self.registration(id)?.and_then(|entry| match entry {
            Registration::Approved(action) => Some(action),
            Registration::Pending { .. } => None,
        }))
    }

    pub fn registration(&self, id: &str) -> io::Result<Option<Registration>> {
        Ok(read_registry(&self.path)?
            .remove(id)
            .filter(|entry| entry.action().valid()))
    }

    /// Copy only buttons on the saved panels, retaining pending approvals.
    pub fn copy_buttons_from(&self, source: &Self, ids: &[&str]) -> io::Result<()> {
        let mut registry = read_registry(&source.path)?;
        registry.retain(|id, _| ids.contains(&id.as_str()));
        self.write_registry(&registry)
    }

    pub fn configure(&self, id: &str, action: Option<Action>) -> io::Result<()> {
        self.configure_with_review(id, action, false)
    }

    pub fn configure_with_review(
        &self,
        id: &str,
        action: Option<Action>,
        requires_review: bool,
    ) -> io::Result<()> {
        let invalid = || io::Error::from(io::ErrorKind::InvalidInput);
        if !valid_id(id) || action.as_ref().is_some_and(|action| !action.valid()) {
            return Err(invalid());
        }
        let _lock = self.write_lock.lock().unwrap();
        let mut registry = read_registry(&self.path)?;
        if requires_review && (action.is_none() || registry.contains_key(id)) {
            return Err(invalid());
        }
        if let Some(action) = action {
            let entry = if requires_review
                || matches!(registry.get(id), Some(Registration::Pending { .. }))
            {
                Registration::Pending { pending: action }
            } else {
                Registration::Approved(action)
            };
            registry.insert(id.to_owned(), entry);
        } else {
            registry.remove(id);
        }
        self.write_registry(&registry)
    }

    pub fn approve(&self, id: &str, reviewed: &Action) -> io::Result<()> {
        let _lock = self.write_lock.lock().unwrap();
        let mut registry = read_registry(&self.path)?;
        match registry.get_mut(id) {
            Some(entry @ Registration::Pending { .. })
                if entry.action() == reviewed && reviewed.valid() =>
            {
                *entry = Registration::Approved(reviewed.clone());
            }
            _ => return Err(io::Error::from(io::ErrorKind::PermissionDenied)),
        }
        self.write_registry(&registry)
    }

    pub fn copy_configurations(
        &self,
        sources_by_copy: &BTreeMap<String, String>,
        targets: &BTreeMap<String, String>,
    ) -> io::Result<()> {
        if sources_by_copy
            .iter()
            .any(|(copy, source)| !valid_id(copy) || !valid_id(source) || copy == source)
            || targets
                .iter()
                .any(|(source, copy)| !valid_target(source) || !valid_target(copy))
        {
            return Err(io::Error::from(io::ErrorKind::InvalidInput));
        }
        let _lock = self.write_lock.lock().unwrap();
        let mut registry = read_registry(&self.path)?;
        if sources_by_copy
            .keys()
            .any(|copy| registry.contains_key(copy))
        {
            return Err(io::Error::from(io::ErrorKind::AlreadyExists));
        }
        let copies: Vec<_> = sources_by_copy
            .iter()
            .filter_map(|(copy, source)| {
                registry.get(source).map(|entry| {
                    let mut entry = entry.clone();
                    let action = match &mut entry {
                        Registration::Pending { pending } | Registration::Approved(pending) => {
                            pending
                        }
                    };
                    if let Action::Macro { steps } = action {
                        for step in steps {
                            step.remap(targets);
                        }
                    }
                    (copy.clone(), entry)
                })
            })
            .collect();
        if copies.is_empty() {
            return Ok(());
        }
        registry.extend(copies);
        self.write_registry(&registry)
    }

    fn write_registry(&self, registry: &ActionRegistry) -> io::Result<()> {
        let invalid = || io::Error::from(io::ErrorKind::InvalidInput);
        let bytes = serde_json::to_vec_pretty(registry)?;
        if bytes.len() as u64 > MAX_REGISTRY_SIZE {
            return Err(invalid());
        }
        let directory = self.path.parent().ok_or_else(invalid)?;
        let mut file = tempfile::NamedTempFile::new_in(directory)?;
        file.write_all(&bytes)?;
        file.as_file().sync_all()?;
        file.persist(&self.path)?;
        Ok(())
    }
}

pub fn valid_id(id: &str) -> bool {
    (1..=64).contains(&id.len())
        && id
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'))
}

fn valid_target(id: &str) -> bool {
    !id.is_empty() && id.len() <= 512
}

fn read_registry(path: &Path) -> io::Result<ActionRegistry> {
    let mut bytes = Vec::new();
    let file = match File::open(path) {
        Ok(file) => file,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(ActionRegistry::new()),
        Err(error) => return Err(error),
    };
    file.take(MAX_REGISTRY_SIZE + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 > MAX_REGISTRY_SIZE {
        return Err(io::Error::from(io::ErrorKind::InvalidData));
    }
    Ok(serde_json::from_slice(
        bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes),
    )?)
}

#[cfg(windows)]
use windows::execute;

#[cfg(not(windows))]
fn execute(_: Action) -> bool {
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn imported_actions_and_their_copies_require_exact_approval() {
        let directory = tempfile::tempdir().unwrap();
        let worker = ActionWorker::start(directory.path()).unwrap();
        let original = Action::Launch {
            path: PathBuf::from("fixture.exe"),
            args: vec!["one".into()],
        };
        worker
            .configure_with_review("imported", Some(original.clone()), true)
            .unwrap();
        worker
            .copy_configurations(
                &BTreeMap::from([("copy".into(), "imported".into())]),
                &BTreeMap::new(),
            )
            .unwrap();
        assert!(worker.configuration("imported").unwrap().is_none());
        assert!(worker.configuration("copy").unwrap().is_none());
        let changed = Action::Shortcut {
            keys: vec!["F2".into()],
        };
        worker.configure("imported", Some(changed.clone())).unwrap();
        assert!(worker.approve("imported", &original).is_err());
        assert!(worker.configuration("imported").unwrap().is_none());
        worker.approve("imported", &changed).unwrap();
        assert!(worker.configuration("imported").unwrap() == Some(changed));
        assert!(worker.configuration("copy").unwrap().is_none());
    }

    #[test]
    fn copies_configurations_including_arguments_to_independent_ids() {
        let directory = tempfile::tempdir().unwrap();
        let worker = ActionWorker::start(directory.path()).unwrap();
        worker
            .configure(
                "launch",
                Some(Action::Launch {
                    path: PathBuf::from("example.exe"),
                    args: vec!["--example".into(), "with spaces".into()],
                }),
            )
            .unwrap();
        worker
            .configure(
                "shortcut",
                Some(Action::Shortcut {
                    keys: vec!["CTRL".into(), "F2".into()],
                }),
            )
            .unwrap();

        worker
            .copy_configurations(
                &BTreeMap::from([
                    ("launch-copy".into(), "launch".into()),
                    ("shortcut-copy".into(), "shortcut".into()),
                    ("empty-copy".into(), "empty".into()),
                ]),
                &BTreeMap::new(),
            )
            .unwrap();
        assert!(matches!(
            worker.configuration("launch-copy").unwrap(),
            Some(Action::Launch { path, args })
                if path == Path::new("example.exe") && args == ["--example", "with spaces"]
        ));
        assert!(matches!(
            worker.configuration("shortcut-copy").unwrap(),
            Some(Action::Shortcut { keys }) if keys == ["CTRL", "F2"]
        ));
        assert!(worker.configuration("empty-copy").unwrap().is_none());

        worker
            .configure(
                "launch-copy",
                Some(Action::Open {
                    target: "https://example.invalid/".into(),
                }),
            )
            .unwrap();
        worker.configure("shortcut-copy", None).unwrap();
        assert!(matches!(
            worker.configuration("launch").unwrap(),
            Some(Action::Launch { .. })
        ));
        assert!(matches!(
            worker.configuration("shortcut").unwrap(),
            Some(Action::Shortcut { .. })
        ));
        assert!(matches!(
            worker.configuration("launch-copy").unwrap(),
            Some(Action::Open { .. })
        ));
        assert!(worker.configuration("shortcut-copy").unwrap().is_none());
    }

    #[test]
    fn a_conflicting_copy_leaves_the_whole_registry_unchanged() {
        let directory = tempfile::tempdir().unwrap();
        let worker = ActionWorker::start(directory.path()).unwrap();
        worker
            .configure(
                "source",
                Some(Action::Open {
                    target: "https://example.invalid/".into(),
                }),
            )
            .unwrap();
        worker
            .configure(
                "occupied",
                Some(Action::Shortcut {
                    keys: vec!["F2".into()],
                }),
            )
            .unwrap();
        let before = std::fs::read(&worker.path).unwrap();

        let error = worker
            .copy_configurations(
                &BTreeMap::from([
                    ("copy".into(), "source".into()),
                    ("occupied".into(), "source".into()),
                ]),
                &BTreeMap::new(),
            )
            .unwrap_err();

        assert_eq!(error.kind(), io::ErrorKind::AlreadyExists);
        assert_eq!(std::fs::read(&worker.path).unwrap(), before);
    }
}
