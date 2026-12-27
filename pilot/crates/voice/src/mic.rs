//! The microphone, as 16 kHz mono sound.
use crate::Msg;
use crate::speech::RATE;
use std::io::Read;
use std::process::{Child, Command, Stdio};
use std::sync::mpsc::Sender;
use std::time::{Duration, Instant};

/// 20 ms.
const CHUNK: usize = RATE / 50;

/// The microphones there are: name, description.
pub fn mics() -> Vec<(String, String)> {
    let Ok(out) = Command::new("pactl").args(["-f", "json", "list", "sources"]).stderr(Stdio::null()).output() else {
        return Vec::new();
    };
    parse(&out.stdout)
}

fn parse(json: &[u8]) -> Vec<(String, String)> {
    let all: Vec<serde_json::Value> = serde_json::from_slice(json).unwrap_or_default();
    all.iter()
        .filter_map(|s| Some((s["name"].as_str()?, s["description"].as_str().unwrap_or_default())))
        // A speaker's monitor records what the computer plays, not a person.
        .filter(|(name, _)| !name.ends_with(".monitor") && !name.starts_with(crate::echo::NODE))
        .map(|(name, about)| (name.into(), if about.is_empty() { name } else { about }.into()))
        .collect()
}

/// Reads until dropped.
pub struct Mic(Option<Child>);

impl Mic {
    pub fn open(name: &str, to: Sender<Msg>) -> Result<Mic, String> {
        if let Some(file) = name.strip_prefix("file:") {
            let sound = wav(&std::fs::read(file).map_err(|e| format!("{file}: {e}"))?)?;
            std::thread::spawn(move || play(sound, to));
            return Ok(Mic(None));
        }
        let mut cmd = Command::new("pw-record");
        cmd.args(["--raw", "--rate", "16000", "--channels", "1", "--format", "s16", "--latency", "20ms"]);
        if let Some(sink) = name.strip_suffix(".monitor") {
            cmd.args(["-P", "{ stream.capture.sink = true }", "--target", sink]);
        } else if !name.is_empty() {
            cmd.args(["--target", name]);
        }
        let mut child = cmd
            .arg("-")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|_| "The microphone cannot be read: pw-record is missing".to_string())?;
        let mut sound = child.stdout.take().unwrap();
        std::thread::spawn(move || {
            let mut bytes = [0u8; CHUNK * 2];
            while sound.read_exact(&mut bytes).is_ok() {
                let chunk = bytes.chunks_exact(2).map(|b| i16::from_le_bytes([b[0], b[1]])).collect();
                if to.send(Msg::Audio(chunk)).is_err() {
                    return;
                }
            }
            let _ = to.send(Msg::MicEnded);
        });
        Ok(Mic(Some(child)))
    }
}

impl Drop for Mic {
    fn drop(&mut self) {
        if let Some(child) = &mut self.0 {
            let _ = child.kill();
            let _ = child.wait();
        }
    }
}

/// A recording at the speed of speech, then silence, as a microphone would go on.
fn play(sound: Vec<i16>, to: Sender<Msg>) {
    let begun = Instant::now();
    let silence = std::iter::repeat_n(vec![0; CHUNK], 50 * 600);
    for (i, chunk) in sound.chunks(CHUNK).map(<[i16]>::to_vec).chain(silence).enumerate() {
        std::thread::sleep((begun + Duration::from_millis(20 * (i as u64 + 1))).saturating_duration_since(Instant::now()));
        if to.send(Msg::Audio(chunk)).is_err() {
            return;
        }
    }
}

/// The samples of a 16-bit 16 kHz mono WAV file.
pub fn wav(file: &[u8]) -> Result<Vec<i16>, String> {
    let u16_at = |i: usize| file.get(i..i + 2).map(|b| u16::from_le_bytes([b[0], b[1]]));
    let u32_at = |i: usize| file.get(i..i + 4).map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]));
    if file.get(..4) != Some(b"RIFF") || file.get(8..12) != Some(b"WAVE") {
        return Err("not a WAV file".into());
    }
    let mut at = 12;
    let mut fits = false;
    while let Some(len) = u32_at(at + 4) {
        let body = at + 8;
        match &file[at..at + 4] {
            b"fmt " => fits = u16_at(body + 2) == Some(1) && u32_at(body + 4) == Some(RATE as u32) && u16_at(body + 14) == Some(16),
            b"data" if fits => {
                let end = body.saturating_add(len as usize).min(file.len());
                return Ok(file[body..end].chunks_exact(2).map(|b| i16::from_le_bytes([b[0], b[1]])).collect());
            }
            b"data" => break,
            _ => {}
        }
        at = body.saturating_add(len as usize).saturating_add(len as usize % 2);
    }
    Err("only 16-bit 16 kHz mono WAV files can be read".into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lists_microphones_and_not_monitors() {
        let json = br#"[{"name":"alsa_output.x.monitor","description":"Monitor of X"},
            {"name":"alsa_input.x","description":"Built-in"},{"name":"usb","description":""}]"#;
        assert_eq!(parse(json), vec![("alsa_input.x".into(), "Built-in".into()), ("usb".into(), "usb".into())]);
        assert!(parse(b"").is_empty());
    }

    #[test]
    fn reads_back_the_wav_it_writes() {
        let sound: Vec<i16> = (0..500).map(|i| i * 7 - 900).collect();
        assert_eq!(wav(&crate::whisper::wav(&sound)).unwrap(), sound);
        assert!(wav(b"RIFFxxxxWAVE").is_err());
        assert!(wav(b"").is_err());
    }
}
