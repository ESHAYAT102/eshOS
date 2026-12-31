//! The daemon's socket: one JSON object per line each way. See DESIGN.md.
use crate::engine::Engine;
use crate::planner::Planner;
use crate::ui::Phase;
use crate::{ears, keys};
use pilot_desktop::{ReadOptions, Rect, ShotOf};
use serde_json::{Value, json};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::os::fd::AsRawFd;
use std::sync::Arc;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, SystemTime};

pub fn run() -> Result<(), String> {
    std::env::var_os("XDG_RUNTIME_DIR").ok_or("Pilot needs a private session runtime directory.")?;
    let path = pilot_config::socket();
    if UnixStream::connect(&path).is_ok() {
        return Err("Pilot is already running.".into());
    }
    let _ = std::fs::remove_file(&path);
    let listener = UnixListener::bind(&path).map_err(|e| format!("{}: {e}", path.display()))?;
    let engine = Engine::new();
    let _ = engine.desk().map_err(|e| eprintln!("The desktop is not ready yet: {e}"));
    pilot_voice::recover_echo(&crate::ears::runtime());
    pilot_voice::restore_hud();
    migrate_dictation();
    house_keeping(&engine);
    for stream in listener.incoming().flatten() {
        let engine = engine.clone();
        std::thread::spawn(move || client(&engine, stream));
    }
    Ok(())
}

/// An older "auto" or "whisper" becomes whichever dictation is installed.
fn migrate_dictation() {
    let old = pilot_config::saved("dictation").is_some_and(|v| v != "voxtype" && !pilot_config::DICTATION.contains(&v.as_str()));
    if old
        && let Some(source) = pilot_voice::pick("").filter(|s| s.installed)
        && let Err(why) = pilot_config::set("dictation", &source.id)
    {
        eprintln!("Could not move the dictation setting: {why}");
    }
}

/// Notices settings edited by hand, and lets idle agents go.
fn house_keeping(engine: &Arc<Engine>) {
    let engine = engine.clone();
    let stamp = || std::fs::metadata(pilot_config::path()).and_then(|m| m.modified()).unwrap_or(SystemTime::UNIX_EPOCH);
    let mut last = stamp();
    std::thread::spawn(move || {
        loop {
            std::thread::sleep(Duration::from_secs(2));
            let now = stamp();
            if now != last {
                last = now;
                apply(&engine);
            }
            engine.planner.tidy(engine.config().keep_warm_minutes);
            if engine.board.get().continuous && engine.desk().and_then(|d| d.unlocked()).is_err() {
                engine.stop();
            }
            // Replaced by an update: an old daemon must not go on. Its service
            // starts the new one.
            if std::env::var_os("INVOCATION_ID").is_some() && engine.board.get().phase == Phase::Idle && replaced() {
                std::process::exit(0);
            }
        }
    });
}

/// Whether the program this daemon runs from is no longer the one on disk.
fn replaced() -> bool {
    std::fs::read_link("/proc/self/exe").is_ok_and(|exe| exe.to_string_lossy().ends_with(" (deleted)"))
}

/// Puts the settings into effect; Hyprland reads the shortcuts from them itself.
pub fn apply(engine: &Engine) {
    if engine.reload()
        && let Ok(desk) = engine.desk()
    {
        let _ = desk.desktop.hypr("reload");
    }
}

fn island(stream: &UnixStream) -> bool {
    // Never accept an approval from an agent's socket. Linux identifies the
    // process that connected; the name supplied by MCP is only for display.
    let mut peer = libc::ucred { pid: 0, uid: 0, gid: 0 };
    let mut size = std::mem::size_of_val(&peer) as libc::socklen_t;
    // SAFETY: peer and size are writable and the socket lives through this call.
    let rc = unsafe {
        libc::getsockopt(stream.as_raw_fd(), libc::SOL_SOCKET, libc::SO_PEERCRED,
            (&mut peer as *mut libc::ucred).cast(), &mut size)
    };
    rc == 0 && std::fs::read_link(format!("/proc/{}/exe", peer.pid))
        .is_ok_and(|path| path == std::path::Path::new("/usr/bin/quickshell"))
}

fn client(engine: &Arc<Engine>, stream: UnixStream) {
    static WATCHERS: AtomicU64 = AtomicU64::new(1);
    let Ok(mut out) = stream.try_clone() else { return };
    let mut watcher = 0;
    for line in BufReader::new(stream).lines() {
        let Ok(line) = line else { break };
        let Ok(ask) = serde_json::from_str::<Value>(&line) else { continue };
        if watcher == 0 && matches!(ask["op"].as_str(), Some("watch" | "answer" | "keys" | "field" | "submit" | "listen" | "dismiss" | "close" | "expand" | "focused" | "edit"))
            && (ask["op"] != "watch" || !island(&out)) {
            let _ = writeln!(out, "{}", json!({"error":"Only the island can do that."}));
            break;
        }
        if ask["op"] == "watch" && watcher == 0 {
            let Ok(mut out) = out.try_clone() else { break };
            watcher = WATCHERS.fetch_add(1, Ordering::Relaxed);
            let updates = engine.board.watch();
            std::thread::spawn(move || {
                for line in updates {
                    if writeln!(out, "{line}").is_err() {
                        break;
                    }
                }
                let _ = out.shutdown(std::net::Shutdown::Both);
            });
            continue;
        }
        if ask["op"] == "edit" {
            if let Some(open) = ask["open"].as_bool() { engine.edit(watcher, open); }
            continue;
        }
        if let Some(reply) = answer(engine, &ask)
            && watcher == 0
            && writeln!(out, "{reply}").is_err()
        {
            break;
        }
    }
    if watcher != 0 {
        if engine.board.disconnected() {
            // Stop before releasing the edit gate so no action can slip through.
            engine.stop();
        }
        engine.edit(watcher, false);
    }
}

fn answer(engine: &Arc<Engine>, ask: &Value) -> Option<Value> {
    let text = |key: &str| ask[key].as_str().unwrap_or_default().to_string();
    let result = match ask["op"].as_str()? {
        "trigger" => done(ears::trigger(engine)),
        "new-chat" => {
            let _steering = engine.steering.lock().unwrap();
            engine.planner.drop_ahead();
            engine.history.clear().map(|_| json!("New chat started."))
        }
        "delete-memory" => engine.delete_memory().map(|_| json!("Pilot memory deleted.")),
        "expand" => done(ears::expand(engine)),
        "focused" => done(ears::focused(engine)),
        "field" => done(ears::field(engine, &text("text"), &text("how"))),
        "submit" => done(ears::submit(engine, &text("text"))),
        "close" => done(ears::close(engine)),
        "listen" => {
            if engine.board.get().phase == Phase::Input {
                ears::listen(engine);
            }
            Ok(json!("ok"))
        }
        "dismiss" => done(engine.board.update(|ui| {
            if !ui.continuous && matches!(ui.phase, Phase::Done | Phase::Error) {
                ui.clear();
            }
        })),
        "answer" => done(engine.answer(ask["id"].as_u64().unwrap_or(0), ask["allow"] == true)),
        "stop" => done(engine.stop()),
        "keys" => done(keys::recorded(engine, &text("keys"))),
        "record_keys" => {
            let _steering = engine.steering.lock().unwrap();
            if busy(engine) { Err("Pilot is busy.".into()) }
            else { keys::record(engine, text("for") == "stop").map(|_| json!("ok")) }
        }
        "reload" => done(apply(engine)),
        "ask" => Planner::ask(engine, &text("text")).map(Value::from),
        "show" => {
            let _steering = engine.steering.lock().unwrap();
            if busy(engine) { Err("Pilot is busy.".into()) }
            else {
                done(engine.board.update(|ui| {
                    ui.clear();
                    ui.phase = if ask["error"].is_string() { Phase::Error } else { Phase::Done };
                    (ui.answer, ui.error) = (text("text"), text("error"));
                }))
            }
        }
        "do" => {
            let by = text("by");
            engine.batch(if by.is_empty() { "Agent" } else { &by }, &text("key"), &text("lines"), ask["full"] == true).map(Value::from)
        }
        "screen" => {
            let opts = ReadOptions {
                window: ask["window"].as_str().filter(|s| !s.is_empty()).map(str::to_string),
                find: ask["find"].as_str().filter(|s| !s.is_empty()).map(str::to_string),
                all: ask["all"] == true,
                limit: ask["limit"].as_u64().unwrap_or(0) as usize,
            };
            engine.look(&text("key"), &opts).map(Value::from)
        }
        "shot" => shot(engine, ask),
        "state" => serde_json::to_value(engine.board.get()).map_err(|e| e.to_string()),
        other => Err(format!("unknown request: {other}")),
    };
    Some(match result {
        Ok(value) => json!({"ok": value}),
        Err(error) => json!({"error": error}),
    })
}

fn busy(engine: &Engine) -> bool {
    let ui = engine.board.get();
    ui.continuous || matches!(ui.phase, Phase::Confirm | Phase::Acting | Phase::Input | Phase::Keys | Phase::Thinking)
}

fn done(_: ()) -> Result<Value, String> {
    Ok(json!("ok"))
}

/// Writes the picture to a private file and gives its path, so it never has to
/// pass through the socket.
fn shot(engine: &Engine, ask: &Value) -> Result<Value, String> {
    if !engine.config().enabled {
        return Err("Pilot is off.".into());
    }
    let desk = engine.desk()?;
    desk.unlocked()?;
    let screen = desk.desktop.read(&ReadOptions::default()).unwrap_or_default();
    let number = |v: &Value| v.as_i64().unwrap_or(0) as i32;
    let what = match (&ask["element"], &ask["region"]) {
        (Value::Number(id), _) => ShotOf::Element(id.as_u64().unwrap_or(0) as u32),
        (_, Value::Array(r)) if r.len() == 4 => {
            ShotOf::Region(Rect { x: number(&r[0]), y: number(&r[1]), w: number(&r[2]), h: number(&r[3]) })
        }
        _ if ask["screen"] == true => ShotOf::Screen,
        _ => ShotOf::Window,
    };
    let png = desk.desktop.shot(&what, &screen, ask["width"].as_u64().unwrap_or(1000) as u32)?;
    let path = match ask["path"].as_str() {
        Some(path) => path.into(),
        None => pilot_config::socket().with_extension("png"),
    };
    std::fs::write(&path, png).map_err(|e| e.to_string())?;
    Ok(json!(path))
}
