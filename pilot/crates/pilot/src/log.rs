//! Timings, one JSON line each, in `~/.local/state/eshos/pilot.log`. Verbs and
//! milliseconds only: never what was typed, said or read.
use serde_json::{Value, json};
use std::io::Write;
use std::path::PathBuf;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

const LARGEST: u64 = 1_000_000;

pub fn path() -> PathBuf {
    std::env::var_os("XDG_STATE_HOME")
        .map_or_else(|| pilot_config::home().join(".local/state"), PathBuf::from)
        .join("eshos/pilot.log")
}

fn ms(d: Duration) -> f64 {
    (d.as_secs_f64() * 100_000.0).round() / 100.0
}

fn write(mut entry: Value) {
    entry["at"] = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs().into();
    let path = path();
    if std::fs::metadata(&path).is_ok_and(|m| m.len() > LARGEST) {
        let _ = std::fs::rename(&path, path.with_extension("log.old"));
    }
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(path) {
        let _ = file.write_all(format!("{entry}\n").as_bytes());
    }
}

pub fn action(verb: &str, gate: Duration, run: Duration, ok: bool) {
    write(json!({"action": verb, "gate_ms": ms(gate), "run_ms": ms(run), "ok": ok}));
}
pub fn request(took: Duration, ok: bool) {
    write(json!({"request_ms": ms(took), "ok": ok}));
}
pub fn first_line(took: Duration) {
    write(json!({"first_line_ms": ms(took)}));
}
pub fn tokens(input: u64, output: u64) {
    write(json!({"tokens_in": input, "tokens_out": output}));
}

/// For developing: with PILOT_TRACE set, what the model reads and writes goes
/// to stderr. Never on by itself, since it is what is on the screen.
pub fn trace(what: &str, text: &str) {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    if *ON.get_or_init(|| std::env::var_os("PILOT_TRACE").is_some()) {
        eprintln!("[{what}] {text}");
    }
}
