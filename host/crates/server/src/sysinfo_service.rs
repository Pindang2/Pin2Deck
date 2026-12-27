use std::io;
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use pin2deck_server::protocol::JsonObject;
use pin2deck_sysinfo::Sampler;

use crate::runtime::HostLog;

pub const FEATURE: &str = "sysinfo";
const INTERVAL: Duration = Duration::from_secs(1);

#[derive(Default)]
pub struct SysinfoService {
    state: Mutex<State>,
    changed: Condvar,
}

#[derive(Default)]
struct State {
    viewers: usize,
    generation: u64,
    latest: Option<Arc<JsonObject>>,
}

impl SysinfoService {
    pub fn start(log: Arc<HostLog>) -> io::Result<Arc<Self>> {
        let service = Arc::new(Self::default());
        let collector = Arc::clone(&service);
        thread::Builder::new()
            .name("pin2deck-sysinfo".into())
            .spawn(move || collector.run(&log))?;
        Ok(service)
    }

    pub fn subscribe(self: &Arc<Self>) -> Subscription {
        let mut state = self.state.lock().unwrap();
        state.viewers += 1;
        if state.viewers == 1 {
            self.changed.notify_one();
        }
        Subscription(Arc::clone(self))
    }

    fn run(&self, log: &HostLog) {
        loop {
            let generation = self
                .changed
                .wait_while(self.state.lock().unwrap(), |state| state.viewers == 0)
                .unwrap()
                .generation;
            log.record("INFO", "Started collecting PC statistics.");
            let mut sampler = Sampler::default();
            loop {
                let next = Instant::now() + INTERVAL;
                let values = sampler.sample();
                let mut state = self.state.lock().unwrap();
                if state.generation != generation {
                    break;
                }
                if state.latest.as_deref() != Some(&values) {
                    state.latest = Some(Arc::new(values));
                }
                let (state, _) = self
                    .changed
                    .wait_timeout_while(
                        state,
                        next.saturating_duration_since(Instant::now()),
                        |state| state.generation == generation,
                    )
                    .unwrap();
                if state.generation != generation {
                    break;
                }
            }
            log.record("INFO", "Stopped collecting PC statistics.");
        }
    }
}

pub struct Subscription(Arc<SysinfoService>);

impl Subscription {
    pub fn latest(&self) -> Option<Arc<JsonObject>> {
        self.0.state.lock().unwrap().latest.clone()
    }
}

impl Drop for Subscription {
    fn drop(&mut self) {
        let mut state = self.0.state.lock().unwrap();
        state.viewers -= 1;
        if state.viewers == 0 {
            state.generation += 1;
            state.latest = None;
            self.0.changed.notify_one();
        }
    }
}
