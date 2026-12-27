use std::collections::HashMap;
use std::io::{self, Read, Write};
use std::net::{IpAddr, TcpStream};
use std::ops::Deref;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

const MAX_PENDING_LAN: usize = 24;
const MAX_PENDING_PER_IP: usize = 4;
const MAX_AUTHENTICATED_PER_IP: usize = 8;
pub const MAX_AUTHENTICATED: usize = 32;
const HANDSHAKE_LIMIT: Duration = Duration::from_secs(10);
const HANDSHAKE_IO: Duration = Duration::from_secs(4);

#[derive(Default)]
pub struct Admission(Mutex<Connections>);

#[derive(Default)]
struct Connections {
    pending: HashMap<IpAddr, usize>,
    authenticated: HashMap<IpAddr, usize>,
}

impl Admission {
    pub fn accept(self: &Arc<Self>, address: IpAddr) -> Option<Connection> {
        let address = if address.is_loopback() {
            IpAddr::from([127, 0, 0, 1])
        } else {
            address.to_canonical()
        };
        let mut state = self.0.lock().unwrap();
        let lan = state.pending.iter().filter(|(ip, _)| !ip.is_loopback());
        if !address.is_loopback() && lan.map(|(_, count)| count).sum::<usize>() >= MAX_PENDING_LAN {
            return None;
        }
        let count = state.pending.entry(address).or_default();
        if *count >= MAX_PENDING_PER_IP {
            return None;
        }
        *count += 1;
        Some(Connection {
            admission: Arc::clone(self),
            address,
            authenticated: false,
        })
    }
}

pub struct Connection {
    admission: Arc<Admission>,
    address: IpAddr,
    authenticated: bool,
}

impl Connection {
    pub fn authenticate(&mut self) -> io::Result<()> {
        let mut state = self.admission.0.lock().unwrap();
        if self.authenticated {
            return Ok(());
        }
        let at_capacity = state.authenticated.values().sum::<usize>() >= MAX_AUTHENTICATED;
        let at_ip_capacity = !self.address.is_loopback()
            && state.authenticated.get(&self.address).copied().unwrap_or(0)
                >= MAX_AUTHENTICATED_PER_IP;
        if at_capacity || at_ip_capacity {
            return Err(io::Error::from(io::ErrorKind::ConnectionRefused));
        }
        release(&mut state.pending, self.address);
        *state.authenticated.entry(self.address).or_default() += 1;
        self.authenticated = true;
        Ok(())
    }
}

impl Drop for Connection {
    fn drop(&mut self) {
        let mut state = self.admission.0.lock().unwrap();
        if self.authenticated {
            release(&mut state.authenticated, self.address);
        } else {
            release(&mut state.pending, self.address);
        }
    }
}

fn release(slots: &mut HashMap<IpAddr, usize>, address: IpAddr) {
    let count = slots.get_mut(&address).expect("reserved connection slot");
    *count -= 1;
    if *count == 0 {
        slots.remove(&address);
    }
}

pub struct HandshakeStream {
    stream: TcpStream,
    deadline: Option<Instant>,
}

impl HandshakeStream {
    pub fn new(stream: TcpStream, accepted: Instant) -> Self {
        Self {
            stream,
            deadline: Some(accepted + HANDSHAKE_LIMIT),
        }
    }

    pub fn finish(&mut self, read_timeout: Duration) -> io::Result<()> {
        self.remaining()?;
        self.stream.set_read_timeout(Some(read_timeout))?;
        self.stream.set_write_timeout(Some(HANDSHAKE_IO))?;
        self.deadline = None;
        Ok(())
    }

    fn remaining(&self) -> io::Result<Option<Duration>> {
        self.deadline
            .map(|deadline| {
                deadline
                    .checked_duration_since(Instant::now())
                    .filter(|time| !time.is_zero())
                    .map(|time| time.min(HANDSHAKE_IO))
                    .ok_or_else(|| io::ErrorKind::TimedOut.into())
            })
            .transpose()
    }
}

impl Deref for HandshakeStream {
    type Target = TcpStream;

    fn deref(&self) -> &Self::Target {
        &self.stream
    }
}

impl Read for HandshakeStream {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        if let Some(timeout) = self.remaining()? {
            self.stream.set_read_timeout(Some(timeout))?;
        }
        self.stream.read(buffer)
    }
}

impl Write for HandshakeStream {
    fn write(&mut self, buffer: &[u8]) -> io::Result<usize> {
        if let Some(timeout) = self.remaining()? {
            self.stream.set_write_timeout(Some(timeout))?;
        }
        self.stream.write(buffer)
    }

    fn flush(&mut self) -> io::Result<()> {
        self.remaining()?;
        self.stream.flush()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::TcpListener;

    #[test]
    fn pending_capacity_is_separate_and_loopback_has_reserved_capacity() {
        let admission = Arc::new(Admission::default());
        let remote = IpAddr::from([192, 0, 2, 1]);
        let pending: Vec<_> = (0..MAX_PENDING_PER_IP)
            .map(|_| admission.accept(remote).unwrap())
            .collect();
        assert!(admission.accept(remote).is_none());
        let mut control = admission.accept(IpAddr::from([127, 0, 0, 1])).unwrap();
        control.authenticate().unwrap();
        let all_others: Vec<_> = (0..MAX_PENDING_LAN - MAX_PENDING_PER_IP)
            .map(|i| {
                admission
                    .accept(IpAddr::from([192, 0, 2, (i + 2) as u8]))
                    .unwrap()
            })
            .collect();
        assert!(admission.accept(IpAddr::from([192, 0, 2, 255])).is_none());
        assert!(admission.accept(IpAddr::from([127, 0, 0, 1])).is_some());
        drop(pending);
        assert!(admission.accept(remote).is_some());
        drop(all_others);
    }

    #[test]
    fn an_expired_handshake_cannot_read_or_write() {
        let listener = TcpListener::bind(("127.0.0.1", 0)).unwrap();
        let _control = TcpStream::connect(listener.local_addr().unwrap()).unwrap();
        let (socket, _) = listener.accept().unwrap();
        let mut reading = HandshakeStream::new(socket, Instant::now() - HANDSHAKE_LIMIT);
        assert_eq!(
            reading.read(&mut [0; 1]).unwrap_err().kind(),
            io::ErrorKind::TimedOut
        );
        assert_eq!(
            reading.write(&[0; 1]).unwrap_err().kind(),
            io::ErrorKind::TimedOut
        );
        assert!(reading.finish(Duration::from_millis(50)).is_err());
    }
}
