//! Timings, one JSON line each, in `~/.local/state/eshos/pilot.log`. Verbs and
//! milliseconds only: never what was typed, said or read.
use serde_json::{Value, json};
use std::io::Write;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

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

/// One turn's way from the end of speech to the answer: how long after it each
/// stage was first reached.
#[derive(Debug)]
struct Turn {
    spoke: Instant,
    source: String,
    marks: Vec<(&'static str, f64)>,
}

/// Clones belong to the same request. A follow-up can arrive before this one ends.
#[derive(Clone, Debug)]
pub struct Timing(Arc<Pending>);

#[derive(Debug)]
struct Pending(Mutex<Option<Turn>>);

/// The stages, in the order `timings` shows them.
const STAGES: [&str; 8] = ["ended", "words", "screen", "parse", "sent", "token", "action", "done"];

impl Timing {
    fn new(source: &str, spoke: Instant) -> Self {
        Self(Arc::new(Pending(Mutex::new(Some(Turn { spoke, source: source.into(), marks: Vec::new() })))))
    }

    pub fn typed() -> Self {
        Self::new("typed", Instant::now())
    }

    pub fn voice(source: &str, quiet: u64) -> Self {
        let now = Instant::now();
        let timing = Self::new(source, now.checked_sub(Duration::from_millis(quiet)).unwrap_or(now));
        timing.mark_at("ended", now);
        timing
    }

    pub fn mark(&self, stage: &'static str) {
        self.mark_at(stage, Instant::now());
    }

    pub fn mark_at(&self, stage: &'static str, at: Instant) {
        if let Some(turn) = self.0.0.lock().unwrap_or_else(|p| p.into_inner()).as_mut()
            && !turn.marks.iter().any(|m| m.0 == stage)
        {
            let delta = if at < turn.spoke { -ms(turn.spoke - at) } else { ms(at - turn.spoke) };
            turn.marks.push((stage, delta.round()));
        }
    }

    pub fn resumed(&self) {
        self.0.0.lock().unwrap_or_else(|p| p.into_inner()).take();
    }

    pub fn finish(&self, ok: bool) {
        self.mark("done");
        if let Some(turn) = self.0.0.lock().unwrap_or_else(|p| p.into_inner()).take() {
            turn.save(ok);
        }
    }
}

impl Turn {
    fn save(&self, ok: bool) {
        let mut entry = json!({"turn": self.source, "ok": ok, "done": ms(self.spoke.elapsed()).round()});
        for &(stage, at) in &self.marks {
            entry[stage] = at.into();
        }
        write(entry);
    }
}

impl Drop for Pending {
    fn drop(&mut self) {
        if let Some(turn) = self.0.get_mut().unwrap_or_else(|p| p.into_inner()).take() {
            turn.save(false);
        }
    }
}

/// The last turns as a table, and the middle value of each stage.
pub fn timings(count: usize) -> String {
    let text = std::fs::read_to_string(path()).unwrap_or_default();
    table(&text, count)
}

fn table(text: &str, count: usize) -> String {
    let turns: Vec<Value> = text.lines().filter_map(|l| serde_json::from_str::<Value>(l).ok()).filter(|v| v["turn"].is_string()).collect();
    if turns.is_empty() {
        return "No turns logged yet. Ask Pilot something first.".into();
    }
    let recent = &turns[turns.len().saturating_sub(count.max(1))..];
    let cell = |v: Option<f64>| v.map_or("-".to_string(), |v| format!("{v:.0}"));
    let row = |name: &str, cells: Vec<String>| {
        cells.iter().fold(format!("{name:<8}"), |line, c| line + &format!("{c:>8}")) + "\n"
    };
    let mut out = String::from("Milliseconds after you stopped speaking (or pressed Enter):\n");
    out += &row("from", STAGES.iter().map(|s| s.to_string()).collect());
    for turn in recent {
        let status = if turn["ok"] == false { "!" } else { "" };
        out += &row(&format!("{}{status}", turn["turn"].as_str().unwrap_or("")), STAGES.iter().map(|s| cell(turn[*s].as_f64())).collect());
    }
    let middle = STAGES.iter().map(|s| {
        let mut all: Vec<f64> = recent.iter().filter_map(|t| t[*s].as_f64()).collect();
        all.sort_by(f64::total_cmp);
        cell((!all.is_empty()).then(|| (all[(all.len()-1)/2] + all[all.len()/2]) / 2.0))
    });
    out + &row("median", middle.collect()) + "! stopped or failed; - stage not observed"
}

#[test]
fn overlapping_turns_have_independent_clocks() {
    let first = Timing::voice("wispr", 900);
    let second = Timing::typed();
    let start = Instant::now();
    first.clone().mark_at("words", start);
    first.mark_at("words", start + Duration::from_secs(10));
    second.mark_at("sent", start - Duration::from_secs(1));
    let take = |t: Timing| t.0.0.lock().unwrap().take().unwrap();
    let a = take(first);
    let b = take(second);
    assert_eq!(a.marks.len(), 2);
    assert_eq!(a.marks[0], ("ended", 900.0));
    assert_eq!(a.marks[1].1, ms(start - a.spoke).round());
    assert_eq!(b.marks.len(), 1);
    assert!(b.marks[0].1 < 0.0);
}

#[test]
fn table_ignores_other_entries_and_averages_middle_pair() {
    let rows = "bad\n{\"action\":\"open\"}\n{\"turn\":\"typed\",\"done\":1}\n{\"turn\":\"wispr\",\"done\":7,\"ok\":false}";
    let text = table(rows, 2);
    assert!(text.contains("wispr!"));
    assert!(text.lines().find(|l| l.starts_with("median")).unwrap().ends_with(" 4"));
    assert!(!table(rows, 1).contains("typed"));
}

/// For developing: with PILOT_TRACE set, what the model reads and writes goes
/// to stderr. Never on by itself, since it is what is on the screen.
pub fn trace(what: &str, text: &str) {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    if *ON.get_or_init(|| std::env::var_os("PILOT_TRACE").is_some()) {
        eprintln!("[{what}] {text}");
    }
}
