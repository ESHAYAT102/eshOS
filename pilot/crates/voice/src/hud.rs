//! Keeps Wispr Flow's own bar off the screen while Pilot dictates: the island
//! shows that it listens.
//!
//! Wispr draws the bar in its XWayland window "Status", and a helper of its own
//! takes the clicks where the bar is. In a window of one pixel nothing shows,
//! and Wispr then drops that click area. Fading or moving the window would
//! leave an unseen spot that swallows clicks.
//!
//! The size it had is noted in a file, so it comes back even after a crash:
//! the daemon restores when it starts, and the service when it stops.
use crate::runtime;
use serde_json::Value;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::Mutex;
use std::time::{Duration, Instant};

/// Counts dictations, so that the end of one does not show the bar during the
/// next.
static TURN: Mutex<u64> = Mutex::new(0);

#[derive(Debug, PartialEq, Eq)]
struct Bar {
    address: String,
    at: (i64, i64),
    size: (i64, i64),
}

fn turn() -> std::sync::MutexGuard<'static, u64> {
    TURN.lock().unwrap_or_else(|e| e.into_inner())
}

fn note() -> PathBuf {
    runtime("eshos-pilot-wispr-bar")
}

fn hyprctl(args: &[&str]) -> Option<Vec<u8>> {
    // Tests stand in for Wispr Flow, and must leave a real one alone.
    if std::env::var_os("PILOT_BUSCTL").is_some() {
        return None;
    }
    let out = Command::new("hyprctl").args(args).stdin(Stdio::null()).stderr(Stdio::null()).output().ok()?;
    out.status.success().then_some(out.stdout)
}

fn bar(clients: &[u8]) -> Option<Bar> {
    let all: Value = serde_json::from_slice(clients).ok()?;
    let w = all.as_array()?.iter().find(|w| w["class"] == "wispr-flow" && w["title"] == "Status")?;
    let pair = |key: &str| Some((w[key][0].as_i64()?, w[key][1].as_i64()?));
    Some(Bar { address: w["address"].as_str()?.into(), at: pair("at")?, size: pair("size")? })
}

fn find() -> Option<Bar> {
    bar(&hyprctl(&["clients", "-j"])?)
}

fn place(what: &str, address: &str, x: i64, y: i64) {
    let _ = hyprctl(&["dispatch", &format!("hl.dsp.window.{what}({{ x = {x}, y = {y}, window = \"address:{address}\" }})")]);
}

fn shrink() {
    let Some(b) = find().filter(|b| b.size.0 > 1) else { return };
    let was = serde_json::json!({"address": b.address, "at": [b.at.0, b.at.1], "size": [b.size.0, b.size.1]});
    if std::fs::write(note(), was.to_string()).is_ok() {
        place("resize", &b.address, 1, 1);
    }
}

/// Called before a dictation starts. Wispr may size its window anew as it
/// starts, so it is watched for a moment.
pub(crate) fn hide() {
    let mine = {
        let mut now = turn();
        *now += 1;
        shrink();
        *now
    };
    std::thread::spawn(move || {
        let until = Instant::now() + Duration::from_millis(1500);
        while Instant::now() < until {
            std::thread::sleep(Duration::from_millis(30));
            let now = turn();
            if *now != mine {
                return;
            }
            shrink();
        }
    });
}

/// Called when a dictation is over: brings the bar back once Wispr is done
/// with it, unless Pilot has started another.
pub(crate) fn show_later() {
    let mine = {
        let mut now = turn();
        *now += 1;
        *now
    };
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(1000));
        let now = turn();
        if *now == mine {
            restore();
        }
    });
}

/// Gives Wispr Flow's window its size back, if Pilot took it.
pub fn restore() {
    let Ok(text) = std::fs::read(note()) else { return };
    let was: Value = serde_json::from_slice(&text).unwrap_or_default();
    let pair = |key: &str| Some((was[key][0].as_i64()?, was[key][1].as_i64()?));
    if let (Some(at), Some(size), Some(now)) = (pair("at"), pair("size"), find())
        && now.address == was["address"]
        && now.size.0 <= 1
    {
        place("resize", &now.address, size.0, size.1);
        place("move", &now.address, at.0, at.1);
    }
    let _ = std::fs::remove_file(note());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_bar_is_picked() {
        let clients = br#"[{"class":"wispr-flow","title":"Hub","address":"0x1","at":[0,0],"size":[900,600]},
            {"class":"wispr-flow","title":"Status","address":"0x2","at":[2265,468],"size":[512,614]}]"#;
        assert_eq!(bar(clients), Some(Bar { address: "0x2".into(), at: (2265, 468), size: (512, 614) }));
        assert_eq!(bar(b"[]"), None);
    }
}
