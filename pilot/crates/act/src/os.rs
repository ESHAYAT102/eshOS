//! eshOS's own features, by name: `os …`. The catalogue is read from the eshOS
//! menu and the `# eshos:` headers of its commands, so a new feature shows up
//! without a change here. Nothing outside those two can be run, and success is
//! reported only after its effect is seen.
use pilot_desktop::Cancel;
use serde_json::Value;
use std::collections::HashMap;
use std::io::Read;
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// How long a window that may ask for the password is watched.
const FOR_THE_PERSON: Duration = Duration::from_secs(180);
const PRESENT: &str = "eshos-launch-floating-terminal-with-presentation";

#[derive(Debug, Default, Clone)]
pub struct Entry {
    /// A menu id such as `trigger.toggle.nightlight-on`, or a command's name.
    pub id: String,
    pub name: String,
    also: String,
    /// The menu's shell line; empty for a command.
    action: String,
    when: String,
    checked: String,
    disabled: String,
    args: String,
    sudo: bool,
}

fn home() -> PathBuf {
    std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default()
}

fn root() -> PathBuf {
    std::env::var_os("ESHOS_PATH").map_or_else(|| "/usr/share/eshos".into(), PathBuf::from)
}

/// JSON with `//` comments and trailing commas.
fn plain_json(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    let (mut quoted, mut escaped) = (false, false);
    while let Some(c) = chars.next() {
        if quoted {
            out.push(c);
            quoted = escaped || c != '"';
            escaped = !escaped && c == '\\';
            continue;
        }
        match c {
            '/' if chars.peek() == Some(&'/') => while chars.next_if(|&c| c != '\n').is_some() {},
            '}' | ']' => {
                let kept = out.trim_end().len();
                if out[..kept].ends_with(',') {
                    out.remove(kept - 1);
                }
                out.push(c);
            }
            _ => {
                quoted = c == '"';
                out.push(c);
            }
        }
    }
    out
}

fn menu() -> Vec<Entry> {
    let mut items: Vec<(String, Value)> = Vec::new();
    for path in [root().join("default/eshos/eshos-menu.jsonc"), home().join(".config/eshos/extensions/eshos-menu.jsonc")] {
        let Ok(text) = std::fs::read_to_string(path) else { continue };
        let Ok(Value::Object(map)) = serde_json::from_str(&plain_json(&text)) else { continue };
        for (id, item) in map {
            items.retain(|(known, _)| *known != id);
            items.push((id, item));
        }
    }
    let labels: HashMap<&str, &str> = items.iter().filter_map(|(id, v)| Some((id.as_str(), v["label"].as_str()?))).collect();
    items
        .iter()
        .filter_map(|(id, item)| {
            let field = |key: &str| item[key].as_str().unwrap_or("").to_string();
            let action = field("action");
            if action.is_empty() {
                return None;
            }
            let dots = id.match_indices('.').map(|(at, _)| &id[..at]);
            let name = dots.chain([id.as_str()]).filter_map(|p| labels.get(p).copied()).collect::<Vec<_>>().join(" > ");
            let aliases = item["aliases"].as_array().into_iter().flatten().filter_map(Value::as_str).collect::<Vec<_>>().join(" ");
            Some(Entry {
                id: id.clone(),
                name,
                also: format!("{aliases} {}", field("description")),
                action,
                when: field("when"),
                checked: field("checked"),
                disabled: field("disabled"),
                ..Entry::default()
            })
        })
        .collect()
}

fn commands() -> Vec<Entry> {
    let Ok(files) = std::fs::read_dir(root().join("bin")) else { return Vec::new() };
    let mut out: Vec<Entry> = files
        .flatten()
        .filter_map(|file| {
            let id = file.file_name().into_string().ok()?;
            if !id.starts_with("eshos-") {
                return None;
            }
            let text = std::fs::read_to_string(file.path()).ok()?;
            let head = |key: &str| {
                let mark = format!("# eshos:{key}=");
                text.lines().take(80).find_map(|l| l.strip_prefix(&mark)).unwrap_or("").trim().to_string()
            };
            let name = head("summary");
            (!name.is_empty() && head("hidden") != "true").then(|| Entry {
                also: id.replace('-', " "),
                id,
                name,
                args: head("args"),
                sudo: head("requires-sudo") == "true",
                ..Entry::default()
            })
        })
        .collect();
    out.sort_by(|a, b| a.id.cmp(&b.id));
    out
}

pub fn catalogue() -> Arc<Vec<Entry>> {
    type Read = Option<(Instant, Arc<Vec<Entry>>)>;
    static KEPT: Mutex<Read> = Mutex::new(None);
    let mut kept = KEPT.lock().unwrap_or_else(|p| p.into_inner());
    if let Some((at, all)) = &*kept
        && at.elapsed() < Duration::from_secs(30)
    {
        return all.clone();
    }
    let mut all = menu();
    all.extend(commands());
    let all = Arc::new(all);
    *kept = Some((Instant::now(), all.clone()));
    all
}

fn words(text: &str) -> Vec<String> {
    const DULL: &[&str] = &[
        "the", "a", "an", "my", "to", "of", "for", "in", "on", "off", "and", "or", "please", "can", "you", "me", "it", "this",
        "that", "is", "set", "turn", "open", "eshos", "system", "with", "some",
    ];
    text.to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| w.len() > 1 && !DULL.contains(w))
        .map(|w| w.strip_suffix('s').filter(|s| s.len() > 3).unwrap_or(w).to_string())
        .collect()
}

/// The entries whose names share the most words with a request, one per line.
pub fn search(request: &str, most: usize) -> Vec<String> {
    let wanted = words(request);
    let all = catalogue();
    let mut found: Vec<(usize, &Entry)> = all
        .iter()
        .filter_map(|e| {
            let name = words(&format!("{} {}", e.name, e.id));
            let also = words(&e.also);
            let score: usize = wanted.iter().map(|w| if name.contains(w) { 3 } else { usize::from(also.contains(w)) }).sum();
            // Menu entries are what people see; commands need more in common.
            (score >= if e.action.is_empty() { 4 } else { 3 }).then_some((score * 2 + usize::from(!e.action.is_empty()), e))
        })
        .collect();
    found.sort_by_key(|(score, _)| std::cmp::Reverse(*score));
    found
        .into_iter()
        .take(most)
        .map(|(_, e)| {
            let args = if e.args.is_empty() { String::new() } else { format!(" {}", e.args) };
            format!("os {}{args} : {}", e.id, e.name)
        })
        .collect()
}

fn entry(id: &str) -> Option<Entry> {
    catalogue().iter().find(|e| e.id == id).cloned()
}

/// The menu entry under `under` that is about `name`: "steam" for Install > Gaming > Steam.
fn offered(under: &str, name: &str) -> Option<Entry> {
    let key = |s: &str| s.chars().filter(char::is_ascii_alphanumeric).collect::<String>().to_lowercase();
    let wanted = key(name);
    catalogue()
        .iter()
        .find(|e| {
            e.id.starts_with(under)
                && (key(e.id.rsplit('.').next().unwrap_or("")) == wanted || key(e.name.rsplit(" > ").next().unwrap_or("")) == wanted)
        })
        .cloned()
}

/// What must be asked about first: title and button. None for harmless ones.
pub(crate) fn risk(args: &[String]) -> Option<(String, String)> {
    let verb = args.first().map_or("", String::as_str);
    let rest = args.get(1..).unwrap_or_default().join(" ");
    let ask = |title: String, action: &str| Some((title, action.to_string()));
    match verb {
        "install" => ask(format!("Install {rest}?"), "Install"),
        "remove" => ask(format!("Remove {rest}?"), "Remove"),
        "sudo" if rest != "off" => ask("Turn on passwordless sudo?".into(), "Turn on"),
        "find" | "sudo" | "remind" | "timer" | "alarm" | "wifi" | "bluetooth" | "theme" | "font" | "power" | "record" => None,
        id => {
            let entry = entry(id)?;
            let risky = entry.sudo
                || ["install.", "remove.", "update.", "setup.security", "system.", "setup.reset", "setup.disk"].iter().any(|p| id.starts_with(p))
                || id.starts_with("eshos-") && id != "eshos-reminder";
            let harmless = ["system.about", "system.screensaver", "system.lock", "system.snapshots"].contains(&id);
            (risky && !harmless).then(|| (format!("Run {}?", entry.name), "Run".into()))
        }
    }
}

pub(crate) struct Run<'a> {
    /// Starts a program in the person's session and does not wait.
    pub launch: &'a dyn Fn(&[String]) -> Result<(), String>,
    pub cancel: &'a Cancel,
}

/// Whether a command line updates the computer: minutes, not to be waited for.
fn long(line: &str) -> bool {
    line.split_whitespace().next().is_some_and(|first| first == "eshos-update" || first.starts_with("eshos-update-"))
}

fn shell_quote(text: &str) -> String {
    format!("'{}'", text.replace('\'', r"'\''"))
}

impl Run<'_> {
    /// Runs to the end: whether it succeeded, and what it said.
    fn call(&self, program: &str, args: &[&str], time: Duration) -> Result<(bool, String), String> {
        let mut child = Command::new(program)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|_| format!("{program} is not installed"))?;
        let out = child.stdout.take();
        let (send, said) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let mut text = String::new();
            if let Some(mut out) = out {
                let _ = out.read_to_string(&mut text);
            }
            let _ = send.send(text);
        });
        let start = Instant::now();
        loop {
            if let Some(status) = child.try_wait().map_err(|e| e.to_string())? {
                // A program it left running holds the pipe open: do not wait for that one.
                return Ok((status.success(), said.recv_timeout(Duration::from_millis(500)).unwrap_or_default().trim().to_string()));
            }
            if self.cancel.stopped() || start.elapsed() > time {
                let _ = child.kill();
                let _ = child.wait();
                return Err(if self.cancel.stopped() { "stopped".into() } else { format!("{program} takes too long") });
            }
            std::thread::sleep(Duration::from_millis(5));
        }
    }

    fn say(&self, program: &str, args: &[&str]) -> Result<String, String> {
        match self.call(program, args, Duration::from_secs(20))? {
            (true, said) => Ok(said),
            _ => Err(format!("{program} did not work")),
        }
    }

    fn yes(&self, condition: &str) -> bool {
        self.call("bash", &["-c", condition], Duration::from_secs(10)).is_ok_and(|r| r.0)
    }

    fn pause(&self) -> Result<(), String> {
        if self.cancel.stopped() {
            return Err("stopped".into());
        }
        std::thread::sleep(Duration::from_millis(100));
        Ok(())
    }

    fn until(&self, time: Duration, seen: impl Fn() -> bool) -> Result<bool, String> {
        let start = Instant::now();
        loop {
            if seen() {
                return Ok(true);
            }
            if start.elapsed() >= time {
                return Ok(false);
            }
            self.pause()?;
        }
    }

    /// Runs something that changes the computer, with no terminal: where it
    /// needs root, `sudo` shows the island's password box. It gets a systemd
    /// scope of its own, so restarting Pilot cannot kill it halfway. Stopping
    /// ends it only while it asks for the password; after that it is left to
    /// finish, and a notification says how it ended.
    fn job(&self, program: &str, args: &[&str]) -> Result<(), String> {
        // `--scope` becomes the program, so its exit status and group are ours.
        let mut child = Command::new("systemd-run")
            .args(["--user", "--scope", "--quiet", "--collect", "--", program])
            .args(args)
            .env("SUDO_ASKPASS", "/usr/bin/eshos-askpass")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .process_group(0)
            .spawn()
            .map_err(|_| "systemd-run is not installed".to_string())?;
        let what = format!("{program} {}", args.join(" "));
        let group = child.id() as i32;
        let asking = || Command::new("pgrep").args(["-g", &group.to_string(), "-f", "eshos-askpass"]).output().is_ok_and(|o| o.status.success());
        let start = Instant::now();
        let mut asked = false;
        let mut looked = Instant::now();
        loop {
            if let Some(status) = child.try_wait().map_err(|e| e.to_string())? {
                return match status.success() {
                    true => Ok(()),
                    false if asked => Err("Not done: the password box was cancelled, the password was wrong, or it failed afterwards".into()),
                    false => Err("It failed".into()),
                };
            }
            if !asked && looked.elapsed() > Duration::from_millis(100) {
                (asked, looked) = (asking(), Instant::now());
            }
            if self.cancel.stopped() || start.elapsed() > FOR_THE_PERSON {
                let waiting = asking();
                if waiting {
                    unsafe extern "C" { fn kill(pid: i32, signal: i32) -> i32; }
                    // SAFETY: the group was made for this child, which is not yet reaped.
                    unsafe { kill(-group, 15) };
                }
                let tell = !waiting;
                std::thread::spawn(move || {
                    let done = child.wait().is_ok_and(|s| s.success());
                    if tell {
                        let title = if done { "Pilot: finished" } else { "Pilot: it failed" };
                        let _ = Command::new("eshos-notification-send").args([title, &what]).status();
                    }
                });
                return Err(match (waiting, self.cancel.stopped()) {
                    (true, true) => "stopped".into(),
                    (true, false) => "Not done: nobody entered the password".into(),
                    _ => "Still working in the background; not confirmed yet".into(),
                });
            }
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    /// For commands that ask questions: they run on the island, where the
    /// person answers, and Pilot waits for how they end.
    fn shown(&self, command: &str) -> Result<(), String> {
        let dir = std::env::var_os("XDG_RUNTIME_DIR").map_or_else(std::env::temp_dir, PathBuf::from);
        let nanos = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_nanos();
        let status = dir.join(format!("eshos-pilot-os-{nanos}"));
        let inner = format!("{command}; c=$?; echo $c >{}; (exit $c)", shell_quote(&status.display().to_string()));
        (self.launch)(&[PRESENT.into(), inner])?;
        let ended = self.until(FOR_THE_PERSON, || std::fs::read_to_string(&status).is_ok_and(|s| s.ends_with('\n')))?;
        if !ended {
            return Err("Not confirmed yet: it is still open, waiting for you or still working".into());
        }
        let code = std::fs::read_to_string(&status).unwrap_or_default();
        let _ = std::fs::remove_file(&status);
        if code.trim() == "0" { Ok(()) } else { Err("It failed or was cancelled".into()) }
    }

    fn timer(&self, args: &[&str]) -> Result<String, String> {
        let (action, label) = match args {
            [action @ ("pause" | "resume" | "cancel" | "show")] => (*action, ""),
            [minutes, label @ ..] if label.len() <= 1 && minutes.parse::<u32>().is_ok_and(|n| (1..=10080).contains(&n)) =>
                (*minutes, label.first().copied().unwrap_or("")),
            _ => return Err("Use whole minutes (1–10080), pause, resume, show or cancel".into()),
        };
        let reply = self.say("eshos-shell", &["guilhermerisu.island", "timer", action, &format!("label:{label}")])?;
        match reply.trim().strip_prefix("ok:") {
            Some(message) => Ok(message.into()),
            None => Err(reply.trim().to_owned()),
        }
    }

    fn timers(&self) -> Result<Vec<String>, String> {
        let said = self.say("systemctl", &["--user", "list-timers", "--no-legend", "--plain", "eshos-reminder-*"])?;
        Ok(said.split_whitespace().filter(|w| w.ends_with(".timer")).map(String::from).collect())
    }

    fn remind(&self, args: &[&str]) -> Result<String, String> {
        match args {
            ["show"] => {
                self.say("eshos-reminder", &["show"])?;
                let count = self.timers()?.len();
                Ok(format!("{count} reminder{} pending", if count == 1 { "" } else { "s" }))
            }
            ["clear"] => {
                self.say("eshos-reminder", &["clear"])?;
                if !self.timers()?.is_empty() {
                    return Err("The reminders are still there".into());
                }
                Ok("Reminders cleared".into())
            }
            [at, message @ ..] if at.contains(':') => {
                let clock = |d: &str| self.say("date", &["-d", d, "+%s"]).ok().and_then(|s| s.parse::<i64>().ok());
                let (h, m) = at.split_once(':').unwrap_or_default();
                let valid = h.parse::<u8>().is_ok_and(|h| h < 24) && m.len() == 2 && m.parse::<u8>().is_ok_and(|m| m < 60);
                let (true, Some(then), Some(now)) = (valid, clock(at), clock("now")) else {
                    return Err("A time is HH:MM, in 24 hours".into());
                };
                // Passed already: the same time tomorrow. Rounded up to a minute.
                let minutes = ((then - now).rem_euclid(86400).max(1) + 59) / 60;
                let minutes = minutes.to_string();
                let mut call = vec![minutes.as_str()];
                call.extend(message);
                self.remind(&call).map(|_| format!("Reminder set for {at}"))
            }
            [minutes, message @ ..] => {
                let n: u32 = minutes.parse().ok().filter(|n| (1..=10080).contains(n)).ok_or("A reminder takes whole minutes")?;
                let before = self.timers()?;
                let message = message.join(" ");
                let mut call = vec![*minutes];
                if !message.is_empty() {
                    call.push(&message);
                }
                self.say("eshos-reminder", &call)?;
                let prefix = format!("eshos-reminder-{n}m-");
                if !self.timers()?.iter().any(|t| t.starts_with(&prefix) && !before.contains(t)) {
                    return Err("The reminder was not set".into());
                }
                Ok(format!("Reminder set for {n} min"))
            }
            [] => Err("os remind MINUTES|HH:MM [message] | show | clear".into()),
        }
    }

    fn installed(&self, package: &str) -> bool {
        self.yes(&format!("pacman -Qq -- {}", shell_quote(package)))
    }

    fn package(&self, install: bool, name: &str) -> Result<String, String> {
        if let Some(entry) = offered(if install { "install." } else { "remove." }, name) {
            return self.entry(&entry);
        }
        let package = name.trim().to_lowercase().replace(' ', "-");
        if package.is_empty() || package.starts_with('-') || !package.chars().all(|c| c.is_ascii_alphanumeric() || "@._+-".contains(c)) {
            return Err(format!("{name} is not a package name"));
        }
        if self.installed(&package) == install {
            return Ok(format!("{package} is {}", if install { "already installed" } else { "not installed" }));
        }
        let tool = if !install {
            "eshos-pkg-drop"
        } else if self.call("pacman", &["-Si", "--", &package], Duration::from_secs(10))?.0 {
            "eshos-pkg-add"
        } else if self.call("yay", &["-Siqa", "--", &package], Duration::from_secs(20))?.0 {
            "eshos-pkg-aur-add"
        } else {
            let near = self.call("pacman", &["-Ssq", "--", &package], Duration::from_secs(10))?.1;
            let near = near.lines().take(6).collect::<Vec<_>>().join(", ");
            return Err(format!("There is no package called {package}{}", if near.is_empty() { String::new() } else { format!("; close: {near}") }));
        };
        self.job(tool, &[&package])?;
        if self.installed(&package) != install {
            return Err(format!("{package} was not {}", if install { "installed" } else { "removed" }));
        }
        Ok(format!("{} {package}", if install { "Installed" } else { "Removed" }))
    }

    fn sudo(&self, args: &[&str]) -> Result<String, String> {
        let active = || self.call("eshos-sudo-passwordless", &["--active"], Duration::from_secs(10)).is_ok_and(|r| r.0);
        let (on, minutes) = match args {
            // The shortest of the menu's choices when none is named.
            ["on"] => (true, "15"),
            ["on", m] if *m == "permanent" || m.parse::<u32>().is_ok_and(|m| (1..=1440).contains(&m)) => (true, *m),
            ["off"] => (false, ""),
            _ => return Err("os sudo on [MINUTES|permanent] | off".into()),
        };
        if active() == on {
            return Ok(format!("Passwordless sudo is already {}", if on { "on" } else { "off" }));
        }
        let uid = self.say("id", &["-u"])?;
        let helper = "/usr/bin/eshos-sudo-passwordless";
        if on {
            self.job("sudo", &[helper, "__enable", &uid, minutes])?;
        } else {
            self.job("sudo", &[helper, "__disable", &uid])?;
        }
        let _ = self.call("eshos-shell", &["-q", "eshos.indicators", "refresh"], Duration::from_secs(5));
        if active() != on {
            return Err(format!("Passwordless sudo is still {}", if on { "off" } else { "on" }));
        }
        Ok(match (on, minutes) {
            (false, _) => "Passwordless sudo off".into(),
            (true, "permanent") => "Passwordless sudo on, permanently".into(),
            (true, m) => format!("Passwordless sudo on for {m} min"),
        })
    }

    fn switch(&self, what: &str, args: &[&str]) -> Result<String, String> {
        let on = match args {
            ["on"] => true,
            ["off"] => false,
            _ => return Err(format!("os {what} on | off")),
        };
        let word = if on { "on" } else { "off" };
        let is = |run: &Self| {
            if what == "wifi" {
                run.say("nmcli", &["radio", "wifi"]).is_ok_and(|s| s == "enabled") == on
            } else {
                run.call("eshos-bluetooth-power", &["is-on"], Duration::from_secs(10)).is_ok_and(|r| r.0) == on
            }
        };
        self.job(if what == "wifi" { "eshos-network-wifi" } else { "eshos-bluetooth-power" }, &[word])?;
        if !self.until(Duration::from_secs(5), || is(self))? {
            return Err(format!("{what} did not turn {word}"));
        }
        Ok(format!("{} {word}", if what == "wifi" { "Wi-Fi" } else { "Bluetooth" }))
    }

    /// A theme or font, by a name close enough to one that exists.
    fn choose(&self, kind: &str, name: &str) -> Result<String, String> {
        let key = |s: &str| s.chars().filter(char::is_ascii_alphanumeric).collect::<String>().to_lowercase();
        let list = self.say(&format!("eshos-{kind}-list"), &[])?;
        let found = list
            .lines()
            .find(|l| key(l) == key(name))
            .or_else(|| list.lines().find(|l| !key(name).is_empty() && key(l).contains(&key(name))))
            .ok_or_else(|| format!("No {kind} called {name}. There are: {}", list.lines().take(40).collect::<Vec<_>>().join(", ")))?;
        // A font change restarts the shell, which ends this turn with it: run it
        // in the person's session, and let a notification say how it went.
        if kind == "font" {
            if self.say("eshos-font-current", &[]).is_ok_and(|c| key(&c) == key(found)) {
                return Ok(format!("Font is already {found}"));
            }
            let script = r#"eshos-font-set "$1" && [[ $(eshos-font-current) == "$1" ]] && title='Font changed' || title='Font did not change'; eshos-notification-send "$title" "$1""#;
            (self.launch)(&["bash".into(), "-c".into(), script.into(), "pilot".into(), found.into()])?;
            return Ok(format!("Changing the font to {found}; a notification will confirm it"));
        }
        self.job(&format!("eshos-{kind}-set"), &[found])?;
        let current = format!("eshos-{kind}-current");
        if !self.until(Duration::from_secs(10), || self.say(&current, &[]).is_ok_and(|c| key(&c) == key(found)))? {
            return Err(format!("The {kind} did not change"));
        }
        Ok(format!("{} is {found}", if kind == "theme" { "Theme" } else { "Font" }))
    }

    fn power(&self, args: &[&str]) -> Result<String, String> {
        let [profile @ ("power-saver" | "balanced" | "performance")] = args else {
            return Err("os power power-saver | balanced | performance".into());
        };
        let source = if self.yes("eshos-power-present") { "ac" } else { "battery" };
        self.job("eshos-powerprofiles-set", &[source, profile])?;
        if !self.until(Duration::from_secs(5), || self.say("powerprofilesctl", &["get"]).is_ok_and(|p| p == *profile))? {
            return Err("The power mode did not change".into());
        }
        Ok(format!("Power mode: {profile}"))
    }

    fn record(&self, args: &[&str]) -> Result<String, String> {
        let recording = || self.yes("eshos-capture-screenrecording --status");
        let (start, extra) = match args {
            ["start", extra @ ..] if extra.iter().all(|a| ["--fullscreen", "--with-desktop-audio", "--with-microphone-audio"].contains(a)) => (true, extra),
            ["stop"] => (false, &[][..]),
            _ => return Err("os record start [--with-desktop-audio] [--with-microphone-audio] | stop".into()),
        };
        if recording() == start {
            return Ok(if start { "Already recording" } else { "Not recording" }.into());
        }
        let mut command = vec!["eshos-capture-screenrecording".to_string()];
        if start {
            command.extend(extra.iter().map(|a| a.to_string()));
        } else {
            command.push("--stop-recording".into());
        }
        (self.launch)(&command)?;
        // Starting asks which part of the screen.
        if !self.until(Duration::from_secs(if start { 60 } else { 20 }), || recording() == start)? {
            return Err(if start { "Recording has not started: pick the area to record" } else { "Still recording" }.into());
        }
        Ok(if start { "Recording" } else { "Recording stopped" }.into())
    }

    /// Whether a command line stops to ask the person something.
    fn asks(&self, line: &str) -> bool {
        let first = line.split_whitespace().next().unwrap_or("");
        match std::fs::read_to_string(root().join("bin").join(first)) {
            Ok(script) => {
                let code = script.lines().filter(|l| !l.trim_start().starts_with('#'));
                code.flat_map(|l| l.split([' ', '(', ';'])).any(|w| w == "gum" || w == "fzf") || script.contains("read -r -p") || script.contains("read -p")
            }
            // Not one of eshOS's own: it may.
            Err(_) => true,
        }
    }

    fn entry(&self, e: &Entry) -> Result<String, String> {
        let label = e.name.rsplit(" > ").next().unwrap_or(&e.name).to_string();
        let shown = |line: &str| line.starts_with(PRESENT) || line.starts_with("eshos-launch-on-notch ");
        if !e.when.is_empty() && !self.yes(&e.when) {
            if e.id.ends_with("-on") || e.id.ends_with("-off") {
                return Ok(format!("{label}: already so"));
            }
            return Err(format!("{label} is not available now"));
        }
        if !e.disabled.is_empty() && self.yes(&e.disabled) {
            return Ok(format!("{label}: already done"));
        }
        if !e.checked.is_empty() && self.yes(&e.checked) {
            return Ok(format!("{label} is already chosen"));
        }
        let toggle = e.id.ends_with("-on") || e.id.ends_with("-off");
        let proof = [(&e.disabled, true), (&e.checked, true)].into_iter().find(|p| !p.0.is_empty()).or((toggle && !e.when.is_empty()).then_some((&e.when, false)));
        if shown(&e.action) {
            let rest = e.action.split_once(' ').map_or("", |p| p.1);
            // The menu quotes the command as one word or not at all.
            let inner = self.say("bash", &["-c", &format!("set -- {rest}; printf '%s' \"$*\"")])?;
            // An update takes long: start it and say only that.
            if e.id.starts_with("update.") && long(&inner) {
                (self.launch)(&[PRESENT.into(), inner])?;
                return Ok(format!("{label}: started on the island, not finished yet"));
            }
            self.shown(&inner)?;
        } else if proof.is_some() || e.action.starts_with("eshos-shell ") || e.action.contains("eshos-launch-") || e.action.contains("eshos-capture-") {
            // In the person's session, as the menu does: what it starts stays.
            (self.launch)(&["bash".into(), "-c".into(), e.action.clone()])?;
        } else if e.id.starts_with("system.") {
            (self.launch)(&["bash".into(), "-c".into(), e.action.clone()])?;
            return Ok(format!("{label} started"));
        } else {
            self.job("bash", &["-c", &e.action])?;
        }
        match proof {
            Some((condition, want)) => {
                if !self.until(Duration::from_secs(8), || self.yes(condition) == want)? {
                    return Err(format!("{label} ran, but it did not take effect"));
                }
                Ok(format!("{label}: done"))
            }
            None if shown(&e.action) => Ok(format!("{label}: finished")),
            None => Ok(format!("Opened {label}")),
        }
    }

    fn command(&self, e: &Entry, args: &[&str]) -> Result<String, String> {
        let mut line = e.id.clone();
        for a in args {
            line = format!("{line} {}", shell_quote(a));
        }
        if long(&e.id) && !args.contains(&"check") {
            (self.launch)(&[PRESENT.into(), line])?;
            return Ok(format!("{} started on the island, not finished yet", e.id));
        }
        if e.sudo && self.asks(&e.id) {
            self.shown(&line)?;
        } else {
            self.job(&e.id, args)?;
        }
        // What it printed is not passed on: some commands print secrets.
        Ok(format!("Ran {}", e.id))
    }

    pub fn run(&self, args: &[String]) -> Result<String, String> {
        let args: Vec<&str> = args.iter().map(String::as_str).collect();
        let [verb, rest @ ..] = &args[..] else { return Err("os find WORDS".into()) };
        match *verb {
            "find" => {
                let found = search(&rest.join(" "), 12);
                Ok(if found.is_empty() { "eshOS has no such action".into() } else { found.join("\n") })
            }
            "remind" => self.remind(rest),
            "timer" => self.timer(rest),
            "alarm" => {
                match rest {
                    ["show" | "snooze" | "dismiss" | "skip" | "skip-tomorrow"] |
                    ["set", _, "once" | "daily" | "weekdays" | "tomorrow"] | ["in", _] => {}
                    _ => return Err("Specify an alarm time or action".into()),
                }
                let (ok, reply) = self.call("eshos-alarm", rest, Duration::from_secs(5))?;
                if ok { Ok(reply) } else { Err(reply) }
            }
            "install" => self.package(true, &rest.join(" ")),
            "remove" => self.package(false, &rest.join(" ")),
            "sudo" => self.sudo(rest),
            "wifi" | "bluetooth" => self.switch(verb, rest),
            "theme" | "font" => self.choose(verb, &rest.join(" ")),
            "power" => self.power(rest),
            "record" => self.record(rest),
            id => match entry(id) {
                Some(e) if !e.action.is_empty() => self.entry(&e),
                Some(e) => self.command(&e, rest),
                None => Err(format!("eshOS has no `{id}`; use os find")),
            },
        }
    }
}

/// `os` arguments as typed: words, or quoted text.
pub(crate) fn split(text: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut word = String::new();
    let (mut quote, mut any) = (None, false);
    for c in text.chars() {
        match quote {
            Some(q) if c == q || q == '"' && c == '”' => quote = None,
            Some(_) => word.push(c),
            None if c == '"' || c == '“' => (quote, any) = (Some('"'), true),
            None if c.is_whitespace() => {
                if any || !word.is_empty() {
                    out.push(std::mem::take(&mut word));
                }
                any = false;
            }
            None => word.push(c),
        }
    }
    if any || !word.is_empty() {
        out.push(word);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn menu_comments_and_commas_go_but_text_stays() {
        let text = "// x\n{\"a\": \"//not, a comment }\", \"b\": [1,],\n}";
        let v: Value = serde_json::from_str(&plain_json(text)).unwrap();
        assert_eq!(v["a"], "//not, a comment }");
        assert_eq!(v["b"][0], 1);
    }

    #[test]
    fn quoted_words_stay_together() {
        assert_eq!(split("remind 3 \"check the oven\""), ["remind", "3", "check the oven"]);
    }

    /// Against the source tree's menu and commands.
    #[test]
    fn the_catalogue_is_read_from_eshos() {
        let tree = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../desktop");
        // SAFETY: no other test reads this variable.
        unsafe { std::env::set_var("ESHOS_PATH", tree) };
        assert!(catalogue().len() > 300);
        assert!(search("turn on nightlight", 8).iter().any(|l| l.contains("trigger.toggle.nightlight-on")));
        assert_eq!(offered("install.", "Steam").unwrap().id, "install.gaming.steam");
        assert!(risk(&["install".into(), "jq".into()]).is_some());
        assert!(risk(&["remind".into(), "3".into()]).is_none());
        assert!(long(&entry("update.eshos").unwrap().action.replace("eshos-launch-floating-terminal-with-presentation ", "")));
    }
}
