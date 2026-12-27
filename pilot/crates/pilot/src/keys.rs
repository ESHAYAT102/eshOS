//! Recording a new shortcut in the island. Hyprland's own shortcuts are off
//! meanwhile (an empty submap), so keys that are taken can be pressed too.
use crate::engine::Engine;
use crate::ui::Phase;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::time::Duration;

/// Never leave the desktop without shortcuts for longer than this.
const LONGEST: Duration = Duration::from_secs(15);

static STOP_KEY: AtomicBool = AtomicBool::new(false);
static ROUND: AtomicU64 = AtomicU64::new(0);

/// Only checked key names cross into Hyprland. It compares modifier spellings
/// literally on unbind, so emit the permutations and CONTROL alias as well.
pub fn bindings(config: pilot_config::Config) -> String {
    fn unbind(out: &mut Vec<String>, prefix: &str, mods: &[&str], key: &str) {
        if mods.is_empty() {
            out.push(format!("unbind\t{prefix}{key}"));
        }
        for (i, m) in mods.iter().enumerate() {
            let mut other = mods.to_vec();
            other.remove(i);
            unbind(out, &format!("{prefix}{m} + "), &other, key);
            if *m == "CTRL" {
                unbind(out, &format!("{prefix}CONTROL + "), &other, key);
            }
        }
    }
    if !config.enabled { return String::new() }
    let mut out = Vec::new();
    let stop = pilot_connect::valid_keys(&config.stop_shortcut)
        .unwrap_or_else(|_| pilot_config::Config::default().stop_shortcut);
    for (verb, keys) in config.shortcuts.iter().take(32).map(|k| ("trigger",k)).chain([("stop",&stop)]) {
        let Ok(keys) = pilot_connect::valid_keys(keys) else { continue };
        if verb == "trigger" && keys == stop { continue }
        let mut parts = keys.split(" + ").collect::<Vec<_>>();
        let key = parts.pop().unwrap();
        unbind(&mut out, "", &parts, key);
        out.push(format!("{verb}\t{keys}"));
    }
    out.join("\n")
}

#[test]
fn only_checked_shortcuts_reach_hyprland() {
    let mut c = pilot_config::Config::default();
    c.shortcuts.push("SUPER + nope\nstop\tB".into());
    let lines = bindings(c.clone());
    assert!(lines.contains("trigger\tcode:248"));
    assert!(lines.contains("unbind\tSHIFT + SUPER + period"));
    assert!(!lines.contains("nope") && !lines.contains("stop\tB"));
    c.enabled = false;
    assert!(bindings(c).is_empty());
}

pub fn record(engine: &Arc<Engine>, stop_key: bool) -> Result<(), String> {
    STOP_KEY.store(stop_key, Ordering::SeqCst);
    engine.desk()?.desktop.hypr("dispatch hl.dsp.submap(\"pilot-keys\")")?;
    engine.board.update(|ui| {
        ui.clear();
        ui.phase = Phase::Keys;
        ui.recording_keys = true;
    });
    let round = ROUND.fetch_add(1, Ordering::SeqCst) + 1;
    let engine = engine.clone();
    std::thread::spawn(move || {
        std::thread::sleep(LONGEST);
        if ROUND.load(Ordering::SeqCst) == round && engine.board.get().phase == Phase::Keys {
            end(&engine);
            engine.board.update(|ui| ui.clear());
        }
    });
    Ok(())
}

/// Gives Hyprland its shortcuts back. Leaves the island alone.
pub fn end(engine: &Engine) {
    ROUND.fetch_add(1, Ordering::SeqCst);
    if let Ok(desk) = engine.desk() {
        let _ = desk.desktop.hypr("dispatch hl.dsp.submap(\"reset\")");
    }
}

pub fn recorded(engine: &Arc<Engine>, keys: &str) {
    end(engine);
    if engine.board.get().phase != Phase::Keys {
        return;
    }
    if keys.is_empty() {
        return engine.board.update(|ui| ui.clear());
    }
    let saved = save(engine, keys);
    engine.board.update(|ui| {
        ui.clear();
        match saved {
            Ok(text) => (ui.phase, ui.answer) = (Phase::Done, text),
            Err(why) => (ui.phase, ui.error) = (Phase::Error, why),
        }
    });
}

fn save(engine: &Arc<Engine>, keys: &str) -> Result<String, String> {
    let keys = pilot_connect::valid_keys(keys)?;
    let pretty = pilot_connect::pretty_keys(&keys);
    let taken = pilot_connect::key_conflict(&keys);
    let config = engine.config();
    if STOP_KEY.load(Ordering::SeqCst) {
        if config.shortcuts.contains(&keys) {
            return Err(format!("{pretty} already opens Pilot."));
        }
        pilot_config::set("stop_shortcut", &keys)?;
    } else {
        if keys == config.stop_shortcut {
            return Err(format!("{pretty} already stops Pilot."));
        }
        let mut all = config.shortcuts;
        if all.contains(&keys) {
            return Ok(format!("{pretty} already opens Pilot."));
        }
        all.push(keys);
        pilot_config::set("shortcuts", &all.join(", "))?;
    }
    crate::server::apply(engine);
    let does = if STOP_KEY.load(Ordering::SeqCst) { "stops" } else { "opens" };
    Ok(match taken {
        Some(old) => format!("{pretty} now {does} Pilot instead of “{old}”."),
        None => format!("{pretty} now {does} Pilot."),
    })
}
