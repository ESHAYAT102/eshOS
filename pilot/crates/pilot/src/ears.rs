//! Opening the island, listening, and deciding what counts as the request.
//! Nothing is ever sent that the person did not mean: each opening has its own
//! number, and words arriving for an older or cancelled one are dropped.
use crate::engine::Engine;
use crate::planner::Planner;
use crate::ui::{Phase, Ui};
use pilot_voice::{Capture, Event, Options};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};

#[derive(Default)]
pub struct Ears {
    capture: Mutex<Option<(u64, Capture)>>,
    opening: AtomicU64,
    /// Enter was pressed while listening: send it, whatever the setting says.
    send: AtomicBool,
    /// Audio was playing when the question on screen was asked.
    loud: AtomicBool,
    /// Takes the speakers out of the microphone while a session listens.
    echo: Mutex<Option<pilot_voice::Echo>>,
}

/// Starts echo cancelling for as long as the session listens, when the sound
/// comes out of speakers. The microphone to record: the clean one, or the chosen.
fn clean_mic(engine: &Arc<Engine>, config: &pilot_config::Config) -> String {
    let mut echo = engine.ears.echo.lock().unwrap();
    if config.echo_cancel && echo.is_none() {
        *echo = pilot_voice::Echo::start(&config.mic, &runtime());
        if echo.is_some() {
            let engine = engine.clone();
            std::thread::spawn(move || release_echo(&engine));
        }
    }
    if echo.is_some() { pilot_voice::CLEAN_MIC.into() } else { config.mic.clone() }
}

/// Gives the microphone back once nothing has listened for a moment.
fn release_echo(engine: &Engine) {
    let mut quiet = 0;
    while quiet < 4 {
        std::thread::sleep(std::time::Duration::from_millis(500));
        let ui = engine.board.get();
        let on = engine.ears.live() || ui.listening || ui.continuous && ui.phase != Phase::Idle;
        quiet = if on && engine.config().echo_cancel { 0 } else { quiet + 1 };
    }
    engine.ears.echo.lock().unwrap().take();
}

pub fn runtime() -> std::path::PathBuf {
    pilot_config::socket().parent().unwrap_or(std::path::Path::new("/tmp")).join("eshos-pilot")
}

impl Ears {
    /// Stops the microphone and forgets what was heard.
    pub fn cancel(&self) {
        self.opening.fetch_add(1, Ordering::SeqCst);
        if let Some((_, capture)) = self.capture.lock().unwrap().take() {
            capture.cancel();
        }
    }
    pub fn current(&self, opening: u64) -> bool {
        self.opening.load(Ordering::SeqCst) == opening
    }
    fn retire(&self, id: u64) {
        let mut slot = self.capture.lock().unwrap();
        if slot.as_ref().is_some_and(|(n, _)| *n == id) { slot.take(); }
    }
    fn live(&self) -> bool {
        self.capture.lock().unwrap().is_some()
    }
}

/// Phases the microphone stays open in: typing or speaking a request, and in an
/// ongoing session while it works or asks.
fn hears(ui: &crate::ui::Ui) -> bool {
    ui.phase == Phase::Input
        || ui.continuous && ui.by.is_empty() && matches!(ui.phase, Phase::Thinking | Phase::Acting | Phase::Confirm)
}

/// Opens the microphone for a task, when the session goes on and it is shut.
pub fn ensure(engine: &Arc<Engine>) {
    if engine.board.get().continuous && engine.config().voice && !engine.ears.live() {
        listen(engine);
    }
}

/// A question is on screen: listen for the answer, from now.
pub fn asking(engine: &crate::engine::Engine) {
    engine.ears.loud.store(pilot_voice::audio_playing(), Ordering::SeqCst);
    engine.ears.cancel();
    if let Some(engine) = engine.shared() {
        listen(&engine);
    }
}

/// Opens it again after a capture that led to nothing.
fn again(engine: &Arc<Engine>, delay: u64) {
    let id = engine.ears.opening.load(Ordering::SeqCst);
    let engine = engine.clone();
    std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(delay));
        let ui = engine.board.get();
        if engine.ears.current(id) && ui.continuous && hears(&ui) && !engine.ears.live() {
            listen(&engine);
        }
    });
}

fn silent(ui: &mut Ui) {
    ui.listening = false;
    ui.voice_state = "off";
    ui.transcript = String::new();
}

/// The key: opens and listens, closes when open, stops when working.
pub fn trigger(engine: &Arc<Engine>) {
    let ui = engine.board.get();
    if ui.continuous { return engine.stop(); }
    match ui.phase {
        // An agent between two steps only looks busy, and waits while the island is open.
        Phase::Thinking if !ui.by.is_empty() => open(engine),
        Phase::Thinking | Phase::Acting | Phase::Confirm => engine.stop(),
        Phase::Input | Phase::Keys => close(engine),
        Phase::Idle | Phase::Done | Phase::Error => open(engine),
    }
}

pub fn open(engine: &Arc<Engine>) {
    let config = engine.config();
    if !engine.board.watched() || engine.desk().and_then(|d| d.unlocked()).is_err() { return; }
    engine.ears.cancel();
    engine.board.update(|ui| {
        ui.clear();
        ui.phase = Phase::Input;
        ui.continuous = config.enabled && config.continuous && config.voice;
        if !config.enabled {
            ui.phase = Phase::Error;
            ui.error = "Pilot is off. Turn it on in Setup > Pilot.".into();
        }
    });
    if !config.enabled {
        return;
    }
    Planner::prepare(engine);
    if config.voice {
        listen(engine);
    }
}

pub fn close(engine: &Arc<Engine>) {
    // Clicking away from a question is a no.
    if let Some(question) = engine.board.get().confirm {
        engine.answer(question.id, false);
        return;
    }
    let ui = engine.board.get();
    if ui.continuous {
        if ui.phase == Phase::Input && !ui.compact {
            engine.ears.cancel();
            engine.planner.drop_ahead();
            resume(engine, 100);
        }
        return;
    }
    engine.ears.cancel();
    engine.planner.drop_ahead();
    engine.board.update(|ui| {
        if ui.phase == Phase::Keys {
            crate::keys::end(engine);
        }
        if matches!(ui.phase, Phase::Input | Phase::Keys | Phase::Done | Phase::Error) {
            ui.clear();
        }
    });
}

pub fn resume(engine: &Arc<Engine>, delay: u64) {
    let id = engine.ears.opening.load(Ordering::SeqCst);
    let engine = engine.clone();
    std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(delay));
        if !engine.ears.current(id) { return; }
        if !engine.board.watched() || engine.desk().and_then(|d| d.unlocked()).is_err() {
            return engine.stop();
        }
        // One may still be open from the task: leave it, and what it heard.
        let live = engine.ears.live();
        if engine.board.update(|ui| {
            if !ui.continuous || !engine.ears.current(id) || !matches!(ui.phase, Phase::Done | Phase::Error | Phase::Input) { return false; }
            let heard = std::mem::take(&mut ui.transcript);
            ui.next_turn();
            if live {
                ui.transcript = heard;
            } else {
                silent(ui);
            }
            ui.phase = Phase::Input;
            ui.compact = true;
            true
        }) && !live { listen(&engine); }
    });
}

pub fn expand(engine: &Arc<Engine>) {
    if engine.board.get().compact {
        field(engine, "", "typing");
        engine.board.update(|ui| ui.compact = false);
    }
}

pub fn focused(engine: &Arc<Engine>) {
    if engine.board.get().voice_state == "pasting"
        && let Some((_, capture)) = &*engine.ears.capture.lock().unwrap() {
        capture.focused();
    }
}

/// Starts the microphone. Failing only means typing instead.
pub fn listen(engine: &Arc<Engine>) {
    if !engine.config().enabled || !hears(&engine.board.get()) {
        return;
    }
    engine.ears.cancel();
    let opening = engine.ears.opening.load(Ordering::SeqCst);
    engine.ears.send.store(false, Ordering::SeqCst);
    let config = engine.config();
    let ui = engine.board.get();
    let continuous = ui.continuous;
    // Heard by the pill, not the field.
    let follow_up = ui.compact || ui.phase != Phase::Input;
    let busy = ui.phase != Phase::Input;
    let engine = engine.clone();
    std::thread::spawn(move || {
        let failed = |why: &str| {
            engine.board.update(|ui| {
                if ui.phase == Phase::Input && engine.ears.current(opening) {
                    silent(ui);
                    ui.voice_state = "failed";
                    ui.error = why.to_string();
                    ui.compact = false;
                } else if hears(ui) && engine.ears.current(opening) {
                    silent(ui);
                    ui.voice_state = "failed";
                    ui.transcript = why.to_string();
                }
            });
        };
        // The chosen source hears every turn; no other ever stands in for it.
        let Some(source) = pilot_voice::pick(&config.dictation) else {
            return failed("No dictation is installed. Type instead.");
        };
        engine.board.update(|ui| {
            if hears(ui) && engine.ears.current(opening) {
                ui.voice = source.name.clone();
                ui.voice_state = "starting";
                ui.listening = true;
            }
        });
        let options = Options {
            source: source.id.clone(),
            mic: clean_mic(&engine, &config),
            // "Stop" should not wait long for the person to say more.
            silence_ms: if busy { config.silence_ms.min(700) } else { config.silence_ms },
            auto_stop: true,
        };
        if !engine.ears.current(opening) {
            return;
        }
        let started = if continuous { Capture::start_continuous(options, follow_up && config.ignore_while_playing) } else { Capture::start(options) };
        let (capture, events) = match started {
            Ok(started) => started,
            Err(why) => return failed(&why),
        };
        {
            let mut slot = engine.ears.capture.lock().unwrap();
            // Closed while the microphone was starting.
            if !engine.ears.current(opening) {
                return capture.cancel();
            }
            *slot = Some((opening, capture));
        }
        let pastes = source.id == "wispr";
        let mut focus_asked = 0;
        // Held while Wispr Flow's words are on their way into the island.
        let mut keys = None;
        let release = |keys: &mut Option<std::sync::MutexGuard<'_, ()>>| {
            if keys.is_some() {
                engine.board.update(|ui| ui.voice_state = "off");
                std::thread::sleep(crate::engine::ISLAND_LETS_GO);
                *keys = None;
            }
        };
        for event in events {
            if !engine.ears.current(opening) {
                return;
            }
            if matches!(event, Event::Final(_) | Event::Nothing | Event::Error(_)) {
                release(&mut keys);
            }
            let state = |state: &'static str| {
                engine.board.update(|ui| {
                    if engine.ears.current(opening) {
                        ui.voice_state = state;
                    }
                })
            };
            match event {
                Event::Listening => state("listening"),
                // Wispr Flow types into whatever has the keyboard. A follow-up
                // leaves it in the person's app while it records, and the pill
                // takes it only to receive the words.
                Event::NeedFocus => {
                    focus_asked += 1;
                    if follow_up && focus_asked == 1 {
                        if let Some((_, capture)) = &*engine.ears.capture.lock().unwrap() {
                            capture.focused();
                        }
                    } else {
                        // Not while Pilot is typing: the two would mix.
                        if pastes && keys.is_none() {
                            keys = Some(engine.keys.lock().unwrap_or_else(|p| p.into_inner()));
                        }
                        state("pasting");
                    }
                }
                Event::Level(level) => engine.board.level(level),
                Event::Transcribing => state(if pastes { "pasting" } else { "transcribing" }),
                Event::Partial(text) => engine.board.update(|ui| {
                    if engine.ears.current(opening) {
                        ui.transcript = text;
                    }
                }),
                Event::Likely(text) => {
                    engine.board.update(|ui| {
                        if engine.ears.current(opening) {
                            ui.transcript = text.clone();
                        }
                    });
                    if config.auto_submit && !continuous && !is_reset(&text) {
                        Planner::think_ahead(&engine, &text);
                    }
                }
                Event::Resumed => engine.planner.drop_ahead(),
                Event::Final(text) => {
                    let send = config.auto_submit || engine.ears.send.load(Ordering::SeqCst);
                    return heard(&engine, opening, &text, send, follow_up);
                }
                Event::Nothing => {
                    engine.ears.retire(opening);
                    if continuous && engine.ears.current(opening) { return again(&engine, 350); }
                    return engine.board.update(|ui| {
                        if engine.ears.current(opening) {
                            silent(ui);
                        }
                    });
                }
                Event::Error(why) => {
                    engine.ears.retire(opening);
                    // A noise taken for speech gives no words: say so, keep listening.
                    if continuous && why.ends_with("did not hand over the words") && engine.ears.current(opening) {
                        engine.board.update(|ui| ui.transcript = why.clone());
                        return again(&engine, 350);
                    }
                    return failed(&why);
                }
            }
        }
    });
}

fn phrase(text: &str) -> &str {
    text.trim_matches(|c: char| c.is_whitespace() || ".,!?:;".contains(c))
}
pub fn is_reset(text: &str) -> bool {
    ["new chat", "new thread", "start a new chat"].iter().any(|p| phrase(text).eq_ignore_ascii_case(p))
}
fn addressed(text: &str) -> Option<&str> {
    let (word, tail) = text.trim().split_once(|c: char| c.is_whitespace() || ",.:!".contains(c))?;
    word.eq_ignore_ascii_case("pilot").then(|| tail.trim_start_matches(|c: char| c.is_whitespace() || ",.:!".contains(c)))
}
#[test]
fn what_is_said_while_busy() {
    assert!(is_stop(&words("Stop!")) && is_stop(&words("Cancel that.")) && !is_stop(&words("stop the music")));
    for said in ["No, the other one.", "Actually open Firefox", "I meant the second tab"] {
        assert!(is_correction(&words(said)), "{said}");
    }
    assert!(!is_correction(&words("note the time")) && !is_correction(&words("open Firefox")));
}
#[test]
fn only_the_exact_words_approve() {
    assert_eq!(verdict(&words("Confirm send."), "Send"), Reply::Yes);
    assert_eq!(verdict(&words("Yes, confirm delete"), "Delete"), Reply::Yes);
    for said in ["yes", "confirm", "send", "okay do it", "confirm delete", "please confirm send it"] {
        assert_eq!(verdict(&words(said), "Send"), Reply::Unclear, "{said}");
    }
    assert_eq!(verdict(&words("No."), "Send"), Reply::No);
}
#[test]
fn address_is_a_whole_leading_word() {
    assert_eq!(addressed("Pilot, now close it."), Some("now close it."));
    for words in ["pilotage", "scroll down", "the pilot said delete", "pilots, close it"] {
        assert!(addressed(words).is_none());
    }
    assert!(is_reset("New chat!"));
    assert!(!is_reset("open a new chat"));
}
/// Lower case, without punctuation: "Yes, confirm send." is "yes confirm send".
fn words(text: &str) -> String {
    let plain: String = text.chars().map(|c| if c.is_alphanumeric() || c == '\'' { c.to_ascii_lowercase() } else { ' ' }).collect();
    plain.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn is_stop(said: &str) -> bool {
    ["stop", "stop it", "stop that", "stop now", "cancel", "cancel that", "cancel it", "never mind", "nevermind", "abort"]
        .contains(&said)
}

/// Words that change the task under way, rather than ask for another.
fn is_correction(said: &str) -> bool {
    ["no", "not that", "not this", "actually", "instead", "i meant", "i mean", "i said", "rather", "wait", "sorry", "the other"]
        .iter()
        .any(|cue| said.strip_prefix(cue).is_some_and(|rest| rest.is_empty() || rest.starts_with(' ')))
}

#[derive(Debug, PartialEq)]
enum Reply {
    Yes,
    No,
    Unclear,
}

/// Approving takes the words "confirm" and the action's own name, which talk
/// nearby or a video is unlikely to say by chance. Refusing takes any "no".
fn verdict(said: &str, action: &str) -> Reply {
    let said = said.strip_prefix("yes ").unwrap_or(said);
    if said == format!("confirm {}", words(action)) {
        Reply::Yes
    } else if ["no", "no thanks", "don't", "do not", "no don't", "deny", "cancel", "cancel that", "cancel it"].contains(&said) {
        Reply::No
    } else {
        Reply::Unclear
    }
}

/// Said while it works: stop, change course, or something for later.
fn busy(engine: &Arc<Engine>, text: &str) {
    let said = words(text);
    engine.board.update(|ui| ui.transcript = text.to_string());
    if is_stop(&said) || said == "no" {
        engine.halt_task(true);
        return resume(engine, 400);
    }
    if is_correction(&said) {
        let before = engine.board.get().request;
        engine.halt_task(false);
        let request = format!("{text}\n(This corrects what I had just asked: \"{before}\". Carry on with the correction.)");
        let _ = Planner::run(engine, &request, None);
        return;
    }
    engine.board.update(|ui| {
        if ui.queued.len() < 3 {
            ui.queued.push(text.to_string());
        }
    });
    again(engine, 80);
}

/// Said while a question is on screen.
fn answered(engine: &Arc<Engine>, text: &str) {
    let Some(question) = engine.board.get().confirm else { return again(engine, 80) };
    let said = words(text);
    engine.board.update(|ui| ui.transcript = text.to_string());
    if said == "stop" || said == "stop it" {
        engine.halt_task(true);
        return resume(engine, 400);
    }
    match verdict(&said, &question.action) {
        Reply::No => engine.answer(question.id, false),
        // A video or a call could be what said it.
        Reply::Yes if engine.ears.loud.load(Ordering::SeqCst) || pilot_voice::audio_playing() => {
            engine.board.update(|ui| ui.transcript = "Audio is playing: click to confirm".into());
        }
        Reply::Yes => engine.answer(question.id, true),
        Reply::Unclear => {}
    }
    again(engine, 80);
}

fn heard(engine: &Arc<Engine>, opening: u64, text: &str, send: bool, mut follow_up: bool) {
    engine.ears.retire(opening);
    if !engine.ears.current(opening) { return; }
    // The name is not needed, and is not part of the request when said.
    let text = addressed(text).unwrap_or(text).trim();
    if phrase(text).eq_ignore_ascii_case("stop listening") { return engine.stop(); }
    let ui = engine.board.get();
    if ui.continuous && !phrase(text).is_empty() {
        match ui.phase {
            Phase::Thinking | Phase::Acting => return busy(engine, text),
            Phase::Confirm => return answered(engine, text),
            // Spoken while the last answer was still up.
            Phase::Done | Phase::Error => {
                follow_up = true;
                engine.board.update(|ui| {
                    ui.next_turn();
                    ui.phase = Phase::Input;
                    ui.compact = true;
                });
            }
            _ => {}
        }
    }
    if ui.continuous && (phrase(text).is_empty() && ui.phase != Phase::Input) {
        return again(engine, 80);
    }
    // Nothing is under way to stop.
    if follow_up && (phrase(text).is_empty() || is_stop(&words(text))) {
        return resume(engine, 80);
    }
    // Decided while the state is locked, so a click or key at this very moment wins.
    let go = engine.board.update(|ui| {
        if ui.phase != Phase::Input || !engine.ears.current(opening) {
            return false;
        }
        ui.listening = false;
        ui.voice_state = "off";
        if !send { ui.compact = false; }
        ui.transcript = text.to_string();
        if send && !text.is_empty() {
            return true;
        }
        false
    });
    if go {
        let _ = Planner::run(engine, text, Some(opening));
    }
}

/// The field changed. Typing or clicking ends listening for good; a paste may
/// be Wispr Flow delivering what was said.
pub fn field(engine: &Arc<Engine>, text: &str, how: &str) {
    if how == "paste" && engine.board.get().voice_state == "pasting" {
        if let Some((_, capture)) = &*engine.ears.capture.lock().unwrap() {
            capture.field(text);
        }
        return;
    }
    if engine.board.get().phase == Phase::Input {
        engine.board.update(|ui| {
            engine.ears.opening.fetch_add(1, Ordering::SeqCst);
            silent(ui);
        });
        engine.ears.cancel();
        engine.planner.drop_ahead();
    }
}

pub fn submit(engine: &Arc<Engine>, text: &str) {
    if engine.board.get().phase != Phase::Input {
        return;
    }
    // Enter before any words are shown means "I am done talking".
    if text.trim().is_empty() {
        if let Some((_, capture)) = &*engine.ears.capture.lock().unwrap() {
            engine.ears.send.store(true, Ordering::SeqCst);
            capture.finish();
        }
        return;
    }
    engine.ears.cancel();
    let opening = engine.ears.opening.load(Ordering::SeqCst);
    let text = text.trim().to_string();
    let engine = engine.clone();
    std::thread::spawn(move || {
        let _ = Planner::run(&engine, &text, Some(opening));
    });
}
