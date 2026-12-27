use std::collections::VecDeque;
use std::io;
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::Duration;

use base64::{Engine, engine::general_purpose::STANDARD};
use pin2deck_server::protocol::JsonObject;

use crate::runtime::HostLog;

const MAX_ACTIONS: usize = 16;
const ASSET_BYTES: usize = 6 * 1024 * 1024;

pub type FeatureUpdate = (JsonObject, Vec<(String, Vec<u8>)>);

pub trait Backend: Sized + 'static {
    type Action: Send + 'static;
    type WorkerContext: Default;
    const NAME: &'static str;
    const INTERVAL: Duration;
    const OPEN_ERROR: &'static str;

    fn open(context: &mut Self::WorkerContext) -> Option<Self>;
    fn sample(&mut self) -> FeatureUpdate;
    fn unavailable() -> JsonObject;
    fn apply(&mut self, action: Self::Action);
}

pub struct LiveFeature<B: Backend> {
    state: Mutex<State<B::Action>>,
    changed: Condvar,
}

struct State<A> {
    viewers: usize,
    generation: u64,
    latest: Option<Arc<JsonObject>>,
    assets: VecDeque<(String, String)>,
    actions: VecDeque<A>,
}

impl<B: Backend> LiveFeature<B> {
    pub fn start(log: Arc<HostLog>) -> io::Result<Arc<Self>> {
        let service = Arc::new(Self {
            state: Mutex::new(State {
                viewers: 0,
                generation: 0,
                latest: None,
                assets: VecDeque::new(),
                actions: VecDeque::new(),
            }),
            changed: Condvar::new(),
        });
        let worker = Arc::clone(&service);
        thread::Builder::new()
            .name(format!("pin2deck-{}", B::NAME))
            .spawn(move || worker.run(&log))?;
        Ok(service)
    }

    pub fn subscribe(self: &Arc<Self>) -> Subscription<B> {
        let mut state = self.state.lock().unwrap();
        state.viewers += 1;
        if state.viewers == 1 {
            self.changed.notify_one();
        }
        Subscription(Arc::clone(self))
    }

    pub fn asset(&self, key: &str) -> Option<String> {
        self.state
            .lock()
            .unwrap()
            .assets
            .iter()
            .find_map(|(hash, data)| (hash == key).then(|| data.clone()))
    }

    fn run(&self, log: &HostLog) {
        let mut context = B::WorkerContext::default();
        loop {
            let generation = self
                .changed
                .wait_while(self.state.lock().unwrap(), |state| state.viewers == 0)
                .unwrap()
                .generation;
            let mut backend = B::open(&mut context);
            if backend.is_none() {
                log.record("WARN", B::OPEN_ERROR);
            }
            loop {
                let actions = {
                    let mut state = self.state.lock().unwrap();
                    if state.generation != generation {
                        break;
                    }
                    std::mem::take(&mut state.actions)
                };
                let (fields, assets) = match backend.as_mut() {
                    Some(backend) => {
                        for action in actions {
                            backend.apply(action);
                        }
                        backend.sample()
                    }
                    None => (B::unavailable(), Vec::new()),
                };
                let assets = assets
                    .into_iter()
                    .map(|(hash, bytes)| (hash, STANDARD.encode(bytes)));
                let mut state = self.state.lock().unwrap();
                if state.generation != generation {
                    break;
                }
                for (hash, data) in assets {
                    state.assets.retain(|(existing, _)| existing != &hash);
                    state.assets.push_front((hash, data));
                }
                let mut used = 0;
                state.assets.retain(|(_, data)| {
                    used += data.len();
                    used <= ASSET_BYTES
                });
                if state.latest.as_deref() != Some(&fields) {
                    state.latest = Some(Arc::new(fields));
                }
                let delay = if backend.is_some() {
                    B::INTERVAL
                } else {
                    Duration::from_secs(5)
                };
                let (state, _) = self
                    .changed
                    .wait_timeout_while(state, delay, |state| {
                        state.generation == generation && state.actions.is_empty()
                    })
                    .unwrap();
                if state.generation != generation {
                    break;
                }
                drop(state);
                if backend.is_none() {
                    backend = B::open(&mut context);
                }
            }
        }
    }
}

pub struct Subscription<B: Backend>(Arc<LiveFeature<B>>);

impl<B: Backend> Subscription<B> {
    pub fn latest(&self) -> Option<Arc<JsonObject>> {
        self.0.state.lock().unwrap().latest.clone()
    }

    pub fn queue(&self, action: B::Action) {
        let mut state = self.0.state.lock().unwrap();
        if state.actions.len() < MAX_ACTIONS {
            state.actions.push_back(action);
            self.0.changed.notify_one();
        }
    }
}

impl<B: Backend> Drop for Subscription<B> {
    fn drop(&mut self) {
        let mut state = self.0.state.lock().unwrap();
        state.viewers -= 1;
        if state.viewers == 0 {
            state.generation += 1;
            state.actions.clear();
            state.assets.clear();
            state.latest = None;
            self.0.changed.notify_one();
        }
    }
}
