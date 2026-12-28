//! OpenCode: our own `opencode serve` on a random port with a random password,
//! a session per conversation, and one event stream. Any service the person runs
//! themselves is left alone.

use crate::common::{BOOT_TIMEOUT, Proc, Spare, Turn, Who, command, is_small, lock, plain, private_dir, sweep_files, version, which};
use crate::http::{Http, basic};
use crate::{Backend, Event, Model, Options, Provider, Session};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, channel};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

const WHO: Who = Who { name: "OpenCode", sign_in: "opencode auth login" };
const TITLE: &str = "Pilot";

pub fn detect() -> Provider {
    let mut p = Provider { id: "opencode".into(), name: WHO.name.into(), installed: false, signed_in: false, detail: String::new() };
    if which("opencode").is_none() {
        p.detail = "Not installed".into();
        return p;
    }
    p.installed = true;
    // Asking a service that already runs takes half a second. Without one, a
    // private one is used (several seconds) rather than leaving a new one behind.
    let mut cmd = command("opencode");
    if !service_running() {
        cmd.arg("--standalone");
    }
    let list = cmd.args(["auth", "list"]).output();
    let names = list.map(|o| signed_in_to(&String::from_utf8_lossy(&o.stdout))).unwrap_or_default();
    p.signed_in = !names.is_empty();
    p.detail =
        if p.signed_in { format!("Signed in to {}", names.join(", ")) } else { "Run opencode auth login to sign in".into() };
    p
}

fn service_running() -> bool {
    let state = std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".local/state")));
    let pid = state
        .and_then(|s| std::fs::read(s.join("opencode/service.json")).ok())
        .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
        .and_then(|v| v["pid"].as_u64());
    pid.is_some_and(|p| Path::new(&format!("/proc/{p}")).exists())
}

/// The lines of `auth list` read "Name   Label   stored".
fn signed_in_to(list: &str) -> Vec<String> {
    list.lines()
        .filter(|l| l.split_whitespace().last() == Some("stored"))
        .filter_map(|l| l.trim().split("  ").next())
        .map(String::from)
        .collect()
}

fn random() -> String {
    let mut bytes = [0u8; 16];
    let _ = std::fs::File::open("/dev/urandom").and_then(|mut f| f.read_exact(&mut bytes));
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

#[derive(Default)]
struct Chat {
    turn: Turn,
    /// The id of our message. The turn starts when it is delivered, so that an
    /// interrupted turn's last events are not taken for the next one's.
    asked: String,
    started: bool,
}

#[derive(Default)]
struct Chats(Mutex<HashMap<String, Chat>>);

impl Chats {
    /// One event. Returns a session that has to be interrupted.
    fn take(&self, v: &Value) -> Option<String> {
        let kind = v["type"].as_str()?;
        let data = &v["data"];
        let id = data["sessionID"].as_str()?;
        let mut chats = lock(&self.0);
        let c = chats.get_mut(id)?;
        if !c.turn.running() {
            return None;
        }
        if kind == "session.inbox.delivered" {
            c.started |= data["inboxID"].as_str() == Some(c.asked.as_str());
        }
        if !c.started {
            return None;
        }
        match kind {
            "session.text.delta" => {
                let part = format!("{}:{}", data["assistantMessageID"].as_str().unwrap_or_default(), data["ordinal"]);
                c.turn.delta(&part, data["delta"].as_str().unwrap_or_default());
            }
            "session.step.ended" => {
                let t = &data["tokens"];
                let n = |v: &Value| v.as_u64().unwrap_or(0);
                c.turn.input += n(&t["input"]) + n(&t["cache"]["read"]) + n(&t["cache"]["write"]);
                c.turn.output += n(&t["output"]) + n(&t["reasoning"]);
                c.turn.reasoning += n(&t["reasoning"]);
            }
            "session.execution.succeeded" => c.turn.done(),
            "session.execution.failed" | "session.execution.interrupted" => {
                c.turn.fail(plain(WHO, &message(data), None));
            }
            // It would go on retrying for minutes: say why now and stop it.
            "session.retry.scheduled" => {
                c.turn.fail(plain(WHO, &message(data), None));
                return Some(id.into());
            }
            _ => {}
        }
        None
    }

    fn fail_all(&self, why: &str) {
        for c in lock(&self.0).values_mut() {
            c.turn.fail(why.into());
        }
    }
}

fn message(data: &Value) -> String {
    let e = &data["error"];
    let text = e["message"].as_str().or(e.as_str()).or(data["message"].as_str()).unwrap_or("it stopped");
    format!("{text} {}", e["type"].as_str().unwrap_or_default()).trim().to_string()
}

struct Server {
    proc: Arc<Proc>,
    http: Http,
    chats: Arc<Chats>,
    work: PathBuf,
    next: AtomicU64,
}

impl Server {
    /// `system` is the one agent's prompt.
    fn start(system: &str) -> Result<Arc<Server>, String> {
        let work = private_dir(&format!("opencode-work-{}", std::process::id()))?;
        let config = json!({
            "agents": {
                "pilot": {"mode": "primary", "system": system,
                          "permissions": [{"action": "*", "resource": "*", "effect": "deny"}]},
                // Without it no second request is spent naming the session.
                "title": {"disabled": true},
            },
            "default_agent": "pilot",
        });
        let password = random();
        let mut cmd = command("opencode");
        cmd.args(["serve", "--hostname", "127.0.0.1", "--port", "0"])
            .env("OPENCODE_PASSWORD", &password)
            // An empty directory in place of the person's: no plugins, MCP
            // servers or instructions. Their sign-ins live elsewhere.
            .env("OPENCODE_CONFIG_DIR", private_dir("opencode-config")?)
            .env("OPENCODE_CONFIG_CONTENT", config.to_string())
            .env("OPENCODE_CONFIG_PROJECT_DISABLE", "1")
            .env("OPENCODE_DISABLE_CLAUDE_CODE", "1")
            .env("OPENCODE_DISABLE_AUTOUPDATE", "1")
            .env("OPENCODE_DISABLE_FILEWATCHER", "1")
            .current_dir(&work);
        let (proc, out) = Proc::spawn(cmd)?;

        let (port_tx, port_rx) = channel();
        std::thread::spawn(move || {
            for line in BufReader::new(out).lines().map_while(Result::ok) {
                if let Some(port) = listening_port(&line) {
                    let _ = port_tx.send(port);
                }
            }
        });
        let failed = |proc: &Proc| {
            let why = proc.complaint();
            plain(WHO, if why.is_empty() { "its server did not start" } else { &why }, None)
        };
        let port = port_rx.recv_timeout(BOOT_TIMEOUT).map_err(|_| failed(&proc))?;
        let http = Http { port, auth: basic("opencode", &password) };

        // The event stream is refused while the service is still starting.
        let deadline = Instant::now() + BOOT_TIMEOUT;
        let mut events = loop {
            let attempt = http.events("/api/event").and_then(|mut stream| {
                let mut line = String::new();
                stream.read_line(&mut line).map_err(|e| e.to_string())?;
                if line.contains("server.connected") { Ok(stream) } else { Err(line) }
            });
            match attempt {
                Ok(stream) => break stream,
                Err(_) if Instant::now() < deadline && proc.alive() => std::thread::sleep(Duration::from_millis(50)),
                Err(_) => return Err(failed(&proc)),
            }
        };
        let chats = Arc::new(Chats::default());
        let (to, stop) = (chats.clone(), http.clone());
        std::thread::spawn(move || {
            let mut line = Vec::new();
            while matches!(events.read_until(b'\n', &mut line), Ok(n) if n > 0) {
                if let Some(v) = line.strip_prefix(b"data: ").and_then(|j| serde_json::from_slice(j).ok())
                    && let Some(id) = to.take(&v)
                {
                    let _ = stop.request("POST", &format!("/api/session/{id}/interrupt"), "");
                }
                line.clear();
            }
            to.fail_all(&plain(WHO, "it stopped unexpectedly", None));
        });
        Ok(Arc::new(Server { proc, http, chats, work, next: AtomicU64::new(0) }))
    }

    fn get(&self, path: &str) -> Result<Value, String> {
        let (status, body) = self.http.request("GET", path, "").map_err(|e| plain(WHO, &e, None))?;
        if status != 200 {
            return Err(plain(WHO, &body, None));
        }
        serde_json::from_str(&body).map_err(|e| plain(WHO, &e.to_string(), None))
    }

    /// The list can be read before every sign-in has been loaded, so wait for it
    /// to hold what is looked for and to stop growing.
    fn model_list(&self, wanted: &str) -> Result<Vec<Value>, String> {
        let deadline = Instant::now() + Duration::from_secs(8);
        let mut last = usize::MAX;
        loop {
            let list = self.get("/api/model")?["data"].as_array().cloned().unwrap_or_default();
            let found = wanted.is_empty() || list.iter().any(|m| full_id(m) == wanted);
            if (found && list.len() == last) || Instant::now() > deadline {
                return Ok(list);
            }
            last = list.len();
            std::thread::sleep(Duration::from_millis(if wanted.is_empty() { 700 } else { 100 }));
        }
    }

    fn open(&self, model: &Value) -> Result<String, String> {
        let body = json!({"agent": "pilot", "title": TITLE, "model": model,
                          "location": {"directory": self.work}});
        let (status, text) =
            self.http.request("POST", "/api/session", &body.to_string()).map_err(|e| plain(WHO, &e, None))?;
        let v: Value = serde_json::from_str(&text).unwrap_or_default();
        match v["data"]["id"].as_str() {
            Some(id) if status == 200 => {
                lock(&self.chats.0).insert(id.into(), Chat::default());
                Ok(id.into())
            }
            _ => Err(plain(WHO, v["message"].as_str().unwrap_or(&text), None)),
        }
    }

    fn delete(&self, id: &str) {
        lock(&self.chats.0).remove(id);
        let _ = self.http.request("DELETE", &format!("/api/session/{id}"), "");
    }

    /// Removes the sessions a killed Pilot could not.
    fn sweep(&self) {
        // Empty working directories of killed Pilots; full ones stay.
        if let Some(base) = self.work.parent() {
            sweep_files(base, "opencode-work-", "");
        }
        let Ok(found) = self.get(&format!("/api/session?search={TITLE}&limit=100")) else { return };
        for s in found["data"].as_array().into_iter().flatten() {
            let dir = s["location"]["directory"].as_str().unwrap_or_default();
            if s["title"] == TITLE && left_over(Path::new(dir), &self.work) {
                if let Some(id) = s["id"].as_str() {
                    self.delete(id);
                }
                let _ = std::fs::remove_dir(dir);
            }
        }
    }
}

/// Whether `dir` is the working directory of a Pilot that is no longer running.
fn left_over(dir: &Path, ours: &Path) -> bool {
    let pid = dir.file_name().and_then(|n| n.to_str()).and_then(|n| n.strip_prefix("opencode-work-"));
    dir.parent() == ours.parent()
        && pid.and_then(|p| p.parse::<u32>().ok()).is_some_and(|p| !Path::new(&format!("/proc/{p}")).exists())
}

fn listening_port(line: &str) -> Option<u16> {
    let url = line.split_once("listening on ")?.1.trim().trim_end_matches('/');
    url.rsplit(':').next()?.parse().ok()
}

fn full_id(m: &Value) -> String {
    format!("{}/{}", m["providerID"].as_str().unwrap_or_default(), m["id"].as_str().unwrap_or_default())
}

/// Lowest first.
const EFFORTS: [&str; 7] = ["none", "minimal", "low", "medium", "high", "xhigh", "max"];

fn variants(m: &Value) -> Vec<String> {
    let mut v: Vec<String> =
        m["variants"].as_array().into_iter().flatten().filter_map(|v| v["id"].as_str()).map(String::from).collect();
    v.sort_by_key(|e| EFFORTS.iter().position(|x| x == e).unwrap_or(EFFORTS.len()));
    v
}

/// What the person pays for separately is left out. Free models are listed last
/// and never chosen for them: they may learn from what is on the screen.
fn models_of(list: &[Value]) -> Vec<Model> {
    let usable = |m: &&Value| {
        m["enabled"].as_bool() != Some(false)
            && m["type"].as_str().unwrap_or("chat") == "chat"
            && m["status"] != "deprecated"
            // The "-fast" twins are the priority tier, which spends more.
            && !m["id"].as_str().is_some_and(|i| i.ends_with("-fast"))
            && !m["cost"].as_array().into_iter().flatten().any(|c| c["input"].as_f64().unwrap_or(0.0) > 0.0)
    };
    let free = |m: &Value| m["providerID"] == "opencode";
    let mut kept: Vec<&Value> = list.iter().filter(usable).collect();
    kept.sort_by_key(|m| free(m));
    // The small tier of a provider the person signed in to: OpenAI's, then
    // Claude's, then any other's. Never a free one, never a large one.
    let rank = |m: &Value| match m["providerID"].as_str() {
        Some("openai") => 2,
        Some("claude-agent") => 1,
        _ => 0,
    };
    let fast = kept
        .iter()
        .filter(|m| !free(m) && m["id"].as_str().is_some_and(is_small))
        .max_by_key(|m| {
            let named = version(m["name"].as_str().unwrap_or_default());
            (rank(m), named, m["time"]["released"].as_u64())
        })
        .map(|m| full_id(m))
        .unwrap_or_default();
    kept.iter()
        .map(|m| {
            let id = full_id(m);
            let provider = match m["providerID"].as_str().unwrap_or_default() {
                "openai" => "OpenAI",
                "claude-agent" => "Claude",
                "opencode" => "OpenCode free",
                other => other,
            };
            let name = format!("{} ({provider})", m["name"].as_str().unwrap_or(&id));
            Model { fastest: id == fast, efforts: variants(m), name, id }
        })
        .collect()
}

pub struct OpenCode {
    server: Arc<Server>,
    spare: Spare<String>,
}

impl OpenCode {
    pub fn start(opts: Options) -> Result<OpenCode, String> {
        let server = Server::start(&opts.system)?;
        let list = server.model_list(&opts.model)?;
        let id = match opts.model.as_str() {
            "" => models_of(&list).into_iter().find(|m| m.fastest).map(|m| m.id),
            id => Some(id.to_string()),
        }
        .ok_or("OpenCode offers no small model. Pick a model in Pilot's settings.")?;
        let info = list.iter().find(|m| full_id(m) == id).ok_or_else(|| plain(WHO, "model not found", None))?;
        let (provider, name) = id.split_once('/').ok_or_else(|| plain(WHO, "model not found", None))?;
        let effort = match opts.effort.as_str() {
            "" => variants(info).into_iter().next(),
            e => Some(e.to_string()),
        };
        let mut model = json!({"providerID": provider, "id": name});
        if let Some(effort) = effort {
            model["variant"] = effort.into();
        }
        let first = server.open(&model)?;
        let sweeper = server.clone();
        std::thread::spawn(move || sweeper.sweep());
        let weak = Arc::downgrade(&server);
        let spare = Spare::new(first, move || weak.upgrade().ok_or("OpenCode has been closed.")?.open(&model));
        Ok(OpenCode { server, spare })
    }
}

impl Backend for OpenCode {
    fn session(&self) -> Result<Box<dyn Session>, String> {
        if !self.server.proc.alive() {
            return Err(plain(WHO, "it stopped unexpectedly", None));
        }
        let id = self.spare.take(|_| true)?;
        Ok(Box::new(Conversation { server: self.server.clone(), id }))
    }

    fn alive(&self) -> bool {
        self.server.proc.alive()
    }

    fn pids(&self) -> Vec<u32> {
        vec![self.server.proc.pid]
    }
}

impl Drop for OpenCode {
    fn drop(&mut self) {
        self.spare.close();
        // Every session still open, the spare too, before the server goes.
        let open: Vec<String> = lock(&self.server.chats.0).keys().cloned().collect();
        for id in open {
            self.server.delete(&id);
        }
        self.server.proc.kill();
        let _ = std::fs::remove_dir(&self.server.work);
    }
}

struct Conversation {
    server: Arc<Server>,
    id: String,
}

impl Session for Conversation {
    fn send(&mut self, text: &str, picture: Option<&str>) -> Result<Receiver<Event>, String> {
        let n = self.server.next.fetch_add(1, Ordering::SeqCst);
        let asked = format!("msg_pilot{}{n}", &random()[..16]);
        let rx = {
            let mut chats = lock(&self.server.chats.0);
            let c = chats.get_mut(&self.id).ok_or("That conversation has ended.")?;
            if c.turn.running() {
                return Err("The last reply is still arriving.".into());
            }
            let (turn, rx) = Turn::begin();
            *c = Chat { turn, asked: asked.clone(), started: false };
            rx
        };
        let mut body = json!({"id": asked, "text": text});
        if let Some(data) = picture {
            body["files"] = json!([{"uri": format!("data:image/png;base64,{data}"), "name": "screen.png"}]);
        }
        let body = body.to_string();
        let path = format!("/api/session/{}/prompt", self.id);
        match self.server.http.request("POST", &path, &body) {
            Ok((200..=299, _)) => Ok(rx),
            other => {
                if let Some(c) = lock(&self.server.chats.0).get_mut(&self.id) {
                    c.turn.cancel();
                }
                Err(plain(WHO, &other.map_or_else(|e| e, |(_, body)| body), None))
            }
        }
    }

    fn reasoning(&self) -> u64 {
        lock(&self.server.chats.0).get(&self.id).map_or(0, |c| c.turn.reasoning)
    }

    fn interrupt(&mut self) {
        match lock(&self.server.chats.0).get_mut(&self.id) {
            Some(c) if c.turn.running() => c.turn.cancel(),
            _ => return,
        }
        let _ = self.server.http.request("POST", &format!("/api/session/{}/interrupt", self.id), "");
    }
}

impl Drop for Conversation {
    fn drop(&mut self) {
        self.interrupt();
        let (server, id) = (self.server.clone(), std::mem::take(&mut self.id));
        // Deleting waits on the server; the caller need not.
        std::thread::spawn(move || server.delete(&id));
    }
}

pub fn forget_saved() -> Result<(), String> {
    if which("opencode").is_none() {
        return Ok(());
    }
    let server = Server::start(".")?;
    server.sweep();
    server.proc.kill();
    let _ = std::fs::remove_dir(&server.work);
    Ok(())
}

pub fn models() -> Result<Vec<Model>, String> {
    let server = Server::start(".")?;
    let list = server.model_list("");
    server.proc.kill();
    let _ = std::fs::remove_dir(&server.work);
    Ok(models_of(&list?))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn event(kind: &str, data: Value) -> Value {
        json!({"id": "evt_1", "type": kind, "data": data})
    }

    #[test]
    fn reads_a_recorded_turn_once() {
        let chats = Chats::default();
        let (turn, rx) = Turn::begin();
        lock(&chats.0).insert("ses_1".into(), Chat { turn, asked: "msg_2".into(), started: false });
        let delta = |ordinal: u32, text: &str| {
            event("session.text.delta", json!({"sessionID":"ses_1","assistantMessageID":"msg_a","ordinal":ordinal,"delta":text}))
        };
        // The end of the turn before, arriving late.
        chats.take(&delta(0, "old"));
        chats.take(&event("session.execution.interrupted", json!({"sessionID":"ses_1"})));
        chats.take(&event("session.inbox.delivered", json!({"sessionID":"ses_1","inboxID":"msg_2"})));
        for e in [delta(0, "click"), delta(0, " 5\n"), delta(1, "click"), delta(1, " 5")] {
            chats.take(&e);
        }
        chats.take(&event(
            "session.step.ended",
            json!({"sessionID":"ses_1","tokens":{"input":167,"output":18,"reasoning":0,"cache":{"read":0,"write":0}}}),
        ));
        chats.take(&event("session.execution.succeeded", json!({"sessionID":"ses_1"})));
        let got: Vec<_> = rx.try_iter().collect();
        assert!(matches!(
            got.as_slice(),
            [
                Event::Delta(a, _),
                Event::Delta(b, _),
                Event::Done { input_tokens: 167, output_tokens: 18 }
            ] if a == "click" && b == " 5\n"
        ));
    }

    #[test]
    fn a_retry_ends_the_turn() {
        let chats = Chats::default();
        let (turn, rx) = Turn::begin();
        lock(&chats.0).insert("ses_1".into(), Chat { turn, asked: String::new(), started: true });
        let stop = chats.take(&event(
            "session.retry.scheduled",
            json!({"sessionID":"ses_1","error":{"type":"provider.rate-limit","message":"usage limit reached"}}),
        ));
        assert_eq!(stop.as_deref(), Some("ses_1"));
        assert!(matches!(rx.try_recv(), Ok(Event::Error(e)) if e.starts_with("OpenCode has reached its usage limit")));
    }

    fn model(provider: &str, id: &str, name: &str, cost: f64) -> Value {
        json!({"providerID":provider,"id":id,"name":name,"enabled":true,"type":"chat","time":{"released":1},
               "cost":[{"input":cost}],"variants":[{"id":"low"},{"id":"none"}]})
    }

    #[test]
    fn marks_the_newest_small_model_and_leaves_paid_ones_out() {
        let models = models_of(&[
            model("opencode", "free-flash", "Free Flash", 0.0),
            model("openrouter", "paid-mini", "Paid Mini", 1.0),
            model("claude-agent", "haiku", "Claude Haiku 5.5", 0.0),
            model("openai", "gpt-5.6-luna", "GPT-5.6 Luna", 0.0),
            model("openai", "gpt-6-luna", "GPT-6 Luna", 0.0),
            model("openai", "gpt-6-luna-fast", "GPT-6 Luna Fast", 0.0),
        ]);
        let marked: Vec<_> = models.iter().filter(|m| m.fastest).map(|m| m.id.as_str()).collect();
        assert_eq!(marked, ["openai/gpt-6-luna"]);
        assert!(!models.iter().any(|m| m.id.contains("paid") || m.id.ends_with("-fast")));
        assert_eq!(models.last().unwrap().id, "opencode/free-flash");
        assert_eq!(models[0].efforts, ["none", "low"]);
    }

    #[test]
    fn marks_nothing_when_there_is_no_small_model() {
        let models = models_of(&[
            model("openai", "gpt-6-astra", "GPT-6 Astra", 0.0),
            model("google", "gemini-3-pro", "Gemini 3 Pro", 0.0),
            model("opencode", "free-flash", "Free Flash", 0.0),
        ]);
        assert!(!models.iter().any(|m| m.fastest));
    }

    #[test]
    fn reads_the_port_and_the_sign_ins() {
        assert_eq!(listening_port("server listening on http://127.0.0.1:31247"), Some(31247));
        assert_eq!(signed_in_to("Claude Agent  Claude Agent   stored\nOpenAI        OpenAI   stored\n"), ["Claude Agent", "OpenAI"]);
        assert!(signed_in_to("No credentials\n").is_empty());
    }

    #[test]
    fn only_dead_pilots_sessions_are_left_over() {
        let ours = Path::new("/run/x/opencode-work-1");
        assert!(left_over(Path::new("/run/x/opencode-work-4000000"), ours));
        assert!(!left_over(&PathBuf::from(format!("/run/x/opencode-work-{}", std::process::id())), ours));
        assert!(!left_over(Path::new("/home/me/opencode-work-4000000"), ours));
    }
}
