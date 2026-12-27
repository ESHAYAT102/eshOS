//! One capture, from the key press to the words.
use crate::mic::Mic;
use crate::speech::{Detector, Heard, RATE};
use crate::voxtype::Transcription;
use crate::whisper::Pass;
use crate::wispr::{self, Dictation};
use crate::{Event, Msg, Options, Out};
use std::sync::Mutex;
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender};
use std::time::{Duration, Instant};

/// Nobody said anything for this long: give up.
const NO_SPEECH_MS: u64 = 8_000;
/// A pause this long is probably the end.
const LIKELY_MS: u64 = 280;
/// The whole request is read from here on, so that it is ready when the pause is long enough.
const READ_MS: u64 = 150;
/// Between two looks at the words so far.
const PARTIAL: Duration = Duration::from_millis(600);
/// A request is a sentence, not a lecture.
const LONGEST: usize = RATE * 120;
const PLAYBACK_CHECK: Duration = Duration::from_millis(150);
// Long enough for Pilot to finish what it is typing first.
const FOCUS_WAIT: Duration = Duration::from_secs(20);
const WISPR_IDLE: Duration = Duration::from_secs(240);
/// All silence for this long: see whether the microphone is muted.
const DEAF: Duration = Duration::from_secs(2);

/// Only one capture at a time: a new one waits until the last has let go of the
/// microphone and of VoxType or Wispr Flow.
static TURN: Mutex<()> = Mutex::new(());

enum Engine {
    Whisper,
    Voxtype,
    Wispr(Dictation),
}

pub fn spawn(source: &str, opts: Options, continuous: bool, guard: bool, to: Sender<Msg>, inbox: Receiver<Msg>, out: Out) -> Result<(), String> {
    let source = source.to_string();
    std::thread::Builder::new()
        .name("pilot-voice".into())
        .spawn(move || {
            let _turn = TURN.lock().unwrap_or_else(|e| e.into_inner());
            if out.cancelled() {
                return;
            }
            match run(&source, &opts, continuous, guard, to, &inbox, &out) {
                Ok(Some(last)) => out.send(last),
                Ok(None) => {}
                Err(e) => out.send(Event::Error(e)),
            }
        })
        .map(drop)
        .map_err(|e| e.to_string())
}

/// Runs to the last event, or to None when cancelled. Leaving drops the
/// microphone and the engine, and that discards whatever they still hold.
fn run(source: &str, opts: &Options, continuous: bool, guard: bool, to: Sender<Msg>, inbox: &Receiver<Msg>, out: &Out) -> Result<Option<Event>, String> {
    // Audio playing, when the person chose to have speech ignored then.
    let loud = || guard && !crate::playback::quiet();
    if loud() {
        return Ok(Some(Event::Nothing));
    }
    // Wispr types where the keyboard is, so the caller is asked before Start
    // and again before Stop.
    if continuous && source == "wispr" {
        if !wait_for_focus(inbox, out, false, guard) {
            return Ok(Some(Event::Nothing));
        }
        if loud() {
            return Ok(Some(Event::Nothing));
        }
    }
    if out.cancelled() {
        return Ok(None);
    }
    let mic = Mic::open(&opts.mic, to.clone())?;
    let mut engine = match source {
        "voxtype" => Engine::Voxtype,
        "wispr" => Engine::Wispr(Dictation::start()?),
        _ => Engine::Whisper,
    };
    let begun = Instant::now();
    let mut detector = Detector::new(continuous);
    let mut sound: Vec<i16> = Vec::new();
    let mut discarded = 0;
    let mut listening = false;
    let mut levelled = 0;
    // whisper and VoxType: the pass under way, and whether it reads the whole request.
    let mut passes = 0;
    // It is only held to end it.
    let mut pass: Option<(Box<dyn std::any::Any>, bool)> = None;
    let mut last_pass = Instant::now();
    let mut partial = String::new();
    // The whole request, read during the pause.
    let mut whole: Option<String> = None;
    let mut likely = false;
    let mut looked = Instant::now();
    let mut by_hand = false;
    let mut waiting_since = 0;
    let mut checked_playback = Instant::now();
    // A working microphone is never exactly silent.
    let mut heard_anything = false;
    let mut asked_mute = false;

    loop {
        if out.cancelled() {
            return Ok(None);
        }
        if continuous && checked_playback.elapsed() >= PLAYBACK_CHECK {
            if loud() {
                return Ok(Some(Event::Nothing));
            }
            checked_playback = Instant::now();
        }
        match inbox.recv_timeout(Duration::from_millis(10)) {
            Ok(Msg::Cancel) | Err(RecvTimeoutError::Disconnected) => return Ok(None),
            Ok(Msg::Finish) => by_hand = true,
            Ok(Msg::MicEnded) => return Err("The microphone stopped working".into()),
            Ok(Msg::Audio(chunk)) => {
                heard_anything |= chunk.iter().any(|&s| s.unsigned_abs() > 1);
                if !heard_anything && !asked_mute && begun.elapsed() > DEAF {
                    asked_mute = true;
                    if crate::echo::muted(&opts.mic) {
                        return Err("The microphone is muted".into());
                    }
                }
                sound.extend_from_slice(&chunk);
                if detector.push(&chunk) == Heard::Started {
                    last_pass = Instant::now();
                }
                if continuous && detector.started().is_none() && sound.len() > RATE * 2 {
                    // Keep enough preroll for the detector's earliest start.
                    sound.drain(..RATE);
                    discarded += RATE;
                }
                let total = discarded + sound.len();
                if listening && total - levelled >= RATE / 20 {
                    levelled = total;
                    out.send(Event::Level(detector.level()));
                }
            }
            Ok(Msg::Words { pass: n, result }) if n == passes => {
                let Some((_, all)) = pass.take() else { continue };
                match result {
                    Ok(words) if all => whole = Some(words),
                    Ok(words) => {
                        if !words.is_empty() && words != partial {
                            partial = words.clone();
                            out.send(Event::Partial(words));
                        }
                    }
                    // A look at the words so far may fail; the whole request may not.
                    Err(e) if all => return Err(e),
                    Err(_) => {}
                }
            }
            // Wispr Flow was stopped with its own shortcut and has pasted already.
            Ok(Msg::Field(text)) if !continuous => {
                if let Engine::Wispr(d) = &mut engine
                    && wispr::dictating() == Some(false)
                    && !text.trim().is_empty()
                {
                    d.delivered();
                    return Ok(Some(said(crate::clean(&text))));
                }
            }
            Ok(Msg::Field(_) | Msg::Focused(_) | Msg::Words { .. }) | Err(RecvTimeoutError::Timeout) => {}
        }

        if !listening {
            let ready = !sound.is_empty()
                && match &mut engine {
                    Engine::Whisper | Engine::Voxtype => true,
                    Engine::Wispr(_) => wispr::dictating() == Some(true),
                };
            if ready {
                listening = true;
                waiting_since = sound.len();
                out.send(Event::Listening);
            } else if begun.elapsed() > Duration::from_secs(4) {
                return Err(match engine {
                    _ if sound.is_empty() => "The microphone is not answering",
                    Engine::Wispr(_) => "Wispr Flow did not start",
                    _ => "The dictation did not start",
                }
                .into());
            } else {
                continue;
            }
        }

        // The person may stop the other dictation themselves, with its own keys.
        if looked.elapsed() > Duration::from_millis(300) {
            looked = Instant::now();
            match &mut engine {
                // They are dictating with VoxType's own key: those words are not for Pilot.
                Engine::Voxtype if crate::voxtype::state() == "recording" => return Ok(Some(Event::Nothing)),
                Engine::Wispr(_) if continuous && wispr::dictating() != Some(true) => return Ok(Some(Event::Nothing)),
                Engine::Wispr(_) if wispr::dictating() == Some(false) => return collect(engine, mic, inbox, out, true, continuous),
                _ => {}
            }
        }

        let started = detector.started();
        if by_hand && !detector.anything() {
            return Ok(Some(Event::Nothing));
        }
        // Wispr Flow ends a dictation that runs too long, and would type it into
        // whatever has the keyboard then. Start a fresh one well before that.
        if continuous && started.is_none() && !by_hand && matches!(engine, Engine::Wispr(_)) && begun.elapsed() > WISPR_IDLE {
            return Ok(Some(Event::Nothing));
        }
        if started.is_none() && !by_hand {
            let quiet = sound.len().saturating_sub(waiting_since.max(detector.last_speech())) * 1000 / RATE;
            if !continuous && quiet as u64 >= NO_SPEECH_MS {
                return Ok(Some(Event::Nothing));
            }
            continue;
        }
        let quiet = detector.quiet_ms();
        let from = started.unwrap_or(discarded).saturating_sub(discarded);
        let samples = if continuous { sound.len().saturating_sub(from) } else { sound.len() };
        let over = by_hand || (opts.auto_stop && quiet >= opts.silence_ms) || samples >= LONGEST;
        if over && loud() {
            return Ok(Some(Event::Nothing));
        }
        // A bit of the video taken for speech would end the turn with nothing
        // said, and the person's next words would be lost while it is read.
        if over && !by_hand && continuous && opts.mic == crate::echo::NODE {
            let ago = sound.len().saturating_sub(from) * 1000 / RATE + 1000;
            if Instant::now().checked_sub(Duration::from_millis(ago as u64)).is_some_and(|since| !crate::echo::vouched(since)) {
                detector.reset();
                waiting_since = sound.len();
                continue;
            }
        }

        if matches!(engine, Engine::Wispr(_)) {
            if over {
                if continuous {
                    if !wait_for_focus(inbox, out, true, guard) {
                        if out.cancelled() || loud() {
                            return Ok(Some(Event::Nothing));
                        }
                        return Err("Could not take the keyboard for Wispr Flow".into());
                    }
                    if loud() || wispr::dictating() != Some(true) {
                        return Ok(Some(Event::Nothing));
                    }
                }
                return collect(engine, mic, inbox, out, false, continuous);
            }
            continue;
        }

        // Speech after the pause makes what was read during it only a part.
        if quiet < READ_MS && !by_hand {
            // What it reads is now only the words so far.
            if let Some(p) = &mut pass {
                p.1 = false;
            }
            whole = None;
            if likely {
                likely = false;
                out.send(Event::Resumed);
            }
        }
        let mut read = |all: bool, pass: &mut Option<(Box<dyn std::any::Any>, bool)>, last_pass: &mut Instant| {
            // Letting go of the last pass first frees the server for this one.
            *pass = None;
            passes += 1;
            let end = if all && started.is_some() {
                (detector.last_speech() + RATE * 3 / 10).saturating_sub(discarded).min(sound.len())
            } else {
                sound.len()
            };
            let part = &sound[from.min(end)..end];
            let reading: Box<dyn std::any::Any> = match engine {
                Engine::Voxtype => Box::new(Transcription::start(passes, part, to.clone())),
                _ => Box::new(Pass::start(passes, part, to.clone())),
            };
            *pass = Some((reading, all));
            *last_pass = Instant::now();
        };
        // VoxType reads during the pause also in a conversation, so that a noise
        // with no words in it leaves Pilot listening.
        if continuous && matches!(engine, Engine::Whisper) {
            if over {
                read(true, &mut pass, &mut last_pass);
                drop(mic);
                out.send(Event::Transcribing);
                return finish_whisper(inbox, passes);
            }
        } else if let Some(words) = &whole {
            if words.is_empty() && !by_hand {
                if quiet < opts.silence_ms {
                    continue;
                }
                // A cough, not a request. Go on listening.
                whole = None;
                waiting_since = sound.len();
                detector.reset();
            } else if over {
                return Ok(Some(said(words.clone())));
            } else if !likely && quiet >= LIKELY_MS {
                likely = true;
                out.send(Event::Likely(words.clone()));
            }
        } else if over || quiet >= READ_MS {
            if !pass.as_ref().is_some_and(|p| p.1) {
                read(true, &mut pass, &mut last_pass);
            }
            if over {
                // Nothing more is listened to; only the words are awaited.
                drop(mic);
                out.send(Event::Transcribing);
                return finish_whisper(inbox, passes);
            }
        } else if matches!(engine, Engine::Whisper) && pass.is_none() && last_pass.elapsed() >= PARTIAL {
            read(false, &mut pass, &mut last_pass);
        }
    }
}

fn wait_for_focus(inbox: &Receiver<Msg>, out: &Out, recording: bool, guard: bool) -> bool {
    let requested = Instant::now();
    out.send(Event::NeedFocus);
    let mut checked = requested;
    while let Some(left) = FOCUS_WAIT.checked_sub(requested.elapsed()) {
        let wait = if recording {
            let until_check = PLAYBACK_CHECK.saturating_sub(checked.elapsed());
            if until_check.is_zero() {
                if guard && !crate::playback::quiet() {
                    return false;
                }
                checked = Instant::now();
                continue;
            }
            left.min(until_check)
        } else {
            left
        };
        match inbox.recv_timeout(wait) {
            Ok(Msg::Focused(at)) if at >= requested => return !out.cancelled(),
            Ok(Msg::Cancel | Msg::MicEnded) | Err(RecvTimeoutError::Disconnected) => return false,
            Ok(_) => {}
            Err(RecvTimeoutError::Timeout) => {}
        }
    }
    false
}

fn said(words: String) -> Event {
    if words.is_empty() { Event::Nothing } else { Event::Final(words) }
}

fn finish_whisper(inbox: &Receiver<Msg>, pass: u64) -> Result<Option<Event>, String> {
    loop {
        match inbox.recv() {
            Ok(Msg::Cancel) | Err(_) => return Ok(None),
            Ok(Msg::Words { pass: n, result }) if n == pass => return result.map(|w| Some(said(w))),
            Ok(_) => {}
        }
    }
}

/// Stops Wispr Flow and waits for its words. `ended`: it stopped by
/// itself, perhaps because the person dismissed it, so there may be none.
fn collect(mut engine: Engine, mic: Mic, inbox: &Receiver<Msg>, out: &Out, ended: bool, continuous: bool) -> Result<Option<Event>, String> {
    drop(mic);
    if out.cancelled() {
        return Ok(None);
    }
    out.send(Event::Transcribing);
    if !ended {
        match &mut engine {
            Engine::Wispr(d) => d.stop()?,
            Engine::Whisper | Engine::Voxtype => {}
        }
    }
    let stopped = Instant::now();
    let mut field: Option<(String, Instant)> = None;
    loop {
        match inbox.recv_timeout(Duration::from_millis(5)) {
            Ok(Msg::Cancel) | Err(RecvTimeoutError::Disconnected) => return Ok(None),
            Ok(Msg::Field(text)) if !text.trim().is_empty() => field = Some((text, Instant::now())),
            _ => {}
        }
        match &mut engine {
            Engine::Wispr(d) => {
                // Long text can arrive in pieces, so it has to rest for a moment.
                if let Some((text, at)) = &field && at.elapsed() > Duration::from_millis(60) {
                    d.delivered();
                    return Ok(Some(said(crate::clean(&text))));
                }
                if ended && stopped.elapsed() > Duration::from_millis(2500) {
                    return Ok(Some(Event::Nothing));
                }
                // In a conversation no words means a noise was taken for speech: nothing
                // to tell anyone. Real words come within a second or two.
                let given_up = wispr::dictating() == Some(false) && stopped.elapsed() > Duration::from_millis(4000);
                if continuous && (given_up || stopped.elapsed() > Duration::from_secs(10)) {
                    return Ok(Some(Event::Nothing));
                }
                if stopped.elapsed() > Duration::from_secs(10) {
                    return Err("Wispr Flow did not hand over the words".into());
                }
            }
            Engine::Whisper | Engine::Voxtype => return Ok(None),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;
    use std::sync::mpsc::channel;

    #[test]
    fn focus_requires_a_fresh_acknowledgement_and_honors_cancel() {
        let (to, inbox) = channel();
        let (events, from) = channel();
        let out = Out { to: events, cancelled: Arc::default() };
        to.send(Msg::Focused(Instant::now())).unwrap();
        let from = std::thread::scope(|scope| {
            let client = scope.spawn(move || {
                assert_eq!(from.recv(), Ok(Event::NeedFocus));
                to.send(Msg::Cancel).unwrap();
                from
            });
            assert!(!wait_for_focus(&inbox, &out, false, false));
            client.join().unwrap()
        });
        // Use a separate inbox so cancellation cannot leak into the next wait.
        let (to, inbox) = channel();
        std::thread::scope(|scope| {
            scope.spawn(move || {
                assert_eq!(from.recv(), Ok(Event::NeedFocus));
                to.send(Msg::Focused(Instant::now())).unwrap();
            });
            assert!(wait_for_focus(&inbox, &out, false, false));
        });
    }
}
