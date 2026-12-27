//! VoxType, eshOS's own dictation. Its daemon records and transcribes; asked with
//! `--file`, it writes the words there and neither types nor copies them.
use crate::{Source, has, runtime};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

pub fn detect() -> Source {
    let installed = has("voxtype");
    let running = installed && alive();
    let detail = match (installed, running) {
        (_, true) => "",
        (true, false) => "VoxType is not running",
        (false, false) => "Not installed",
    };
    Source { id: "voxtype".into(), name: "VoxType".into(), installed, running, detail: detail.into() }
}

/// The pid file outlives a crash, so the process itself is looked at.
fn alive() -> bool {
    let pid = std::fs::read_to_string(runtime("voxtype/pid")).unwrap_or_default();
    let name = std::fs::read_to_string(format!("/proc/{}/comm", pid.trim())).unwrap_or_default();
    !pid.trim().is_empty() && name.trim().starts_with("voxtype")
}

/// "idle", "recording" or "transcribing".
pub fn state() -> String {
    std::fs::read_to_string(runtime("voxtype/state")).unwrap_or_default().trim().to_string()
}

/// VoxType writes this next to the words when they are complete.
fn done(file: &Path) -> PathBuf {
    file.with_extension("txt.done")
}

/// Ours: lies there while VoxType works for us.
fn open(file: &Path) -> PathBuf {
    file.with_extension("open")
}

fn record(args: &[&str]) -> Result<Child, String> {
    Command::new("voxtype")
        .arg("record")
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| "VoxType could not be started".into())
}

/// Discards what VoxType is at, and waits until it has.
fn settle() {
    if let Ok(mut child) = record(&["cancel"]) {
        let _ = child.wait();
    }
    let until = Instant::now() + Duration::from_secs(2);
    while state() != "idle" && Instant::now() < until {
        std::thread::sleep(Duration::from_millis(10));
    }
}

/// Whether an earlier Pilot ended in the middle of a recording, which VoxType
/// would then go on with. Clears what it left.
fn abandoned(dir: &Path) -> bool {
    let mut found = false;
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        let pid = name.split('-').next().unwrap_or_default();
        if !Path::new("/proc").join(pid).exists() {
            found |= name.ends_with(".open");
            let _ = std::fs::remove_file(entry.path());
        }
    }
    found
}

pub struct Recording {
    file: PathBuf,
    starting: Option<Child>,
    /// VoxType still holds something of ours.
    open: bool,
}

impl Recording {
    pub fn start() -> Result<Recording, String> {
        // The runtime folder is in memory and only this person can read it.
        let dir = runtime("eshos-pilot-voice");
        std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        if abandoned(&dir) {
            settle();
        }
        if state() != "idle" {
            return Err("VoxType is already recording".into());
        }
        static COUNT: AtomicU64 = AtomicU64::new(0);
        let file = dir.join(format!("{}-{}.txt", std::process::id(), COUNT.fetch_add(1, Ordering::Relaxed)));
        let _ = std::fs::write(open(&file), "");
        let starting = record(&["start", &format!("--file={}", file.display()), "--no-osd", "--no-auto-submit"])
            .inspect_err(|_| drop(std::fs::remove_file(open(&file))))?;
        Ok(Recording { file, starting: Some(starting), open: true })
    }

    /// Whether it records by now.
    pub fn ready(&mut self) -> Result<bool, String> {
        if let Some(child) = &mut self.starting {
            match child.try_wait() {
                Ok(None) => return Ok(false),
                Ok(Some(s)) if s.success() => self.starting = None,
                _ => {
                    self.open = false;
                    return Err("VoxType could not start recording".into());
                }
            }
        }
        Ok(state() == "recording")
    }

    pub fn stop(&mut self) -> Result<(), String> {
        let ok = record(&["stop"])?.wait().is_ok_and(|s| s.success());
        if ok { Ok(()) } else { Err("VoxType could not stop recording".into()) }
    }

    /// The words, once they are all there. A VoxType that does not mark them as
    /// complete still ends them with a line break.
    pub fn words(&mut self) -> Option<String> {
        let complete = done(&self.file).is_file();
        let text = std::fs::read_to_string(&self.file).unwrap_or_default();
        if !complete && (!text.ends_with('\n') || state() != "idle") {
            return None;
        }
        self.open = false;
        Some(crate::clean(&text))
    }

    pub fn idle(&self) -> bool {
        self.starting.is_none() && state() == "idle"
    }
}

/// Discards what VoxType still holds. A cancel sent before its start arrived
/// would be lost, so the start is waited for.
impl Drop for Recording {
    fn drop(&mut self) {
        if let Some(mut child) = self.starting.take() {
            let _ = child.wait();
        }
        if self.open {
            settle();
        }
        for file in [open(&self.file), done(&self.file), self.file.clone()] {
            let _ = std::fs::remove_file(file);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_a_recording_whose_pilot_is_gone() {
        let dir = std::env::temp_dir().join(format!("pilot-voxtype-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let mine = dir.join(format!("{}-0.open", std::process::id()));
        // No process can have this number.
        let gone = dir.join("99999999-0.open");
        std::fs::write(&mine, "").unwrap();
        assert!(!abandoned(&dir));
        std::fs::write(&gone, "").unwrap();
        assert!(abandoned(&dir));
        assert!(mine.exists() && !gone.exists());
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
