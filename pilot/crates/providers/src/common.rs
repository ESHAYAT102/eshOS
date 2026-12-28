//! What the providers share: processes that never outlive us, the spare
//! conversation, the reply of one turn, and errors in plain words.

use crate::Event;
use serde_json::Value;
use std::collections::VecDeque;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::process::CommandExt;
use std::path::PathBuf;
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::Duration;

pub const BOOT_TIMEOUT: Duration = Duration::from_secs(30);

pub fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

/// Variables a child must not inherit: keys (it would bill them instead of the
/// subscription) and the settings of an agent we may have been started from.
pub fn hidden_var(name: &str) -> bool {
    // Where the person keeps their sign-in.
    if ["CLAUDE_CONFIG_DIR", "CODEX_HOME"].contains(&name) {
        return false;
    }
    name.ends_with("_API_KEY")
        || name.ends_with("_AUTH_TOKEN")
        || ["ANTHROPIC_", "OPENAI_", "CLAUDE_", "CLAUDECODE", "OPENCODE", "CODEX_", "AI_AGENT", "MAX_THINKING_TOKENS"]
            .iter()
            .any(|p| name.starts_with(p))
}

pub fn command(program: &str) -> Command {
    let mut cmd = Command::new(program);
    for (name, _) in std::env::vars_os() {
        if hidden_var(&name.to_string_lossy()) {
            cmd.env_remove(name);
        }
    }
    cmd
}

pub fn which(program: &str) -> Option<PathBuf> {
    std::env::split_paths(&std::env::var_os("PATH")?).map(|d| d.join(program)).find(|p| p.is_file())
}

/// Our own directory, gone at logout: the children's working directory, so no
/// project's instructions are found, and the files they are given.
pub fn private_dir(sub: &str) -> Result<PathBuf, String> {
    use std::os::unix::fs::DirBuilderExt;
    let base = match std::env::var_os("XDG_RUNTIME_DIR") {
        Some(d) => PathBuf::from(d),
        None => std::env::temp_dir().join(format!("eshos-{}", unsafe { libc::getuid() })),
    };
    let dir = base.join("eshos-pilot-agents").join(sub);
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(&dir)
        .map_err(|e| format!("Pilot could not make {}: {e}", dir.display()))?;
    Ok(dir)
}

type Spawn = (Command, Sender<std::io::Result<Child>>);

/// PR_SET_PDEATHSIG fires when the thread that spawned the child ends, so all
/// children come from one thread that lives as long as we do.
fn spawn_from_keeper(cmd: Command) -> std::io::Result<Child> {
    static KEEPER: OnceLock<Mutex<Sender<Spawn>>> = OnceLock::new();
    let keeper = KEEPER.get_or_init(|| {
        let (tx, rx) = channel::<Spawn>();
        std::thread::spawn(move || {
            for (mut cmd, reply) in rx {
                let _ = reply.send(cmd.spawn());
            }
        });
        Mutex::new(tx)
    });
    let (tx, rx) = channel();
    let gone = || std::io::Error::other("the process keeper is gone");
    lock(keeper).send((cmd, tx)).map_err(|_| gone())?;
    rx.recv().map_err(|_| gone())?
}

/// A child in its own process group, killed when dropped or when we die.
pub struct Proc {
    child: Mutex<Option<Child>>,
    stdin: Mutex<Option<ChildStdin>>,
    stderr: Arc<Mutex<VecDeque<String>>>,
    pub pid: u32,
}

impl Proc {
    pub fn spawn(mut cmd: Command) -> Result<(Arc<Proc>, ChildStdout), String> {
        let name = cmd.get_program().to_string_lossy().into_owned();
        cmd.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped()).process_group(0);
        // SAFETY: prctl is async-signal-safe.
        unsafe {
            cmd.pre_exec(|| {
                libc::prctl(libc::PR_SET_PDEATHSIG, libc::SIGKILL);
                Ok(())
            });
        }
        let mut child = spawn_from_keeper(cmd).map_err(|e| match e.kind() {
            std::io::ErrorKind::NotFound => format!("{name} is not installed."),
            _ => format!("Pilot could not start {name}: {e}"),
        })?;
        let stdout = child.stdout.take().ok_or("no output from the child")?;
        let tail = Arc::new(Mutex::new(VecDeque::new()));
        if let Some(err) = child.stderr.take() {
            let tail = tail.clone();
            std::thread::spawn(move || {
                for line in BufReader::new(err).split(b'\n').map_while(Result::ok) {
                    let mut tail = lock(&tail);
                    tail.push_back(String::from_utf8_lossy(&line).into_owned());
                    if tail.len() > 8 {
                        tail.pop_front();
                    }
                }
            });
        }
        let proc = Proc { pid: child.id(), stdin: Mutex::new(child.stdin.take()), child: Mutex::new(Some(child)), stderr: tail };
        Ok((Arc::new(proc), stdout))
    }

    pub fn write(&self, message: &Value) -> Result<(), String> {
        let mut line = message.to_string();
        line.push('\n');
        let mut stdin = lock(&self.stdin);
        let pipe = stdin.as_mut().ok_or("the process has stopped")?;
        pipe.write_all(line.as_bytes()).and_then(|()| pipe.flush()).map_err(|_| "the process has stopped".into())
    }

    pub fn alive(&self) -> bool {
        lock(&self.child).as_mut().is_some_and(|c| matches!(c.try_wait(), Ok(None)))
    }

    pub fn kill(&self) {
        lock(&self.stdin).take();
        if let Some(mut child) = lock(&self.child).take() {
            // Until it is waited for, the group id cannot be anyone else's.
            if matches!(child.try_wait(), Ok(None)) {
                unsafe { libc::killpg(self.pid as i32, libc::SIGKILL) };
                let _ = child.kill();
                let _ = child.wait();
            }
        }
    }

    pub fn complaint(&self) -> String {
        lock(&self.stderr).iter().rev().find(|l| !l.trim().is_empty()).cloned().unwrap_or_default()
    }
}

impl Drop for Proc {
    fn drop(&mut self) {
        self.kill();
    }
}

/// One thing kept ready ahead of time.
pub struct Spare<T: Send + 'static> {
    slot: Mutex<Option<Receiver<Result<T, String>>>>,
    make: Arc<dyn Fn() -> Result<T, String> + Send + Sync>,
    closed: Arc<AtomicBool>,
}

impl<T: Send + 'static> Spare<T> {
    pub fn new(first: T, make: impl Fn() -> Result<T, String> + Send + Sync + 'static) -> Spare<T> {
        let (tx, rx) = channel();
        let _ = tx.send(Ok(first));
        Spare { slot: Mutex::new(Some(rx)), make: Arc::new(make), closed: Arc::default() }
    }

    fn prepare(&self) -> Receiver<Result<T, String>> {
        let (tx, rx) = channel();
        let (make, closed) = (self.make.clone(), self.closed.clone());
        std::thread::spawn(move || {
            if !closed.load(Ordering::SeqCst) {
                // A send that fails drops what was made, which ends it.
                let _ = tx.send(make());
            }
        });
        rx
    }

    /// The ready one, unless it has died since; the next is started at once.
    pub fn take(&self, usable: impl Fn(&T) -> bool) -> Result<T, String> {
        let waiting = {
            let mut slot = lock(&self.slot);
            let waiting = slot.take();
            *slot = Some(self.prepare());
            waiting
        };
        match waiting.and_then(|rx| rx.recv().ok()) {
            Some(Ok(t)) if usable(&t) => Ok(t),
            _ => (self.make)(),
        }
    }

    pub fn close(&self) {
        self.closed.store(true, Ordering::SeqCst);
        lock(&self.slot).take();
    }
}

/// Whether a model id names its maker's small, cheap tier. By the words makers
/// use for it, so that new versions are recognised.
pub fn is_small(id: &str) -> bool {
    id.split(|c: char| !c.is_ascii_alphabetic()).any(|w| ["haiku", "luna", "mini", "nano", "flash", "lite"].contains(&w))
}

/// The version in a model's name, to prefer the newest: "gpt-5.6-luna" is [5, 6].
/// Dates are not versions.
pub fn version(name: &str) -> Vec<u32> {
    name.split(|c: char| !c.is_ascii_digit()).filter(|n| !n.is_empty() && n.len() < 4).filter_map(|n| n.parse().ok()).collect()
}

/// Removes files named `<prefix><pid><suffix>` whose process is gone.
pub fn sweep_files(dir: &std::path::Path, prefix: &str, suffix: &str) {
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let name = entry.file_name();
        let pid = name.to_str().and_then(|n| n.strip_prefix(prefix)?.strip_suffix(suffix)?.parse::<u32>().ok());
        if pid.is_some_and(|p| !std::path::Path::new(&format!("/proc/{p}")).exists()) {
            let _ = std::fs::remove_file(entry.path()).or_else(|_| std::fs::remove_dir(entry.path()));
        }
    }
}

/// Some replies arrive as two parts that say the same ("commentary", then
/// "final_answer"), and what arrives is executed. Each line is passed on once.
#[derive(Default)]
pub struct Dedup {
    part: String,
    /// What the earlier parts said.
    said: String,
    /// This part so far, and how much of it has been passed on or skipped.
    now: String,
    done: usize,
}

impl Dedup {
    pub fn push(&mut self, part: &str, delta: &str) -> String {
        if part != self.part {
            let said = self.said.trim_end();
            if !said.starts_with(self.now.trim_end()) {
                self.said = std::mem::take(&mut self.now);
            }
            self.now.clear();
            self.done = 0;
            self.part = part.into();
        }
        self.now.push_str(delta);
        if self.said.is_empty() {
            return delta.into();
        }
        if self.done > 0 {
            self.done = self.now.len();
            return delta.into();
        }
        let said = self.said.trim_end();
        if said.starts_with(self.now.trim_end()) {
            return String::new();
        }
        let out = if self.now.starts_with(said) {
            self.now[said.len()..].to_string()
        } else {
            // It differs: go on from the start of the first differing line.
            let same = said.bytes().zip(self.now.bytes()).take_while(|(a, b)| a == b).count();
            let from = self.now.as_bytes()[..same].iter().rposition(|&b| b == b'\n').map_or(0, |i| i + 1);
            format!("\n{}", &self.now[from..])
        };
        self.done = self.now.len();
        out
    }
}

/// Where one turn's reply goes. Dropping the sender is what makes sure nothing
/// arrives after an interrupt.
#[derive(Default)]
pub struct Turn {
    tx: Option<Sender<Event>>,
    dedup: Dedup,
    pub spoke: bool,
    pub input: u64,
    pub output: u64,
    /// Tokens (or signs) of the model thinking, to check that it does not.
    pub reasoning: u64,
}

impl Turn {
    pub fn begin() -> (Turn, Receiver<Event>) {
        let (tx, rx) = channel();
        (Turn { tx: Some(tx), ..Turn::default() }, rx)
    }

    pub fn running(&self) -> bool {
        self.tx.is_some()
    }

    pub fn delta(&mut self, part: &str, text: &str) {
        let text = self.dedup.push(part, text);
        if let (Some(tx), false) = (&self.tx, text.is_empty()) {
            self.spoke = true;
            let _ = tx.send(Event::Delta(text, std::time::Instant::now()));
        }
    }

    pub fn done(&mut self) {
        if let Some(tx) = self.tx.take() {
            let _ = tx.send(Event::Done { input_tokens: self.input, output_tokens: self.output });
        }
    }

    pub fn fail(&mut self, message: String) {
        if let Some(tx) = self.tx.take() {
            let _ = tx.send(Event::Error(message));
        }
    }

    pub fn cancel(&mut self) {
        self.tx = None;
    }
}

/// "14:00", or "Tuesday 14:00" when it is more than a day away.
pub fn clock(epoch: u64) -> String {
    let now = unsafe { libc::time(std::ptr::null_mut()) } as u64;
    // musl widens it later; either width holds these.
    #[allow(deprecated)]
    let at = epoch as libc::time_t;
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe { libc::localtime_r(&at, &mut tm) };
    let time = format!("{:02}:{:02}", tm.tm_hour, tm.tm_min);
    let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
    if epoch > now + 86_400 { format!("{} {time}", days[tm.tm_wday as usize % 7]) } else { time }
}

/// Who is talking, and how to sign in to it.
#[derive(Clone, Copy)]
pub struct Who {
    pub name: &'static str,
    pub sign_in: &'static str,
}

/// A CLI's error as one short line a person can act on.
pub fn plain(who: Who, raw: &str, resets: Option<u64>) -> String {
    let Who { name, sign_in } = who;
    let low = raw.to_lowercase();
    let any = |words: &[&str]| words.iter().any(|w| low.contains(w));
    if any(&["not logged in", "/login", "unauthorized", "401", "authentication", "oauth token", "sign in again"]) {
        format!("{name} is signed out. Run {sign_in} to sign in.")
    } else if any(&["usage limit", "usagelimit", "limit reached", "hit your limit", "session limit", "weekly limit", "quota"]) {
        match resets {
            Some(t) => format!("{name} has reached its usage limit until {}.", clock(t)),
            None => format!("{name} has reached its usage limit. Try again later."),
        }
    } else if any(&["overloaded", "529", "503", "rate limit", "ratelimit", "429"]) {
        format!("{name} is busy right now. Try again in a moment.")
    } else if any(&["connection", "network", "timed out", "enotfound", "econnre", "fetch failed", "dns"]) {
        format!("{name} could not reach its service. Check your internet connection.")
    } else if any(&["model not found", "modelnotfound", "model_not_found", "does not exist", "no such model"]) {
        format!("{name} does not have that model. Pick another one.")
    } else {
        let line: String = raw.lines().find(|l| !l.trim().is_empty()).unwrap_or("it stopped").chars().take(160).collect();
        format!("{name} failed: {line}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(parts: &[(&str, &str)]) -> String {
        let mut d = Dedup::default();
        parts.iter().map(|(p, t)| d.push(p, t)).collect()
    }

    #[test]
    fn repeated_part_is_passed_on_once() {
        let out = run(&[("a", "click"), ("a", " 5\n"), ("b", "click"), ("b", " 5")]);
        assert_eq!(out, "click 5\n");
    }

    #[test]
    fn a_longer_second_part_adds_only_its_new_lines() {
        let out = run(&[("a", "click 5"), ("b", "click 5"), ("b", "\ntype \"a\""), ("b", "\npress enter")]);
        assert_eq!(out, "click 5\ntype \"a\"\npress enter");
    }

    #[test]
    fn a_different_second_part_is_kept() {
        assert_eq!(run(&[("a", "I will search."), ("b", "click 5")]), "I will search.\nclick 5");
        assert_eq!(run(&[("a", "click 5\ntype a"), ("b", "click 5\ntype b")]), "click 5\ntype a\ntype b");
    }

    #[test]
    fn an_empty_part_between_does_not_forget() {
        assert_eq!(run(&[("a", "click 5"), ("b", ""), ("c", "click 5")]), "click 5");
    }

    #[test]
    fn knows_the_small_tier_and_its_version() {
        assert!(is_small("gpt-6-luna") && is_small("claude-haiku-4-5-20251001") && is_small("o4-mini"));
        assert!(!is_small("gemini-3-pro") && !is_small("opus") && !is_small("gpt-6.3-astra"));
        assert!(version("gpt-6-luna") > version("gpt-5.6-luna"));
        assert_eq!(version("claude-haiku-4-5-20251001"), [4, 5]);
    }

    #[test]
    fn keys_are_hidden_and_sign_in_places_are_not() {
        for name in ["ANTHROPIC_API_KEY", "OPENAI_API_KEY", "GEMINI_API_KEY", "OPENCODE_SESSION_ID", "CLAUDECODE"] {
            assert!(hidden_var(name), "{name}");
        }
        for name in ["PATH", "HOME", "CODEX_HOME", "CLAUDE_CONFIG_DIR", "HTTPS_PROXY"] {
            assert!(!hidden_var(name), "{name}");
        }
    }

    #[test]
    fn errors_say_what_to_do() {
        let who = Who { name: "Claude Code", sign_in: "claude" };
        assert_eq!(plain(who, "Not logged in · Please run /login", None), "Claude Code is signed out. Run claude to sign in.");
        assert!(plain(who, "You've hit your limit · resets 3pm", None).contains("usage limit"));
        assert!(plain(who, "something odd\nstack", None).ends_with("something odd"));
    }

    #[test]
    fn nothing_arrives_after_cancel() {
        let (mut turn, rx) = Turn::begin();
        turn.delta("a", "click");
        turn.cancel();
        turn.delta("a", " 5");
        turn.done();
        assert!(matches!(rx.iter().collect::<Vec<_>>().as_slice(), [Event::Delta(s, _)] if s == "click"));
    }
}
