//! Warm, streaming connections to the agent CLIs the person is signed in to.
//! See DESIGN.md.
//!
//! Each provider keeps a process running and one empty conversation ready, so a
//! request costs no process start. No API key is ever used: keys are removed
//! from the environment the children get, so their own sign-in is what counts.

mod claude;
mod codex;
mod common;
mod http;
mod opencode;

use serde::{Deserialize, Serialize};
use std::sync::mpsc::Receiver;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Provider {
    pub id: String,
    pub name: String,
    pub installed: bool,
    pub signed_in: bool,
    /// One short line: the plan, or what to do to sign in.
    pub detail: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Model {
    pub id: String,
    pub name: String,
    pub efforts: Vec<String>,
    /// The newest small, cheap model, which an empty model setting means. No
    /// model is marked when a CLI offers no small one.
    pub fastest: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Options {
    pub provider: String,
    /// Empty: the provider's small model (`Model::fastest`).
    pub model: String,
    /// Empty: the lowest the model takes.
    pub effort: String,
    pub system: String,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Event {
    /// Timestamp before buffering: a speculative reply can wait for final speech.
    Delta(String, std::time::Instant),
    Done { input_tokens: u64, output_tokens: u64 },
    Error(String),
}

/// What a provider's running process can do.
trait Backend: Send + Sync {
    fn session(&self) -> Result<Box<dyn Session>, String>;
    fn alive(&self) -> bool;
    fn pids(&self) -> Vec<u32>;
}

/// One conversation.
trait Session: Send {
    /// `picture`: a PNG in base64, shown to the model with the text.
    fn send(&mut self, text: &str, picture: Option<&str>) -> Result<Receiver<Event>, String>;
    fn interrupt(&mut self);
    fn reasoning(&self) -> u64;
}

/// All known providers. Quick, and without network.
pub fn detect() -> Vec<Provider> {
    let checks = [claude::detect, codex::detect, opencode::detect];
    std::thread::scope(|s| {
        let running: Vec<_> = checks.into_iter().map(|check| s.spawn(check)).collect();
        running.into_iter().filter_map(|t| t.join().ok()).collect()
    })
}

/// One provider, without waiting for the others: OpenCode takes seconds to ask.
pub fn detect_one(provider: &str) -> Option<Provider> {
    match provider {
        "claude" => Some(claude::detect()),
        "codex" => Some(codex::detect()),
        "opencode" => Some(opencode::detect()),
        _ => None,
    }
}

/// The models a provider's CLI offers.
pub fn models(provider: &str) -> Result<Vec<Model>, String> {
    match provider {
        "claude" => claude::models(),
        "codex" => codex::models(),
        "opencode" => opencode::models(),
        other => Err(unknown(other)),
    }
}

/// Removes conversations a killed Pilot left saved in a CLI. Claude Code and
/// Codex are started so that they save none; only OpenCode can leave any. Only
/// sessions made in Pilot's own private directories are touched.
pub fn forget_saved() -> Result<(), String> {
    opencode::forget_saved()
}

fn unknown(provider: &str) -> String {
    format!("Pilot does not know a provider called {provider}.")
}

pub struct Warm {
    backend: Box<dyn Backend>,
}

impl Warm {
    /// Starts the process and waits until a conversation is ready.
    pub fn start(opts: Options) -> Result<Warm, String> {
        let backend: Box<dyn Backend> = match opts.provider.as_str() {
            "claude" => Box::new(claude::Claude::start(opts)?),
            "codex" => Box::new(codex::Codex::start(opts)?),
            "opencode" => Box::new(opencode::OpenCode::start(opts)?),
            other => return Err(unknown(other)),
        };
        Ok(Warm { backend })
    }

    /// The waiting conversation; another is prepared behind it.
    pub fn task(&self) -> Result<Task, String> {
        Ok(Task { session: self.backend.session()? })
    }

    pub fn alive(&self) -> bool {
        self.backend.alive()
    }

    /// The running processes, for measuring what they cost.
    pub fn pids(&self) -> Vec<u32> {
        self.backend.pids()
    }
}

pub struct Task {
    session: Box<dyn Session>,
}

impl Task {
    /// One turn. Call again, after `Done`, to go on in the same conversation.
    pub fn send(&mut self, text: &str) -> Result<Receiver<Event>, String> {
        self.session.send(text, None)
    }

    /// The same, with a PNG for the model to look at.
    pub fn send_with(&mut self, text: &str, png: Option<&[u8]>) -> Result<Receiver<Event>, String> {
        self.session.send(text, png.map(http::base64).as_deref())
    }

    /// What the last finished turn spent on thinking: 0 when reasoning is off.
    pub fn reasoning_tokens(&self) -> u64 {
        self.session.reasoning()
    }

    /// Stops the turn. Nothing more arrives from it.
    pub fn interrupt(&mut self) {
        self.session.interrupt()
    }
}
