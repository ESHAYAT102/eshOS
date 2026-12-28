//! Just enough HTTP/1.1 for a server on this machine: requests, and the event
//! stream.

use std::io::{BufRead, BufReader, Error, Read, Write};
use std::net::TcpStream;
use std::time::Duration;

#[derive(Clone)]
pub struct Http {
    pub port: u16,
    /// The whole `Authorization` value.
    pub auth: String,
}

pub fn basic(user: &str, password: &str) -> String {
    format!("Basic {}", base64(format!("{user}:{password}").as_bytes()))
}

pub fn base64(data: &[u8]) -> String {
    const ABC: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(data.len().div_ceil(3) * 4);
    for chunk in data.chunks(3) {
        let n = chunk.iter().enumerate().fold(0u32, |n, (i, &b)| n | (b as u32) << (16 - 8 * i));
        for i in 0..4 {
            out.push(if i <= chunk.len() { ABC[(n >> (18 - 6 * i)) as usize & 63] as char } else { '=' });
        }
    }
    out
}

/// The body of a chunked response.
struct Chunked<R: BufRead> {
    inner: R,
    left: usize,
    over: bool,
}

impl<R: BufRead> Read for Chunked<R> {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        while self.left == 0 {
            if self.over {
                return Ok(0);
            }
            let mut line = String::new();
            if self.inner.read_line(&mut line)? == 0 {
                return Ok(0);
            }
            let size = line.trim().split(';').next().unwrap_or_default();
            if size.is_empty() {
                continue; // the line end after the previous chunk
            }
            self.left = usize::from_str_radix(size, 16).map_err(|_| Error::other("bad chunk"))?;
            self.over = self.left == 0;
        }
        let want = buf.len().min(self.left);
        let got = self.inner.read(&mut buf[..want])?;
        if got == 0 {
            return Err(Error::other("cut off"));
        }
        self.left -= got;
        Ok(got)
    }
}

type Body = BufReader<Box<dyn Read + Send>>;

/// The status, and the body still to be read.
fn answer(stream: impl Read + Send + 'static) -> std::io::Result<(u16, Body)> {
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    reader.read_line(&mut line)?;
    let status = line.split_whitespace().nth(1).and_then(|s| s.parse().ok()).ok_or_else(|| Error::other("no status"))?;
    let (mut chunked, mut length) = (false, None);
    loop {
        line.clear();
        if reader.read_line(&mut line)? == 0 || line.trim().is_empty() {
            break;
        }
        let low = line.to_ascii_lowercase();
        chunked |= low.starts_with("transfer-encoding:") && low.contains("chunked");
        if let Some(v) = low.strip_prefix("content-length:") {
            length = v.trim().parse::<u64>().ok();
        }
    }
    let body: Box<dyn Read + Send> = match length {
        _ if chunked => Box::new(Chunked { inner: reader, left: 0, over: false }),
        _ if status == 204 => Box::new(std::io::empty()),
        Some(n) => Box::new(reader.take(n)),
        None => Box::new(reader),
    };
    Ok((status, BufReader::new(body)))
}

impl Http {
    fn open(&self, method: &str, path: &str, body: &str, wait: Option<Duration>) -> std::io::Result<(u16, Body)> {
        let mut s = TcpStream::connect(("127.0.0.1", self.port))?;
        s.set_nodelay(true)?;
        s.set_read_timeout(wait)?;
        let request = format!(
            "{method} {path} HTTP/1.1\r\nHost: 127.0.0.1:{}\r\nAuthorization: {}\r\n\
             Content-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
            self.port,
            self.auth,
            body.len()
        );
        s.write_all(request.as_bytes())?;
        answer(s)
    }

    pub fn request(&self, method: &str, path: &str, body: &str) -> Result<(u16, String), String> {
        let (status, mut reader) =
            self.open(method, path, body, Some(Duration::from_secs(30))).map_err(|e| e.to_string())?;
        let mut text = String::new();
        reader.read_to_string(&mut text).map_err(|e| e.to_string())?;
        Ok((status, text))
    }

    /// A stream of server-sent events: its lines, without a time limit.
    pub fn events(&self, path: &str) -> Result<impl BufRead + Send + use<>, String> {
        let (status, reader) = self.open("GET", path, "", None).map_err(|e| e.to_string())?;
        if status != 200 {
            return Err(format!("status {status}"));
        }
        Ok(reader)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encodes_the_sign_in() {
        assert_eq!(basic("opencode", "secret"), "Basic b3BlbmNvZGU6c2VjcmV0");
        assert_eq!(basic("a", "bc"), "Basic YTpiYw==");
    }

    #[test]
    fn reads_a_chunked_event_stream() {
        let raw = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n6\r\ndata: \r\n8\r\n{\"a\":1}\n\r\n0\r\n\r\n";
        let (status, body) = answer(std::io::Cursor::new(raw)).unwrap();
        assert_eq!(status, 200);
        assert_eq!(body.lines().next().unwrap().unwrap(), "data: {\"a\":1}");
    }
}
