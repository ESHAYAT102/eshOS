//! Claude Code: one `claude -p` process per conversation, fed JSON lines. A
//! conversation cannot be cleared in place, so a second process is kept booted.

use crate::common::{BOOT_TIMEOUT, Proc, Spare, Turn, Who, command, is_small, lock, plain, private_dir, version, which};
use crate::{Backend, Event, Model, Options, Provider, Session};
use serde_json::{Value, json};
use std::io::{BufRead, BufReader};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex, Weak};

const WHO: Who = Who { name: "Claude Code", sign_in: "claude" };
/// What the picker calls its small model. The list is checked for it.
const SMALL: &str = "haiku";

/// Keeps Claude Code from adding anything of its own to a request, and from
/// making requests of its own.
const QUIET: &[(&str, &str)] = &[
    ("CLAUDE_CODE_DISABLE_TERMINAL_TITLE", "1"),
    ("CLAUDE_CODE_DISABLE_CURRENT_DATE", "1"),
    ("CLAUDE_CODE_DISABLE_ENVIRONMENT_INFO", "1"),
    ("CLAUDE_CODE_DISABLE_ATTACHMENTS", "1"),
    ("CLAUDE_CODE_DISABLE_CLAUDE_MDS", "1"),
    ("CLAUDE_CODE_DISABLE_AUTO_MEMORY", "1"),
    ("CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC", "1"),
    ("CLAUDE_CODE_ATTRIBUTION_HEADER", "0"),
    ("CLAUDE_CODE_MAX_RETRIES", "2"),
    ("DISABLE_UPDATES", "1"),
];

pub fn detect() -> Provider {
    let mut p = Provider { id: "claude".into(), name: WHO.name.into(), installed: false, signed_in: false, detail: String::new() };
    if which("claude").is_none() {
        p.detail = "Not installed".into();
        return p;
    }
    p.installed = true;
    let status = command("claude")
        .args(["auth", "status"])
        .output()
        .ok()
        .and_then(|o| serde_json::from_slice::<Value>(&o.stdout).ok())
        .unwrap_or_default();
    p.signed_in = status["loggedIn"].as_bool() == Some(true);
    p.detail = if p.signed_in {
        match status["subscriptionType"].as_str() {
            Some(plan) => format!("Signed in ({plan} plan)"),
            None => "Signed in".into(),
        }
    } else {
        "Run claude to sign in".into()
    };
    p
}

/// What one line of Claude Code's output means to us.
#[derive(Debug, PartialEq)]
enum Line {
    Ready(Vec<Model>),
    Delta(String),
    /// The turn ended. `text` is the whole reply, for when nothing streamed.
    Done { text: String, input: u64, output: u64, thought: u64 },
    Thought(u64),
    Failed(String),
    LimitResets(u64),
    Other,
}

fn parse(v: &Value) -> Line {
    match v["type"].as_str() {
        Some("control_response") => match v["response"]["response"]["models"].as_array() {
            Some(list) => Line::Ready(models_of(list)),
            None => Line::Other,
        },
        Some("stream_event") if v["parent_tool_use_id"].is_null() => {
            let event = &v["event"];
            match event["delta"]["type"].as_str() {
                Some("text_delta") => Line::Delta(event["delta"]["text"].as_str().unwrap_or_default().into()),
                Some("thinking_delta") => Line::Thought(event["delta"]["estimated_tokens"].as_u64().unwrap_or(1).max(1)),
                _ => Line::Other,
            }
        }
        Some("rate_limit_event") => {
            let info = &v["rate_limit_info"];
            match info["resetsAt"].as_u64() {
                Some(t) if info["status"] == "rejected" => Line::LimitResets(t),
                _ => Line::Other,
            }
        }
        Some("result") => {
            let text = v["result"].as_str().unwrap_or_default();
            if v["is_error"].as_bool() == Some(true) || v["subtype"].as_str().is_some_and(|s| s != "success") {
                let why = if text.is_empty() { v["subtype"].as_str().unwrap_or_default() } else { text };
                return Line::Failed(why.into());
            }
            let u = &v["usage"];
            let n = |k: &str| u[k].as_u64().unwrap_or(0);
            Line::Done {
                text: text.into(),
                input: n("input_tokens") + n("cache_creation_input_tokens") + n("cache_read_input_tokens"),
                output: n("output_tokens"),
                thought: u["output_tokens_details"]["thinking_tokens"].as_u64().unwrap_or(0),
            }
        }
        _ => Line::Other,
    }
}

/// "Sonnet 5.6". The picker may leave the version out, so take it from the id.
fn name_of(m: &Value, id: &str) -> String {
    let shown = m["displayName"].as_str().unwrap_or(id);
    if shown.bytes().any(|b| b.is_ascii_digit()) {
        return format!("Claude {shown}");
    }
    let resolved = m["resolvedModel"].as_str().and_then(|r| r.strip_prefix("claude-"));
    let version: Vec<_> = resolved
        .into_iter()
        .flat_map(|r| r.split('-').skip(1))
        .take_while(|p| p.len() < 3 && p.parse::<u32>().is_ok())
        .collect();
    if version.is_empty() { format!("Claude {shown}") } else { format!("Claude {shown} {}", version.join(".")) }
}

/// The CLI's own picker: without "default" (a second name for another entry) and
/// without the older models it folds away, except the small fast one.
fn models_of(list: &[Value]) -> Vec<Model> {
    let mut models: Vec<Model> = list
        .iter()
        .filter_map(|m| {
            let id = m["value"].as_str()?;
            if id == "default" || (m["overflow"].as_bool() == Some(true) && !id.starts_with("claude-haiku")) {
                return None;
            }
            let efforts = m["supportedEffortLevels"].as_array().into_iter().flatten().filter_map(Value::as_str);
            Some(Model {
                id: id.into(),
                name: name_of(m, id),
                efforts: efforts.map(String::from).collect(),
                fastest: false,
            })
        })
        .collect();
    mark_small(&mut models);
    models
}

/// The newest Haiku. Nothing is marked when the picker offers none.
fn mark_small(models: &mut [Model]) {
    let newest = models.iter_mut().filter(|m| is_small(&m.id)).max_by_key(|m| version(&m.name));
    if let Some(m) = newest {
        m.fastest = true;
    }
}

#[derive(Default)]
struct State {
    turn: Turn,
    /// Interrupted turns whose end has not arrived yet.
    stale: u32,
    resets: Option<u64>,
}

impl State {
    fn take(&mut self, line: Line) {
        if let Line::LimitResets(t) = line {
            self.resets = Some(t);
            return;
        }
        if self.stale > 0 {
            if matches!(line, Line::Done { .. } | Line::Failed(_)) {
                self.stale -= 1;
            }
            return;
        }
        match line {
            Line::Delta(text) => self.turn.delta("", &text),
            Line::Thought(n) => self.turn.reasoning += n,
            Line::Done { text, input, output, thought } => {
                self.turn.reasoning = self.turn.reasoning.max(thought);
                if !self.turn.spoke && !text.is_empty() {
                    self.turn.delta("", &text);
                }
                (self.turn.input, self.turn.output) = (input, output);
                self.turn.done();
            }
            Line::Failed(why) => self.turn.fail(plain(WHO, &why, self.resets)),
            _ => {}
        }
    }
}

/// One booted process, which is one conversation.
struct Chat {
    proc: Arc<Proc>,
    state: Arc<Mutex<State>>,
    models: Vec<Model>,
}

/// Every process still around, so that dropping `Warm` ends them all.
type Live = Arc<Mutex<Vec<Weak<Proc>>>>;

fn boot(opts: &Options, live: &Live) -> Result<Chat, String> {
    let model = if opts.model.is_empty() { SMALL } else { &opts.model };
    let effort = if opts.effort.is_empty() { "low" } else { &opts.effort };
    let mut cmd = command("claude");
    cmd.args(["-p", "--input-format", "stream-json", "--output-format", "stream-json"])
        .args(["--include-partial-messages", "--verbose", "--setting-sources", "", "--strict-mcp-config"])
        .args(["--tools", "", "--disable-slash-commands", "--no-session-persistence", "--no-chrome"])
        .args(["--system-prompt", &opts.system, "--model", model, "--effort", effort])
        .envs(QUIET.iter().copied())
        .current_dir(private_dir("claude")?);
    if opts.effort.is_empty() {
        // Off where the model allows it; `low` above is what the rest take.
        cmd.env("MAX_THINKING_TOKENS", "0").args(["--thinking", "disabled"]);
    }
    let (proc, out) = Proc::spawn(cmd)?;
    {
        let mut live = lock(live);
        live.retain(|p| p.strong_count() > 0);
        live.push(Arc::downgrade(&proc));
    }
    let state = Arc::new(Mutex::new(State::default()));
    let (ready_tx, ready) = channel();
    read(out, state.clone(), Arc::downgrade(&proc), ready_tx);
    proc.write(&json!({"type": "control_request", "request_id": "init", "request": {"subtype": "initialize"}}))?;
    match ready.recv_timeout(BOOT_TIMEOUT) {
        Ok(models) => Ok(Chat { proc, state, models }),
        Err(_) => {
            let why = proc.complaint();
            Err(plain(WHO, if why.is_empty() { "it did not start" } else { &why }, None))
        }
    }
}

fn read(out: std::process::ChildStdout, state: Arc<Mutex<State>>, proc: Weak<Proc>, ready: Sender<Vec<Model>>) {
    std::thread::spawn(move || {
        let mut ready = Some(ready);
        for line in BufReader::new(out).lines().map_while(Result::ok) {
            let Ok(v) = serde_json::from_str::<Value>(&line) else { continue };
            match parse(&v) {
                Line::Ready(models) => {
                    if let Some(tx) = ready.take() {
                        let _ = tx.send(models);
                    }
                }
                other => lock(&state).take(other),
            }
        }
        // It is gone; say why to whoever is waiting.
        std::thread::sleep(std::time::Duration::from_millis(50));
        let why = proc.upgrade().map(|p| p.complaint()).unwrap_or_default();
        let mut state = lock(&state);
        let resets = state.resets;
        state.turn.fail(plain(WHO, if why.is_empty() { "it stopped unexpectedly" } else { &why }, resets));
    });
}

pub struct Claude {
    spare: Spare<Chat>,
    live: Live,
}

impl Claude {
    pub fn start(mut opts: Options) -> Result<Claude, String> {
        let live = Live::default();
        let mut first = boot(&opts, &live)?;
        if opts.model.is_empty() {
            let small = first.models.iter().find(|m| m.fastest);
            let id = small.ok_or("Claude Code offers no small model. Pick a model in Pilot's settings.")?.id.clone();
            if id != SMALL {
                opts.model = id;
                first = boot(&opts, &live)?;
            }
        }
        let again = live.clone();
        Ok(Claude { spare: Spare::new(first, move || boot(&opts, &again)), live })
    }
}

impl Backend for Claude {
    fn session(&self) -> Result<Box<dyn Session>, String> {
        Ok(Box::new(self.spare.take(|c| c.proc.alive())?))
    }

    fn alive(&self) -> bool {
        lock(&self.live).iter().filter_map(Weak::upgrade).any(|p| p.alive())
    }

    fn pids(&self) -> Vec<u32> {
        lock(&self.live).iter().filter_map(Weak::upgrade).filter(|p| p.alive()).map(|p| p.pid).collect()
    }
}

impl Drop for Claude {
    fn drop(&mut self) {
        self.spare.close();
        for p in lock(&self.live).iter().filter_map(Weak::upgrade) {
            p.kill();
        }
    }
}

impl Session for Chat {
    fn send(&mut self, text: &str, picture: Option<&str>) -> Result<Receiver<Event>, String> {
        let rx = {
            let mut state = lock(&self.state);
            if state.turn.running() {
                return Err("The last reply is still arriving.".into());
            }
            let (turn, rx) = Turn::begin();
            state.turn = turn;
            rx
        };
        let content = match picture {
            Some(data) => json!([
                {"type": "image", "source": {"type": "base64", "media_type": "image/png", "data": data}},
                {"type": "text", "text": text},
            ]),
            None => json!(text),
        };
        let message = json!({"type": "user", "message": {"role": "user", "content": content}});
        if self.proc.write(&message).is_err() {
            lock(&self.state).turn.cancel();
            return Err(plain(WHO, "it stopped unexpectedly", None));
        }
        Ok(rx)
    }

    fn reasoning(&self) -> u64 {
        lock(&self.state).turn.reasoning
    }

    fn interrupt(&mut self) {
        let mut state = lock(&self.state);
        if !state.turn.running() {
            return;
        }
        state.turn.cancel();
        state.stale += 1;
        let _ = self
            .proc
            .write(&json!({"type": "control_request", "request_id": "stop", "request": {"subtype": "interrupt"}}));
    }
}

pub fn models() -> Result<Vec<Model>, String> {
    let opts = Options { provider: "claude".into(), model: String::new(), effort: String::new(), system: ".".into() };
    Ok(boot(&opts, &Live::default())?.models)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(s: &str) -> Line {
        parse(&serde_json::from_str(s).unwrap())
    }

    #[test]
    fn reads_recorded_lines() {
        assert_eq!(
            line(r#"{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"click "}},"session_id":"s","parent_tool_use_id":null}"#),
            Line::Delta("click ".into())
        );
        assert_eq!(
            line(r#"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"","estimated_tokens":50}},"parent_tool_use_id":null}"#),
            Line::Thought(50)
        );
        assert_eq!(
            line(r#"{"type":"result","subtype":"success","is_error":false,"result":"click 5","usage":{"input_tokens":2,"cache_creation_input_tokens":155,"cache_read_input_tokens":650,"output_tokens":15}}"#),
            Line::Done { text: "click 5".into(), input: 807, output: 15, thought: 0 }
        );
        assert_eq!(
            line(r#"{"type":"result","subtype":"success","is_error":true,"result":"Not logged in · Please run /login","usage":{}}"#),
            Line::Failed("Not logged in · Please run /login".into())
        );
        assert_eq!(
            line(r#"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","resetsAt":1798337400}}"#),
            Line::Other
        );
    }

    #[test]
    fn lists_the_picker() {
        let Line::Ready(models) = line(
            r#"{"type":"control_response","response":{"subtype":"success","request_id":"init","response":{"models":[
            {"value":"default","displayName":"Default (recommended)"},
            {"value":"sonnet","displayName":"Sonnet","resolvedModel":"claude-sonnet-5-6","supportedEffortLevels":["low","high"]},
            {"value":"claude-sonnet-5","displayName":"Sonnet 5","overflow":true},
            {"value":"claude-haiku-4-5-20251001","displayName":"Haiku 4.5","overflow":true}]}}}"#,
        ) else {
            panic!("no models");
        };
        assert_eq!(models.iter().map(|m| m.id.as_str()).collect::<Vec<_>>(), ["sonnet", "claude-haiku-4-5-20251001"]);
        assert_eq!(models[0].name, "Claude Sonnet 5.6");
        assert!(!models[0].fastest && models[1].fastest);
    }

    #[test]
    fn an_interrupted_reply_never_reaches_the_next_turn() {
        let mut state = State { stale: 1, ..State::default() };
        let (turn, rx) = Turn::begin();
        state.turn = turn;
        state.take(Line::Delta("old".into()));
        state.take(Line::Failed("aborted".into()));
        state.take(Line::Delta("new".into()));
        assert!(matches!(rx.try_recv().unwrap(), Event::Delta(s, _) if s == "new"));
        assert!(rx.try_recv().is_err());
    }
}
