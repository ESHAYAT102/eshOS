//! The local whisper.cpp server: `POST /inference` with a WAV file, by hand.
use crate::speech::RATE;
use crate::{Msg, Source, clean, home};
use std::io::{Read, Write};
use std::net::{Shutdown, SocketAddr, TcpStream};
use std::sync::mpsc::Sender;
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// Where the server listens. `PILOT_WHISPER` (an address and port) is for tests.
fn address() -> SocketAddr {
    std::env::var("PILOT_WHISPER").ok().and_then(|a| a.parse().ok()).unwrap_or_else(|| SocketAddr::from(([127, 0, 0, 1], 8178)))
}

pub fn detect() -> Source {
    let running = answering();
    let installed = running || home(".local/opt/whisper/whisper-server").is_file() || crate::has("whisper-server");
    let detail = match (installed, running) {
        (_, true) => "",
        (true, false) => "The whisper server is not answering",
        (false, false) => "Not installed",
    };
    Source { id: "whisper".into(), name: "Whisper".into(), installed, running, detail: detail.into() }
}

/// The port alone is no proof: something else may hold it.
fn answering() -> bool {
    let ask = || -> std::io::Result<bool> {
        let mut s = TcpStream::connect_timeout(&address(), Duration::from_millis(200))?;
        s.set_read_timeout(Some(Duration::from_millis(400)))?;
        s.write_all(b"GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")?;
        let mut page = String::new();
        let _ = s.take(20_000).read_to_string(&mut page);
        Ok(page.to_lowercase().contains("whisper"))
    };
    ask().unwrap_or(false)
}

pub fn wav(sound: &[i16]) -> Vec<u8> {
    let len = sound.len() as u32 * 2;
    let mut out = Vec::with_capacity(44 + len as usize);
    out.extend(b"RIFF");
    out.extend((36 + len).to_le_bytes());
    out.extend(b"WAVEfmt ");
    out.extend(16u32.to_le_bytes());
    out.extend(1u16.to_le_bytes()); // PCM
    out.extend(1u16.to_le_bytes()); // mono
    out.extend((RATE as u32).to_le_bytes());
    out.extend((RATE as u32 * 2).to_le_bytes());
    out.extend(2u16.to_le_bytes());
    out.extend(16u16.to_le_bytes());
    out.extend(b"data");
    out.extend(len.to_le_bytes());
    out.extend(sound.iter().flat_map(|s| s.to_le_bytes()));
    out
}

const BOUNDARY: &str = "pilot-3f9c1e7a5b2d";

fn request(sound: &[i16]) -> Vec<u8> {
    let mut body = Vec::new();
    let mut field = |name: &str, value: &str| {
        body.extend(format!("--{BOUNDARY}\r\nContent-Disposition: form-data; name=\"{name}\"\r\n\r\n{value}\r\n").bytes());
    };
    field("response_format", "json");
    field("temperature", "0");
    if let Some(ctx) = context(sound.len()) {
        field("audio_ctx", &ctx.to_string());
    }
    body.extend(format!("--{BOUNDARY}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\nContent-Type: audio/wav\r\n\r\n").bytes());
    body.extend(wav(sound));
    body.extend(format!("\r\n--{BOUNDARY}--\r\n").bytes());
    let mut all = format!(
        "POST /inference HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Type: multipart/form-data; boundary={BOUNDARY}\r\nContent-Length: {}\r\n\r\n",
        body.len()
    )
    .into_bytes();
    all.extend(body);
    all
}

/// The model looks at 30 s of sound however short the recording is. Looking only
/// at what there is (50 steps a second, and some room) is several times faster.
/// Below 400 steps it starts to mishear and to repeat itself.
fn context(samples: usize) -> Option<usize> {
    let steps = samples * 50 / RATE + 100;
    (steps < 1500).then(|| steps.max(400))
}

/// One pass over the sound, in the background. Dropping it ends it, and the
/// server then stops working on it.
pub struct Pass {
    line: Arc<Mutex<(Option<TcpStream>, bool)>>,
}

impl Pass {
    pub fn start(pass: u64, sound: &[i16], to: Sender<Msg>) -> Pass {
        let line: Arc<Mutex<(Option<TcpStream>, bool)>> = Arc::default();
        let (request, mine) = (request(sound), line.clone());
        std::thread::spawn(move || {
            let result = ask(&request, &mine).map(|t| clean(unstuck(&t)));
            if !mine.lock().unwrap().1 {
                let _ = to.send(Msg::Words { pass, result });
            }
        });
        Pass { line }
    }
}

impl Drop for Pass {
    fn drop(&mut self) {
        let mut line = self.line.lock().unwrap();
        line.1 = true;
        if let Some(s) = line.0.take() {
            let _ = s.shutdown(Shutdown::Both);
        }
    }
}

fn ask(request: &[u8], line: &Mutex<(Option<TcpStream>, bool)>) -> Result<String, String> {
    let down = |_| "The whisper server is not answering".to_string();
    let mut s = TcpStream::connect_timeout(&address(), Duration::from_millis(500)).map_err(down)?;
    let _ = s.set_nodelay(true);
    let _ = s.set_read_timeout(Some(Duration::from_secs(60)));
    {
        let mut line = line.lock().unwrap();
        if line.1 {
            return Err(String::new());
        }
        line.0 = s.try_clone().ok();
    }
    s.write_all(request).map_err(down)?;
    let mut reply = Vec::new();
    s.read_to_end(&mut reply).map_err(down)?;
    answer(&reply)
}

fn answer(reply: &[u8]) -> Result<String, String> {
    let at = reply.windows(4).position(|w| w == b"\r\n\r\n").ok_or("The whisper server is not answering")?;
    let head = String::from_utf8_lossy(&reply[..at]);
    if head.split_whitespace().nth(1) != Some("200") {
        return Err("The whisper server could not read the recording".into());
    }
    let body: serde_json::Value = serde_json::from_slice(&reply[at + 4..]).map_err(|_| "The whisper server gave no words")?;
    body["text"].as_str().map(String::from).ok_or_else(|| "The whisper server gave no words".into())
}

/// The model can get stuck on short sound and write one sentence over and over.
fn unstuck(text: &str) -> &str {
    let text = text.trim();
    let Some(end) = text.find(['.', '!', '?']) else { return text };
    let first = &text[..=end];
    let mut times = 0;
    let mut rest = text;
    while let Some(more) = rest.strip_prefix(first) {
        times += 1;
        rest = more.trim_start();
    }
    if times > 3 && first.starts_with(rest) { first } else { text }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_the_servers_answer() {
        assert_eq!(answer(b"HTTP/1.1 200 OK\r\nContent-Length: 20\r\n\r\n{\"text\":\" Hi.\\n\"}").unwrap(), " Hi.\n");
        assert!(answer(b"HTTP/1.1 500 Oops\r\n\r\n{}").is_err());
        assert!(answer(b"HTTP/1.1 200 OK\r\n\r\n{\"error\":\"x\"}").is_err());
        assert!(answer(b"").is_err());
    }

    #[test]
    fn sends_the_length_it_says() {
        let all = request(&[1, 2, 3]);
        let at = all.windows(4).position(|w| w == b"\r\n\r\n").unwrap();
        let head = String::from_utf8_lossy(&all[..at]).into_owned();
        assert!(head.contains(&format!("Content-Length: {}", all.len() - at - 4)));
    }

    #[test]
    fn says_a_sentence_once_when_stuck() {
        assert_eq!(unstuck(" Go on. Go on. Go on. Go on. Go"), "Go on.");
        assert_eq!(unstuck("No. No. Not that."), "No. No. Not that.");
    }

    #[test]
    fn looks_only_at_the_sound_there_is() {
        assert_eq!(context(RATE), Some(400));
        assert_eq!(context(RATE * 10), Some(600));
        assert_eq!(context(RATE * 29), None);
    }
}
