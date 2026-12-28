//! Needs real services, so all of it is ignored by default. Run in a lab, never
//! on the desktop in use, one test at a time:
//!
//!   cargo test -p pilot-voice --test lab -- --ignored --test-threads=1 NAME
//!
//! voxtype_*: file clips need only a local VoxType model; the labmic tests
//!   need a daemon and PipeWire of their own, with a null sink called labmic.
//! wispr_*: a nested Hyprland, and PILOT_BUSCTL set to the fake-wispr example.
use pilot_voice::{Capture, Event, Events, Options};
use std::io::{BufRead, BufReader};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

const RATE: usize = 16_000;
const CLIP: &[u8] = include_bytes!("close.wav");

fn options(source: &str, mic: &str) -> Options {
    Options { source: source.into(), mic: mic.into(), silence_ms: 900, auto_stop: true }
}

/// The clip, once for each pause that follows it, as a WAV file.
fn clip(name: &str, pauses_ms: &[usize]) -> String {
    let mut sound = vec![0u8; RATE / 5 * 2];
    for ms in pauses_ms {
        sound.extend(&CLIP[44..]);
        sound.extend(vec![0; RATE * ms / 1000 * 2]);
    }
    let mut file = CLIP[..40].to_vec();
    file.extend((sound.len() as u32).to_le_bytes());
    file.extend(sound);
    let path = std::env::temp_dir().join(format!("pilot-voice-{}-{name}.wav", std::process::id()));
    std::fs::write(&path, file).unwrap();
    path.display().to_string()
}

/// Every event but the level, to the end.
fn all(events: Events) -> Vec<Event> {
    events.filter(|e| !matches!(e, Event::Level(_) | Event::Ended(_))).collect()
}

fn state() -> String {
    let dir = std::env::var("XDG_RUNTIME_DIR").unwrap();
    std::fs::read_to_string(format!("{dir}/voxtype/state")).unwrap_or_default()
}

/// Cancels at many moments. Not one event may follow.
fn cancels(source: &str, mic: &str) {
    for ms in [0, 5, 20, 60, 120, 200, 400, 800, 1300, 1700, 2000, 2300, 2600] {
        let (capture, events) = Capture::start(options(source, mic)).unwrap();
        let begun = Instant::now();
        let mut player = None;
        let mut seen = Vec::new();
        while let Some(left) = Duration::from_millis(ms).checked_sub(begun.elapsed()) {
            match events.recv_timeout(left) {
                Ok(Event::Level(_)) => {}
                Ok(e) => {
                    if e == Event::Listening && source == "voxtype" {
                        player = Some(Command::new("pw-play").args(["--target", "labmic", &clip("cancel", &[0])]).spawn().unwrap());
                    }
                    seen.push(e);
                }
                Err(_) => break,
            }
        }
        let finished = seen.iter().any(|e| matches!(e, Event::Final(_)));
        let asked = Instant::now();
        capture.cancel();
        let took = asked.elapsed();
        while let Ok(e) = events.recv_timeout(Duration::from_secs(4)) {
            panic!("{e:?} came after a cancel at {ms} ms");
        }
        println!("cancel at {ms} ms, returned in {took:?}, had seen {seen:?}{}", if finished { " (was over)" } else { "" });
        if let Some(mut p) = player {
            let _ = p.wait();
        }
    }
}

#[test]
#[ignore]
fn voxtype_cancel_leaves_nothing() {
    cancels("voxtype", "labmic.monitor");
    // Its transcription could still end now.
    std::thread::sleep(Duration::from_secs(2));
    assert_eq!(state(), "idle");
    let dir = std::env::var("XDG_RUNTIME_DIR").unwrap() + "/eshos-pilot-voice";
    let left: Vec<_> = std::fs::read_dir(dir).unwrap().flatten().map(|f| f.file_name()).collect();
    let mine = std::process::id().to_string();
    assert!(!left.iter().any(|f| f.to_string_lossy().starts_with(&mine)), "{left:?}");
}

#[test]
#[ignore]
fn voxtype_starts_again_right_after_a_cancel() {
    for _ in 0..5 {
        let (first, _events) = Capture::start(options("voxtype", "labmic.monitor")).unwrap();
        std::thread::sleep(Duration::from_millis(250));
        first.cancel();
        let (_second, events) = Capture::start(options("voxtype", "labmic.monitor")).unwrap();
        let heard = events.recv_timeout(Duration::from_secs(4));
        assert_eq!(heard, Ok(Event::Listening));
    }
    // The last one lets go in the background.
    std::thread::sleep(Duration::from_secs(1));
    assert_eq!(state(), "idle");
}

#[test]
#[ignore]
fn voxtype_goes_on_after_a_short_pause() {
    let mic = format!("file:{}", clip("two", &[500, 0]));
    let (_capture, events) = Capture::start(options("voxtype", &mic)).unwrap();
    let seen = all(events);
    println!("{seen:?}");
    // One request, both sentences: the pause did not end it.
    let Some(Event::Final(text)) = seen.last() else { panic!("no words") };
    assert_eq!(text.to_lowercase().matches("close this window").count(), 2, "{text}");
}

#[test]
#[ignore = "requires VoxType with a local model and no cloud fallback"]
fn voxtype_reads_a_real_partial_before_the_complete_request() {
    let file = clip("preview", &[500, 0]);
    let mic = format!("file:{file}");
    let opts = Options { silence_ms: 1600, ..options("voxtype", &mic) };
    let (_capture, events) = Capture::start(opts).unwrap();
    let seen: Vec<_> = events.filter(|e| !matches!(e, Event::Level(_))).collect();
    std::fs::remove_file(file).unwrap();
    println!("{seen:?}");

    let ended = seen.iter().position(|e| matches!(e, Event::Ended(1600..))).expect("no speech endpoint");
    assert!(seen[..ended].iter().any(|e| matches!(e, Event::Partial(text) if text.to_lowercase().contains("close this"))));
    assert!(seen[ended + 1..].iter().all(|e| !matches!(e, Event::Partial(_))));
    let Some(Event::Final(text)) = seen.last() else { panic!("no final transcript") };
    assert_eq!(text.to_lowercase().matches("close this window").count(), 2, "{text}");
}

#[test]
#[ignore]
fn voxtype_in_a_conversation_has_the_words_soon_after_the_turn() {
    let mic = format!("file:{}", clip("talk", &[500, 0]));
    let (_capture, events) = Capture::start_continuous(options("voxtype", &mic), false).unwrap();
    let mut ended = None;
    for event in events {
        match event {
            Event::Ended(_) => ended = Some(Instant::now()),
            Event::Final(text) => {
                println!("words {} ms after the turn ended: {text}", ended.unwrap().elapsed().as_millis());
                assert_eq!(text.to_lowercase().matches("close this window").count(), 2, "{text}");
                return;
            }
            _ => {}
        }
    }
    panic!("no words");
}

#[test]
#[ignore]
fn voxtype_hears_nothing_in_silence() {
    let begun = Instant::now();
    let (_capture, events) = Capture::start(options("voxtype", &format!("file:{}", clip("none", &[])))).unwrap();
    assert_eq!(all(events), [Event::Listening, Event::Nothing]);
    assert!((7500..9000).contains(&begun.elapsed().as_millis()));
}

#[test]
#[ignore]
fn voxtype_finishes_by_hand() {
    let (capture, events) = Capture::start(options("voxtype", &format!("file:{}", clip("hand", &[0])))).unwrap();
    std::thread::sleep(Duration::from_millis(1650));
    capture.finish();
    let asked = Instant::now();
    let seen = all(events);
    println!("{:?} after finish: {seen:?}", asked.elapsed());
    assert!(matches!(seen.last(), Some(Event::Final(t)) if t.to_lowercase().contains("close this window")));
}

/// Types into a real focused field through the clipboard, `runs` times.
fn wispr(runs: usize) {
    let qml = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/field.qml");
    for _ in 0..runs {
        let mut shell = Command::new("quickshell").args(["-p", qml]).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().unwrap();
        let mut lines = BufReader::new(shell.stdout.take().unwrap()).lines().map_while(Result::ok);
        assert!(lines.any(|l| l.contains("READY")));
        Command::new("wl-copy").arg("the person's own").stdout(Stdio::null()).stderr(Stdio::null()).status().unwrap();
        let (capture, events) = Capture::start(options("wispr", &format!("file:{}", clip("wispr", &[0])))).unwrap();
        let reader = std::thread::spawn(move || {
            for text in lines.filter_map(|l| l.split_once("FIELD:").map(|(_, t)| t.to_string())) {
                capture.field(&text);
            }
        });
        let mut stopped = Instant::now();
        let mut seen = Vec::new();
        for e in events.filter(|e| !matches!(e, Event::Level(_) | Event::Ended(_))) {
            if e == Event::Transcribing {
                stopped = Instant::now();
            }
            seen.push(e);
        }
        println!("{:?} after its stop: {seen:?}", stopped.elapsed());
        std::thread::sleep(Duration::from_millis(500));
        let _ = shell.kill();
        let _ = shell.wait();
        reader.join().unwrap();
        assert_eq!(seen, [Event::Listening, Event::Transcribing, Event::Final("Open the settings".into())]);
        let clipboard = Command::new("wl-paste").arg("--no-newline").output().unwrap().stdout;
        assert_eq!(String::from_utf8_lossy(&clipboard), "the person's own");
    }
}

/// Only a delivery into the field counts. Never infer speech from clipboard contents.
#[test]
#[ignore]
fn wispr_delivers() {
    wispr(10);
}

#[test]
#[ignore]
fn wispr_cancel_leaves_nothing() {
    cancels("wispr", &format!("file:{}", clip("wc", &[0])));
}
