//! Wispr Flow, through the D-Bus interface it offers on Linux:
//! `ai.wispr.Flow.Dictation` with Start, Stop, Cancel and Dictating. Stop and
//! Cancel do nothing when it is not dictating, unlike its shortcut, which
//! toggles.
//!
//! It puts the words into the field that has the focus: through fcitx5 where
//! that runs, else with the clipboard and a paste key. The island's field tells
//! us. A clipboard change alone cannot identify the source of the text.
use crate::{Source, has, home, hud};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

const NAME: &str = "ai.wispr.Flow";

/// `PILOT_BUSCTL` stands in for busctl in tests.
fn bus(verb: &str, member: &str) -> Option<String> {
    let mut cmd = Command::new(std::env::var_os("PILOT_BUSCTL").unwrap_or_else(|| "busctl".into()));
    cmd.args(["--user", "--auto-start=no", "--timeout=2", verb, NAME, "/ai/wispr/Flow", "ai.wispr.Flow.Dictation", member]);
    let out = cmd.stdin(Stdio::null()).stderr(Stdio::null()).output().ok()?;
    out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

fn call(member: &str) -> Result<(), String> {
    bus("call", member).map(drop).ok_or_else(|| "Wispr Flow is not answering".into())
}

pub fn cancel() {
    if dictating() == Some(true) {
        let _ = call("Cancel");
    }
}

/// Whether it is dictating; None when its state is unavailable.
pub fn dictating() -> Option<bool> {
    match bus("get-property", "Dictating").as_deref() {
        Some("b true") => Some(true),
        Some("b false") => Some(false),
        _ => None,
    }
}

fn app() -> Option<PathBuf> {
    let known = [home(".local/share/wispr-flow/WisprFlow.AppImage"), "/opt/Wispr Flow/wispr-flow".into(), "/opt/wispr-flow/wispr-flow".into()];
    known.into_iter().find(|p| p.is_file())
}

pub fn detect() -> Source {
    let running = dictating().is_some();
    let installed = running || app().is_some() || has("wispr-flow");
    let detail = match (installed, running) {
        (_, true) => "",
        (true, false) => "Wispr Flow is not running",
        (false, false) => "Not installed",
    };
    Source { id: "wispr".into(), name: "Wispr Flow".into(), installed, running, detail: detail.into() }
}

pub struct Dictation {
    /// It may still paste something of ours.
    open: bool,
}

impl Dictation {
    pub fn start() -> Result<Dictation, String> {
        // It may still be finishing the dictation before this one.
        let until = Instant::now() + Duration::from_millis(2000);
        while dictating() == Some(true) {
            if Instant::now() >= until {
                return Err("Wispr Flow is already listening".into());
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        hud::hide();
        call("Start").inspect_err(|_| hud::show_later())?;
        Ok(Dictation { open: true })
    }

    pub fn stop(&self) -> Result<(), String> {
        call("Stop")
    }

    /// Its words arrived.
    pub fn delivered(&mut self) {
        self.open = false;
    }
}

/// Discards the dictation. One that was only just asked for may begin after the
/// cancel, so it is looked at a little longer.
impl Drop for Dictation {
    fn drop(&mut self) {
        if self.open {
            discard();
        }
        hud::show_later();
    }
}

fn discard() {
    let _ = call("Cancel");
    let until = Instant::now() + Duration::from_millis(1200);
    while Instant::now() < until {
        std::thread::sleep(Duration::from_millis(100));
        match dictating() {
            Some(true) => drop(call("Cancel")),
            Some(false) => {}
            None => return,
        }
    }
}

