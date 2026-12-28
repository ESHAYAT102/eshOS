//! Codex CLI: one `codex app-server` speaking JSON lines, with a thread per
//! conversation.

use crate::common::{BOOT_TIMEOUT, Proc, Spare, Turn, Who, command, is_small, lock, plain, private_dir, sweep_files, version, which};
use crate::{Backend, Event, Model, Options, Provider, Session};
use serde_json::{Map, Value, json};
use std::collections::{HashMap, HashSet};
use std::io::{BufRead, BufReader};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex, Weak};

const WHO: Who = Who { name: "Codex", sign_in: "codex login" };

pub fn detect() -> Provider {
    let mut p = Provider { id: "codex".into(), name: WHO.name.into(), installed: false, signed_in: false, detail: String::new() };
    if which("codex").is_none() {
        p.detail = "Not installed".into();
        return p;
    }
    p.installed = true;
    let said = command("codex")
        .args(["login", "status"])
        .output()
        .map(|o| (o.status.success(), [o.stdout, o.stderr].concat()))
        .map(|(ok, text)| (ok, String::from_utf8_lossy(&text).into_owned()))
        .unwrap_or_default();
    p.signed_in = said.0 && said.1.contains("ChatGPT");
    p.detail = if p.signed_in {
        "Signed in with ChatGPT".into()
    } else if said.1.contains("API key") {
        "Uses an API key. Run codex login to use your ChatGPT plan".into()
    } else {
        "Run codex login to sign in".into()
    };
    p
}

/// Codex describes its shell, patch, sub-agent and clock tools to every model,
/// thousands of tokens of them, whatever the feature switches say. What a model
/// is offered comes from its catalog entry, so we hand it one without them.
fn catalog() -> Option<String> {
    let out = command("codex").args(["debug", "models"]).output().ok()?;
    let mut all: Value = serde_json::from_slice(&out.stdout).ok()?;
    bare_catalog(&mut all)?;
    let dir = private_dir("codex").ok()?;
    sweep_files(&dir, "models-", ".json");
    let file = dir.join(format!("models-{}.json", std::process::id()));
    std::fs::write(&file, all.to_string()).ok()?;
    Some(file.to_string_lossy().into_owned())
}

fn bare_catalog(all: &mut Value) -> Option<()> {
    for model in all.get_mut("models")?.as_array_mut()? {
        let m = model.as_object_mut()?;
        for (key, value) in [
            ("tool_mode", json!("direct")),
            ("shell_type", json!("disabled")),
            ("apply_patch_tool_type", Value::Null),
            ("experimental_supported_tools", json!([])),
            ("supports_search_tool", json!(false)),
            ("input_modalities", json!(["text"])),
            ("multi_agent_version", Value::Null),
            ("supports_experimental_context", json!(false)),
        ] {
            if m.contains_key(key) {
                m.insert(key.into(), value);
            }
        }
    }
    Some(())
}

/// Turns every feature off, and everything Codex would add to the context.
fn thread_config(features: &str) -> Value {
    let mut config = Map::new();
    for line in features.lines() {
        let words: Vec<_> = line.split_whitespace().collect();
        if let [name, .., "true"] = words[..]
            && !words.contains(&"removed")
        {
            config.insert(format!("features.{name}"), false.into());
        }
    }
    for key in ["include_permissions_instructions", "include_environment_context", "include_apps_instructions"] {
        config.insert(key.into(), false.into());
    }
    config.insert("include_collaboration_mode_instructions".into(), false.into());
    config.insert("skills.include_instructions".into(), false.into());
    config.insert("web_search".into(), "disabled".into());
    // Built-in tools the catalog does not govern. A model that calls one is told
    // it is unavailable and asked again, over and over.
    config.insert("tools.experimental_request_user_input.enabled".into(), false.into());
    config.insert("tools.update_plan.enabled".into(), false.into());
    config.insert("project_doc_max_bytes".into(), 0.into());
    config.insert("developer_instructions".into(), json!(
        "You generate command text for Pilot, a separate desktop application. Pilot reads your output line by line and executes the commands through its own safety checks. Your job is to write the command lines. You do not need a Codex tool, shell, or direct access to the desktop. For example, given `12 button Search` and a request to click Search, output:\nclick 12 \"Search\"\nlook\nWait for Pilot's screen update before reporting the result."
    ));
    Value::Object(config)
}

#[derive(Default)]
struct Thread {
    turn: Turn,
    turn_id: String,
    /// Turns that were interrupted or retried: whatever they still send is ignored.
    dead: HashSet<String>,
    /// Replies the model has been asked for in the running turn.
    requests: u32,
    /// The `turn/start` of the running turn, to repeat it with another effort.
    asked: Value,
}

#[derive(Default)]
struct Shared {
    calls: Mutex<HashMap<u64, Sender<Result<Value, String>>>>,
    threads: Mutex<HashMap<String, Thread>>,
    resets: Mutex<Option<u64>>,
    /// Set once a model has refused "none".
    effort: Mutex<Option<String>>,
    next: AtomicU64,
    lowest: Mutex<String>,
}

struct Server {
    proc: Arc<Proc>,
    shared: Arc<Shared>,
}

impl Server {
    fn start(catalog: Option<String>) -> Result<Arc<Server>, String> {
        let mut cmd = command("codex");
        cmd.arg("app-server");
        if let Some(file) = catalog {
            cmd.arg("-c").arg(format!("model_catalog_json={}", Value::String(file)));
        }
        cmd.current_dir(private_dir("codex")?);
        let (proc, out) = Proc::spawn(cmd)?;
        let shared = Arc::new(Shared::default());
        read(out, shared.clone(), Arc::downgrade(&proc));
        let server = Arc::new(Server { proc, shared });
        server.call(
            "initialize",
            json!({"clientInfo": {"name": "pilot", "title": "Pilot", "version": "0.1.0"},
                   "capabilities": {"experimentalApi": true}}),
        )?;
        server.proc.write(&json!({"method": "initialized"}))?;
        Ok(server)
    }

    fn call(&self, method: &str, params: Value) -> Result<Value, String> {
        let id = self.shared.next.fetch_add(1, Ordering::SeqCst) + 1;
        let (tx, rx) = channel();
        lock(&self.shared.calls).insert(id, tx);
        let sent = self.proc.write(&json!({"id": id, "method": method, "params": params}));
        let reply = sent.ok().and_then(|()| rx.recv_timeout(BOOT_TIMEOUT).ok());
        lock(&self.shared.calls).remove(&id);
        match reply {
            Some(Ok(v)) => Ok(v),
            Some(Err(why)) => Err(plain(WHO, &why, *lock(&self.shared.resets))),
            None => {
                let why = self.proc.complaint();
                Err(plain(WHO, if why.is_empty() { "it stopped unexpectedly" } else { &why }, None))
            }
        }
    }

    fn models(&self) -> Result<Vec<Model>, String> {
        let list = self.call("model/list", json!({}))?;
        Ok(models_of(list["data"].as_array().map(Vec::as_slice).unwrap_or_default()))
    }
}

fn models_of(list: &[Value]) -> Vec<Model> {
    let shown = |m: &&Value| m["hidden"].as_bool() != Some(true);
    // The newest of the small tier ("-luna", "-mini"), if the account has one.
    // The list is newest first, which settles equal versions.
    let small = list
        .iter()
        .rev()
        .filter(shown)
        .filter_map(|m| m["model"].as_str())
        .filter(|id| is_small(id))
        .max_by_key(|id| version(id));
    list.iter()
        .filter(shown)
        .filter_map(|m| {
            let id = m["model"].as_str()?;
            let efforts = m["supportedReasoningEfforts"].as_array().into_iter().flatten();
            Some(Model {
                id: id.into(),
                name: m["displayName"].as_str().unwrap_or(id).replace('-', " ").replacen("GPT ", "GPT-", 1),
                efforts: efforts.filter_map(|e| e["reasoningEffort"].as_str()).map(String::from).collect(),
                fastest: Some(id) == small,
            })
        })
        .collect()
}

fn read(out: std::process::ChildStdout, shared: Arc<Shared>, proc: Weak<Proc>) {
    std::thread::spawn(move || {
        for line in BufReader::new(out).lines().map_while(Result::ok) {
            let Ok(v) = serde_json::from_str::<Value>(&line) else { continue };
            take(&shared, &v, &|reply| {
                if let Some(p) = proc.upgrade() {
                    let _ = p.write(&reply);
                }
            });
        }
        std::thread::sleep(std::time::Duration::from_millis(50));
        let why = proc.upgrade().map(|p| p.complaint()).unwrap_or_default();
        let why = plain(WHO, if why.is_empty() { "it stopped unexpectedly" } else { &why }, None);
        lock(&shared.calls).clear();
        for t in lock(&shared.threads).values_mut() {
            t.turn.fail(why.clone());
        }
    });
}

/// One line from the app server: a reply to us, a request of us, or news.
fn take(shared: &Shared, v: &Value, write: &dyn Fn(Value)) {
    let Some(method) = v["method"].as_str() else {
        if let Some(tx) = v["id"].as_u64().and_then(|id| lock(&shared.calls).remove(&id)) {
            let _ = tx.send(match v.get("error") {
                Some(e) => Err(e["message"].as_str().unwrap_or("request failed").into()),
                None => Ok(v["result"].clone()),
            });
        }
        return;
    };
    if !v["id"].is_null() {
        // It asks for an approval or an answer. Pilot gives it neither.
        write(json!({"id": v["id"], "error": {"code": -32601, "message": "not available"}}));
        return;
    }
    let p = &v["params"];
    if method == "account/rateLimits/updated" {
        let full = ["primary", "secondary"]
            .iter()
            .map(|w| &p["rateLimits"][w])
            .filter(|w| w["usedPercent"].as_f64().is_some_and(|u| u >= 100.0))
            .filter_map(|w| w["resetsAt"].as_u64())
            .max();
        if full.is_some() {
            *lock(&shared.resets) = full;
        }
        return;
    }
    let mut threads = lock(&shared.threads);
    let Some(t) = p["threadId"].as_str().and_then(|id| threads.get_mut(id)) else { return };
    let turn_id = p["turnId"].as_str().or(p["turn"]["id"].as_str()).unwrap_or_default();
    if t.dead.contains(turn_id) || !t.turn.running() {
        return;
    }
    match method {
        "turn/started" => t.turn_id = turn_id.into(),
        "item/agentMessage/delta" => {
            t.turn.delta(p["itemId"].as_str().unwrap_or_default(), p["delta"].as_str().unwrap_or_default())
        }
        "thread/tokenUsage/updated" => {
            let last = &p["tokenUsage"]["last"];
            t.turn.input += last["inputTokens"].as_u64().unwrap_or(0);
            t.turn.output += last["outputTokens"].as_u64().unwrap_or(0);
            t.turn.reasoning += last["reasoningOutputTokens"].as_u64().unwrap_or(0);
            // We offer no tools, so a turn is one reply. More means Codex is
            // going round, which would spend the plan until it is stopped.
            t.requests += 1;
            if t.requests >= 3 {
                if t.turn.spoke {
                    t.turn.done();
                } else {
                    t.turn.fail(plain(WHO, "it gave no reply", None));
                }
                let params = json!({"threadId": p["threadId"], "turnId": turn_id});
                let id = shared.next.fetch_add(1, Ordering::SeqCst) + 1;
                write(json!({"id": id, "method": "turn/interrupt", "params": params}));
                t.dead.insert(turn_id.into());
            }
        }
        "error" | "turn/completed" => {
            let error = if method == "error" { &p["error"] } else { &p["turn"]["error"] };
            if p["willRetry"].as_bool() == Some(true) {
                return;
            }
            if method == "turn/completed" && p["turn"]["status"] == "completed" {
                t.turn.done();
                return;
            }
            let raw = format!(
                "{} {}",
                error["codexErrorInfo"].as_str().unwrap_or_default(),
                error["message"].as_str().unwrap_or_default()
            );
            // Some models refuse "none": ask again with their lowest, once.
            let lowest = lock(&shared.lowest).clone();
            if raw.contains("reasoning.effort") && !t.turn.spoke && t.asked["params"]["effort"] == "none" {
                t.dead.insert(std::mem::take(&mut t.turn_id));
                t.dead.insert(turn_id.into());
                t.asked["params"]["effort"] = lowest.clone().into();
                t.asked["id"] = (shared.next.fetch_add(1, Ordering::SeqCst) + 1).into();
                *lock(&shared.effort) = Some(lowest);
                write(t.asked.clone());
            } else {
                t.turn.fail(plain(WHO, raw.trim(), *lock(&shared.resets)));
            }
        }
        _ => {}
    }
}

/// What every new thread is started with.
struct Plan {
    opts: Options,
    model: String,
    config: Value,
    cwd: String,
}

fn open(server: &Server, plan: &Plan) -> Result<String, String> {
    let started = server.call(
        "thread/start",
        json!({
            "model": plan.model,
            "baseInstructions": plan.opts.system,
            "ephemeral": true,
            "sandbox": "read-only",
            "approvalPolicy": "never",
            "cwd": plan.cwd,
            "config": plan.config,
        }),
    )?;
    let id = started["thread"]["id"].as_str().ok_or_else(|| plain(WHO, "no conversation was opened", None))?;
    lock(&server.shared.threads).insert(id.into(), Thread::default());
    Ok(id.into())
}

pub struct Codex {
    server: Arc<Server>,
    plan: Arc<Plan>,
    spare: Spare<String>,
    catalog: Option<String>,
}

impl Codex {
    pub fn start(opts: Options) -> Result<Codex, String> {
        let catalog = catalog();
        let server = Server::start(catalog.clone())?;
        if server.call("account/read", json!({}))?["account"].is_null() {
            return Err(plain(WHO, "not logged in", None));
        }
        let models = server.models()?;
        let model = match opts.model.as_str() {
            "" => models
                .iter()
                .find(|m| m.fastest)
                .map(|m| m.id.clone())
                .ok_or("Codex offers no small model. Pick a model in Pilot's settings.")?,
            id => id.to_string(),
        };
        if let Some(m) = models.iter().find(|m| m.id == model) {
            *lock(&server.shared.lowest) = m.efforts.first().cloned().unwrap_or_else(|| "low".into());
            if !m.efforts.iter().any(|e| e == "none") {
                *lock(&server.shared.effort) = m.efforts.first().cloned();
            }
        }
        let features = command("codex").args(["features", "list"]).output().map_err(|e| e.to_string())?;
        let config = thread_config(&String::from_utf8_lossy(&features.stdout));
        let cwd = private_dir("codex")?.to_string_lossy().into_owned();
        let plan = Arc::new(Plan { opts, model, config, cwd });
        let first = open(&server, &plan)?;
        let (s, p) = (Arc::downgrade(&server), plan.clone());
        let spare = Spare::new(first, move || {
            let server = s.upgrade().ok_or("Codex has been closed.")?;
            open(&server, &p)
        });
        Ok(Codex { server, plan, spare, catalog })
    }
}

impl Backend for Codex {
    fn session(&self) -> Result<Box<dyn Session>, String> {
        if !self.server.proc.alive() {
            return Err(plain(WHO, "it stopped unexpectedly", None));
        }
        let id = self.spare.take(|_| true)?;
        let effort = self.plan.opts.effort.clone();
        Ok(Box::new(Chat { server: self.server.clone(), id, model: self.plan.model.clone(), effort }))
    }

    fn alive(&self) -> bool {
        self.server.proc.alive()
    }

    fn pids(&self) -> Vec<u32> {
        vec![self.server.proc.pid]
    }
}

impl Drop for Codex {
    fn drop(&mut self) {
        self.spare.close();
        self.server.proc.kill();
        if let Some(file) = &self.catalog {
            let _ = std::fs::remove_file(file);
        }
    }
}

struct Chat {
    server: Arc<Server>,
    id: String,
    model: String,
    effort: String,
}

impl Session for Chat {
    fn send(&mut self, text: &str, picture: Option<&str>) -> Result<Receiver<Event>, String> {
        let shared = &self.server.shared;
        let effort = match self.effort.as_str() {
            "" => lock(&shared.effort).clone().unwrap_or_else(|| "none".into()),
            e => e.to_string(),
        };
        // The faster tier spends more of the person's limits, so it is only for
        // measuring it (examples/bench.rs).
        let tier = std::env::var("PILOT_CODEX_SERVICE_TIER").unwrap_or_else(|_| "default".into());
        let mut input = vec![json!({"type": "text", "text": text})];
        if let Some(data) = picture {
            input.push(json!({"type": "image", "url": format!("data:image/png;base64,{data}")}));
        }
        let params = json!({
            "threadId": self.id,
            "model": self.model,
            "effort": effort,
            "summary": "none",
            "serviceTierForTurn": tier,
            "input": input,
        });
        let id = shared.next.fetch_add(1, Ordering::SeqCst) + 1;
        let request = json!({"id": id, "method": "turn/start", "params": params});
        let rx = {
            let mut threads = lock(&shared.threads);
            let t = threads.get_mut(&self.id).ok_or("That conversation has ended.")?;
            if t.turn.running() {
                return Err("The last reply is still arriving.".into());
            }
            let (turn, rx) = Turn::begin();
            t.turn = turn;
            t.turn_id.clear();
            t.requests = 0;
            t.asked = request.clone();
            rx
        };
        let (tx, answer) = channel();
        lock(&shared.calls).insert(id, tx);
        let sent = self.server.proc.write(&request);
        // The reply carries the turn's id, which an interrupt needs.
        let reply = sent.ok().and_then(|()| answer.recv_timeout(BOOT_TIMEOUT).ok());
        let mut threads = lock(&shared.threads);
        let t = threads.get_mut(&self.id).ok_or("That conversation has ended.")?;
        match reply {
            Some(Ok(v)) => {
                let turn_id = v["turn"]["id"].as_str().unwrap_or_default();
                if !t.dead.contains(turn_id) {
                    t.turn_id = turn_id.into();
                }
                Ok(rx)
            }
            Some(Err(why)) => {
                t.turn.cancel();
                Err(plain(WHO, &why, *lock(&shared.resets)))
            }
            None => {
                t.turn.cancel();
                Err(plain(WHO, "it stopped unexpectedly", None))
            }
        }
    }

    fn reasoning(&self) -> u64 {
        lock(&self.server.shared.threads).get(&self.id).map_or(0, |t| t.turn.reasoning)
    }

    fn interrupt(&mut self) {
        let turn_id = {
            let mut threads = lock(&self.server.shared.threads);
            let Some(t) = threads.get_mut(&self.id) else { return };
            if !t.turn.running() {
                return;
            }
            t.turn.cancel();
            let id = std::mem::take(&mut t.turn_id);
            t.dead.insert(id.clone());
            id
        };
        let id = self.server.shared.next.fetch_add(1, Ordering::SeqCst) + 1;
        let params = json!({"threadId": self.id, "turnId": turn_id});
        let _ = self.server.proc.write(&json!({"id": id, "method": "turn/interrupt", "params": params}));
    }
}

impl Drop for Chat {
    fn drop(&mut self) {
        self.interrupt();
        lock(&self.server.shared.threads).remove(&self.id);
        let id = self.server.shared.next.fetch_add(1, Ordering::SeqCst) + 1;
        let _ = self.server.proc.write(&json!({"id": id, "method": "thread/unsubscribe", "params": {"threadId": self.id}}));
    }
}

pub fn models() -> Result<Vec<Model>, String> {
    Server::start(None)?.models()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shared_with_turn() -> (Shared, Receiver<Event>) {
        let shared = Shared::default();
        let (turn, rx) = Turn::begin();
        lock(&shared.threads).insert("t1".into(), Thread { turn, ..Thread::default() });
        *lock(&shared.lowest) = "low".into();
        (shared, rx)
    }

    fn feed(shared: &Shared, line: &str) -> Vec<Value> {
        let written = Mutex::new(Vec::new());
        take(shared, &serde_json::from_str(line).unwrap(), &|v| lock(&written).push(v));
        written.into_inner().unwrap()
    }

    #[test]
    fn reads_a_recorded_turn() {
        let (shared, rx) = shared_with_turn();
        for line in [
            r#"{"method":"turn/started","params":{"threadId":"t1","turn":{"id":"u1","status":"inProgress"}}}"#,
            r#"{"method":"item/agentMessage/delta","params":{"threadId":"t1","turnId":"u1","itemId":"a","delta":"click 5\n"}}"#,
            r#"{"method":"item/agentMessage/delta","params":{"threadId":"t1","turnId":"u1","itemId":"b","delta":"click 5"}}"#,
            r#"{"method":"thread/tokenUsage/updated","params":{"threadId":"t1","turnId":"u1","tokenUsage":{"last":{"inputTokens":334,"outputTokens":21,"reasoningOutputTokens":0}}}}"#,
            r#"{"method":"turn/completed","params":{"threadId":"t1","turn":{"id":"u1","status":"completed","error":null}}}"#,
        ] {
            feed(&shared, line);
        }
        assert!(matches!(
            rx.try_iter().collect::<Vec<_>>().as_slice(),
            [Event::Delta(s, _), Event::Done { input_tokens: 334, output_tokens: 21 }] if s == "click 5\n"
        ));
    }

    #[test]
    fn a_refused_effort_is_asked_again() {
        let (shared, rx) = shared_with_turn();
        lock(&shared.threads).get_mut("t1").unwrap().asked = json!({"id": 1, "params": {"effort": "none"}});
        let sent = feed(
            &shared,
            r#"{"method":"error","params":{"threadId":"t1","turnId":"u1","willRetry":false,"error":{"message":"Unsupported value: 'none' (param reasoning.effort)","codexErrorInfo":"other"}}}"#,
        );
        assert_eq!(sent[0]["params"]["effort"], "low");
        assert!(rx.try_recv().is_err());
    }

    #[test]
    fn a_usage_limit_is_said_plainly() {
        let (shared, rx) = shared_with_turn();
        feed(
            &shared,
            r#"{"method":"turn/completed","params":{"threadId":"t1","turn":{"id":"u1","status":"failed","error":{"message":"You've hit your usage limit.","codexErrorInfo":"usageLimitExceeded"}}}}"#,
        );
        assert!(matches!(rx.try_recv(), Ok(Event::Error(e)) if e.starts_with("Codex has reached its usage limit")));
    }

    #[test]
    fn a_turn_that_goes_round_is_stopped() {
        let (shared, rx) = shared_with_turn();
        feed(&shared, r#"{"method":"item/agentMessage/delta","params":{"threadId":"t1","turnId":"u1","itemId":"a","delta":"click 5"}}"#);
        let usage = r#"{"method":"thread/tokenUsage/updated","params":{"threadId":"t1","turnId":"u1","tokenUsage":{"last":{"inputTokens":10,"outputTokens":2}}}}"#;
        assert!(feed(&shared, usage).is_empty());
        assert!(feed(&shared, usage).is_empty());
        assert_eq!(feed(&shared, usage)[0]["method"], "turn/interrupt");
        assert_eq!(rx.try_iter().last(), Some(Event::Done { input_tokens: 30, output_tokens: 6 }));
    }

    #[test]
    fn approvals_are_refused() {
        let (shared, _rx) = shared_with_turn();
        let sent = feed(&shared, r#"{"id":7,"method":"item/commandExecution/requestApproval","params":{"threadId":"t1"}}"#);
        assert_eq!(sent[0]["id"], 7);
        assert!(sent[0]["error"].is_object());
    }

    #[test]
    fn lists_models_and_marks_the_small_one() {
        let list = [
            json!({"model":"gpt-6.3-astra","displayName":"GPT-6.3-Astra","hidden":false,"supportedReasoningEfforts":[{"reasoningEffort":"low"}]}),
            json!({"model":"gpt-6-luna","displayName":"GPT-6-Luna","hidden":false,"supportedReasoningEfforts":[]}),
        ];
        let models = models_of(&list);
        assert_eq!(models[1].name, "GPT-6 Luna");
        assert!(models[1].fastest && !models[0].fastest);
        // No small model: none is marked.
        assert!(!models_of(&list[..1])[0].fastest);
    }

    #[test]
    fn switches_every_live_feature_off() {
        let config = thread_config("apps   stable   true\nold   removed   true\nmemories stable false\n");
        assert_eq!(config["features.apps"], false);
        assert!(config.get("features.old").is_none() && config.get("features.memories").is_none());
    }
}
