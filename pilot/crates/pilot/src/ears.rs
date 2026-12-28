//! Opening the island, listening, and deciding what counts as the request.
//! Nothing is ever sent that the person did not mean: each opening has its own
//! number, and words arriving for an older or cancelled one are dropped.
use crate::engine::Engine;
use crate::log::Timing;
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
    let _steering = engine.steering.lock().unwrap();
    ensure_locked(engine);
}

pub fn ensure_locked(engine: &Arc<Engine>) {
    if engine.board.get().continuous && engine.config().voice && !engine.ears.live() {
        listen_locked(engine);
    }
}

/// A question is on screen: listen for the answer, from now.
pub fn asking(engine: &crate::engine::Engine) {
    engine.ears.loud.store(pilot_voice::audio_playing(), Ordering::SeqCst);
    engine.ears.cancel();
    if let Some(engine) = engine.shared() {
        listen_locked(&engine);
    }
}

/// Opens it again after a capture that led to nothing.
fn again(engine: &Arc<Engine>, delay: u64) {
    let id = engine.ears.opening.load(Ordering::SeqCst);
    let engine = engine.clone();
    std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(delay));
        let _steering = engine.steering.lock().unwrap();
        let ui = engine.board.get();
        if engine.ears.current(id) && ui.continuous && hears(&ui) && !engine.ears.live() {
            listen_locked(&engine);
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
    let _steering = engine.steering.lock().unwrap();
    let current = engine.board.get();
    if current.by.is_empty() && matches!(current.phase, Phase::Thinking | Phase::Acting | Phase::Confirm) { return; }
    engine.ears.cancel();
    engine.planner.drop_ahead();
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
        listen_locked(engine);
    }
}

pub fn close(engine: &Arc<Engine>) {
    let _steering = engine.steering.lock().unwrap();
    // Clicking away from a question is a no.
    if let Some(question) = engine.board.get().confirm {
        engine.answer_locked(question.id, false);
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
            let _steering = engine.steering.lock().unwrap();
            if engine.ears.current(id) { engine.stop_locked(); }
            return;
        }
        let _steering = engine.steering.lock().unwrap();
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
        }) && !live { listen_locked(&engine); }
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
    let _steering = engine.steering.lock().unwrap();
    listen_locked(engine);
}

fn listen_locked(engine: &Arc<Engine>) {
    if engine.editing() || !engine.config().enabled || !hears(&engine.board.get()) {
        return;
    }
    engine.ears.cancel();
    engine.planner.drop_ahead();
    let opening = engine.ears.opening.load(Ordering::SeqCst);
    engine.ears.send.store(false, Ordering::SeqCst);
    let config = engine.config();
    let ui = engine.board.get();
    let continuous = ui.continuous;
    // Heard by the pill, not the field.
    let follow_up = ui.compact || ui.phase != Phase::Input;
    let busy = ui.phase != Phase::Input;
    let question = ui.confirm.map(|question| question.id);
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
        let mut timing = None;
        let release = |keys: &mut Option<std::sync::MutexGuard<'_, ()>>| {
            if keys.is_some() {
                engine.board.update(|ui| {
                    if engine.ears.current(opening) { ui.voice_state = "off"; }
                });
                std::thread::sleep(crate::engine::ISLAND_LETS_GO);
                *keys = None;
            }
        };
        for event in events {
            if !engine.ears.current(opening) {
                return;
            }
            if matches!(event, Event::Final(_)) {
                if let Some(timing) = &timing { Timing::mark(timing, "words"); }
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
                Event::Speaking => {
                    // Wispr cannot paste until the action releases the keyboard.
                    // Interrupt ongoing wheel/key input as soon as speech starts.
                    let _guard = engine.steering.lock().unwrap();
                    let moving = engine.moving.lock().unwrap().clone();
                    if engine.ears.current(opening) && moving.is_some_and(|c| !c.stopped()) {
                        halt_locked(&engine);
                    }
                }
                // Wispr Flow types into whatever has the keyboard. A follow-up
                // leaves it in the person's app while it records, and the pill
                // takes it only to receive the words.
                Event::NeedFocus => {
                    focus_asked += 1;
                    if follow_up && focus_asked == 1 {
                        if let Some((_, capture)) = &*engine.ears.capture.lock().unwrap() {
                            if engine.ears.current(opening) { capture.focused(); }
                        }
                    } else {
                        // Not while Pilot is typing: the two would mix.
                        if pastes && keys.is_none() {
                            match engine.keyboard(|| engine.ears.current(opening)) {
                                Ok(held) => keys = Some(held),
                                Err(_) => return,
                            }
                        }
                        state("pasting");
                    }
                }
                Event::Level(level) => engine.board.level(level),
                Event::Ended(quiet) => timing = Some(Timing::voice(&source.id, quiet)),
                Event::Transcribing => state(if pastes { "pasting" } else { "transcribing" }),
                Event::Partial(text) | Event::Likely(text) => {
                    engine.board.update(|ui| {
                        if engine.ears.current(opening) {
                            ui.transcript = text.clone();
                        }
                    });
                    let text = spoken(&text);
                    let said = words(text);
                    let stop = is_stop(&said) || closes(&said);
                    if stop {
                        let _guard = engine.steering.lock().unwrap();
                        if engine.ears.current(opening) { halt_locked(&engine); }
                        // Only a final transcript may close the island.
                        continue;
                    }
                    let ui = engine.board.get();
                    if config.auto_submit && !is_reset(text) && question.is_none() && !text.is_empty() {
                        let steering = matches!(ui.phase, Phase::Thinking | Phase::Acting | Phase::Confirm);
                        Planner::think_ahead(&engine, opening, text, steering);
                        if !steering {
                            Planner::start_early(&engine, opening, text);
                        }
                    } else {
                        engine.planner.drop_voice_ahead(opening);
                    }
                }
                Event::Resumed => {
                    engine.planner.drop_voice_ahead(opening);
                    if let Some(t) = timing.take() { t.resumed(); }
                }
                Event::Final(text) => {
                    let send = config.auto_submit || engine.ears.send.load(Ordering::SeqCst);
                    let timing = timing.unwrap_or_else(|| {
                        let timing = Timing::voice(&source.id, 0);
                        timing.mark("words");
                        timing
                    });
                    return heard(&engine, opening, &text, send, follow_up, question, timing);
                }
                Event::Nothing => {
                    engine.ears.retire(opening);
                    engine.planner.drop_voice_ahead(opening);
                    if continuous && engine.ears.current(opening) { return again(&engine, 350); }
                    return engine.board.update(|ui| {
                        if engine.ears.current(opening) {
                            silent(ui);
                        }
                    });
                }
                Event::Error(why) => {
                    engine.ears.retire(opening);
                    engine.planner.drop_voice_ahead(opening);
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
    ["stop", "stop it", "stop that", "stop now", "cancel", "cancel that", "cancel it", "never mind", "nevermind", "abort",
     "wait", "that's enough", "that s enough", "thats enough"]
        .contains(&said)
}

fn closes(said: &str) -> bool {
    matches!(said, "stop listening" | "close pilot" | "goodbye" | "good bye")
}

pub fn typed_stop(engine: &Arc<Engine>, text: &str) -> bool {
    let said = words(spoken(text));
    if closes(&said) {
        engine.stop();
    } else if is_stop(&said) {
        let _guard = engine.steering.lock().unwrap();
        halt_locked(engine);
    } else { return false; }
    true
}

fn spoken(text: &str) -> &str {
    addressed(text).unwrap_or(text).trim()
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

#[test]
fn a_stop_is_a_whole_utterance() {
    for text in ["Stop!", "Pilot, stop.", "Cancel that.", "Wait.", "That’s enough!", "That's enough"] {
        assert!(is_stop(&words(spoken(text))), "{text}");
    }
    for text in ["stop the music", "don't stop", "stop and reopen it"] {
        assert!(!is_stop(&words(spoken(text))), "{text}");
    }
}

fn halt_locked(engine: &Arc<Engine>) {
    if !matches!(engine.board.get().phase, Phase::Thinking | Phase::Acting | Phase::Confirm) { return; }
    engine.replace_cancel(None);
    engine.planner.drop_ahead();
    engine.board.update(|ui| {
        ui.next_turn();
        ui.phase = Phase::Input;
        ui.compact = ui.continuous;
    });
    ensure_locked(engine);
}

fn stop_spoken_locked(engine: &Arc<Engine>, opening: u64, said: &str) -> bool {
    if !engine.ears.current(opening) { return false; }
    if closes(said) {
        engine.stop_locked();
        return true;
    }
    let ui = engine.board.get();
    if is_stop(said) || ui.continuous && said == "no" && matches!(ui.phase, Phase::Thinking | Phase::Acting) {
        halt_locked(engine);
        if engine.ears.current(opening) && ui.continuous {
            engine.board.update(|ui| ui.transcript.clear());
            again(engine, 0);
        }
        return true;
    }
    false
}

fn consent_words(said: &str) -> bool {
    ["yes", "okay", "ok", "okay do it", "ok do it", "do it", "approve", "sure", "yes please"]
        .contains(&said) || said == "confirm" || said.starts_with("confirm ") || said.starts_with("yes confirm ")
}

fn heard(engine: &Arc<Engine>, opening: u64, text: &str, send: bool, follow_up: bool, question_id: Option<u64>, timing: Timing) {
    let steering = engine.steering.lock().unwrap();
    engine.ears.retire(opening);
    if !engine.ears.current(opening) { return; }
    let text = spoken(text);
    let said = words(text);
    if stop_spoken_locked(engine, opening, &said) {
        timing.finish(true);
        return;
    }
    let ui = engine.board.get();
    if let Some(question) = ui.confirm.filter(|q| Some(q.id) == question_id) {
        let answer = verdict(&said, &question.action);
        match answer {
            Reply::No => engine.answer_locked(question.id, false),
            Reply::Yes if engine.ears.loud.load(Ordering::SeqCst) || pilot_voice::audio_playing() => {
                engine.board.update(|ui| ui.transcript = "Audio is playing: click to confirm".into());
            }
            Reply::Yes => engine.answer_locked(question.id, true),
            Reply::Unclear => {}
        }
        if answer != Reply::Unclear || consent_words(&said) {
            engine.planner.drop_voice_ahead(opening);
            timing.finish(true);
            return again(engine, 80);
        }
    } else if question_id.is_some() && (consent_words(&said) || verdict(&said, "") == Reply::No) {
        return again(engine, 80);
    }
    if phrase(text).is_empty() {
        engine.planner.drop_voice_ahead(opening);
        return again(engine, 80);
    }
    if ui.phase != Phase::Input && !ui.continuous { return; }
    engine.board.update(|ui| {
        ui.listening = false;
        ui.voice_state = "off";
        if ui.phase == Phase::Input && !send { ui.compact = false; }
        ui.transcript = text.to_string();
    });
    if send || ui.continuous && follow_up {
        drop(steering);
        Planner::submit(engine, text, Some(opening), timing);
    } else {
        engine.planner.drop_voice_ahead(opening);
        timing.finish(true);
    }
}

/// The field changed. Typing or clicking ends listening for good; a paste may
/// be Wispr Flow delivering what was said.
pub fn field(engine: &Arc<Engine>, text: &str, how: &str) {
    let _steering = engine.steering.lock().unwrap();
    if how == "paste" && engine.board.get().voice_state == "pasting" {
        if let Some((_, capture)) = &*engine.ears.capture.lock().unwrap() {
            capture.field(text);
        }
        return;
    }
    if engine.board.get().phase == Phase::Input {
        engine.ears.cancel();
        engine.board.update(silent);
        engine.planner.drop_ahead();
    }
}

pub fn submit(engine: &Arc<Engine>, text: &str) {
    // Enter before any words are shown means "I am done talking".
    if text.trim().is_empty() {
        let _steering = engine.steering.lock().unwrap();
        if engine.board.get().phase != Phase::Input { return; }
        if let Some((_, capture)) = &*engine.ears.capture.lock().unwrap() {
            engine.ears.send.store(true, Ordering::SeqCst);
            capture.finish();
        }
        return;
    }
    Planner::submit(engine, text, None, Timing::typed());
}
