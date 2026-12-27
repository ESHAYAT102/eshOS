//! VoxType, eshOS's own dictation. Pilot records itself and has `voxtype
//! transcribe` read the file: VoxType's own recording pauses whatever plays,
//! also when all it then hears is a noise.
use crate::speech::RATE;
use crate::{Msg, Source, clean, has, runtime};
use std::io::{Read, Write};
use std::os::unix::fs::OpenOptionsExt;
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

/// One reading of the sound, in the background. Dropping it ends it.
pub struct Transcription {
    file: PathBuf,
    child: Option<Child>,
    dropped: Arc<AtomicBool>,
}

impl Transcription {
    pub(crate) fn start(pass: u64, sound: &[i16], to: Sender<Msg>) -> Transcription {
        static COUNT: AtomicU64 = AtomicU64::new(0);
        // The runtime folder is in memory and only this person can read it.
        let dir = runtime("eshos-pilot-voice");
        let file = dir.join(format!("{}-{}.wav", std::process::id(), COUNT.fetch_add(1, Ordering::Relaxed)));
        let dropped = Arc::new(AtomicBool::new(false));
        let spawn = || -> std::io::Result<Child> {
            std::fs::create_dir_all(&dir)?;
            let mut out = std::fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&file)?;
            out.write_all(&wav(sound))?;
            Command::new("voxtype").arg("transcribe").arg(&file).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn()
        };
        let mut child = spawn().ok();
        let output = child.as_mut().and_then(|c| c.stdout.take());
        let gone = dropped.clone();
        std::thread::spawn(move || {
            let mut said = String::new();
            let result = match output.map(|mut o| o.read_to_string(&mut said)) {
                Some(Ok(_)) => words(&said).map(clean).ok_or_else(|| "VoxType could not read the recording".into()),
                _ => Err("VoxType could not be started".into()),
            };
            if !gone.load(Ordering::Acquire) {
                let _ = to.send(Msg::Words { pass, result });
            }
        });
        Transcription { file, child, dropped }
    }
}

/// It tells what it does first; the words follow "Processing …".
fn words(said: &str) -> Option<&str> {
    let at = said.find("\nProcessing ")? + 1;
    Some(said[at..].split_once('\n')?.1.trim())
}

impl Drop for Transcription {
    fn drop(&mut self) {
        self.dropped.store(true, Ordering::Release);
        if let Some(mut child) = self.child.take() {
            let _ = child.kill();
            let _ = child.wait();
        }
        let _ = std::fs::remove_file(&self.file);
    }
}

#[cfg(test)]
mod tests {
    use super::words;

    #[test]
    fn takes_the_words_from_what_it_prints() {
        let said = "Loading audio file: \"a.wav\"\nAudio format: 16000 Hz, 1 channel(s), Int\nProcessing 32000 samples (2.00s)...\n\n Close this window.\n";
        assert_eq!(words(said), Some("Close this window."));
        assert_eq!(words(&said.replace(" Close this window.", "")), Some(""));
        assert_eq!(words("Loading audio file: \"a.wav\"\n"), None);
    }
}
