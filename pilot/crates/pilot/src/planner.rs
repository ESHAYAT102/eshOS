//! The island's own path: a request goes to the signed-in agent's fastest model,
//! and each line it writes runs as soon as it is complete.
use crate::engine::{Engine, Fail, ISLAND_LETS_GO, Ran, Session};
use crate::history::Turn as Said;
use crate::ui::Phase;
use crate::{instant, log, prompt, reply};
use pilot_providers::{Event, Options, Task, Warm};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

/// Replies to one request before giving up.
const TURNS: usize = 16;
/// A model that writes nothing for this long is not going to.
const PATIENCE: Duration = Duration::from_secs(45);

/// Warm browser tasks: Codex and Claude both passed the action checks, with
/// lower latency for Codex. OpenCode missed four of twenty checks.
const FASTEST: [&str; 3] = ["codex", "claude", "opencode"];

/// How long an agent that ran out of quota or signed out is left alone.
const LEFT_ALONE: Duration = Duration::from_secs(30 * 60);

#[derive(Default)]
pub struct Planner {
    warm: Mutex<Option<Ready>>,
    /// Raised to cut the model off; replaced at each request.
    halt: Mutex<Arc<AtomicBool>>,
    ahead: Mutex<Option<Ahead>>,
    used: Mutex<Option<Instant>>,
    /// The lines of the last request done without a model, for "a bit more".
    last: Mutex<Vec<String>>,
    turn: AtomicU64,
    /// Agents that cannot answer: id, why, since when.
    out: Mutex<Vec<(String, String, Instant)>>,
    /// To tell with the next answer: another agent than the chosen one gave it.
    instead: Mutex<Option<String>>,
}

#[derive(Clone)]
struct Ready {
    warm: Arc<Warm>,
    id: String,
    /// Set for a stand-in: when to try the chosen agent again.
    until: Option<Instant>,
}

/// A turn begun on words that are probably the whole request.
struct Ahead {
    text: String,
    task: Task,
    replies: Receiver<Event>,
    screen: pilot_desktop::Screen,
}

impl Planner {
    /// Lets the processes go: the settings changed, or they were idle for long.
    pub fn forget(&self) {
        self.interrupt();
        *self.ahead.lock().unwrap() = None;
        *self.warm.lock().unwrap() = None;
    }

    pub fn interrupt(&self) {
        self.halt.lock().unwrap().store(true, Ordering::SeqCst);
        self.drop_ahead();
    }

    pub fn drop_ahead(&self) {
        // One still being started must not turn up later.
        self.turn.fetch_add(1, Ordering::SeqCst);
        if let Some(mut ahead) = self.ahead.lock().unwrap().take() {
            ahead.task.interrupt();
        }
    }

    pub fn tidy(&self, minutes: u64) {
        let idle = self.used.lock().unwrap().is_some_and(|t| t.elapsed() > Duration::from_secs(minutes.saturating_mul(60)));
        if idle {
            *self.used.lock().unwrap() = None;
            self.forget();
        }
    }

    /// The provider's process, started when it is not running yet.
    fn ready(&self, engine: &Engine) -> Result<Ready, String> {
        *self.used.lock().unwrap() = Some(Instant::now());
        let mut slot = self.warm.lock().unwrap();
        if let Some(ready) = &*slot
            && ready.warm.alive()
            && ready.until.is_none_or(|t| Instant::now() < t)
        {
            return Ok(ready.clone());
        }
        *slot = None;
        let config = engine.config();
        let auto = config.provider.is_empty() || config.provider == "auto";
        let mut trouble: Vec<String> = Vec::new();
        for id in candidates(&config.provider) {
            if let Some(why) = self.why_out(id) {
                trouble.push(why);
                continue;
            }
            let provider = match choose(id) {
                Ok(provider) => provider,
                Err(why) => {
                    // In Automatic, one that is not set up is simply not used.
                    if !auto && id == config.provider {
                        trouble.push(why);
                    }
                    continue;
                }
            };
            // The model and effort settings belong to the chosen agent. An
            // empty model is the provider's small, fast one, never a large one.
            let own = trouble.is_empty();
            let started = Warm::start(Options {
                provider: provider.id.clone(),
                model: if own { config.model.clone() } else { String::new() },
                effort: if own { config.effort.clone() } else { String::new() },
                system: prompt::system(),
            });
            let warm = match started {
                Ok(warm) => warm,
                Err(why) => {
                    if unavailable(&why) {
                        self.mark_out(&provider.id, &why);
                    }
                    trouble.push(why);
                    continue;
                }
            };
            *self.instead.lock().unwrap() = trouble.first().map(|why| stand_in(why, &provider.name));
            let until = (!own).then(|| Instant::now() + LEFT_ALONE);
            let ready = Ready { warm: Arc::new(warm), id: provider.id.clone(), until };
            *slot = Some(ready.clone());
            engine.board.update(|ui| {
                ui.provider = provider.name.clone();
                ui.model = if own { config.model.clone() } else { String::new() };
            });
            return Ok(ready);
        }
        Err(match trouble.is_empty() {
            true => "No agent is signed in. Sign in to Claude Code, Codex or OpenCode first.".into(),
            false => format!("{} No other signed-in agent could answer.", trouble.join(" ")),
        })
    }

    fn mark_out(&self, id: &str, why: &str) {
        let mut out = self.out.lock().unwrap();
        out.retain(|o| o.0 != id);
        out.push((id.into(), why.into(), Instant::now()));
    }

    fn why_out(&self, id: &str) -> Option<String> {
        let mut out = self.out.lock().unwrap();
        out.retain(|o| o.2.elapsed() < LEFT_ALONE);
        out.iter().find(|o| o.0 == id).map(|o| o.1.clone())
    }

    /// The settings changed: the person may have sorted an account out.
    pub fn retry_all(&self) {
        self.out.lock().unwrap().clear();
        *self.instead.lock().unwrap() = None;
    }

    /// The agent in use cannot answer any more. True when there was one to drop.
    fn give_up_on_current(&self, why: &str) -> bool {
        self.drop_ahead();
        let Some(ready) = self.warm.lock().unwrap().take() else { return false };
        self.mark_out(&ready.id, why);
        true
    }

    /// While the person is still talking: the process, and a first reading.
    pub fn prepare(engine: &Arc<Engine>) {
        let engine = engine.clone();
        std::thread::spawn(move || {
            let _ = engine.desk().map(|d| d.desktop.read(&Default::default()).is_ok());
            if let Err(error) = engine.planner.ready(&engine) {
                eprintln!("The agent is not ready: {error}");
            }
        });
    }

    /// Starts the model on words that are probably final. Nothing runs until they are.
    pub fn think_ahead(engine: &Arc<Engine>, text: &str) {
        let (engine, text) = (engine.clone(), text.to_string());
        let turn = engine.planner.turn.fetch_add(1, Ordering::SeqCst) + 1;
        std::thread::spawn(move || {
            let begin = || -> Result<Option<Ahead>, String> {
                let desk = engine.desk()?;
                let screen = desk.desktop.read(&Default::default())?;
                let around = Around { screen: &screen, last: engine.planner.last.lock().unwrap().clone() };
                if instant::lines(&text, &around).is_some() {
                    return Ok(None);
                }
                let mut task = engine.planner.ready(&engine)?.warm.task()?;
                let replies = task.send(&engine.history.with_context(prompt::first(&text, &screen.render(), screen.blind)))?;
                Ok(Some(Ahead { text: text.clone(), task, replies, screen }))
            };
            if let Ok(Some(mut ahead)) = begin() {
                let mut slot = engine.planner.ahead.lock().unwrap();
                if engine.planner.turn.load(Ordering::SeqCst) == turn {
                    *slot = Some(ahead);
                } else {
                    ahead.task.interrupt();
                }
            }
        });
    }

    /// Does what was asked, showing it in the island. Returns the answer.
    pub fn ask(engine: &Arc<Engine>, request: &str) -> Result<String, String> {
        Self::run(engine, request, None)
    }

    pub fn run(engine: &Arc<Engine>, request: &str, opening: Option<u64>) -> Result<String, String> {
        let begun = Instant::now();
        let request = request.trim();
        let version = engine.history.version();
        let reset = crate::ears::is_reset(request);
        engine.planner.turn.fetch_add(1, Ordering::SeqCst);
        let halt = Arc::new(AtomicBool::new(false));
        let mut current = engine.planner.halt.lock().unwrap();
        if !engine.board.update(|ui| {
            if opening.is_some_and(|id| !engine.ears.current(id) || ui.phase != Phase::Input) { return false; }
            ui.next_turn();
            ui.phase = Phase::Thinking;
            ui.request = request.to_string();
            true
        }) { return Err("Stopped.".into()); }
        *current = halt.clone();
        drop(current);
        // Keep listening while it works.
        crate::ears::ensure(engine);
        let mut outcome = "failed";
        let (mut did, mut private, mut asked_model) = (Vec::new(), false, false);
        let (mut apps, mut elements) = (Vec::new(), Vec::new());
        let out = engine.drive("", |session| {
            if halt.load(Ordering::SeqCst) { return Err(Fail::Stopped); }
            if reset {
                engine.planner.drop_ahead();
                return engine.history.clear().map(|_| "New chat started.".into()).map_err(Fail::Error);
            }
            let mut tries = 0;
            let out = loop {
                let out = work(engine, session, request, &halt, begun, &mut asked_model);
                let Err(Fail::Error(why)) = &out else { break out };
                tries += 1;
                // Once something was done, starting over could do it twice.
                if !unavailable(why)
                    || !engine.planner.give_up_on_current(why)
                    || !session.did.is_empty()
                    || halt.load(Ordering::SeqCst)
                    || tries > FASTEST.len()
                {
                    break out;
                }
            };
            did = std::mem::take(&mut session.did);
            private = session.private;
            elements = session.screen.elements.iter().chain(&session.screen.beyond).map(|e| (e.id, e.name.clone())).collect();
            apps = session
                .screen
                .windows
                .iter()
                .map(|w| (w.class.clone(), pilot_act::app_name(&w.class)))
                .collect();
            outcome = match &out {
                Ok(_) => "ok",
                Err(Fail::Declined(_)) => "the person declined; do not retry",
                Err(Fail::Stopped) => "stopped by the person",
                Err(Fail::Error(_)) => "failed",
            };
            log::request(begun.elapsed(), out.is_ok());
            out
        });
        let stopped = halt.load(Ordering::SeqCst) || outcome == "stopped by the person";
        if !reset && (!stopped || !did.is_empty()) {
            let answered = match &out {
                Ok(Ok(answer)) => answer.as_str(),
                _ => "",
            };
            let turn = Said::new(request, &did, answered, outcome, private);
            if let Err(e) = engine.history.record(version, turn) {
                eprintln!("Cannot save Pilot history: {e}");
            }
        }
        let out = match out {
            Ok(Ok(answer)) => Ok(answer),
            Ok(Err(Fail::Stopped)) => return Err("Stopped.".into()),
            Ok(Err(Fail::Declined(_))) => Ok("Left it as it was.".into()),
            Ok(Err(Fail::Error(error))) | Err(error) => Err(error),
        };
        // Short and in rows, whatever the model wrote; typed, spoken or asked
        // on the command line.
        let acted = !did.is_empty() && !reply::question(request);
        let out = out.map(|a| reply::tidy(&a, acted, &apps, &elements));
        // Say so when another agent than the chosen one answered.
        let note = asked_model.then(|| engine.planner.instead.lock().unwrap().take()).flatten();
        let out = match note {
            Some(note) => out.map(|a| format!("{a}\n{note}")).map_err(|e| format!("{e}\n{note}")),
            None => out,
        };
        let resume = engine.board.update(|ui| {
            if halt.load(Ordering::SeqCst) { return false; }
            ui.phase = if out.is_ok() { Phase::Done } else { Phase::Error };
            ui.answer = out.clone().unwrap_or_default();
            ui.error = out.clone().err().unwrap_or_default();
            ui.step = String::new();
            ui.target = None;
            ui.elapsed_ms = begun.elapsed().as_millis() as u64;
            ui.continuous
        });
        if resume {
            let next = engine.board.update(|ui| (!ui.queued.is_empty()).then(|| ui.queued.remove(0)));
            match next {
                Some(next) => Self::then(engine, next, halt),
                None => crate::ears::resume(engine, 1500),
            }
        }
        out
    }
}

impl Planner {
    /// Runs what was queued, once the last answer has been seen.
    fn then(engine: &Arc<Engine>, request: String, after: Arc<AtomicBool>) {
        let engine = engine.clone();
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(1500));
            let ui = engine.board.get();
            if after.load(Ordering::SeqCst) || !ui.continuous {
                return;
            }
            // Something newer was said meanwhile: this one stays in line.
            if matches!(ui.phase, Phase::Thinking | Phase::Acting | Phase::Confirm) {
                engine.board.update(|ui| ui.queued.insert(0, request));
                return;
            }
            let _ = Self::run(&engine, &request, None);
        });
    }
}

/// Who may answer, the chosen one first.
fn candidates(wanted: &str) -> Vec<&str> {
    let mut all: Vec<&str> = FASTEST.to_vec();
    if !wanted.is_empty() && wanted != "auto" {
        all.retain(|id| *id != wanted);
        all.insert(0, wanted);
    }
    all
}

/// Out of quota or signed out: another agent may still do it.
fn unavailable(why: &str) -> bool {
    why.contains("has reached its usage limit") || why.contains("is signed out")
}

fn stand_in(why: &str, used: &str) -> String {
    let why = why.split(". ").next().unwrap_or(why).trim_end_matches('.');
    format!("{why}, so I used {used}")
}

/// The wanted provider if it can be used, or the fastest that can.
pub fn choose(wanted: &str) -> Result<pilot_providers::Provider, String> {
    if wanted != "auto" && !wanted.is_empty() {
        let found = pilot_providers::detect_one(wanted).ok_or_else(|| format!("{wanted} is not known."))?;
        return match (found.installed, found.signed_in) {
            (true, true) => Ok(found),
            (false, _) => Err(format!("{} is not installed.", found.name)),
            _ => Err(format!("{} is signed out. {}", found.name, found.detail)),
        };
    }
    FASTEST
        .iter()
        .filter_map(|id| pilot_providers::detect_one(id))
        .find(|p| p.installed && p.signed_in)
        .ok_or_else(|| "No agent is signed in. Sign in to Claude Code, Codex or OpenCode first.".into())
}

pub struct Around<'a> {
    pub screen: &'a pilot_desktop::Screen,
    pub last: Vec<String>,
}

impl instant::Around for Around<'_> {
    fn app(&self, name: &str) -> Option<String> {
        pilot_act::heard(name).map(|app| app.name)
    }
    fn window(&self, name: &str) -> bool {
        let name = name.to_lowercase();
        let app = pilot_act::heard(&name).map(|a| a.name);
        self.screen.windows.iter().any(|w| {
            w.class.to_lowercase().contains(&name)
                || w.title.to_lowercase() == name
                || app.as_ref().is_some_and(|a| pilot_act::app_name(&w.class) == *a)
        })
    }
    fn last(&self) -> Vec<String> {
        self.last.clone()
    }
    fn element(&self, name: &str) -> Option<u32> {
        let mut same = self.screen.elements.iter().filter(|e| e.id != 0 && e.name.trim().eq_ignore_ascii_case(name));
        let first = same.next()?;
        same.next().is_none().then_some(first.id)
    }
    fn browser(&self) -> bool {
        let class = self.screen.window.as_ref().map(|w| w.class.to_lowercase()).unwrap_or_default();
        ["zen", "firefox", "chrom", "brave", "librewolf", "vivaldi", "edge", "opera", "helium"]
            .iter()
            .any(|b| class.contains(b))
    }
}

/// What one reply led to.
enum Turn {
    Finished(String),
    Question(String),
    /// The model needs to see the screen; with notes on how its lines went.
    More(String),
}

fn work(engine: &Arc<Engine>, session: &mut Session, request: &str, halt: &AtomicBool, begun: Instant, asked_model: &mut bool) -> Result<String, Fail> {
    let fail = Fail::Error;
    let ahead = engine.planner.ahead.lock().unwrap().take();
    let (mut task, mut replies) = match ahead {
        Some(ahead) if same(&ahead.text, request) => {
            *asked_model = true;
            session.screen = ahead.screen;
            (ahead.task, ahead.replies)
        }
        ahead => {
            if let Some(mut ahead) = ahead {
                ahead.task.interrupt();
            }
            session.read().map_err(fail)?;
            let last = engine.planner.last.lock().unwrap().clone();
            if let Some(lines) = instant::lines(request, &Around { screen: &session.screen, last }) {
                log::trace("instant", &lines.join(" ; "));
                let out = at_once(session, &lines, begun);
                *engine.planner.last.lock().unwrap() = if out.is_ok() { lines } else { Vec::new() };
                return out;
            }
            engine.planner.last.lock().unwrap().clear();
            *asked_model = true;
            let ready = engine.planner.ready(engine).map_err(fail)?;
            let mut task = ready.warm.task().map_err(fail)?;
            let text = engine.history.with_context(prompt::first(request, &session.screen.render(), session.screen.blind));
            log::trace("sent", &text);
            let replies = task.send(&text).map_err(fail)?;
            (task, replies)
        }
    };

    // The island has only just closed: let the window below have the keyboard.
    std::thread::sleep(ISLAND_LETS_GO.saturating_sub(begun.elapsed()));
    let mut last = String::new();
    for _ in 0..TURNS {
        let (turn, reply) = follow(session, &replies, halt).inspect_err(|_| task.interrupt())?;
        let notes = match turn {
            Turn::Finished(text) => return Ok(text),
            Turn::Question(text) => return Ok(text),
            Turn::More(notes) => notes,
        };
        if !notes.is_empty() {
            task.interrupt();
        }
        let before = session.screen.clone();
        let after = session.settle();
        let changes = before.diff(&after);
        if notes.is_empty() && !finished(&replies) {
            task.interrupt();
        }
        if reply == last && changes.is_empty() {
            return Err(Fail::Error("It kept trying the same thing without getting anywhere.".into()));
        }
        last = reply;
        engine.board.update(|ui| {
            ui.phase = Phase::Thinking;
            ui.target = None;
        });
        let full = changes.starts_with("window ");
        let text = prompt::next(&notes, &changes, full);
        log::trace("sent", &text);
        replies = task.send(&text).map_err(fail)?;
    }
    Err(Fail::Error("It took too many steps, so I stopped.".into()))
}

/// Lines that needed no model.
fn at_once(session: &mut Session, lines: &[String], begun: Instant) -> Result<String, Fail> {
    std::thread::sleep(ISLAND_LETS_GO.saturating_sub(begun.elapsed()));
    let mut said = String::new();
    for line in lines {
        if let Ran::Did(text) = session.line(line)? {
            said = text;
        }
    }
    Ok(said)
}

/// Runs a reply's lines as they arrive. Also returns the reply, to notice loops.
fn follow(session: &mut Session, replies: &Receiver<Event>, halt: &AtomicBool) -> Result<(Turn, String), Fail> {
    let (mut text, mut from) = (String::new(), 0);
    let mut notes = String::new();
    let mut quiet = Instant::now();
    let begun = Instant::now();
    let mut ended = false;
    loop {
        // One complete line at a time; the last one may lack its newline.
        let line = match text[from..].find('\n') {
            Some(end) => Some((text[from..from + end].to_string(), from + end + 1)),
            None if ended && !text[from..].trim().is_empty() => Some((text[from..].to_string(), text.len())),
            None => None,
        };
        if let Some((line, next)) = line {
            if from == 0 {
                log::first_line(begun.elapsed());
            }
            from = next;
            log::trace("line", &line);
            if prose(&line) {
                continue;
            }
            match session.line(&line) {
                Ok(Ran::Nothing | Ran::Did(_)) => {}
                Ok(Ran::Look) => return Ok((Turn::More(notes), text)),
                Ok(Ran::Say(words)) => session.say(&words),
                Ok(Ran::Ask(words)) => return Ok((Turn::Question(words), text)),
                Ok(Ran::Done(words)) => return Ok((Turn::Finished(words), text)),
                Err(Fail::Error(why)) => {
                    notes = format!("`{}` failed: {why}\nLines after it did not run.\n", line.trim());
                    return Ok((Turn::More(notes), text));
                }
                Err(other) => return Err(other),
            }
            quiet = Instant::now();
            continue;
        }
        if ended {
            return match text.trim().is_empty() {
                true => Err(Fail::Error("The model gave no answer. Try again.".into())),
                false => Ok((Turn::More(notes), text)),
            };
        }
        match replies.recv_timeout(Duration::from_millis(15)) {
            Ok(Event::Delta(more)) => {
                text.push_str(&more);
                quiet = Instant::now();
            }
            Ok(Event::Done { input_tokens, output_tokens }) => {
                log::tokens(input_tokens, output_tokens);
                ended = true;
            }
            Ok(Event::Error(why)) => return Err(Fail::Error(why)),
            Err(RecvTimeoutError::Disconnected) => ended = true,
            Err(RecvTimeoutError::Timeout) => {}
        }
        if halt.load(Ordering::SeqCst) || session.cancel.stopped() {
            return Err(Fail::Stopped);
        }
        if quiet.elapsed() > PATIENCE {
            return Err(Fail::Error("The model is not answering. Try again.".into()));
        }
    }
}

/// A sentence where a command should be: small models sometimes think aloud. A
/// mistyped command is not one, and stops the reply instead of being skipped.
fn prose(line: &str) -> bool {
    let words: Vec<&str> = line.split_whitespace().collect();
    let plain = |w: &str| w.chars().all(|c| c.is_alphabetic() || matches!(c, '\'' | '’' | ','));
    words.len() >= 5 && plain(words[0]) && plain(words[1]) && pilot_act::parse_line(line).is_err()
}

/// After `look` a reply is normally over; one that rambles on is cut off.
fn finished(replies: &Receiver<Event>) -> bool {
    let end = Instant::now() + Duration::from_millis(250);
    loop {
        match replies.recv_timeout(end.saturating_duration_since(Instant::now())) {
            Ok(Event::Delta(_)) => {}
            Ok(Event::Done { input_tokens, output_tokens }) => {
                log::tokens(input_tokens, output_tokens);
                return true;
            }
            Ok(Event::Error(_)) | Err(RecvTimeoutError::Disconnected) => return true,
            Err(RecvTimeoutError::Timeout) => return false,
        }
    }
}

/// Punctuation, spaces and case can change a command or the text to type.
fn same(a: &str, b: &str) -> bool {
    a.trim() == b.trim()
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_chosen_agent_is_tried_first_and_a_stand_in_is_named() {
        assert_eq!(super::candidates("claude"), ["claude", "codex", "opencode"]);
        assert_eq!(super::candidates("auto"), ["codex", "claude", "opencode"]);
        let why = "Codex has reached its usage limit. Try again later.";
        assert!(super::unavailable(why));
        assert!(!super::unavailable("Codex is busy right now. Try again in a moment."));
        assert_eq!(super::stand_in(why, "Claude Code"), "Codex has reached its usage limit, so I used Claude Code");
    }

    #[test]
    fn sentences_are_told_from_bad_commands() {
        assert!(super::prose("The search ran and shows the results, reading again."));
        for command in ["clikc 12", "typ \"one two three four five\"", "click 12", "done \"All of it is done now\""] {
            assert!(!super::prose(command), "{command}");
        }
    }
}
