use std::collections::VecDeque;
use std::fs::{File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::windows::io::AsRawHandle;
use std::ptr::null_mut;
use std::thread;
use std::time::{Duration, Instant};

use serde_json::{Value, json};
use windows_sys::Win32::System::Pipes::PeekNamedPipe;

const MAX_FRAME: usize = 1024 * 1024;
const POLL: Duration = Duration::from_millis(20);
pub const COMMAND_TIMEOUT: Duration = Duration::from_secs(3);

pub enum RpcError {
    Offline,
    Rejected,
}

pub struct Rpc {
    file: File,
    buffer: Vec<u8>,
    events: VecDeque<Value>,
    nonce: u64,
}

impl Rpc {
    pub fn connect(client_id: &str) -> Result<Self, RpcError> {
        let file = (0..10)
            .find_map(|index| {
                OpenOptions::new()
                    .read(true)
                    .write(true)
                    .open(format!(r"\\?\pipe\discord-ipc-{index}"))
                    .ok()
            })
            .ok_or(RpcError::Offline)?;
        let mut rpc = Self {
            file,
            buffer: Vec::new(),
            events: VecDeque::new(),
            nonce: 0,
        };
        rpc.send(
            0,
            &serde_json::to_vec(&json!({"v":1, "client_id":client_id}))
                .map_err(|_| RpcError::Offline)?,
        )?;
        let deadline = Instant::now() + COMMAND_TIMEOUT;
        while Instant::now() < deadline {
            for packet in rpc.read()? {
                if packet.get("evt").and_then(Value::as_str) == Some("READY") {
                    return Ok(rpc);
                }
            }
            thread::sleep(POLL);
        }
        Err(RpcError::Offline)
    }

    pub fn command(
        &mut self,
        name: &str,
        args: Value,
        event: Option<&str>,
        timeout: Duration,
    ) -> Result<Value, RpcError> {
        self.nonce = self.nonce.wrapping_add(1);
        let nonce = self.nonce.to_string();
        let mut packet = json!({"cmd":name, "nonce":nonce, "args":args});
        if let Some(event) = event {
            packet["evt"] = json!(event);
        }
        self.send(
            1,
            &serde_json::to_vec(&packet).map_err(|_| RpcError::Offline)?,
        )?;
        let deadline = Instant::now() + timeout;
        while Instant::now() < deadline {
            let mut reply = None;
            for packet in self.read()? {
                if packet["nonce"].as_str() == Some(&nonce) {
                    reply = Some(if packet["evt"] == "ERROR" {
                        Err(RpcError::Rejected)
                    } else {
                        Ok(packet["data"].clone())
                    });
                } else if packet["cmd"] == "DISPATCH" {
                    if self.events.len() == 256 {
                        self.events.pop_front();
                    }
                    self.events.push_back(packet);
                }
            }
            if let Some(reply) = reply {
                return reply;
            }
            thread::sleep(POLL);
        }
        Err(RpcError::Offline)
    }

    pub fn events(&mut self) -> Result<Vec<Value>, RpcError> {
        let pending = self.read()?;
        Ok(self
            .events
            .drain(..)
            .chain(pending)
            .filter(|item| item["cmd"] == "DISPATCH")
            .collect())
    }

    fn send(&mut self, opcode: u32, payload: &[u8]) -> Result<(), RpcError> {
        let mut packet = Vec::with_capacity(8 + payload.len());
        packet.extend(opcode.to_le_bytes());
        packet.extend((payload.len() as u32).to_le_bytes());
        packet.extend(payload);
        self.file
            .write_all(&packet)
            .map_err(|_| RpcError::Offline)?;
        Ok(())
    }

    fn read(&mut self) -> Result<Vec<Value>, RpcError> {
        let mut available = 0;
        let success = unsafe {
            PeekNamedPipe(
                self.file.as_raw_handle(),
                null_mut(),
                0,
                null_mut(),
                &mut available,
                null_mut(),
            )
        };
        if success == 0 {
            return Err(RpcError::Offline);
        }
        let size = (available as usize).min(MAX_FRAME + 8 - self.buffer.len());
        let current = self.buffer.len();
        self.buffer.resize(current + size, 0);
        if size > 0 {
            let read = self
                .file
                .read(&mut self.buffer[current..])
                .map_err(|_| RpcError::Offline)?;
            self.buffer.truncate(current + read);
        }
        let mut frames = Vec::new();
        while let Some((opcode, length)) =
            frame_header(&self.buffer).map_err(|_| RpcError::Offline)?
        {
            if self.buffer.len() < 8 + length {
                break;
            }
            let payload = self.buffer.drain(..8 + length).skip(8).collect::<Vec<_>>();
            match opcode {
                1 => frames.push(serde_json::from_slice(&payload).map_err(|_| RpcError::Offline)?),
                2 => return Err(RpcError::Offline),
                3 => self.send(4, &payload)?,
                4 => {}
                _ => return Err(RpcError::Offline),
            }
        }
        Ok(frames)
    }
}

fn frame_header(buffer: &[u8]) -> io::Result<Option<(u32, usize)>> {
    let Some(header) = buffer.first_chunk::<8>() else {
        return Ok(None);
    };
    let (opcode, length) = header.split_at(4);
    let length = u32::from_le_bytes(length.try_into().unwrap()) as usize;
    if length > MAX_FRAME {
        return Err(io::ErrorKind::InvalidData.into());
    }
    Ok(Some((
        u32::from_le_bytes(opcode.try_into().unwrap()),
        length,
    )))
}
