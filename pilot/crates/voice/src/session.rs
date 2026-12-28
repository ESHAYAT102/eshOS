//! One capture, from the key press to the words.
use crate::mic::Mic;
use crate::speech::{Detector, RATE};
use crate::voxtype::{LocalPreview, Transcription};
use crate::wispr::{self, Dictation};
use crate::{Event, Msg, Options, Out};
use std::sync::Mutex;
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender};
use std::time::{Duration, Instant};

/// Nobody said anything for this long: give up.
const NO_SPEECH_MS: u64 = 8_000;
/// Only a preview of the current pause is useful to the speculative planner.
const LIKELY_MS: u64 = 280;
const PREVIEW_PAUSE_MS: u64 = 150;
/// This far into a pause, the soft end of the last word is in.
const WHOLE_PAUSE_MS: u64 = 250;
const FIRST_PREVIEW: usize = RATE * 9 / 10;
const PREVIEW_GROWTH: usize = RATE * 3 / 4;
const MAX_PREVIEW: usize = RATE * 12;
const MAX_PREVIEWS: u64 = 4;
const PREVIEW_TIMEOUT: Duration = Duration::from_secs(3);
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
    Voxtype,
    Wispr(Dictation),
}

struct Preview {
    _reading: Transcription,
    launched: Instant,
    last_speech: usize,
    in_pause: bool,
    /// Read far enough into a pause to stand for the final reading.
    whole: bool,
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
    let local = if source == "voxtype" { LocalPreview::detect() } else { None };
    if out.cancelled() {
        return Ok(None);
    }
    let mut engine = match source {
        "voxtype" => Engine::Voxtype,
        "wispr" => Engine::Wispr(Dictation::start()?),
        _ => return Err(format!("Pilot cannot listen with {source}")),
    };
    let begun = Instant::now();
    let mut detector = Detector::new(continuous);
    let mut sound: Vec<i16> = Vec::new();
    let mut discarded = 0;
    let mut listening = false;
    let mut levelled = 0;
    let mut previews = 0;
    let mut preview: Option<Preview> = None;
    let mut reading: Option<(Transcription, usize, u64)> = None;
    // Apart from the previews' numbers.
    let mut final_pass = 1 << 32;
    let mut previewed_speech = 0;
    let mut partial = String::new();
    let mut pause_words = None;
    // `partial` holds everything said up to this point of the sound.
    let mut whole_words = None;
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
                let starting = continuous && detector.started().is_none();
                detector.push(&chunk);
                if starting && detector.started().is_some() {
                    out.send(Event::Speaking);
                }
                // A correction can start while the local decoder is still busy.
                // Keep the original audio and read the extended sentence again.
                if reading.as_ref().is_some_and(|(_, last, _)| detector.last_speech() > *last) {
                    reading = None;
                    likely = false;
                    pause_words = None;
                    out.send(Event::Resumed);
                    out.send(Event::Listening);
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
            Ok(Msg::Words { pass, result }) if reading.as_ref().is_some_and(|r| r.2 == pass) => {
                return result.map(|w| Some(said(w)));
            }
            Ok(Msg::Words { pass, result }) if pass == previews => {
                if let Some(read) = preview.take()
                    && let Ok(words) = result
                    && !words.is_empty()
                {
                    if words != partial {
                        out.send(Event::Partial(words.clone()));
                        partial = words;
                    }
                    if read.in_pause && read.last_speech == detector.last_speech() {
                        pause_words = Some(read.last_speech);
                        whole_words = read.whole.then_some(read.last_speech);
                    }
                }
            }
            // Wispr Flow was stopped with its own shortcut and has pasted already.
            Ok(Msg::Field(text)) if !continuous => {
                if let Engine::Wispr(d) = &mut engine
                    && wispr::dictating() == Some(false)
                    && !text.trim().is_empty()
                {
                    d.delivered();
                    out.send(Event::Ended(detector.quiet_ms()));
                    return Ok(Some(said(crate::clean(&text))));
                }
            }
            Ok(Msg::Field(_) | Msg::Focused(_) | Msg::Words { .. }) | Err(RecvTimeoutError::Timeout) => {}
        }

        if !listening {
            let ready = !sound.is_empty()
                && match &mut engine {
                    Engine::Voxtype => true,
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
                // Never say it listens when nothing answers.
                Engine::Wispr(_) if wispr::dictating().is_none() => return Err("Wispr Flow stopped answering".into()),
                Engine::Wispr(_) if continuous && wispr::dictating() != Some(true) => return Ok(Some(Event::Nothing)),
                Engine::Wispr(_) if wispr::dictating() == Some(false) => {
                    out.send(Event::Ended(detector.quiet_ms()));
                    return collect(engine, mic, inbox, out, true, continuous);
                }
                _ => {}
            }
        }

        if reading.is_some() { continue; }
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
        let over = by_hand || (opts.auto_stop && detector.at_end(opts.silence_ms)) || samples >= LONGEST;
        if over && loud() {
            return Ok(Some(Event::Nothing));
        }
        // A bit of the video taken for speech would end the turn with nothing
        // said, and the person's next words would be lost while it is read.
        let speaker_echo = || {
            if !continuous || opts.mic != crate::echo::NODE {
                return false;
            }
            let ago = sound.len().saturating_sub(from) * 1000 / RATE + 1000;
            Instant::now().checked_sub(Duration::from_millis(ago as u64)).is_some_and(|since| !crate::echo::vouched(since))
        };
        if over && !by_hand && speaker_echo() {
            detector.reset();
            waiting_since = sound.len();
            preview = None;
            pause_words = None;
            partial.clear();
            if likely {
                likely = false;
                out.send(Event::Resumed);
            }
            continue;
        }

        if over {
            out.send(Event::Ended(quiet));
            if matches!(engine, Engine::Wispr(_)) {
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
            // The last sounds may be unvoiced or too soft for the detector.
            // Only the final pass gets every captured sample, including the tail.
            if continuous && local.is_some() && !by_hand && samples < LONGEST {
                // The same sound has been read, or is being read: not twice.
                let last = detector.last_speech();
                if whole_words == Some(last) {
                    return Ok(Some(said(partial.clone())));
                }
                if let Some(read) = preview.take().filter(|p| p.whole && p.last_speech == last) {
                    out.send(Event::Transcribing);
                    reading = Some((read._reading, last, previews));
                    continue;
                }
                final_pass += 1;
                out.send(Event::Transcribing);
                let decoder = Transcription::start(final_pass, &sound[from..], to.clone(), None);
                reading = Some((decoder, detector.last_speech(), final_pass));
                continue;
            }
            drop(mic);
            drop(preview);
            out.send(Event::Transcribing);
            let pass = final_pass + 1;
            let start = if continuous { from } else { 0 };
            let _reading = Transcription::start(pass, &sound[start..], to, None);
            return finish_reading(inbox, pass);
        }

        let Some(local) = &local else { continue };
        let last_speech = detector.last_speech();
        if pause_words != Some(last_speech) {
            pause_words = None;
            if likely {
                likely = false;
                out.send(Event::Resumed);
            }
        } else if !likely && quiet >= LIKELY_MS {
            likely = true;
            out.send(Event::Likely(partial.clone()));
        }
        if preview.as_ref().is_some_and(|p| p.launched.elapsed() >= PREVIEW_TIMEOUT) {
            preview = None;
        }
        let length = sound.len().saturating_sub(from);
        // A pause may be the end: read all of it now, not after the silence.
        let paused = continuous && quiet >= WHOLE_PAUSE_MS && last_speech > previewed_speech.max(discarded + from) && length <= MAX_PREVIEW;
        if paused
            || preview.is_none()
                && previews < MAX_PREVIEWS
                && (FIRST_PREVIEW..=MAX_PREVIEW).contains(&length)
                && last_speech.saturating_sub(previewed_speech.max(discarded + from)) >= PREVIEW_GROWTH
            && !speaker_echo()
        {
            previews += 1;
            previewed_speech = last_speech;
            preview = Some(Preview {
                launched: Instant::now(),
                _reading: Transcription::start(previews, &sound[from..], to.clone(), Some(local)),
                last_speech,
                in_pause: quiet >= PREVIEW_PAUSE_MS,
                whole: paused,
            });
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

fn finish_reading(inbox: &Receiver<Msg>, pass: u64) -> Result<Option<Event>, String> {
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
            Engine::Voxtype => {}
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
            Engine::Voxtype => return Ok(None),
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
