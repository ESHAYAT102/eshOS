//! `eshos-pilot`: the daemon, the MCP server agents start, and the command line.
mod bench;
mod client;
mod ears;
mod engine;
mod history;
mod instant;
mod keys;
mod log;
mod mcp;
mod named;
mod notes;
mod planner;
mod prompt;
mod reply;
mod server;
mod ui;

use client::call;
use serde_json::{Value, json};
use std::io::Read;
use std::process::{Command, ExitCode};

const HELP: &str = "\
Pilot works this computer's screen for you and your agents.

  eshos-pilot ask TEXT              do something, as if said in the island
  eshos-pilot do LINE...            run commands (or read them from stdin)
  eshos-pilot screen [--find TEXT] [--window NAME] [--all]
  eshos-pilot shot FILE [--element N | --screen]
  eshos-pilot trigger | stop        what the shortcuts do
  eshos-pilot new-chat              start a fresh thread
  eshos-pilot delete-memory --confirmed
  eshos-pilot on | off | restart | test | status [--json]
  eshos-pilot get KEY | set KEY VALUE
  eshos-pilot list providers|models|efforts|dictation|mics|agents
  eshos-pilot connect AGENT|all | disconnect AGENT
  eshos-pilot keys [add|stop|remove KEYS|reset]
  eshos-pilot bench [screen|agents] [RUNS]
  eshos-pilot timings [COUNT]       stage times for the last 20 requests by default
  eshos-pilot mcp                   the MCP server, for any agent
  eshos-pilot daemon

Commands for `do`:
";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match run(&args) {
        Ok(text) => {
            if !text.is_empty() {
                println!("{text}");
            }
            ExitCode::SUCCESS
        }
        Err(error) => {
            eprintln!("{error}");
            ExitCode::FAILURE
        }
    }
}

fn flag(args: &[String], name: &str) -> Option<String> {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
}

fn text(value: Value) -> String {
    match value {
        Value::String(text) if text == "ok" => String::new(),
        Value::String(text) => text,
        other => other.to_string(),
    }
}

fn run(args: &[String]) -> Result<String, String> {
    let rest = args.get(1..).unwrap_or_default();
    let has = |name: &str| rest.iter().any(|a| a == name);
    let first = || rest.first().cloned().ok_or("What about it? See eshos-pilot help.".to_string());
    match args.first().map(String::as_str).unwrap_or("help") {
        "daemon" => server::run().map(|_| String::new()),
        // For the service, after the daemon stops or dies.
        "restore-hud" => {
            pilot_voice::restore_hud();
            Ok(String::new())
        }
        "mcp" => mcp::run().map(|_| String::new()),
        "ask" => call(json!({"op": "ask", "text": rest.join(" ")})).map(text),
        "do" => {
            let mut lines = rest.iter().filter(|a| *a != "--full").cloned().collect::<Vec<_>>().join("\n");
            if lines.is_empty() {
                std::io::stdin().read_to_string(&mut lines).map_err(|e| e.to_string())?;
            }
            call(json!({"op": "do", "by": "Command line", "key": "cli", "lines": lines, "full": has("--full")})).map(text)
        }
        "screen" => call(json!({
            "op": "screen", "key": "cli", "all": has("--all"),
            "find": flag(rest, "--find"), "window": flag(rest, "--window"),
        }))
        .map(text),
        "shot" => {
            let path = std::path::absolute(first()?).map_err(|e| e.to_string())?;
            let element = flag(rest, "--element").and_then(|n| n.parse::<u32>().ok());
            call(json!({"op": "shot", "path": path, "element": element, "screen": has("--screen")})).map(text)
        }
        op @ ("trigger" | "stop" | "new-chat") => call(json!({"op": op})).map(text),
        "delete-memory" if has("--confirmed") => call(json!({"op": "delete-memory"})).map(text),
        "delete-memory" => Err("This erases Pilot's thread, logs and saved sessions. Add --confirmed to do it.".into()),
        "status" => status(has("--json")),
        // Nothing chosen: say which one is used.
        "get" => match first()?.as_str() {
            "dictation" => Ok(pilot_voice::pick(&pilot_config::load().dictation).map_or(String::new(), |s| s.id)),
            key => pilot_config::get(key),
        },
        "set" => {
            let key = first()?;
            let value = rest.get(1).ok_or("Set it to what?")?;
            // The menu's row for "nothing is installed".
            if key == "dictation" && value == "none" {
                return Ok(String::new());
            }
            set(&key, value)?;
            Ok(String::new())
        }
        "on" => {
            set("enabled", "on")?;
            service("start")
        }
        "off" => set("enabled", "off").map(|_| String::new()),
        "restart" => service("restart"),
        "test" => test(),
        "list" => list(&first()?),
        "connect" => connect(&first()?),
        "disconnect" => pilot_connect::disconnect(&first()?).map(|_| String::new()),
        "keys" => shortcuts(rest),
        "bindings" => Ok(keys::bindings(pilot_config::load())),
        "bench" => bench::run(rest),
        "timings" => Ok(log::timings(rest.first().and_then(|n| n.parse().ok()).unwrap_or(20))),
        "help" | "--help" | "-h" => Ok(format!("{HELP}{}", pilot_act::GRAMMAR)),
        "--version" => Ok(format!("eshos-pilot {}", env!("CARGO_PKG_VERSION"))),
        other => Err(format!("No command called {other}. See eshos-pilot help.")),
    }
}

/// Tells the daemon at once if it runs; it would notice by itself in a moment.
fn set(key: &str, value: &str) -> Result<(), String> {
    // Lists call the empty value by a name, since a menu cannot show nothing.
    let value = match (key, value) {
        ("model" | "effort", "auto") | ("mic", "default") => "",
        _ => value,
    };
    if key == "stop_shortcut" {
        pilot_config::set(key, &pilot_connect::valid_keys(value)?)?;
    } else if key == "shortcuts" {
        let keys: Vec<String> = value
            .split(',')
            .map(str::trim)
            .filter(|k| !k.is_empty())
            .map(pilot_connect::valid_keys)
            .collect::<Result<_, _>>()?;
        pilot_config::set(key, &keys.join(", "))?;
    } else {
        // A model or effort of one agent means nothing to another.
        if key == "provider" && pilot_config::get(key)? != value {
            pilot_config::set("model", "")?;
            pilot_config::set("effort", "")?;
        }
        if key == "model" && pilot_config::get(key)? != value {
            pilot_config::set("effort", "")?;
        }
        pilot_config::set(key, value)?;
    }
    if std::os::unix::net::UnixStream::connect(pilot_config::socket()).is_ok() {
        call(json!({"op": "reload"}))?;
    }
    Ok(())
}

fn service(what: &str) -> Result<String, String> {
    let out = Command::new("systemctl").args(["--user", what, "eshos-pilot"]).output().map_err(|e| e.to_string())?;
    match out.status.success() {
        true => Ok(String::new()),
        false => Err(String::from_utf8_lossy(&out.stderr).trim().to_string()),
    }
}

fn running() -> bool {
    std::os::unix::net::UnixStream::connect(pilot_config::socket()).is_ok()
}

fn status(as_json: bool) -> Result<String, String> {
    let config = pilot_config::load();
    let state = if running() { call(json!({"op": "state"}))? } else { Value::Null };
    if as_json {
        return Ok(json!({"running": !state.is_null(), "config": config, "state": state}).to_string());
    }
    let agent = planner::choose(&config.provider).map_or_else(|e| e, |p| p.name);
    let voice = pilot_voice::pick(&config.dictation).map_or("none".into(), |s| s.name);
    let on = match (state.is_null(), config.enabled) {
        (_, false) => "off",
        (true, _) => "not running",
        _ => "running",
    };
    let keys: Vec<String> = config.shortcuts.iter().map(|k| pilot_connect::pretty_keys(k)).collect();
    Ok(format!(
        "Pilot is {on}\nAgent      {agent}\nDictation  {voice}\nOpens with {}\nStops with {}",
        keys.join(", "),
        pilot_connect::pretty_keys(&config.stop_shortcut)
    ))
}

/// Tries every part and shows the outcome in the island.
fn test() -> Result<String, String> {
    let config = pilot_config::load();
    let mut client = client::Client::connect()?;
    let begun = std::time::Instant::now();
    let screen = client.call(&json!({"op": "screen", "key": "test"}));
    let read = begun.elapsed().as_secs_f64() * 1000.0;
    let mut bad = Vec::new();
    if let Err(why) = &screen {
        bad.push(format!("The screen can't be read: {why}"));
    }
    let agent = planner::choose(&config.provider).map(|p| p.name).map_err(|why| bad.push(why)).unwrap_or_default();
    let voice = match pilot_voice::pick(&config.dictation) {
        Some(source) => source.name,
        None if config.voice => {
            bad.push("No dictation is available, so only typing works.".into());
            String::new()
        }
        None => "off".into(),
    };
    let good = format!("Pilot works. It read the screen in {read:.0} ms, thinks with {agent} and listens with {voice}.");
    match bad.is_empty() {
        true => client.call(&json!({"op": "show", "text": good}))?,
        false => client.call(&json!({"op": "show", "error": bad.join(" ")}))?,
    };
    if bad.is_empty() { Ok(good) } else { Err(bad.join("\n")) }
}

/// `label<TAB>value<TAB>current value` lines, which the settings menu shows.
fn list(what: &str) -> Result<String, String> {
    let config = pilot_config::load();
    let rows = |rows: Vec<(String, String)>, current: &str| {
        rows.iter().map(|(label, value)| format!("{label}\t{value}\t{current}")).collect::<Vec<_>>().join("\n")
    };
    let with_note = |name: String, note: &str| if note.is_empty() { name } else { format!("{name} ({note})") };
    Ok(match what {
        "providers" => {
            let mut all = vec![("Automatic (the fastest)".to_string(), "auto".to_string())];
            all.extend(
                pilot_providers::detect().into_iter().filter(|p| p.installed && p.signed_in).map(|p| (p.name, p.id)),
            );
            rows(all, &config.provider)
        }
        "models" => {
            let provider = planner::choose(&config.provider)?;
            let models = pilot_providers::models(&provider.id)?;
            let fastest = models.iter().find(|m| m.fastest).map(|m| m.name.clone()).unwrap_or_default();
            // The menu cannot tell an empty value from none.
            let mut all = vec![(with_note("Fastest".into(), &fastest), "auto".to_string())];
            all.extend(models.into_iter().map(|m| (m.name, m.id)));
            rows(all, if config.model.is_empty() { "auto" } else { &config.model })
        }
        "efforts" => {
            let provider = planner::choose(&config.provider)?;
            let models = pilot_providers::models(&provider.id)?;
            let model = models.iter().find(|m| m.id == config.model).or_else(|| models.iter().find(|m| m.fastest));
            let mut all = vec![("Automatic (off or lowest)".to_string(), "auto".to_string())];
            for effort in model.map(|m| m.efforts.clone()).unwrap_or_default() {
                let label = effort[..1].to_uppercase() + &effort[1..];
                all.push((label, effort));
            }
            rows(all, if config.effort.is_empty() { "auto" } else { &config.effort })
        }
        "dictation" => {
            let all: Vec<_> = pilot_voice::detect()
                .into_iter()
                .filter(|s| s.installed)
                .map(|s| (with_note(s.name, if s.running { "" } else { "not running" }), s.id))
                .collect();
            if all.is_empty() {
                // A row that changes nothing, to say why there is no choice.
                return Ok("Neither VoxType nor Wispr Flow is installed\tnone\t".into());
            }
            rows(all, &pilot_voice::pick(&config.dictation).map_or(String::new(), |s| s.id))
        }
        "mics" => {
            let mut all = vec![("Default microphone".to_string(), "default".to_string())];
            all.extend(pilot_voice::mics().into_iter().map(|(name, label)| (label, name)));
            rows(all, if config.mic.is_empty() { "default" } else { &config.mic })
        }
        "agents" => pilot_connect::agents()
            .into_iter()
            .filter(|a| a.installed)
            .map(|a| format!("{}\t{}\t{}", a.name, a.id, if a.connected { a.id.as_str() } else { "" }))
            .collect::<Vec<_>>()
            .join("\n"),
        other => return Err(format!("No list called {other}.")),
    })
}

fn connect(id: &str) -> Result<String, String> {
    if id != "all" {
        return pilot_connect::connect(id).map(|_| String::new());
    }
    let found: Vec<_> = pilot_connect::agents().into_iter().filter(|a| a.installed).collect();
    let mut bad = Vec::new();
    for agent in &found {
        if let Err(why) = pilot_connect::connect(&agent.id) {
            bad.push(format!("{}: {why}", agent.name));
        }
    }
    match bad.is_empty() {
        true => Ok(format!("Connected {}.", found.iter().map(|a| a.name.as_str()).collect::<Vec<_>>().join(", "))),
        false => Err(bad.join("\n")),
    }
}

fn shortcuts(args: &[String]) -> Result<String, String> {
    let config = pilot_config::load();
    match args.first().map(String::as_str) {
        None => Ok(config
            .shortcuts
            .iter()
            .map(|k| format!("{}\t{k}", pilot_connect::pretty_keys(k)))
            .collect::<Vec<_>>()
            .join("\n")),
        Some("add") => call(json!({"op": "record_keys"})).map(text),
        Some("stop") => call(json!({"op": "record_keys", "for": "stop"})).map(text),
        Some("remove") => {
            let gone = args.get(1).ok_or("Remove which one?")?;
            let left: Vec<String> = config.shortcuts.into_iter().filter(|k| k != gone).collect();
            set("shortcuts", &left.join(", ")).map(|_| String::new())
        }
        Some("reset") => {
            let fresh = pilot_config::Config::default();
            set("stop_shortcut", &fresh.stop_shortcut)?;
            set("shortcuts", &fresh.shortcuts.join(", ")).map(|_| String::new())
        }
        Some(other) => Err(format!("keys add, stop, remove or reset, not {other}.")),
    }
}
