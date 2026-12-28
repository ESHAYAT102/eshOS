//! What the island shows: one state, sent whole to whoever watches at each change.
use serde::Serialize;
use std::sync::Mutex;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Phase {
    Idle,
    Input,
    Thinking,
    Acting,
    Confirm,
    Done,
    Error,
    Keys,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Question {
    pub id: u64,
    pub title: String,
    pub detail: String,
    pub action: String,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Target {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
    pub label: String,
    pub asking: bool,
    /// Milliseconds the drawn cursor takes to get there; 0 draws none.
    pub glide: u64,
}

/// Something drawn on the screen, in global logical pixels.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Mark {
    pub shape: String,
    pub color: String,
    pub note: String,
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Ui {
    pub marks: Vec<Mark>,
    pub phase: Phase,
    pub continuous: bool,
    pub compact: bool,
    pub by: String,
    pub listening: bool,
    pub voice: String,
    pub voice_state: &'static str,
    pub transcript: String,
    pub request: String,
    pub step: String,
    pub steps: u32,
    pub answer: String,
    pub error: String,
    pub elapsed_ms: u64,
    pub confirm: Option<Question>,
    pub target: Option<Target>,
    pub provider: String,
    pub model: String,
    pub shortcuts: Vec<String>,
    pub stop: String,
    pub recording_keys: bool,
    pub editing: bool,
}

impl Default for Ui {
    fn default() -> Self {
        Ui {
            marks: Vec::new(),
            phase: Phase::Idle,
            continuous: false,
            compact: false,
            by: String::new(),
            listening: false,
            voice: String::new(),
            voice_state: "off",
            transcript: String::new(),
            request: String::new(),
            step: String::new(),
            steps: 0,
            answer: String::new(),
            error: String::new(),
            elapsed_ms: 0,
            confirm: None,
            target: None,
            provider: String::new(),
            model: String::new(),
            shortcuts: Vec::new(),
            stop: String::new(),
            recording_keys: false,
            editing: false,
        }
    }
}

impl Ui {
    pub fn next_turn(&mut self) {
        let continuous = self.continuous;
        // An ongoing session's microphone stays as it is from turn to turn.
        let voice = (self.listening, self.voice_state);
        self.clear();
        self.continuous = continuous;
        if continuous {
            (self.listening, self.voice_state) = voice;
        }
    }
    /// Back to rest, keeping what does not belong to one request.
    pub fn clear(&mut self) {
        *self = Ui {
            voice: std::mem::take(&mut self.voice),
            provider: std::mem::take(&mut self.provider),
            model: std::mem::take(&mut self.model),
            shortcuts: std::mem::take(&mut self.shortcuts),
            stop: std::mem::take(&mut self.stop),
            editing: self.editing,
            ..Ui::default()
        };
    }
    fn line(&self) -> String {
        let mut value = serde_json::to_value(self).unwrap_or_default();
        value["type"] = "state".into();
        value.to_string()
    }
}

#[derive(Default)]
pub struct Board {
    connected: AtomicUsize,
    ui: Mutex<Ui>,
    watchers: Mutex<Vec<Sender<String>>>,
}

impl Board {
    pub fn watched(&self) -> bool {
        self.connected.load(Ordering::Acquire) > 0
    }
    pub fn disconnected(&self) -> bool {
        self.connected.fetch_sub(1, Ordering::AcqRel) == 1
    }
    pub fn get(&self) -> Ui {
        self.ui.lock().unwrap().clone()
    }
    /// Changes the state and tells the watchers, if anything really changed.
    /// The state stays locked while `f` decides, so `f` may also check it first.
    pub fn update<T>(&self, f: impl FnOnce(&mut Ui) -> T) -> T {
        let mut ui = self.ui.lock().unwrap();
        let before = ui.clone();
        let out = f(&mut ui);
        if *ui != before {
            self.send(ui.line());
        }
        out
    }
    pub fn level(&self, level: f32) {
        self.send(format!("{{\"type\":\"level\",\"level\":{level:.3}}}"));
    }
    fn send(&self, line: String) {
        self.watchers.lock().unwrap().retain(|w| w.send(line.clone()).is_ok());
    }
    pub fn watch(&self) -> Receiver<String> {
        self.connected.fetch_add(1, Ordering::AcqRel);
        let (tx, rx) = channel();
        let ui = self.ui.lock().unwrap();
        let _ = tx.send(ui.line());
        self.watchers.lock().unwrap().push(tx);
        rx
    }
}
