use std::io;
use std::net::TcpStream;
use std::time::{Duration, Instant};

use pin2deck_server::protocol::{Message, MessageBody, PROTOCOL_VERSION};
use serde_json::Value;
use tungstenite::{Error, Message as Frame, WebSocket};

use crate::devices::{DeviceSession, NanoStreamSettings};
use crate::listener::Peer;

const POLL: Duration = Duration::from_millis(8);
const MAX_FRAME: usize = 2 * 1024 * 1024;
const IDLE_LIMIT: Duration = Duration::from_secs(25);

pub fn json_frame(body: MessageBody) -> serde_json::Result<Frame> {
    serde_json::to_string(&Message::new(body)).map(Frame::text)
}

pub struct DashboardPeer {
    phone: Peer,
    nano: Option<NanoRelay>,
}

impl DashboardPeer {
    pub fn new(phone: Peer, nano: Option<NanoRelay>) -> Self {
        Self { phone, nano }
    }

    pub fn send(&mut self, frame: Frame) -> tungstenite::Result<()> {
        match &mut self.nano {
            Some(nano) => nano.worker.send(frame),
            None => self.phone.send(frame),
        }
    }

    pub fn read(&mut self, device: Option<&DeviceSession>) -> tungstenite::Result<Frame> {
        match &mut self.nano {
            Some(nano) => nano.read(&mut self.phone, device),
            None => self.phone.read(),
        }
    }

    pub fn flush(&mut self) -> tungstenite::Result<()> {
        match &mut self.nano {
            Some(nano) => nano.worker.flush(),
            None => self.phone.flush(),
        }
    }

    pub fn can_read(&self) -> bool {
        match &self.nano {
            Some(nano) => nano.worker.can_read() && self.phone.can_read(),
            None => self.phone.can_read(),
        }
    }

    pub fn close(&mut self) -> tungstenite::Result<()> {
        self.phone.close(None)
    }

    pub fn set_read_timeout(&self, timeout: Duration) -> io::Result<()> {
        if self.nano.is_none() {
            self.phone.get_ref().sock.set_read_timeout(Some(timeout))?;
        }
        Ok(())
    }
}

pub struct NanoRelay {
    worker: WebSocket<TcpStream>,
    received: Instant,
    viewport: bool,
    last_stream: Option<NanoStreamSettings>,
    #[cfg(windows)]
    _process: RendererProcess,
}

impl NanoRelay {
    #[cfg(windows)]
    pub fn start(phone: &Peer) -> Result<Self, Box<dyn std::error::Error>> {
        use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
        use std::net::{Ipv4Addr, TcpListener};
        use std::process::{Command, Stdio};
        use subtle::ConstantTimeEq;
        use tungstenite::handshake::server::{Request, Response};
        use tungstenite::protocol::WebSocketConfig;

        let slot = RendererSlot::acquire()?;
        let directory = crate::editor_launcher::editor_directory(&std::env::current_exe()?)
            .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "Pin2Deck Nano renderer"))?;
        let mut random = [0; 32];
        getrandom::fill(&mut random).map_err(io::Error::other)?;
        let path = format!("/{}", URL_SAFE_NO_PAD.encode(random));
        let server = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))?;
        server.set_nonblocking(true)?;
        let uri = format!("ws://{}{}", server.local_addr()?, path);
        let job = RendererJob::new()?;
        let webview_profile = tempfile::Builder::new()
            .prefix("pin2deck-nano-webview-")
            .tempdir()?;
        let child = Command::new(directory.join("pin2deck_editor.exe"))
            .arg("--nano-renderer")
            .env("PIN2DECK_NANO_RENDERER_URI", uri)
            .env("PIN2DECK_NANO_WEBVIEW_PROFILE", webview_profile.path())
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .current_dir(&directory)
            .spawn()?;
        let mut process = RendererProcess {
            child,
            job,
            _webview_profile: webview_profile,
            _slot: slot,
        };
        process.job.assign(&process.child)?;
        let start = Instant::now();
        let worker = loop {
            if start.elapsed() >= Duration::from_secs(12) || process.child.try_wait()?.is_some() {
                return Err(
                    io::Error::new(io::ErrorKind::TimedOut, "Pin2Deck Nano renderer").into(),
                );
            }
            let stream = match server.accept() {
                Ok((stream, _)) => stream,
                Err(error) if error.kind() == io::ErrorKind::WouldBlock => {
                    std::thread::sleep(POLL);
                    continue;
                }
                Err(error) => return Err(error.into()),
            };
            let handshake = Duration::from_millis(800);
            stream.set_read_timeout(Some(handshake))?;
            stream.set_write_timeout(Some(handshake))?;
            stream.set_nodelay(true)?;
            let config = WebSocketConfig::default()
                .max_frame_size(Some(MAX_FRAME))
                .max_message_size(Some(MAX_FRAME));
            let verify = |request: &Request, response: Response| {
                if !request
                    .headers()
                    .contains_key(tungstenite::http::header::ORIGIN)
                    && bool::from(request.uri().path().as_bytes().ct_eq(path.as_bytes()))
                {
                    Ok(response)
                } else {
                    Err(tungstenite::http::Response::builder()
                        .status(403)
                        .body(None)
                        .expect("valid response"))
                }
            };
            if let Ok(worker) = tungstenite::accept_hdr_with_config(stream, verify, Some(config)) {
                break worker;
            }
        };
        worker.get_ref().set_read_timeout(Some(POLL))?;
        worker
            .get_ref()
            .set_write_timeout(Some(Duration::from_secs(2)))?;
        phone.get_ref().sock.set_read_timeout(Some(POLL))?;
        phone
            .get_ref()
            .sock
            .set_write_timeout(Some(Duration::from_secs(2)))?;
        phone.get_ref().sock.set_nodelay(true)?;
        Ok(Self {
            worker,
            received: Instant::now(),
            viewport: false,
            last_stream: None,
            _process: process,
        })
    }

    #[cfg(not(windows))]
    pub fn start(_: &Peer) -> Result<Self, Box<dyn std::error::Error>> {
        Err(io::Error::new(io::ErrorKind::Unsupported, "Pin2Deck Nano renderer").into())
    }

    fn read(
        &mut self,
        phone: &mut Peer,
        device: Option<&DeviceSession>,
    ) -> tungstenite::Result<Frame> {
        let stream = device
            .and_then(DeviceSession::nano_stream)
            .unwrap_or_default();
        if self.last_stream != Some(stream) {
            self.worker.send(Frame::text(
                serde_json::json!({"feature": "nano.stream", "data": stream}).to_string(),
            ))?;
            self.last_stream = Some(stream);
        }
        match phone.read() {
            Ok(Frame::Text(text)) => {
                self.received = Instant::now();
                if let Some((kind, data)) = input(&text) {
                    if kind == "nano.viewport" {
                        self.viewport = true;
                        if let Some(device) = device
                            && let (Some(width), Some(height)) =
                                (data["width"].as_u64(), data["height"].as_u64())
                        {
                            device.report_nano_viewport(width, height);
                        }
                    }
                    if self.viewport {
                        self.worker.send(Frame::text(
                            serde_json::json!({"feature": kind, "data": data}).to_string(),
                        ))?;
                    }
                }
            }
            Ok(Frame::Close(_)) => return Err(Error::ConnectionClosed),
            Ok(_) => {
                self.received = Instant::now();
                phone.flush()?;
            }
            Err(error) if timed_out(&error) && self.received.elapsed() < IDLE_LIMIT => {}
            Err(error) if timed_out(&error) => return Err(Error::ConnectionClosed),
            Err(error) => return Err(error),
        }

        match self.worker.read()? {
            Frame::Binary(bytes) if self.viewport && bytes.len() <= MAX_FRAME => {
                phone.send(Frame::Binary(bytes))?;
                self.worker
                    .send(Frame::text(r#"{"feature":"nano.frameReady"}"#))?;
                Ok(Frame::Pong(Default::default()))
            }
            frame => Ok(frame),
        }
    }
}

fn timed_out(error: &Error) -> bool {
    matches!(
        error,
        Error::Io(error)
            if matches!(error.kind(), io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock)
    )
}

fn input(text: &str) -> Option<(String, Value)> {
    let event: Message = serde_json::from_str(text).ok()?;
    if event.version != PROTOCOL_VERSION {
        return None;
    }
    let MessageBody::Command { name, args } = event.body else {
        return None;
    };
    match (name.as_str(), args.len()) {
        ("nano.viewport", 3 | 4) => {
            // Older APKs send only dimensions and density.
            if args.len() == 4 {
                let tag = args.get("locale")?.as_str()?;
                if tag.is_empty()
                    || tag.len() > 16
                    || !tag.bytes().all(|b| b.is_ascii_alphabetic() || b == b'-')
                {
                    return None;
                }
            }
            for field in ["width", "height"] {
                let size = args.get(field)?.as_u64()?;
                if !(100..=8192).contains(&size) {
                    return None;
                }
            }
            let density = args.get("density")?.as_f64()?;
            if !(0.5..=8.0).contains(&density) {
                return None;
            }
        }
        ("nano.touch", 3) => {
            if !matches!(
                args.get("phase")?.as_str()?,
                "down" | "move" | "up" | "cancel"
            ) {
                return None;
            }
            for field in ["x", "y"] {
                if !(0.0..=1.0).contains(&args.get(field)?.as_f64()?) {
                    return None;
                }
            }
        }
        _ => return None,
    }
    Some((name, Value::Object(args)))
}

#[cfg(windows)]
struct RendererProcess {
    child: std::process::Child,
    job: RendererJob,
    _webview_profile: tempfile::TempDir,
    _slot: RendererSlot,
}

#[cfg(windows)]
struct RendererJob(std::os::windows::io::OwnedHandle);

#[cfg(windows)]
impl RendererJob {
    fn new() -> io::Result<Self> {
        use std::os::windows::io::{AsRawHandle, FromRawHandle, OwnedHandle};
        use std::ptr::null;
        use windows_sys::Win32::System::JobObjects::{
            CreateJobObjectW, JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
            JOBOBJECT_EXTENDED_LIMIT_INFORMATION, JobObjectExtendedLimitInformation,
            SetInformationJobObject,
        };

        let handle = unsafe { CreateJobObjectW(null(), null()) };
        if handle.is_null() {
            return Err(io::Error::last_os_error());
        }
        let job = unsafe { OwnedHandle::from_raw_handle(handle) };
        let mut limits = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
        limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        let ok = unsafe {
            SetInformationJobObject(
                job.as_raw_handle(),
                JobObjectExtendedLimitInformation,
                (&limits as *const JOBOBJECT_EXTENDED_LIMIT_INFORMATION).cast(),
                std::mem::size_of_val(&limits) as u32,
            )
        };
        if ok == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(Self(job))
    }

    fn assign(&self, child: &std::process::Child) -> io::Result<()> {
        use std::os::windows::io::AsRawHandle;
        use windows_sys::Win32::System::JobObjects::AssignProcessToJobObject;

        if unsafe { AssignProcessToJobObject(self.0.as_raw_handle(), child.as_raw_handle()) } == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(())
    }
}

#[cfg(windows)]
impl Drop for RendererProcess {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

#[cfg(windows)]
static RENDERERS: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

#[cfg(windows)]
struct RendererSlot;

#[cfg(windows)]
impl RendererSlot {
    fn acquire() -> io::Result<Self> {
        use std::sync::atomic::Ordering::Relaxed;
        RENDERERS
            .try_update(Relaxed, Relaxed, |count| (count < 4).then_some(count + 1))
            .map(|_| Self)
            .map_err(|_| io::Error::other("Pin2Deck Nano renderer limit"))
    }
}

#[cfg(windows)]
impl Drop for RendererSlot {
    fn drop(&mut self) {
        use std::sync::atomic::Ordering::Relaxed;
        RENDERERS.fetch_sub(1, Relaxed);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_accepts_bounded_display_and_pointer_messages() {
        let command = |name, args| {
            serde_json::json!({"version": 1, "type": "command", "payload": {"name": name, "args": args}})
                .to_string()
        };
        use serde_json::json;
        for (locale, accepted) in [("zh-Hant", true), ("../../x", false), ("", false)] {
            assert_eq!(
                input(&command(
                    "nano.viewport",
                    json!({"width": 800, "height": 1280, "density": 1.5, "locale": locale})
                ))
                .is_some(),
                accepted
            );
        }
        assert!(
            input(&command(
                "nano.viewport",
                json!({"width": 1280, "height": 720, "density": 2})
            ))
            .is_some()
        );
        assert!(
            input(&command(
                "nano.touch",
                json!({"phase": "down", "x": 0.1, "y": 1})
            ))
            .is_some()
        );
        assert!(
            input(&command(
                "nano.touch",
                json!({"phase": "move", "x": -1, "y": 1})
            ))
            .is_none()
        );
        assert!(
            input(&command(
                "nano.viewport",
                json!({"width": 100000, "height": 720, "density": 2})
            ))
            .is_none()
        );
        assert!(input(&command("action.run", json!({"buttonId": "test"}))).is_none());
    }
}
