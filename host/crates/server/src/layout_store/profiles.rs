use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::Arc;

use pin2deck_actions::{Action, ActionWorker};
use pin2deck_server::protocol::Layout;
use serde::{Deserialize, Serialize};

use super::{LANDSCAPE, PORTRAIT, encode_snapshot, read_limited, write_file};

#[derive(Clone, Serialize, Deserialize)]
pub struct ProfileIndex {
    pub active: String,
    entries: Vec<Profile>,
}

#[derive(Clone, Serialize, Deserialize)]
struct Profile {
    id: String,
    name: String,
}

#[derive(Deserialize)]
#[serde(tag = "operation", rename_all = "camelCase")]
pub enum ProfileChange {
    Switch { id: String },
    Create { name: String, source: Source },
    Rename { id: String, name: String },
    Delete { id: String },
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Source {
    Current,
    Landscape,
    Portrait,
}

pub(super) struct Profiles {
    pub(super) root: PathBuf,
    pub language: &'static str,
    pub index: Arc<ProfileIndex>,
    pub actions: ActionWorker,
    pub snapshot: Arc<str>,
    pub last_read: Option<Vec<u8>>,
}

fn invalid() -> io::Error {
    io::Error::from(io::ErrorKind::InvalidInput)
}

// The first profile uses the pre-profile paths, including saved button approvals.
fn folder(root: &Path, id: &str) -> PathBuf {
    if id == "main" {
        root.to_owned()
    } else {
        root.join("profiles").join(id)
    }
}

fn seed(directory: &Path, layout: &[u8]) -> io::Result<()> {
    fs::create_dir_all(directory)?;
    let file = directory.join("layout.json");
    if file.try_exists()? {
        return Ok(());
    }
    let windows = std::env::var_os("SystemRoot").map(PathBuf::from);
    if let Some(windows) = windows {
        let actions = ActionWorker::start(directory)?;
        for (id, path) in [
            ("startup-calc", windows.join("System32").join("calc.exe")),
            ("startup-explorer", windows.join("explorer.exe")),
        ] {
            if actions.registration(id)?.is_none() {
                actions.configure(id, Some(Action::Launch { path, args: vec![] }))?;
            }
        }
    }
    write_file(&file, layout)
}

impl ProfileIndex {
    fn initialize(root: &Path) -> io::Result<Self> {
        seed(root, LANDSCAPE)?;
        let is_landscape = read_limited(&root.join("layout.json"))
            .and_then(|bytes| encode_snapshot(&bytes))
            .is_ok_and(|current| encode_snapshot(LANDSCAPE).is_ok_and(|base| base == current));
        let mut entries = vec![Profile {
            id: "main".into(),
            name: if is_landscape {
                "가로 버전"
            } else {
                "기존 구성"
            }
            .into(),
        }];
        if !is_landscape {
            seed(&folder(root, "landscape"), LANDSCAPE)?;
            entries.push(Profile {
                id: "landscape".into(),
                name: "가로 버전".into(),
            });
        }
        seed(&folder(root, "portrait"), PORTRAIT)?;
        entries.push(Profile {
            id: "portrait".into(),
            name: "세로 버전".into(),
        });
        let index = Self {
            active: "main".into(),
            entries,
        };
        index.persist(root)?;
        Ok(index)
    }

    fn persist(&self, root: &Path) -> io::Result<()> {
        let bytes = serde_json::to_vec_pretty(self)?;
        if bytes.len() as u64 > super::LIMIT {
            return Err(invalid());
        }
        write_file(&root.join("profiles.json"), &bytes)
    }

    fn contains(&self, id: &str) -> bool {
        self.entries.iter().any(|entry| entry.id == id)
    }

    fn validate_name(&self, name: &str, except: Option<&str>) -> io::Result<()> {
        if name.is_empty()
            || name.trim() != name
            || name.chars().count() > 48
            || name.chars().any(char::is_control)
            || self.entries.iter().any(|entry| {
                Some(entry.id.as_str()) != except
                    && entry.name.to_lowercase() == name.to_lowercase()
            })
        {
            return Err(invalid());
        }
        Ok(())
    }
}

impl Profiles {
    pub fn open(root: &Path) -> io::Result<Self> {
        fs::create_dir_all(root.join("profiles"))?;
        let index: ProfileIndex = match read_limited(&root.join("profiles.json")) {
            Ok(bytes) => serde_json::from_slice(&bytes)?,
            Err(error) if error.kind() == io::ErrorKind::NotFound => {
                ProfileIndex::initialize(root)?
            }
            Err(error) => return Err(error),
        };
        if !index.contains(&index.active)
            || index
                .entries
                .iter()
                .any(|entry| !pin2deck_actions::valid_id(&entry.id))
        {
            return Err(invalid());
        }
        let active = folder(root, &index.active);
        Ok(Self {
            root: root.to_owned(),
            language: crate::language::editor_tag(root),
            index: Arc::new(index),
            actions: ActionWorker::start(&active)?,
            snapshot: encode_snapshot(LANDSCAPE)?,
            last_read: None,
        })
    }

    pub fn file(&self) -> PathBuf {
        folder(&self.root, &self.index.active).join("layout.json")
    }

    pub fn matches(&self, expected: Option<&str>) -> bool {
        expected.is_none_or(|id| id == self.index.active)
    }

    pub fn change(&mut self, expected: &str, change: ProfileChange) -> io::Result<()> {
        if expected != self.index.active {
            return Err(invalid());
        }
        let mut next = (*self.index).clone();
        let mut created = None;
        let mut removed = None;
        match change {
            ProfileChange::Switch { id } => {
                if !next.contains(&id) {
                    return Err(invalid());
                }
                next.active = id;
            }
            ProfileChange::Create { name, source } => {
                next.validate_name(&name, None)?;
                let directory = tempfile::Builder::new()
                    .prefix("user-")
                    .tempdir_in(self.root.join("profiles"))?;
                let id = directory
                    .path()
                    .file_name()
                    .and_then(|s| s.to_str())
                    .ok_or_else(invalid)?
                    .to_owned();
                match source {
                    Source::Current => {
                        let bytes = read_limited(&self.file())?;
                        let layout: Layout = serde_json::from_slice(
                            bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes),
                        )?;
                        let ids: Vec<_> = layout
                            .panels
                            .iter()
                            .flat_map(|panel| &panel.widgets)
                            .filter(|widget| widget.kind == "button")
                            .map(|widget| widget.id.as_str())
                            .collect();
                        ActionWorker::start(directory.path())?
                            .copy_buttons_from(&self.actions, &ids)?;
                        write_file(&directory.path().join("layout.json"), &bytes)?;
                    }
                    Source::Landscape => seed(directory.path(), LANDSCAPE)?,
                    Source::Portrait => seed(directory.path(), PORTRAIT)?,
                }
                created = Some(directory);
                next.active = id.clone();
                next.entries.push(Profile { id, name });
            }
            ProfileChange::Rename { id, name } => {
                next.validate_name(&name, Some(&id))?;
                next.entries
                    .iter_mut()
                    .find(|entry| entry.id == id)
                    .ok_or_else(invalid)?
                    .name = name;
            }
            ProfileChange::Delete { id } => {
                if next.active == id || !next.contains(&id) {
                    return Err(invalid());
                }
                next.entries.retain(|entry| entry.id != id);
                removed = Some(folder(&self.root, &id));
            }
        }
        // Publish the new selection only after both its files and the index are ready.
        if next.active != self.index.active {
            let directory = folder(&self.root, &next.active);
            let bytes = read_limited(&directory.join("layout.json"))?;
            let snapshot = encode_snapshot(&bytes)?;
            let actions = ActionWorker::start(&directory)?;
            next.persist(&self.root)?;
            if let Some(directory) = created {
                let _ = directory.keep();
            }
            self.snapshot = snapshot;
            self.last_read = Some(bytes);
            self.actions = actions;
        } else {
            next.persist(&self.root)?;
        }
        self.index = Arc::new(next);
        if let Some(directory) = removed {
            // Only these two files belong to the profile. Assets are shared by hash.
            for name in ["layout.json", "actions.json"] {
                let _ = fs::remove_file(directory.join(name));
            }
            if directory != self.root {
                let _ = fs::remove_dir(directory);
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::layout_store::LayoutStore;
    use crate::runtime::HostLog;
    use pin2deck_actions::Registration;
    use std::sync::Mutex;

    fn open(root: &Path) -> LayoutStore {
        let store = LayoutStore {
            profiles: Mutex::new(Profiles::open(root).unwrap()),
            assets: root.join("assets"),
            asset_lock: Mutex::new(()),
        };
        let mut failed = false;
        store.refresh(&HostLog::open(root).unwrap(), &mut failed);
        assert!(!failed);
        store
    }

    fn switch(id: &str) -> ProfileChange {
        ProfileChange::Switch { id: id.into() }
    }

    #[test]
    fn stock_profiles_keep_all_panels_and_widgets_in_bounds() {
        let a: Layout = serde_json::from_slice(LANDSCAPE).unwrap();
        let b: Layout = serde_json::from_slice(PORTRAIT).unwrap();
        assert_eq!(
            (a.canvas.width.as_u64(), a.canvas.height.as_u64()),
            (Some(1280), Some(632))
        );
        assert_eq!(
            (b.canvas.width.as_u64(), b.canvas.height.as_u64()),
            (Some(800), Some(1137))
        );
        assert_eq!(a.panels.len(), 5);
        assert_eq!(a.panels.len(), b.panels.len());
        for (left, right) in a.panels.iter().zip(&b.panels) {
            assert_eq!(left.id, right.id);
            assert_eq!(left.widgets.len(), right.widgets.len());
            for (old, new) in left.widgets.iter().zip(&right.widgets) {
                assert_eq!(old.id, new.id);
                assert_eq!(old.kind, new.kind);
                assert_eq!(old.binding, new.binding);
                let r = &new.bounds;
                let (x, y) = (r.x.as_f64().unwrap(), r.y.as_f64().unwrap());
                assert!(x >= 0. && y >= 0.);
                assert!(x + r.width.as_f64().unwrap() <= 800.);
                assert!(y + r.height.as_f64().unwrap() <= 1137.);
            }
        }
    }

    #[test]
    fn profile_language_refresh_is_independent_of_user_text() {
        let root = tempfile::tempdir().unwrap();
        let store = open(root.path());
        let log = HostLog::open(root.path()).unwrap();
        let mut layout = store.templates(false).unwrap();
        layout.panels[0].custom_title = Some(true);
        layout.panels[0].widgets[0]
            .style
            .insert("customText".into(), true.into());
        store.save(Some("main"), &layout).unwrap();
        let saved = store.snapshot().0;
        assert!(saved.contains("customTitle") && saved.contains("customText"));
        for tag in ["en", "zh-Hant", "ja", "ko"] {
            fs::write(root.path().join("editor-language"), tag).unwrap();
            store.refresh(&log, &mut false);
            assert_eq!(store.display_language(), tag);
            assert_eq!(store.snapshot().0, saved);
        }
    }

    #[test]
    fn first_run_switch_save_and_restart_keep_profiles_independent() {
        let root = tempfile::tempdir().unwrap();
        let store = open(root.path());
        let (original, index) = store.snapshot();
        assert_eq!(index.entries.len(), 2);
        assert_eq!(index.entries[0].name, "가로 버전");
        assert_eq!(index.entries[1].name, "세로 버전");
        assert_eq!(original, encode_snapshot(LANDSCAPE).unwrap());
        store.change_profile("main", switch("portrait")).unwrap();
        assert_eq!(store.snapshot().0, encode_snapshot(PORTRAIT).unwrap());
        #[cfg(windows)]
        assert!(matches!(
            store.with_actions(Some("portrait"), |worker| worker
                .configuration("startup-calc")
                .unwrap()),
            Some(Some(Action::Launch { .. }))
        ));
        let mut portrait = store.templates(true).unwrap();
        portrait.panels[0].title = "세로 테스트".into();
        assert!(store.save(Some("main"), &portrait).is_err());
        assert!(store.with_actions(Some("main"), |_| ()).is_none());
        store.save(Some("portrait"), &portrait).unwrap();
        let saved = store.snapshot().0;
        drop(store);
        let store = open(root.path());
        assert_eq!(store.snapshot().1.active, "portrait");
        assert_eq!(store.snapshot().0, saved);
        store.change_profile("portrait", switch("main")).unwrap();
        assert_eq!(store.snapshot().0, original);
        store
            .change_profile(
                "main",
                ProfileChange::Create {
                    name: "새 세로".into(),
                    source: Source::Portrait,
                },
            )
            .unwrap();
        assert_eq!(store.snapshot().0, encode_snapshot(PORTRAIT).unwrap());
    }

    #[test]
    fn migration_and_copy_keep_original_files_and_approval_boundaries() {
        let root = tempfile::tempdir().unwrap();
        let file = root.path().join("layout.json");
        fs::write(&file, PORTRAIT).unwrap();
        let pending = Action::Shortcut {
            keys: vec!["F2".into()],
        };
        let worker = ActionWorker::start(root.path()).unwrap();
        worker
            .configure_with_review("startup-calc", Some(pending.clone()), true)
            .unwrap();
        worker
            .configure("startup-explorer", Some(pending.clone()))
            .unwrap();
        worker
            .configure("unrelated", Some(pending.clone()))
            .unwrap();
        let store = open(root.path());
        assert_eq!(store.snapshot().1.entries.len(), 3);
        assert_eq!(fs::read(&file).unwrap(), PORTRAIT);
        store
            .change_profile(
                "main",
                ProfileChange::Create {
                    name: "복제 테스트".into(),
                    source: Source::Current,
                },
            )
            .unwrap();
        let (snapshot, catalog) = store.snapshot();
        assert_eq!(snapshot, encode_snapshot(PORTRAIT).unwrap());
        let copy = &catalog.active;
        store
            .with_actions(Some(copy), |actions| {
                assert!(matches!(
                    actions.registration("startup-calc").unwrap(),
                    Some(Registration::Pending { .. })
                ));
                assert!(
                    actions.configuration("startup-explorer").unwrap() == Some(pending.clone())
                );
                assert!(actions.registration("unrelated").unwrap().is_none());
                actions.approve("startup-calc", &pending).unwrap();
                actions.configure("startup-explorer", None).unwrap();
            })
            .unwrap();
        assert!(worker.configuration("startup-calc").unwrap().is_none());
        assert!(worker.configuration("startup-explorer").unwrap().is_some());
        assert!(
            store
                .change_profile(copy, ProfileChange::Delete { id: copy.clone() })
                .is_err()
        );
        assert!(
            store
                .change_profile(
                    copy,
                    ProfileChange::Rename {
                        id: copy.clone(),
                        name: "세로 버전".into()
                    }
                )
                .is_err()
        );
        store
            .change_profile(
                copy,
                ProfileChange::Rename {
                    id: copy.clone(),
                    name: "작업용".into(),
                },
            )
            .unwrap();
        assert_eq!(store.snapshot().1.entries.last().unwrap().name, "작업용");
        store.change_profile(copy, switch("main")).unwrap();
        store
            .change_profile("main", ProfileChange::Delete { id: copy.clone() })
            .unwrap();
        assert!(!folder(root.path(), copy).exists());
        assert!(!open(root.path()).snapshot().1.contains(copy));
    }

    #[test]
    fn invalid_target_does_not_replace_current_profile() {
        let root = tempfile::tempdir().unwrap();
        let store = open(root.path());
        fs::write(folder(root.path(), "portrait").join("layout.json"), b"{").unwrap();
        assert!(store.change_profile("main", switch("portrait")).is_err());
        assert!(store.change_profile("main", switch("../")).is_err());
        assert!(store.change_profile("portrait", switch("main")).is_err());
        assert_eq!(open(root.path()).snapshot().1.active, "main");
    }
}
