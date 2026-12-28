//! Dictation for Pilot: see DESIGN.md. One microphone reader measures the level
//! and finds the end of speech for every source; VoxType or Wispr Flow turns the
//! speech into words.
mod hud;
mod echo;
mod mic;
mod near;
mod playback;
mod session;
mod speech;
mod text;
mod voxtype;
mod wispr;

use std::path::PathBuf;
use std::sync::mpsc::{Receiver, RecvError, RecvTimeoutError, Sender, TryRecvError, channel};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

pub use echo::{Echo, NODE as CLEAN_MIC, recover as recover_echo};
pub use hud::restore as restore_hud;
pub use mic::mics;
pub use speech::{Detector, Heard};
pub use text::clean;

#[derive(Debug, Clone, PartialEq)]
pub struct Source {
    pub id: String,
    pub name: String,
    pub installed: bool,
    pub running: bool,
    /// What is wrong, when it cannot be used; empty otherwise.
    pub detail: String,
}

/// Whether this computer is playing sound, or cannot tell.
pub fn audio_playing() -> bool {
    !playback::quiet()
}

/// Everything Pilot can listen with, VoxType first: it stays on this computer.
pub fn detect() -> Vec<Source> {
    vec![voxtype::detect(), wispr::detect()]
}

/// The chosen one. With nothing chosen, VoxType where it is installed, else Wispr
/// Flow; none when neither is here.
pub fn pick(wanted: &str) -> Option<Source> {
    match wanted {
        "voxtype" => Some(voxtype::detect()),
        "wispr" => Some(wispr::detect()),
        _ => choose(detect()),
    }
}

fn choose(all: Vec<Source>) -> Option<Source> {
    all.iter().find(|s| s.running).or_else(|| all.iter().find(|s| s.installed)).cloned()
}

#[derive(Debug, Clone)]
pub struct Options {
    /// "voxtype" or "wispr"; anything else takes whichever is here.
    pub source: String,
    /// A PipeWire source's name; empty is the default one. `file:/a.wav` plays a
    /// 16 kHz mono recording instead, for tests. Wispr Flow records with
    /// the microphone chosen in its own settings.
    pub mic: String,
    /// Base quiet time before auto-stop. Longer pauses in the same request can extend it.
    pub silence_ms: u64,
    pub auto_stop: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Event {
    /// The microphone is live.
    Listening,
    /// First detected speech during continuous listening, before recognition.
    Speaking,
    /// 0..1, about 20 a second.
    Level(f32),
    /// Provisional words from the local VoxType model, while still listening.
    Partial(String),
    /// Probably the whole request: start thinking, do not act yet.
    Likely(String),
    /// They went on talking: drop the last `Likely`.
    Resumed,
    /// Wispr Flow needs the Pilot field focused. Call `Capture::focused`
    /// only once it has focus, and keep it there until capture ends.
    NeedFocus,
    /// The end of speech was just decided, after this long without any.
    Ended(u64),
    Transcribing,
    /// The request.
    Final(String),
    /// No usable speech was heard, or automatic capture was unsafe.
    Nothing,
    Error(String),
}

/// What the person or the daemon tells a running capture, and what it hears.
pub(crate) enum Msg {
    Audio(Vec<i16>),
    MicEnded,
    Finish,
    Cancel,
    Focused(Instant),
    Field(String),
    Words { pass: u64, result: Result<String, String> },
}

/// Whether the capture was cancelled. Held while an event is handed over, so
/// that none can slip past a `cancel()` that has returned.
type Cancelled = Arc<Mutex<bool>>;

pub struct Capture {
    to: Sender<Msg>,
    cancelled: Cancelled,
}

impl Capture {
    pub fn start(opts: Options) -> Result<(Capture, Events), String> {
        Self::begin(opts, false, false)
    }

    /// Listen without an initial silence deadline. Rearm after the last
    /// event as needed; finite clips and monitor sources are unsupported.
    /// With `ignore_playback`, speech is discarded while any audio plays. For
    /// Wispr, acknowledge `NeedFocus` before Start and again before Stop; its
    /// words go wherever the keyboard is from that second one on.
    pub fn start_continuous(opts: Options, ignore_playback: bool) -> Result<(Capture, Events), String> {
        if opts.mic.starts_with("file:") || opts.mic.ends_with(".monitor") {
            return Err("Continuous listening requires a live microphone".into());
        }
        Self::begin(opts, true, ignore_playback)
    }

    fn begin(opts: Options, continuous: bool, guard: bool) -> Result<(Capture, Events), String> {
        let source = pick(&opts.source).ok_or("No dictation is installed")?;
        if !source.running {
            return Err(if source.detail.is_empty() { format!("{} is not running", source.name) } else { source.detail });
        }
        let (to, inbox) = channel();
        let (events, from) = channel();
        let cancelled: Cancelled = Arc::default();
        session::spawn(&source.id, opts, continuous, guard, to.clone(), inbox, Out { to: events, cancelled: cancelled.clone() })?;
        Ok((Capture { to, cancelled: cancelled.clone() }, Events { from, cancelled }))
    }

    /// Stops listening and uses what was said.
    pub fn finish(&self) {
        let _ = self.to.send(Msg::Finish);
    }

    /// Acknowledge the current `NeedFocus` request for Wispr Flow.
    pub fn focused(&self) {
        let _ = self.to.send(Msg::Focused(Instant::now()));
    }

    /// Stops and discards. Returns at once, and `Events` gives nothing from then on.
    pub fn cancel(&self) {
        *self.cancelled.lock().unwrap() = true;
        let _ = self.to.send(Msg::Cancel);
    }

    /// Wispr Flow only: the island field's text changed by a paste, or by text
    /// put in through the input method, which is how it usually delivers.
    pub fn field(&self, text: &str) {
        let _ = self.to.send(Msg::Field(text.into()));
    }
}

#[test]
#[ignore = "requires local VoxType with a decoder slower than the gap after endpoint"]
fn voxtype_keeps_listening_during_final_decode() {
    let clip = mic::wav(include_bytes!("../tests/close.wav")).unwrap();
    let sound = [vec![0; 3200], clip.clone(), vec![0; 11680], clip].concat();
    let file = std::env::temp_dir().join(format!("pilot-continue-{}.wav", std::process::id()));
    std::fs::write(&file, voxtype::wav(&sound)).unwrap();
    let opts = Options { source: "voxtype".into(), mic: format!("file:{}", file.display()), silence_ms: 650, auto_stop: true };
    let (_capture, events) = Capture::begin(opts, true, false).unwrap();
    let seen: Vec<_> = events.filter(|e| !matches!(e, Event::Level(_))).collect();
    std::fs::remove_file(file).unwrap();
    println!("{seen:?}");
    assert!(seen.windows(2).any(|pair| pair == [Event::Transcribing, Event::Resumed]));
    let Some(Event::Final(text)) = seen.last() else { panic!("no final transcript") };
    assert_eq!(text.to_lowercase().matches("close this window").count(), 2);
}

/// A forgotten capture must not go on listening.
impl Drop for Capture {
    fn drop(&mut self) {
        self.cancel();
    }
}

/// The events: a `Receiver` that also drops what was waiting when `cancel()` was called.
pub struct Events {
    from: Receiver<Event>,
    cancelled: Cancelled,
}

impl Events {
    pub fn recv(&self) -> Result<Event, RecvError> {
        let event = self.from.recv()?;
        if *self.cancelled.lock().unwrap() { Err(RecvError) } else { Ok(event) }
    }

    pub fn recv_timeout(&self, wait: Duration) -> Result<Event, RecvTimeoutError> {
        let event = self.from.recv_timeout(wait)?;
        if *self.cancelled.lock().unwrap() { Err(RecvTimeoutError::Disconnected) } else { Ok(event) }
    }

    pub fn try_recv(&self) -> Result<Event, TryRecvError> {
        let event = self.from.try_recv()?;
        if *self.cancelled.lock().unwrap() { Err(TryRecvError::Disconnected) } else { Ok(event) }
    }
}

impl Iterator for Events {
    type Item = Event;
    fn next(&mut self) -> Option<Event> {
        self.recv().ok()
    }
}

/// The session's side of `Events`.
pub(crate) struct Out {
    to: Sender<Event>,
    cancelled: Cancelled,
}

impl Out {
    pub fn send(&self, event: Event) {
        let cancelled = self.cancelled.lock().unwrap();
        if !*cancelled {
            let _ = self.to.send(event);
        }
    }

    pub fn cancelled(&self) -> bool {
        *self.cancelled.lock().unwrap()
    }
}

pub(crate) fn home(path: &str) -> PathBuf {
    PathBuf::from(std::env::var_os("HOME").unwrap_or_else(|| "/".into())).join(path)
}

pub(crate) fn runtime(path: &str) -> PathBuf {
    PathBuf::from(std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/tmp".into())).join(path)
}

/// Whether a command is in PATH.
pub(crate) fn has(command: &str) -> bool {
    std::env::var_os("PATH").is_some_and(|p| std::env::split_paths(&p).any(|d| d.join(command).is_file()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn source(id: &str, installed: bool, running: bool) -> Source {
        Source { id: id.into(), name: id.into(), installed, running, detail: String::new() }
    }

    #[test]
    fn auto_takes_what_runs_before_what_is_installed() {
        let id = |all| choose(all).map(|s| s.id);
        assert_eq!(id(vec![source("wispr", true, false), source("voxtype", true, true)]).unwrap(), "voxtype");
        assert_eq!(id(vec![source("wispr", false, false), source("voxtype", true, false)]).unwrap(), "voxtype");
        assert_eq!(id(vec![source("wispr", false, false)]), None);
    }

    #[test]
    fn nothing_arrives_after_cancel() {
        let (to, inbox) = channel();
        let (events, from) = channel();
        let cancelled: Cancelled = Arc::default();
        let out = Out { to: events, cancelled: cancelled.clone() };
        let capture = Capture { to, cancelled: cancelled.clone() };
        let from = Events { from, cancelled };
        out.send(Event::Listening);
        assert_eq!(from.recv(), Ok(Event::Listening));
        // One event waits unread, one comes later: neither may be seen.
        out.send(Event::Final("close it".into()));
        capture.cancel();
        out.send(Event::Final("close it".into()));
        assert!(from.try_recv().is_err());
        assert!(from.recv_timeout(Duration::from_millis(5)).is_err());
        assert!(matches!(inbox.try_recv(), Ok(Msg::Cancel)));
    }

    #[test]
    fn continuous_rejects_finite_clips_and_output_monitors() {
        for follow_up in [false, true] {
            for mic in ["file:/recording.wav", "speaker.monitor"] {
                let opts = Options { source: "voxtype".into(), mic: mic.into(), silence_ms: 900, auto_stop: true };
                assert!(matches!(Capture::start_continuous(opts, follow_up), Err(e) if e.contains("live microphone")));
            }
        }
    }
}
