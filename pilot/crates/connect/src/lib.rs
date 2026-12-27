//! Registers Pilot's MCP server (`eshos-pilot mcp`, named "pilot") with the
//! agents, for the person's account, and handles its shortcut strings.
//!
//! Each agent's own command does the writing where it has one. Whether Pilot is
//! connected is read from the agent's config file, which needs no network.
//! A server called "pilot" that is not ours is never replaced or removed.

mod jsonc;
mod keys;

pub use keys::{key_conflict, pretty_keys, valid_keys};

use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// What to tell someone whose agent is not in the list.
pub const OTHER_AGENTS: &str = "Add an MCP server that runs: eshos-pilot mcp";

const NAME: &str = "pilot";
const BINARY: &str = "eshos-pilot";

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Agent {
    pub id: String,
    pub name: String,
    pub installed: bool,
    pub connected: bool,
}

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Claude,
    Codex,
    OpenCode,
}

const KINDS: [(Kind, &str, &str); 3] = [
    (Kind::Claude, "claude", "Claude Code"),
    (Kind::Codex, "codex", "Codex"),
    (Kind::OpenCode, "opencode", "OpenCode"),
];

/// What a config says about the "pilot" server.
#[derive(Debug, PartialEq)]
enum State {
    Absent,
    Ours,
    Foreign,
}

fn dir(var: &str) -> Option<PathBuf> {
    std::env::var_os(var).filter(|v| !v.is_empty()).map(PathBuf::from)
}

fn home() -> PathBuf {
    dir("HOME").unwrap_or_else(|| "/".into())
}

/// The files that can hold the agent's servers for this account.
fn config_files(kind: Kind) -> Vec<PathBuf> {
    match kind {
        Kind::Claude => vec![dir("CLAUDE_CONFIG_DIR").unwrap_or_else(home).join(".claude.json")],
        Kind::Codex => vec![dir("CODEX_HOME").unwrap_or_else(|| home().join(".codex")).join("config.toml")],
        Kind::OpenCode => {
            let at = dir("OPENCODE_CONFIG_DIR")
                .unwrap_or_else(|| dir("XDG_CONFIG_HOME").unwrap_or_else(|| home().join(".config")).join("opencode"));
            vec![at.join("opencode.jsonc"), at.join("opencode.json")]
        }
    }
}

fn is_ours(command: &str, args: &[&str]) -> bool {
    Path::new(command).file_name().is_some_and(|f| f == BINARY) && args == ["mcp"]
}

fn strings(value: &Value) -> Vec<&str> {
    value.as_array().map_or_else(Vec::new, |a| a.iter().filter_map(Value::as_str).collect())
}

/// Claude Code keeps `mcpServers.pilot` with `command` and `args`.
fn claude_state(text: &str) -> State {
    let Some(entry) = jsonc::parse(text).and_then(|v| v.get("mcpServers")?.get(NAME).cloned()) else {
        return State::Absent;
    };
    match entry["command"].as_str() {
        Some(command) if is_ours(command, &strings(&entry["args"])) => State::Ours,
        _ => State::Foreign,
    }
}

/// OpenCode 2 keeps `mcp.servers.pilot`, older ones `mcp.pilot`; both give the
/// command and its arguments as one list.
fn opencode_paths() -> [&'static [&'static str]; 2] {
    [&["mcp", "servers", NAME], &["mcp", NAME]]
}

fn opencode_state(text: &str) -> State {
    let Some(all) = jsonc::parse(text) else {
        return State::Absent;
    };
    let entry = opencode_paths().iter().find_map(|path| path.iter().try_fold(&all, |v, key| v.get(key)));
    match entry {
        None => State::Absent,
        Some(entry) => match strings(&entry["command"]).split_first() {
            Some((command, args)) if is_ours(command, args) => State::Ours,
            _ => State::Foreign,
        },
    }
}

/// Codex keeps a `[mcp_servers.pilot]` table. Only its own two plain lines are
/// read, which is what `codex mcp add` writes.
fn codex_state(text: &str) -> State {
    let mut inside = false;
    let (mut seen, mut command, mut args) = (false, None, Vec::new());
    let quoted = |v: &str| -> Vec<String> {
        v.split(['"', '\'']).skip(1).step_by(2).map(str::to_string).collect()
    };
    for line in text.lines().map(str::trim) {
        if line.starts_with('[') {
            let header = line.split('#').next().unwrap_or("").replace(['"', '\'', ' '], "");
            inside = header == format!("[mcp_servers.{NAME}]");
            seen |= inside;
        } else if inside && let Some((key, value)) = line.split_once('=') {
            match key.trim() {
                "command" => command = quoted(value).into_iter().next(),
                "args" => args = quoted(value),
                _ => {}
            }
        }
    }
    if !seen {
        return State::Absent;
    }
    let args: Vec<&str> = args.iter().map(String::as_str).collect();
    match command {
        Some(c) if is_ours(&c, &args) => State::Ours,
        _ => State::Foreign,
    }
}

/// Across all the agent's files; someone else's "pilot" wins so it is not hidden.
fn state(kind: Kind) -> State {
    let mut result = State::Absent;
    for file in config_files(kind) {
        let Ok(text) = std::fs::read_to_string(file) else {
            continue;
        };
        match match kind {
            Kind::Claude => claude_state(&text),
            Kind::Codex => codex_state(&text),
            Kind::OpenCode => opencode_state(&text),
        } {
            State::Foreign => return State::Foreign,
            State::Ours => result = State::Ours,
            State::Absent => {}
        }
    }
    result
}

/// The agent's command, from PATH or where the installers put it: the daemon
/// may run with a shorter PATH than a terminal.
fn find(program: &str) -> Option<PathBuf> {
    let path = std::env::var_os("PATH").unwrap_or_default();
    std::env::split_paths(&path)
        .chain([home().join(".local/bin"), home().join(".opencode/bin"), home().join(".claude/local")])
        .map(|d| d.join(program))
        .find(|p| p.is_file())
}

/// Claude Code, Codex and OpenCode. Quick: no command is run.
pub fn agents() -> Vec<Agent> {
    KINDS
        .iter()
        .map(|&(kind, id, name)| Agent {
            id: id.into(),
            name: name.into(),
            installed: find(id).is_some(),
            connected: state(kind) == State::Ours,
        })
        .collect()
}

fn kind(id: &str) -> Result<(Kind, &'static str), String> {
    KINDS.iter().find(|k| k.1 == id).map(|k| (k.0, k.2)).ok_or_else(|| format!("Pilot does not know the agent {id}. {OTHER_AGENTS}"))
}

fn run(program: &Path, args: &[&str], name: &str) -> Result<(), String> {
    let mut child = Command::new(program)
        .args(args)
        // A project's config in the current folder must not take the change.
        .current_dir(home())
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("{name} could not start: {e}"))?;
    let started = Instant::now();
    loop {
        if child.try_wait().map_err(|e| e.to_string())?.is_some() {
            break;
        }
        if started.elapsed() > Duration::from_secs(30) {
            let _ = child.kill();
            let _ = child.wait();
            return Err(format!("{name} did not answer"));
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    let out = child.wait_with_output().map_err(|e| e.to_string())?;
    if out.status.success() {
        return Ok(());
    }
    let why = String::from_utf8_lossy(&out.stderr);
    let why = why.lines().rev().find(|l| !l.trim().is_empty()).unwrap_or("no reason given");
    Err(format!("{name} refused: {}", why.trim()))
}

/// Registers Pilot with the agent; doing it again changes nothing.
pub fn connect(id: &str) -> Result<(), String> {
    let (kind, name) = kind(id)?;
    match state(kind) {
        State::Ours => return Ok(()),
        State::Foreign => return Err(format!("{name} already has another server called {NAME}")),
        State::Absent => {}
    }
    let program = find(id).ok_or_else(|| format!("{name} is not installed"))?;
    let args: &[&str] = match kind {
        Kind::Claude => &["mcp", "add", "-s", "user", NAME, "--", BINARY, "mcp"],
        Kind::Codex => &["mcp", "add", NAME, "--", BINARY, "mcp"],
        Kind::OpenCode => &["mcp", "add", "--global", NAME, "--", BINARY, "mcp"],
    };
    run(&program, args, name)?;
    match state(kind) {
        State::Ours => Ok(()),
        _ => Err(format!("{name} did not keep the change")),
    }
}

/// Replaces the file in one step, through a symlink and with its permissions.
fn replace(file: &Path, text: &str) -> std::io::Result<()> {
    let file = std::fs::canonicalize(file)?;
    let mode = std::fs::metadata(&file)?.permissions();
    let part = file.with_extension("pilot-new");
    std::fs::write(&part, "")?;
    std::fs::set_permissions(&part, mode)?;
    std::fs::write(&part, text)?;
    std::fs::rename(&part, &file)
}

/// OpenCode has no command that removes a server, so ours is cut out of its
/// config, leaving the rest as written.
fn disconnect_opencode() -> Result<(), String> {
    for file in config_files(Kind::OpenCode) {
        let Ok(mut text) = std::fs::read_to_string(&file) else {
            continue;
        };
        let mut changed = false;
        for path in opencode_paths() {
            while opencode_state(&text) == State::Ours {
                let Some(next) = jsonc::remove(&text, path) else { break };
                text = next;
                changed = true;
            }
        }
        if changed {
            if jsonc::parse(&text).is_none() {
                return Err(format!("Could not edit {} safely", file.display()));
            }
            replace(&file, &text).map_err(|e| format!("Could not write {}: {e}", file.display()))?;
        }
    }
    Ok(())
}

/// Removes Pilot from the agent; anything else there stays.
pub fn disconnect(id: &str) -> Result<(), String> {
    let (kind, name) = kind(id)?;
    match state(kind) {
        State::Absent => return Ok(()),
        State::Foreign => return Err(format!("{name}'s server called {NAME} is not Pilot's, so it stays")),
        State::Ours => {}
    }
    if kind == Kind::OpenCode {
        disconnect_opencode()?;
    } else {
        let program = find(id).ok_or_else(|| format!("{name} is not installed"))?;
        let args: &[&str] = match kind {
            Kind::Claude => &["mcp", "remove", "-s", "user", NAME],
            _ => &["mcp", "remove", NAME],
        };
        run(&program, args, name)?;
    }
    match state(kind) {
        State::Absent => Ok(()),
        _ => Err(format!("{name} did not keep the change")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_each_agents_config() {
        let claude = |c: &str| claude_state(c);
        assert_eq!(claude(r#"{"mcpServers":{"pilot":{"command":"eshos-pilot","args":["mcp"]}}}"#), State::Ours);
        assert_eq!(claude(r#"{"mcpServers":{"pilot":{"command":"/usr/bin/eshos-pilot","args":["mcp"]}}}"#), State::Ours);
        assert_eq!(claude(r#"{"mcpServers":{"pilot":{"type":"http","url":"https://x"}}}"#), State::Foreign);
        assert_eq!(claude(r#"{"mcpServers":{"other":{}}, "projects":{"/p":{"mcpServers":{"pilot":{}}}}}"#), State::Absent);
        assert_eq!(claude("{broken"), State::Absent);

        let codex = "model = \"m\"\n[mcp_servers.pilot]\ncommand = \"eshos-pilot\"\nargs = [\"mcp\"]\n[mcp_servers.pilot.env]\nA = \"1\"\n";
        assert_eq!(codex_state(codex), State::Ours);
        assert_eq!(codex_state("[mcp_servers.\"pilot\"]\ncommand = 'other'\n"), State::Foreign);
        assert_eq!(codex_state("[mcp_servers.pilot2]\ncommand = \"eshos-pilot\"\n# [mcp_servers.pilot]\n"), State::Absent);

        let new = r#"{"mcp":{"servers":{"pilot":{"type":"local","command":["eshos-pilot","mcp"]}}}}"#;
        assert_eq!(opencode_state(new), State::Ours);
        assert_eq!(opencode_state(r#"{"mcp":{"pilot":{"command":["eshos-pilot","mcp"]}}}"#), State::Ours);
        assert_eq!(opencode_state(r#"{"mcp":{"servers":{"pilot":{"command":["npx","x"]}}}}"#), State::Foreign);
        assert_eq!(opencode_state(r#"{"theme":"x"}"#), State::Absent);
    }

    #[test]
    fn unknown_agents_get_the_generic_line() {
        assert!(connect("vim").unwrap_err().contains("eshos-pilot mcp"));
        assert!(disconnect("vim").is_err());
    }

    /// Runs the real CLIs against a throwaway HOME:
    /// `ESHOS_PILOT_LIVE=/tmp/opencode/x pcargo test -p pilot-connect live -- --ignored`
    #[test]
    #[ignore]
    fn live_clis_in_a_throwaway_home() {
        let root = std::env::var("ESHOS_PILOT_LIVE").expect("set ESHOS_PILOT_LIVE to an empty folder");
        std::fs::create_dir_all(&root).unwrap();
        // Nothing else runs in this process: the test is picked by name.
        unsafe {
            std::env::set_var("HOME", &root);
            for var in ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENCODE_CONFIG_DIR", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_STATE_HOME", "XDG_CACHE_HOME"] {
                std::env::remove_var(var);
            }
        }
        let opencode = Path::new(&root).join(".config/opencode/opencode.jsonc");
        std::fs::create_dir_all(opencode.parent().unwrap()).unwrap();
        let mine = "// mine\n{\n  \"theme\": \"x\" // keep\n}\n";
        std::fs::write(&opencode, mine).unwrap();
        let timed = |label: &str, f: &dyn Fn() -> Result<(), String>| {
            let started = Instant::now();
            f().unwrap_or_else(|e| panic!("{label}: {e}"));
            println!("{label}: {:?}", started.elapsed());
        };
        for (_, id, _) in KINDS {
            timed(&format!("{id} connect"), &|| connect(id));
            timed(&format!("{id} connect again"), &|| connect(id));
        }
        assert!(agents().iter().all(|a| a.installed && a.connected));
        let text = std::fs::read_to_string(&opencode).unwrap();
        assert!(text.contains("// mine") && text.contains("// keep"), "{text}");
        let mut times: Vec<Duration> = (0..101)
            .map(|_| {
                let started = Instant::now();
                std::hint::black_box(agents());
                started.elapsed()
            })
            .collect();
        times.sort();
        println!("agents(): 101 runs, median {:?}, worst {:?}", times[50], times[100]);
        for (_, id, _) in KINDS {
            timed(&format!("{id} disconnect"), &|| disconnect(id));
            timed(&format!("{id} disconnect again"), &|| disconnect(id));
        }
        assert!(agents().iter().all(|a| !a.connected));
        println!("opencode after:\n{}", std::fs::read_to_string(&opencode).unwrap());
    }
}
