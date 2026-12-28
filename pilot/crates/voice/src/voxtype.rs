//! VoxType, eshOS's own dictation. Pilot records itself and has `voxtype
//! transcribe` read the file: VoxType's own recording pauses whatever plays,
//! also when all it then hears is a noise.
use crate::speech::RATE;
use crate::{Msg, Source, clean, has, home, runtime};
use std::fs::{DirBuilder, File, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt};
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::Sender;

/// Installed is enough: Pilot only has it read recordings, which needs no daemon.
pub fn detect() -> Source {
    let installed = has("voxtype");
    let detail = if installed { "" } else { "Not installed" };
    Source { id: "voxtype".into(), name: "VoxType".into(), installed, running: installed, detail: detail.into() }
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

/// "idle", "recording" or "transcribing".
pub fn state() -> String {
    std::fs::read_to_string(runtime("voxtype/state")).unwrap_or_default().trim().to_string()
}

/// An earlier Pilot, of an older version, may have died while VoxType recorded
/// for it, and VoxType would go on.
pub fn recover() {
    let dir = runtime("eshos-pilot-voice");
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if !Path::new("/proc").join(name.split('-').next().unwrap_or_default()).exists() {
            if name.ends_with(".open") {
                let _ = Command::new("voxtype").args(["record", "cancel"]).status();
            }
            let _ = std::fs::remove_file(entry.path());
        }
    }
}

/// The same configuration is checked and used for every preview in this turn.
/// In particular, a concurrent settings change can't turn on the cloud bridge
/// between the local-only check and `transcribe` opening the config.
pub(crate) struct LocalPreview {
    config: RuntimeFile,
    engine: String,
}

impl LocalPreview {
    pub(crate) fn detect() -> Option<Self> {
        // A preview uses a private copy of the config, which can contain keys.
        // Never put that copy in the shared fallback used without a session.
        let root = PathBuf::from(std::env::var_os("XDG_RUNTIME_DIR")?);
        let owner = root.symlink_metadata().ok()?;
        unsafe extern "C" { fn geteuid() -> u32; }
        // SAFETY: geteuid takes no arguments.
        if !root.is_absolute() || !owner.is_dir() || owner.mode() & 0o077 != 0 || owner.uid() != unsafe { geteuid() } {
            return None;
        }
        let user = std::env::var_os("XDG_CONFIG_HOME").map(PathBuf::from).filter(|p| p.is_absolute())
            .unwrap_or_else(|| home(".config")).join("voxtype/config.toml");
        let system = std::env::var_os("VOXTYPE_TEST_SYSTEM_CONFIG").filter(|p| !p.is_empty())
            .map_or_else(|| PathBuf::from("/etc/voxtype/config.toml"), PathBuf::from);
        let path = if user.symlink_metadata().is_ok() { user } else { system };
        let mut bytes = Vec::new();
        if path.exists() {
            const MAX_CONFIG: u64 = 1024 * 1024;
            if !path.metadata().ok()?.is_file() {
                return None;
            }
            File::open(path).ok()?.take(MAX_CONFIG + 1).read_to_end(&mut bytes).ok()?;
            if bytes.len() as u64 > MAX_CONFIG {
                return None;
            }
        }
        let config = RuntimeFile::write("toml", &bytes).ok()?;
        let output = Command::new("voxtype").arg("--config").arg(&config.0)
            .args(["config", "get", "--json"]).stdin(Stdio::null()).stderr(Stdio::null()).output().ok()?;
        if !output.status.success() {
            return None;
        }
        let values = serde_json::from_slice(&output.stdout).ok()?;
        let engine = local_engine(&values)?.to_owned();
        Some(Self { config, engine })
    }

    fn command(&self) -> Command {
        let mut command = Command::new("voxtype");
        command.arg("--config").arg(&self.config.0)
            .args(["--source", "local", "--local-engine", &self.engine, "--whisper-mode", "local"]);
        command
    }
}

fn local_engine(config: &serde_json::Value) -> Option<&str> {
    let engine = config["engine"].as_str()?;
    if config["dictation.source"].as_str() != Some("local")
        || config["dictation.local_engine"].as_str() != Some(engine)
        || config["voxtype-cloud.bridge"].as_bool() != Some(false)
        || (engine == "whisper" && config["whisper.mode"].as_str() != Some("local"))
    {
        return None;
    }
    match engine {
        "whisper" | "parakeet" | "moonshine" | "sensevoice" | "paraformer" | "dolphin"
        | "omnilingual" | "cohere" | "gguf" | "openvino" => Some(engine),
        _ => None,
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
    pub(crate) fn start(pass: u64, sound: &[i16], to: Sender<Msg>, preview: Option<&LocalPreview>) -> Transcription {
        let file = RuntimeFile::write("wav", &wav(sound)).ok();
        let dropped = Arc::new(AtomicBool::new(false));
        let mut child = file.as_ref().and_then(|file| {
            preview.map_or_else(|| Command::new("voxtype"), LocalPreview::command)
                .arg("transcribe").arg(&file.0).process_group(0)
                .stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().ok()
        });
        let output = child.as_mut().and_then(|c| c.stdout.take());
        let gone = dropped.clone();
        std::thread::spawn(move || {
            let mut said = String::new();
            let result = match output.map(|mut o| o.read_to_string(&mut said)) {
                Some(Ok(_)) => words(&said).map(clean).map(|text| {
                    let path = std::env::var_os("XDG_CONFIG_HOME").map(PathBuf::from)
                        .unwrap_or_else(|| home(".config")).join("eshos/pilot-vocabulary.txt");
                    match std::fs::read_to_string(path) {
                        Ok(rules) => vocabulary(&text, &rules),
                        Err(_) => text,
                    }
                }).ok_or_else(|| "VoxType could not read the recording".into()),
                _ => Err("VoxType could not be started".into()),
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

/// It tells what it does first; the words follow "Processing …".
fn words(said: &str) -> Option<&str> {
    let at = said.find("\nProcessing ")? + 1;
    let after = said[at..].split_once('\n')?.1;
    if after.lines().any(|l| l == "No speech detected, skipping transcription.") {
        return Some("");
    }
    if after.starts_with("VAD backend:") {
        return Some(after.split_once("\n\n")?.1.trim());
    }
    Some(after.strip_prefix('\n')?.trim())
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

#[cfg(test)]
mod tests {
    use super::{local_engine, words};
    use serde_json::json;

    #[test]
    fn takes_the_words_from_what_it_prints() {
        let said = "Loading audio file: \"a.wav\"\nAudio format: 16000 Hz, 1 channel(s), Int\nProcessing 32000 samples (2.00s)...\n\n Close this window.\n";
        assert_eq!(words(said), Some("Close this window."));
        assert_eq!(words(&said.replace(" Close this window.", "")), Some(""));
        assert_eq!(words("Loading audio file: \"a.wav\"\n"), None);
        assert_eq!(words("file\nProcessing samples...\nVAD backend: Energy\nVAD: 1s speech\n\nOne.\n\nTwo.\n"), Some("One.\n\nTwo."));
        assert_eq!(words("file\nProcessing samples...\nVAD backend: Energy\nNo speech detected, skipping transcription.\n"), Some(""));
        assert_eq!(words("file\nProcessing samples...\n"), None);
    }

    #[test]
    fn previews_require_an_explicitly_resolved_local_route_without_fallback() {
        let local = json!({
            "engine": "whisper",
            "dictation.source": "local",
            "dictation.local_engine": "whisper",
            "whisper.mode": "local",
            "voxtype-cloud.bridge": false
        });
        assert_eq!(local_engine(&local), Some("whisper"));
        for (key, value) in [
            ("dictation.source", json!("cloud")),
            ("dictation.local_engine", json!("parakeet")),
            ("engine", json!("deepgram")),
            ("whisper.mode", json!("remote")),
            ("whisper.mode", json!("cli")),
            ("voxtype-cloud.bridge", json!(true)),
            ("voxtype-cloud.bridge", json!(null)),
        ] {
            let mut config = local.clone();
            config[key] = value;
            assert_eq!(local_engine(&config), None, "{key}");
        }
    }
}
