use std::collections::HashSet;
use std::io;
use std::net::{Ipv4Addr, SocketAddr, TcpStream};
use std::time::{Duration, Instant};

use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use tungstenite::{Message, WebSocket, client::client_with_config, protocol::WebSocketConfig};
use zeroize::Zeroizing;

const IO_TIMEOUT: Duration = Duration::from_millis(100);
const RPC_TIMEOUT: Duration = Duration::from_secs(3);

#[derive(Debug)]
pub enum Error {
    Offline,
    Authentication,
    Protocol,
    Request { code: u64, comment: String },
    Unsupported,
}

impl Error {
    pub fn status(&self) -> &'static str {
        match self {
            Self::Authentication => "authentication",
            Self::Protocol => "protocol",
            _ => "offline",
        }
    }

    pub fn message(&self) -> String {
        match self {
            Self::Offline => "Check the OBS WebSocket connection.".into(),
            Self::Authentication => "Check the OBS WebSocket password.".into(),
            Self::Protocol => "Cannot verify the OBS WebSocket 5.x response.".into(),
            Self::Unsupported => "The connected OBS instance does not support this action.".into(),
            Self::Request { code: 0, comment } => comment.clone(),
            Self::Request { code, comment } if comment.is_empty() => {
                format!("OBS request failed ({code})")
            }
            Self::Request { code, comment } => format!("OBS {code} · {comment}"),
        }
    }

    pub fn disconnected(&self) -> bool {
        matches!(self, Self::Offline | Self::Authentication | Self::Protocol)
    }
}

pub struct Client {
    socket: WebSocket<TcpStream>,
    request_id: u64,
    pub requests: HashSet<String>,
    pub version: String,
    pub websocket_version: String,
    pub dirty: bool,
    pub topology_changed: bool,
    pub switching_collection: bool,
}

impl Client {
    pub fn connect(port: u16, password: &str) -> Result<Self, Error> {
        let address = SocketAddr::from((Ipv4Addr::LOCALHOST, port));
        let stream =
            TcpStream::connect_timeout(&address, RPC_TIMEOUT).map_err(|_| Error::Offline)?;
        stream
            .set_read_timeout(Some(RPC_TIMEOUT))
            .map_err(|_| Error::Offline)?;
        stream
            .set_write_timeout(Some(RPC_TIMEOUT))
            .map_err(|_| Error::Offline)?;
        let (socket, _) = client_with_config(
            format!("ws://{address}/"),
            stream,
            Some(WebSocketConfig::default().max_message_size(Some(8 * 1024 * 1024))),
        )
        .map_err(|_| Error::Protocol)?;
        socket
            .get_ref()
            .set_read_timeout(Some(IO_TIMEOUT))
            .map_err(|_| Error::Offline)?;

        let mut client = Self {
            socket,
            request_id: 0,
            requests: HashSet::new(),
            version: String::new(),
            websocket_version: String::new(),
            dirty: true,
            topology_changed: true,
            switching_collection: false,
        };
        let hello = client.wait_for(0, None)?;
        if hello["rpcVersion"].as_u64().unwrap_or(0) < 1 {
            return Err(Error::Protocol);
        }
        let mut identify = json!({"rpcVersion": 1, "eventSubscriptions": 2047});
        if let Some(auth) = hello.get("authentication") {
            let salt = auth["salt"].as_str().ok_or(Error::Protocol)?;
            let challenge = auth["challenge"].as_str().ok_or(Error::Protocol)?;
            if password.is_empty() {
                return Err(Error::Authentication);
            }
            let secret = Zeroizing::new(digest([password, salt]));
            identify["authentication"] = digest([secret.as_str(), challenge]).into();
        }
        client.send(1, identify)?;
        let identified = client.wait_for(2, None)?;
        if identified["negotiatedRpcVersion"].as_u64() != Some(1) {
            return Err(Error::Protocol);
        }
        let version = client.call("GetVersion", json!({}))?;
        client.version = version["obsVersion"].as_str().unwrap_or("").to_owned();
        client.websocket_version = version["obsWebSocketVersion"]
            .as_str()
            .unwrap_or("")
            .to_owned();
        client.requests = version["availableRequests"]
            .as_array()
            .ok_or(Error::Protocol)?
            .iter()
            .filter_map(Value::as_str)
            .map(str::to_owned)
            .collect();
        Ok(client)
    }

    pub fn call(&mut self, name: &str, fields: Value) -> Result<Value, Error> {
        if name != "GetVersion" && !self.requests.contains(name) {
            return Err(Error::Unsupported);
        }
        let id = self.next_id();
        self.send(6, request(name, fields, Some(&id)))?;
        let reply = self.wait_for(7, Some(&id))?;
        response(reply)
    }

    pub fn batch(&mut self, calls: &[(&str, Value)]) -> Result<Vec<Option<Value>>, Error> {
        let mut results = (0..calls.len()).map(|_| None).collect::<Vec<_>>();
        // OBS executes this batch serially; keep the host responsive on large collections.
        for (chunk, slots) in calls.chunks(48).zip(results.chunks_mut(48)) {
            let requests = chunk
                .iter()
                .enumerate()
                .filter(|(_, (name, _))| self.requests.contains(*name))
                .map(|(i, (name, fields))| request(name, fields.clone(), Some(&i.to_string())))
                .collect::<Vec<_>>();
            if requests.is_empty() {
                continue;
            }
            let id = self.next_id();
            self.send(8, json!({
                "requestId": id, "executionType": 0, "haltOnFailure": false, "requests": requests,
            }))?;
            let mut reply = self.wait_for(9, Some(&id))?;
            for item in reply["results"].as_array_mut().ok_or(Error::Protocol)? {
                let index = item["requestId"]
                    .as_str()
                    .and_then(|value| value.parse::<usize>().ok());
                if let Some(slot) = index.and_then(|index| slots.get_mut(index)) {
                    *slot = response(item.take()).ok();
                }
            }
        }
        Ok(results)
    }

    pub fn poll(&mut self) -> Result<(), Error> {
        // Process a bounded burst without waiting on the socket once it is drained.
        for _ in 0..16 {
            if self.read()?.is_none() {
                break;
            }
        }
        Ok(())
    }

    fn next_id(&mut self) -> String {
        self.request_id += 1;
        self.request_id.to_string()
    }

    fn send(&mut self, op: u64, data: Value) -> Result<(), Error> {
        self.socket
            .send(Message::text(json!({"op": op, "d": data}).to_string()))
            .map_err(|_| Error::Offline)
    }

    fn wait_for(&mut self, op: u64, id: Option<&str>) -> Result<Value, Error> {
        let end = Instant::now() + RPC_TIMEOUT;
        while Instant::now() < end {
            if let Some(mut value) = self.read()?
                && value["op"].as_u64() == Some(op)
                && (id.is_none() || id == value["d"]["requestId"].as_str())
            {
                return Ok(value["d"].take());
            }
        }
        // The next connection will get a fresh request sequence and state.
        Err(Error::Offline)
    }

    fn read(&mut self) -> Result<Option<Value>, Error> {
        match self.socket.read() {
            Ok(Message::Text(text)) => {
                let value: Value = serde_json::from_str(&text).map_err(|_| Error::Protocol)?;
                if value["op"].as_u64() == Some(5) {
                    self.event(&value["d"]);
                }
                Ok(Some(value))
            }
            Ok(Message::Close(frame)) => {
                if frame.is_some_and(|frame| u16::from(frame.code) == 4009) {
                    Err(Error::Authentication)
                } else {
                    Err(Error::Offline)
                }
            }
            Ok(Message::Ping(_)) => {
                self.socket.flush().map_err(|_| Error::Offline)?;
                Ok(Some(Value::Null))
            }
            Ok(_) => Ok(Some(Value::Null)),
            Err(tungstenite::Error::Io(error))
                if matches!(
                    error.kind(),
                    io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut
                ) =>
            {
                Ok(None)
            }
            Err(_) => Err(Error::Offline),
        }
    }

    fn event(&mut self, data: &Value) {
        let name = data["eventType"].as_str().unwrap_or_default();
        match name {
            "CurrentSceneCollectionChanging" => self.switching_collection = true,
            "CurrentSceneCollectionChanged" => self.switching_collection = false,
            _ => {}
        }
        if matches!(
            name,
            "CurrentSceneCollectionChanged"
                | "SceneListChanged"
                | "SceneNameChanged"
                | "SceneItemCreated"
                | "SceneItemRemoved"
                | "SceneItemListReindexed"
                | "SceneItemEnableStateChanged"
                | "InputCreated"
                | "InputRemoved"
                | "InputNameChanged"
                | "SourceFilterCreated"
                | "SourceFilterRemoved"
                | "SourceFilterNameChanged"
                | "SourceFilterListReindexed"
                | "SourceFilterEnableStateChanged"
        ) {
            self.topology_changed = true;
        }
        self.dirty = true;
    }
}

fn request(name: &str, fields: Value, id: Option<&str>) -> Value {
    let mut payload = json!({"requestType": name, "requestData": fields});
    if let Some(id) = id {
        payload["requestId"] = id.into();
    }
    payload
}

fn response(mut reply: Value) -> Result<Value, Error> {
    let status = &reply["requestStatus"];
    match status["result"].as_bool() {
        Some(true) => Ok(reply["responseData"].take()),
        Some(false) => Err(Error::Request {
            code: status["code"].as_u64().unwrap_or(0),
            comment: status["comment"]
                .as_str()
                .unwrap_or("")
                .chars()
                .take(220)
                .collect(),
        }),
        None => Err(Error::Protocol),
    }
}

fn digest(parts: [&str; 2]) -> String {
    let mut sha = Sha256::new();
    sha.update(parts[0]);
    sha.update(parts[1]);
    STANDARD.encode(sha.finalize())
}
