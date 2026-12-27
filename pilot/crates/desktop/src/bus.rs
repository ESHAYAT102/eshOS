//! A small D-Bus client. Reading a window takes hundreds of calls, so all of
//! them go out in one write and the answers are read back in large pieces;
//! a general library spends more time on each call than the bus does.
use std::collections::HashMap;
use std::io::{Read, Write};
use std::os::linux::net::SocketAddrExt;
use std::os::unix::net::{SocketAddr, UnixStream};
use std::time::{Duration, Instant};

/// Calls sent before their answers are read. The bus limits what may wait.
const IN_FLIGHT: usize = 512;
/// No answer the reader asks for is near this size.
const MAX_MESSAGE: usize = 32 << 20;

/// Arguments of a call.
#[derive(Default, Clone)]
pub struct Args {
    sig: String,
    data: Vec<u8>,
}

impl Args {
    pub fn new() -> Args {
        Args::default()
    }
    fn sig(mut self, s: &str) -> Args {
        self.sig.push_str(s);
        self
    }
    pub fn u32(self, v: u32) -> Args {
        let mut a = self.sig("u");
        put_u32(&mut a.data, v);
        a
    }
    pub fn i32(self, v: i32) -> Args {
        let mut a = self.sig("i");
        put_u32(&mut a.data, v as u32);
        a
    }
    pub fn bool(self, v: bool) -> Args {
        let mut a = self.sig("b");
        put_u32(&mut a.data, v as u32);
        a
    }
    pub fn str(self, v: &str) -> Args {
        let mut a = self.sig("s");
        put_str(&mut a.data, v);
        a
    }
    pub fn variant_bool(self, v: bool) -> Args {
        let mut a = self.sig("v");
        a.data.extend_from_slice(b"\x01b\0");
        put_u32(&mut a.data, v as u32);
        a
    }
    /// A Collection match rule that asks for every one of `states`, and for
    /// one of `roles` unless there are none.
    pub fn match_rule(self, states: u64, roles: &[u32]) -> Args {
        const ALL: u32 = 1;
        const ANY: u32 = 2;
        let mut a = self.sig("(aiia{ss}iaiiasib)");
        let d = &mut a.data;
        pad(d, 8);
        put_u32(d, 8);
        put_u32(d, states as u32);
        put_u32(d, (states >> 32) as u32);
        put_u32(d, ALL);
        // Attributes and interfaces: none, so anything matches.
        put_u32(d, 0);
        pad(d, 8);
        put_u32(d, ALL);
        if roles.is_empty() {
            put_u32(d, 0);
            put_u32(d, ALL);
        } else {
            let mut bits = [0u32; 5];
            roles.iter().for_each(|r| bits[*r as usize / 32] |= 1 << (r % 32));
            put_u32(d, 4 * bits.len() as u32);
            bits.iter().for_each(|b| put_u32(d, *b));
            put_u32(d, ANY);
        }
        put_u32(d, 0);
        put_u32(d, ALL);
        put_u32(d, 0);
        a
    }
}

fn pad(b: &mut Vec<u8>, to: usize) {
    while !b.len().is_multiple_of(to) {
        b.push(0);
    }
}
fn put_u32(b: &mut Vec<u8>, v: u32) {
    pad(b, 4);
    b.extend_from_slice(&v.to_le_bytes());
}
fn put_str(b: &mut Vec<u8>, s: &str) {
    put_u32(b, s.len() as u32);
    b.extend_from_slice(s.as_bytes());
    b.push(0);
}

/// One method call.
pub struct Call<'a> {
    pub dest: &'a str,
    pub path: &'a str,
    pub iface: &'a str,
    pub method: &'a str,
    pub args: Args,
}

fn encode(out: &mut Vec<u8>, serial: u32, c: &Call) {
    let mut m = vec![b'l', 1, 2, 1]; // little endian, method call, do not start services, version 1
    put_u32(&mut m, c.args.data.len() as u32);
    put_u32(&mut m, serial);
    put_u32(&mut m, 0);
    for (code, kind, value) in [(1u8, b'o', c.path), (2, b's', c.iface), (3, b's', c.method), (6, b's', c.dest)] {
        if !value.is_empty() {
            pad(&mut m, 8);
            m.extend_from_slice(&[code, 1, kind, 0]);
            put_str(&mut m, value);
        }
    }
    if !c.args.sig.is_empty() {
        pad(&mut m, 8);
        m.extend_from_slice(&[8, 1, b'g', 0, c.args.sig.len() as u8]);
        m.extend_from_slice(c.args.sig.as_bytes());
        m.push(0);
    }
    let fields = (m.len() - 16) as u32;
    m[12..16].copy_from_slice(&fields.to_le_bytes());
    pad(&mut m, 8);
    out.extend_from_slice(&m);
    out.extend_from_slice(&c.args.data);
}

/// Reads values out of a message body, in order. Any mismatch gives None.
pub struct Body {
    data: Vec<u8>,
    at: usize,
}

impl Body {
    fn align(&mut self, to: usize) {
        self.at = self.at.next_multiple_of(to);
    }
    fn take(&mut self, n: usize) -> Option<&[u8]> {
        let end = self.at.checked_add(n)?;
        let out = self.data.get(self.at..end)?;
        self.at = end;
        Some(out)
    }
    pub fn u32(&mut self) -> Option<u32> {
        self.align(4);
        Some(u32::from_le_bytes(self.take(4)?.try_into().ok()?))
    }
    pub fn obj_align(&mut self) {
        self.align(8)
    }
    pub fn i32(&mut self) -> Option<i32> {
        self.u32().map(|v| v as i32)
    }
    pub fn bool(&mut self) -> Option<bool> {
        self.u32().map(|v| v != 0)
    }
    pub fn f64(&mut self) -> Option<f64> {
        self.align(8);
        Some(f64::from_le_bytes(self.take(8)?.try_into().ok()?))
    }
    pub fn str(&mut self) -> Option<String> {
        let n = self.u32()? as usize;
        let s = String::from_utf8_lossy(self.take(n)?).into_owned();
        self.take(1)?;
        Some(s)
    }
    fn signature(&mut self) -> Option<String> {
        let n = *self.take(1)?.first()? as usize;
        let s = String::from_utf8_lossy(self.take(n)?).into_owned();
        self.take(1)?;
        Some(s)
    }
    /// An object reference, `(so)`: the bus name and the path.
    pub fn obj(&mut self) -> Option<(String, String)> {
        self.align(8);
        Some((self.str()?, self.str()?))
    }
    /// An array; `item` reads one element, which starts at a multiple of `align`.
    pub fn array<T>(&mut self, align: usize, mut item: impl FnMut(&mut Body) -> Option<T>) -> Option<Vec<T>> {
        let n = self.u32()? as usize;
        self.align(align);
        let end = self.at.checked_add(n).filter(|e| *e <= self.data.len())?;
        let mut out = vec![];
        while self.at < end {
            out.push(item(self)?);
        }
        Some(out)
    }
    /// The values of an `a{sv}` whose key `want` accepts; it reads the value.
    pub fn dict(&mut self, mut want: impl FnMut(&str, &str, &mut Body) -> Option<()>) -> Option<()> {
        self.array(8, |b| {
            b.align(8);
            let key = b.str()?;
            let sig = b.signature()?;
            let start = b.at;
            // Read it if wanted, then step over it from the start either way.
            let _ = want(&key, &sig, b);
            b.at = start;
            b.skip(&sig)
        })
        .map(|_| ())
    }
    /// Opens a variant and gives its signature.
    pub fn variant(&mut self) -> Option<String> {
        self.signature()
    }
    fn skip(&mut self, sig: &str) -> Option<()> {
        let mut rest = sig.as_bytes();
        while !rest.is_empty() {
            rest = self.skip_one(rest, 0)?;
        }
        Some(())
    }
    fn skip_one<'s>(&mut self, sig: &'s [u8], depth: usize) -> Option<&'s [u8]> {
        if depth > 32 {
            return None;
        }
        let tail = &sig[1..];
        match sig[0] {
            b'y' => drop(self.take(1)?),
            b'n' | b'q' => {
                self.align(2);
                self.take(2)?;
            }
            b'u' | b'i' | b'b' | b'h' => drop(self.u32()?),
            b'x' | b't' | b'd' => {
                self.align(8);
                self.take(8)?;
            }
            b's' | b'o' => drop(self.str()?),
            b'g' => drop(self.signature()?),
            b'v' => {
                let inner = self.signature()?;
                let mut rest = inner.as_bytes();
                while !rest.is_empty() {
                    rest = self.skip_one(rest, depth + 1)?;
                }
            }
            b'a' => {
                let n = self.u32()? as usize;
                self.align(match tail.first()? {
                    b'x' | b't' | b'd' | b'(' | b'{' => 8,
                    b'y' | b'g' | b'v' => 1,
                    b'n' | b'q' => 2,
                    _ => 4,
                });
                self.take(n)?;
                return after_one(tail);
            }
            b'(' | b'{' => {
                self.align(8);
                let mut rest = tail;
                while !matches!(rest.first()?, b')' | b'}') {
                    rest = self.skip_one(rest, depth + 1)?;
                }
                return Some(&rest[1..]);
            }
            _ => return None,
        }
        Some(tail)
    }
}

/// What follows the first complete type of a signature.
fn after_one(sig: &[u8]) -> Option<&[u8]> {
    match sig.first()? {
        b'a' => after_one(&sig[1..]),
        b'(' | b'{' => {
            let mut depth = 0;
            for (i, c) in sig.iter().enumerate() {
                match c {
                    b'(' | b'{' => depth += 1,
                    b')' | b'}' => depth -= 1,
                    _ => {}
                }
                if depth == 0 {
                    return Some(&sig[i + 1..]);
                }
            }
            None
        }
        _ => Some(&sig[1..]),
    }
}

/// Why a call has no answer.
#[derive(Debug, Clone, PartialEq)]
pub enum Fail {
    /// The other side answered with an error.
    Refused(String),
    /// No answer in time.
    Timeout,
    /// The connection is gone.
    Closed,
}

pub type Reply = Result<Body, Fail>;

pub struct Conn {
    stream: UnixStream,
    serial: u32,
    buf: Vec<u8>,
    dead: bool,
}

impl Conn {
    /// `address` as D-Bus writes it: "unix:path=…,guid=…", several with ";".
    pub fn open(address: &str) -> Result<Conn, String> {
        let mut error = "no usable address".to_string();
        for one in address.split(';') {
            match dial(one) {
                Ok(stream) => return Conn::greet(stream),
                Err(e) => error = e,
            }
        }
        Err(error)
    }

    pub fn session() -> Result<Conn, String> {
        let address = std::env::var("DBUS_SESSION_BUS_ADDRESS")
            .or_else(|_| std::env::var("XDG_RUNTIME_DIR").map(|d| format!("unix:path={d}/bus")))
            .map_err(|_| "there is no session bus".to_string())?;
        Conn::open(&address)
    }

    fn greet(mut stream: UnixStream) -> Result<Conn, String> {
        let e = |e: std::io::Error| e.to_string();
        stream.set_read_timeout(Some(Duration::from_secs(2))).map_err(e)?;
        stream.set_write_timeout(Some(Duration::from_secs(2))).map_err(e)?;
        // The user is taken from the socket itself, so no name is sent along.
        stream.write_all(b"\0AUTH EXTERNAL\r\nDATA\r\n").map_err(e)?;
        let mut line = vec![];
        let mut byte = [0u8; 1];
        loop {
            if stream.read(&mut byte).map_err(e)? == 0 || line.len() > 4096 {
                return Err("the bus closed the connection".into());
            }
            line.push(byte[0]);
            if line.ends_with(b"\r\n") {
                if line.starts_with(b"OK") {
                    break;
                }
                if line.starts_with(b"REJECTED") || line.starts_with(b"ERROR") {
                    return Err("the bus refused the connection".into());
                }
                line.clear();
            }
        }
        stream.write_all(b"BEGIN\r\n").map_err(e)?;
        let mut conn = Conn { stream, serial: 0, buf: Vec::with_capacity(1 << 16), dead: false };
        conn.call(&bus_call("Hello", Args::new()), Duration::from_secs(2))
            .map_err(|e| format!("the bus did not answer: {e:?}"))?;
        Ok(conn)
    }

    pub fn dead(&self) -> bool {
        self.dead
    }

    pub fn call(&mut self, call: &Call, timeout: Duration) -> Reply {
        self.batch(std::slice::from_ref(call), timeout).pop().unwrap_or(Err(Fail::Closed))
    }

    /// Sends them all and waits for the answers, which come back in the same
    /// order. `timeout` is for the whole batch; what is missing by then fails.
    pub fn batch(&mut self, calls: &[Call], timeout: Duration) -> Vec<Reply> {
        let end = Instant::now() + timeout;
        let mut out: Vec<Reply> = calls.iter().map(|_| Err(Fail::Timeout)).collect();
        let mut waiting: HashMap<u32, usize> = HashMap::with_capacity(calls.len().min(IN_FLIGHT));
        let mut sent = 0;
        let mut wire = vec![];
        while !self.dead && (sent < calls.len() || !waiting.is_empty()) {
            if sent < calls.len() && waiting.len() <= IN_FLIGHT / 2 {
                wire.clear();
                while sent < calls.len() && waiting.len() < IN_FLIGHT {
                    self.serial = self.serial.checked_add(1).unwrap_or(1);
                    encode(&mut wire, self.serial, &calls[sent]);
                    waiting.insert(self.serial, sent);
                    sent += 1;
                }
                if self.stream.write_all(&wire).is_err() {
                    self.dead = true;
                    break;
                }
            }
            match self.next_message(end) {
                Ok(Some(m)) => {
                    if let Some(i) = m.reply_to.and_then(|s| waiting.remove(&s)) {
                        out[i] = m.into_reply();
                    }
                }
                Ok(None) => break,
                Err(_) => self.dead = true,
            }
        }
        if self.dead {
            for r in &mut out {
                if matches!(r, Err(Fail::Timeout)) {
                    *r = Err(Fail::Closed);
                }
            }
        }
        out
    }

    /// The next whole message, or None when `end` passes first.
    fn next_message(&mut self, end: Instant) -> std::io::Result<Option<Message>> {
        loop {
            if let Some(size) = message_size(&self.buf)? {
                if self.buf.len() >= size {
                    let m = Message::parse(&self.buf[..size]);
                    self.buf.drain(..size);
                    return Ok(Some(m));
                }
            }
            let left = end.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return Ok(None);
            }
            self.stream.set_read_timeout(Some(left.max(Duration::from_micros(100))))?;
            let old = self.buf.len();
            self.buf.resize(old + (1 << 16), 0);
            let got = self.stream.read(&mut self.buf[old..]);
            self.buf.truncate(old + *got.as_ref().unwrap_or(&0));
            match got {
                Ok(0) => return Err(std::io::ErrorKind::UnexpectedEof.into()),
                Ok(_) => {}
                Err(e) => match e.kind() {
                    std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut => return Ok(None),
                    std::io::ErrorKind::Interrupted => {}
                    _ => return Err(e),
                },
            }
        }
    }
}

/// A call to the bus itself.
pub fn bus_call(method: &str, args: Args) -> Call<'_> {
    Call { dest: "org.freedesktop.DBus", path: "/org/freedesktop/DBus", iface: "org.freedesktop.DBus", method, args }
}

fn dial(address: &str) -> Result<UnixStream, String> {
    let rest = address.strip_prefix("unix:").ok_or("only unix buses work")?;
    for part in rest.split(',') {
        if let Some(path) = part.strip_prefix("path=") {
            return UnixStream::connect(unescape(path)).map_err(|e| e.to_string());
        }
        if let Some(name) = part.strip_prefix("abstract=") {
            let addr = SocketAddr::from_abstract_name(unescape(name)).map_err(|e| e.to_string())?;
            return UnixStream::connect_addr(&addr).map_err(|e| e.to_string());
        }
    }
    Err("the bus address has no path".into())
}

fn unescape(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = vec![];
    let mut i = 0;
    while i < b.len() {
        let hex = (b[i] == b'%').then(|| s.get(i + 1..i + 3).and_then(|h| u8::from_str_radix(h, 16).ok())).flatten();
        out.push(hex.unwrap_or(b[i]));
        i += if hex.is_some() { 3 } else { 1 };
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn le(b: &[u8], at: usize) -> usize {
    b.get(at..at + 4).map_or(0, |v| u32::from_le_bytes([v[0], v[1], v[2], v[3]]) as usize)
}

fn message_size(b: &[u8]) -> std::io::Result<Option<usize>> {
    if b.len() < 16 {
        return Ok(None);
    }
    let size = 16 + le(b, 12).next_multiple_of(8) + le(b, 4);
    if b[0] != b'l' || size > MAX_MESSAGE {
        return Err(std::io::ErrorKind::InvalidData.into());
    }
    Ok(Some(size))
}

struct Message {
    kind: u8,
    reply_to: Option<u32>,
    error: String,
    body: Body,
}

impl Message {
    fn parse(b: &[u8]) -> Message {
        let fields_end = 16 + le(b, 12);
        let mut head = Body { data: b[..fields_end].to_vec(), at: 16 };
        let (mut reply_to, mut error) = (None, String::new());
        while head.at < fields_end {
            head.align(8);
            let Some(code) = head.take(1).map(|c| c[0]) else { break };
            let Some(sig) = head.signature() else { break };
            let start = head.at;
            match code {
                4 => error = head.str().unwrap_or_default(),
                5 => reply_to = head.u32(),
                _ => {}
            }
            head.at = start;
            if head.skip(&sig).is_none() {
                break;
            }
        }
        let body = Body { data: b[fields_end.next_multiple_of(8)..].to_vec(), at: 0 };
        Message { kind: b[1], reply_to, error, body }
    }
    fn into_reply(self) -> Reply {
        if self.kind == 2 { Ok(self.body) } else { Err(Fail::Refused(self.error)) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_call_is_written_and_read_back() {
        let mut wire = vec![];
        let args = Args::new().str("héllo").i32(-3).variant_bool(true);
        encode(&mut wire, 7, &Call { dest: ":1.2", path: "/a", iface: "x.Y", method: "Do", args });
        assert_eq!(message_size(&wire).unwrap(), Some(wire.len()));
        let mut m = Message::parse(&wire);
        assert_eq!((m.kind, m.reply_to), (1, None));
        assert_eq!(m.body.str().as_deref(), Some("héllo"));
        assert_eq!(m.body.i32(), Some(-3));
        assert_eq!(m.body.variant().as_deref(), Some("b"));
        assert_eq!(m.body.bool(), Some(true));
        assert_eq!(m.body.u32(), None);
    }

    #[test]
    fn a_match_rule_has_the_right_shape() {
        for roles in [&[][..], &[7, 130]] {
            let a = Args::new().match_rule(1 << 25, roles);
            let mut b = Body { data: a.data, at: 0 };
            assert!(b.skip(&a.sig).is_some());
            assert_eq!(b.at, b.data.len());
        }
    }

    #[test]
    fn unwanted_values_are_stepped_over() {
        // {"A": v(a(so)), "B": v("x")}
        let mut d = vec![];
        put_u32(&mut d, 0);
        pad(&mut d, 8);
        put_str(&mut d, "A");
        d.extend_from_slice(b"\x05a(so)\0");
        put_u32(&mut d, 0);
        let len_at = d.len() - 4;
        pad(&mut d, 8);
        let start = d.len();
        put_str(&mut d, ":1.1");
        put_str(&mut d, "/p");
        let n = (d.len() - start) as u32;
        d[len_at..len_at + 4].copy_from_slice(&n.to_le_bytes());
        pad(&mut d, 8);
        put_str(&mut d, "B");
        d.extend_from_slice(b"\x01s\0");
        put_str(&mut d, "x");
        let total = (d.len() - 8) as u32;
        d[..4].copy_from_slice(&total.to_le_bytes());
        let mut seen = String::new();
        Body { data: d, at: 0 }.dict(|k, _, b| {
            if k == "B" {
                seen = b.str()?;
            }
            Some(())
        });
        assert_eq!(seen, "x");
    }

    #[test]
    fn a_broken_message_is_not_a_crash() {
        for n in 0..64 {
            let b = vec![0xffu8; n];
            let mut body = Body { data: b, at: 0 };
            assert!(body.array(8, |b| b.obj()).is_none_or(|v| v.is_empty()));
        }
        assert_eq!(unescape("/tmp/a%20b"), "/tmp/a b");
        assert!(message_size(&[b'l', 2, 0, 1, 255, 255, 255, 255, 0, 0, 0, 0, 0, 0, 0, 0]).is_err());
    }
}
