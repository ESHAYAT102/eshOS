//! Pilot's settings: `~/.config/eshos/pilot.json` (or `$PILOT_CONFIG`). A
//! missing file or key means the default, so eshOS can change defaults later.
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::path::PathBuf;

/// When Pilot stops to ask before acting.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Confirm {
    /// Before every action that changes something.
    Always,
    /// Before anything that sends, buys, deletes, closes or runs a command.
    Risky,
    /// Only what can lose work or run a command still asks.
    Minimal,
    /// Full bypass: nothing asks. What the gate refuses outright stays refused.
    Never,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Config {
    pub enabled: bool,
    /// A provider id ("claude", "codex", "opencode") or "auto": the fastest signed-in one.
    pub provider: String,
    /// The provider's model id, or empty for its fastest one.
    pub model: String,
    /// The model's reasoning effort, or empty for the lowest it takes.
    pub effort: String,
    /// Start listening as the island opens.
    pub voice: bool,
    pub continuous: bool,
    /// Ignore spoken follow-ups while this computer plays audio.
    pub ignore_while_playing: bool,
    /// Take the speakers' own sound out of the microphone while listening.
    pub echo_cancel: bool,
    /// "hex" or "wispr", or empty while nothing is chosen.
    pub dictation: String,
    /// The PipeWire source to listen to, or empty for the default one.
    pub mic: String,
    /// Send a spoken request by itself once you stop talking.
    pub auto_submit: bool,
    /// How long a pause ends a spoken request.
    pub silence_ms: u64,
    pub confirm: Confirm,
    /// Each opens Pilot, as Hyprland writes keys ("SUPER + period", "code:248").
    pub shortcuts: Vec<String>,
    pub stop_shortcut: String,
    /// Mark what is about to be clicked on the screen.
    pub show_target: bool,
    /// When the model gets a picture of the window: always, needed (no text, or
    /// it asks) or never.
    pub screen_pictures: String,
    /// How fast the drawn cursor glides to its target: slow, normal, fast, off.
    pub cursor_speed: String,
    /// Minutes the agent's process stays ready after a request.
    pub keep_warm_minutes: u64,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            enabled: true,
            provider: "auto".into(),
            model: String::new(),
            effort: String::new(),
            voice: true,
            continuous: true,
            ignore_while_playing: false,
            echo_cancel: true,
            dictation: String::new(),
            mic: String::new(),
            auto_submit: true,
            silence_ms: 650,
            confirm: Confirm::Risky,
            shortcuts: vec!["SUPER + period".into(), "code:248".into()],
            stop_shortcut: "SUPER + SHIFT + period".into(),
            show_target: true,
            screen_pictures: "always".into(),
            cursor_speed: "normal".into(),
            keep_warm_minutes: 30,
        }
    }
}

pub fn home() -> PathBuf {
    PathBuf::from(std::env::var_os("HOME").unwrap_or_else(|| "/".into()))
}

pub fn path() -> PathBuf {
    if let Some(p) = std::env::var_os("PILOT_CONFIG") {
        return p.into();
    }
    std::env::var_os("XDG_CONFIG_HOME").map_or_else(|| home().join(".config"), PathBuf::from).join("eshos/pilot.json")
}

/// The daemon's socket: `$XDG_RUNTIME_DIR/eshos-pilot.sock`.
pub fn socket() -> PathBuf {
    PathBuf::from(std::env::var_os("XDG_RUNTIME_DIR").unwrap_or_else(|| "/tmp".into())).join("eshos-pilot.sock")
}

fn raw() -> serde_json::Map<String, Value> {
    std::fs::read_to_string(path())
        .ok()
        .and_then(|t| serde_json::from_str::<Value>(&t).ok())
        .and_then(|v| v.as_object().cloned())
        .unwrap_or_default()
}

/// The settings; a key holding something unusable falls back to its default.
pub fn load() -> Config {
    let saved = raw();
    let mut all = serde_json::to_value(Config::default()).unwrap();
    for (key, value) in saved {
        let before = all.clone();
        all[&key] = value;
        if serde_json::from_value::<Config>(all.clone()).is_err() {
            all = before;
        }
    }
    let mut config: Config = serde_json::from_value(all).unwrap_or_default();
    // Map the retired backend in memory without rewriting personal settings.
    if config.dictation == "voxtype" { config.dictation = "hex".into(); }
    // Older settings named "auto" or "whisper": neither is a choice now.
    if !DICTATION.contains(&config.dictation.as_str()) {
        config.dictation.clear();
    }
    config
}

/// What can turn speech into text.
pub const DICTATION: [&str; 2] = ["hex", "wispr"];

/// A setting as it lies in the file, when it is there at all.
pub fn saved(key: &str) -> Option<String> {
    raw().get(key)?.as_str().map(String::from)
}

/// Reads one setting as a person would write it: bare text, on/off for switches.
pub fn get(key: &str) -> Result<String, String> {
    let all = serde_json::to_value(load()).unwrap();
    match all.get(key) {
        None => Err(format!("no setting called {key}")),
        Some(Value::String(s)) => Ok(s.clone()),
        Some(Value::Bool(b)) => Ok(if *b { "on" } else { "off" }.into()),
        Some(Value::Array(a)) => Ok(a.iter().filter_map(Value::as_str).collect::<Vec<_>>().join(", ")),
        Some(v) => Ok(v.to_string()),
    }
}

/// Saves one setting. `value` is as `get` prints it; "toggle" flips a switch.
pub fn set(key: &str, value: &str) -> Result<(), String> {
    let now = serde_json::to_value(load()).unwrap();
    let old = now.get(key).ok_or_else(|| format!("no setting called {key}"))?;
    let new = match old {
        Value::Bool(b) => Value::Bool(match value {
            "on" | "true" | "yes" => true,
            "off" | "false" | "no" => false,
            "toggle" => !b,
            _ => return Err(format!("{key} is on or off")),
        }),
        Value::Number(_) => Value::from(value.parse::<u64>().map_err(|_| format!("{key} is a number"))?),
        Value::Array(_) => value.split(',').map(str::trim).filter(|s| !s.is_empty()).map(Value::from).collect(),
        _ if key == "dictation" && !DICTATION.contains(&value) => return Err("dictation is hex or wispr".into()),
        _ if key == "cursor_speed" && !["slow", "normal", "fast", "off"].contains(&value) => return Err("cursor_speed is slow, normal, fast or off".into()),
        _ if key == "screen_pictures" && !["always", "needed", "never"].contains(&value) => return Err("screen_pictures is always, needed or never".into()),
        _ => Value::from(value),
    };
    let mut check = now.clone();
    check[key] = new.clone();
    serde_json::from_value::<Config>(check).map_err(|_| format!("{value} is not a choice for {key}"))?;
    let mut saved = raw();
    saved.insert(key.into(), new);
    let file = path();
    if let Some(dir) = file.parent() {
        std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    }
    let part = file.with_extension("json.new");
    std::fs::write(&part, serde_json::to_string_pretty(&saved).unwrap() + "\n").map_err(|e| e.to_string())?;
    std::fs::rename(&part, &file).map_err(|e| e.to_string())
}
