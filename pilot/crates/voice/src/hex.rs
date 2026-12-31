//! Pilot captures audio privately; Hex reads the WAV using the selected local model.
use crate::speech::RATE;
use crate::{Msg, Source, clean, has, home, runtime};
use std::fs::{DirBuilder, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::Sender;

/// Installed is enough: Pilot only has it read recordings, which needs no daemon.
pub fn detect() -> Source {
    let installed = has("hex");
    let detail = if installed { "" } else { "Not installed" };
    Source { id: "hex".into(), name: "Hex".into(), installed, running: installed, detail: detail.into() }
}

/// The sound as a WAV file.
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

/// Ignore speech intended for Hex's own shortcut.
pub fn recording() -> bool {
    Command::new("hex").args(["status", "--json"]).output().ok()
        .filter(|out| out.status.success())
        .and_then(|out| serde_json::from_slice::<serde_json::Value>(&out.stdout).ok())
        .is_some_and(|value| value["capture"]["recording"] == "dictation")
}

pub fn recover() {
    let dir = runtime("eshos-pilot-voice");
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if !Path::new("/proc").join(name.split('-').next().unwrap_or_default()).exists() {
            let _ = std::fs::remove_file(entry.path());
        }
    }
}

struct RuntimeFile(PathBuf);

impl RuntimeFile {
    fn write(extension: &str, content: &[u8]) -> std::io::Result<Self> {
        static COUNT: AtomicU64 = AtomicU64::new(0);
        let dir = runtime("eshos-pilot-voice");
        DirBuilder::new().recursive(true).mode(0o700).create(&dir)?;
        if !dir.symlink_metadata()?.is_dir() {
            return Err(std::io::Error::other("Pilot's voice runtime path is not a directory"));
        }
        let path = dir.join(format!("{}-{}.{extension}", std::process::id(), COUNT.fetch_add(1, Ordering::Relaxed)));
        let mut file = OpenOptions::new().write(true).create_new(true).mode(0o600).open(&path)?;
        let owned = Self(path);
        file.write_all(content)?;
        Ok(owned)
    }
}

impl Drop for RuntimeFile {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

/// One reading of the sound, in the background. Dropping it ends it.
pub struct Transcription {
    _file: Option<RuntimeFile>,
    child: Option<Child>,
    dropped: Arc<AtomicBool>,
}

impl Transcription {
    pub(crate) fn start(pass: u64, sound: &[i16], to: Sender<Msg>) -> Transcription {
        let file = RuntimeFile::write("wav", &wav(sound)).ok();
        let dropped = Arc::new(AtomicBool::new(false));
        let mut child = file.as_ref().and_then(|file| {
            Command::new("hex")
                .args(["transcribe", "--json"]).arg(&file.0).process_group(0)
                .stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().ok()
        });
        let output = child.as_mut().and_then(|c| c.stdout.take());
        let gone = dropped.clone();
        std::thread::spawn(move || {
            let mut said = String::new();
            let result = match output.map(|mut o| o.read_to_string(&mut said)) {
                Some(Ok(_)) => words(&said).as_deref().map(clean).map(|text| {
                    let path = std::env::var_os("XDG_CONFIG_HOME").map(PathBuf::from)
                        .unwrap_or_else(|| home(".config")).join("eshos/pilot-vocabulary.txt");
                    match std::fs::read_to_string(path) {
                        Ok(rules) => vocabulary(&text, &rules),
                        Err(_) => text,
                    }
                }).ok_or_else(|| "Hex could not read the recording".into()),
                _ => Err("Hex could not be started".into()),
            };
            if !gone.load(Ordering::Acquire) {
                let _ = to.send(Msg::Words { pass, result });
            }
        });
        Transcription { _file: file, child, dropped }
    }
}

/// One preferred spelling per line, followed by | separated aliases.
/// Match whole phrases only, longest first, without rewriting replacements.
fn vocabulary(text: &str, rules: &str) -> String {
    let mut names = Vec::new();
    for line in rules.lines() {
        let Some(name) = line.split('|').next().map(str::trim).filter(|s| !s.is_empty()) else { continue };
        for alias in line.split('|').map(str::trim).filter(|s| !s.is_empty()) {
            names.push((alias, name));
        }
    }
    names.sort_by_key(|(alias, _)| std::cmp::Reverse(alias.len()));
    let mut result = String::new();
    let mut skip = 0;
    let word = |c: char| c.is_alphanumeric() || c == '_';
    for (i, c) in text.char_indices() {
        if i < skip { continue; }
        if !text[..i].ends_with(word)
            && let Some(&(alias, name)) = names.iter().find(|(alias, _)| {
                text[i..].get(..alias.len()).is_some_and(|part| part.eq_ignore_ascii_case(alias))
                    && !text[i + alias.len()..].starts_with(word)
            })
        {
            result.push_str(name);
            skip = i + alias.len();
        } else {
            result.push(c);
        }
    }
    result
}

#[test]
fn private_phrases_match_whole_words() {
    assert_eq!(vocabulary("Hi, JON! Jonny at bay tree.", "John|Jon\nBay\nBay Tree|bay three"),
        "Hi, John! Jonny at Bay Tree.");
}

fn words(said: &str) -> Option<String> {
    let reply: serde_json::Value = serde_json::from_str(said).ok()?;
    match reply["status"].as_str()? {
        "transcript" => Some(reply["text"].as_str()?.trim().to_owned()),
        "error" if reply["code"] == "no-speech" => Some(String::new()),
        _ => None,
    }
}

impl Drop for Transcription {
    fn drop(&mut self) {
        self.dropped.store(true, Ordering::Release);
        if let Some(mut child) = self.child.take() {
            // Local engines may run a model worker in addition to the CLI.
            // Kill the group while the child still owns its ID.
            unsafe extern "C" { fn kill(pid: i32, signal: i32) -> i32; }
            // SAFETY: `process_group(0)` created a separate group with this ID.
            unsafe { kill(-(child.id() as i32), 9) };
            let _ = child.wait();
        }
    }
}

#[test]
fn only_transcripts_can_be_commands() {
    assert_eq!(words(r#"{"status":"transcript","text":"Close this window."}"#).as_deref(), Some("Close this window."));
    assert_eq!(words(r#"{"status":"error","code":"no-speech"}"#).as_deref(), Some(""));
    assert_eq!(words(r#"{"status":"error","text":"Open a terminal"}"#), None);
    assert_eq!(words("invalid"), None);
}
