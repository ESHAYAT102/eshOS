//! Measures dictation on recorded clips, end to end.
//!
//!   voice-bench SOURCE MIC RUNS CLIP.filter(|w| !w.is_empty() && *w != "percent").map(|w| match w { "ten" => "10", "thirty" => "30", "three" => "3", w => w }.into())av…
//!
//! MIC is `play:SINK` (the clip is played into that PipeWire sink and its monitor
//! is recorded; `play:SINK:SOURCE` records another source, `play:SINK:` the
//! default one) or `file`. Next to each clip
//! lies a .txt with its words. Use a PipeWire of its own, never the desktop's.
use pilot_voice::{Capture, Event, Options};
use std::process::Command;
use std::time::{Duration, Instant};

/// `VOICE_SILENCE` in ms, or as in Pilot's settings.
fn silence() -> u64 {
    std::env::var("VOICE_SILENCE").ok().and_then(|s| s.parse().ok()).unwrap_or(900)
}

fn words(s: &str) -> Vec<String> {
    let plain = s.to_lowercase().replace("percent", "").replace("thirty", "30").replace("three", "3").replace("ten ", "10 ");
    plain.split(|c: char| !c.is_alphanumeric() && c != '\'').filter(|w| !w.is_empty()).map(String::from).collect()
}

/// Words added, missing or wrong.
fn errors(want: &[String], got: &[String]) -> usize {
    let mut row: Vec<usize> = (0..=got.len()).collect();
    for (i, w) in want.iter().enumerate() {
        let mut corner = row[0];
        row[0] = i + 1;
        for (j, g) in got.iter().enumerate() {
            let cost = (corner + (w != g) as usize).min(row[j] + 1).min(row[j + 1] + 1);
            corner = std::mem::replace(&mut row[j + 1], cost);
        }
    }
    row[got.len()]
}

fn spread(name: &str, mut ms: Vec<u128>) {
    ms.sort();
    if let (Some(best), Some(worst)) = (ms.first(), ms.last()) {
        println!("{name:<34} n={:<3} median {:>5} ms  best {best:>5}  worst {worst:>5}", ms.len(), ms[ms.len() / 2]);
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args == ["detect"] {
        println!("{:#?}\ndefault: {:?}\nmicrophones: {}", pilot_voice::detect(), pilot_voice::pick("").map(|s| s.id), pilot_voice::mics().len());
        return;
    }
    let [source, mic, runs, clips @ ..] = &args[..] else { panic!("voice-bench SOURCE MIC RUNS CLIP.wav…") };
    let runs: usize = runs.parse().unwrap();
    let (mut listening, mut partial, mut likely) = (vec![], vec![], vec![]);
    let (mut endpoint, mut after_endpoint, mut fin) = (vec![], vec![], vec![]);
    let (mut wrong, mut total, mut failed) = (0, 0, 0);
    for clip in clips.iter().cycle().take(runs.max(clips.len())) {
        let text = std::fs::read_to_string(clip.replace(".wav", ".txt")).unwrap();
        let bytes = std::fs::read(clip).unwrap();
        let samples: Vec<i32> = bytes[44..].chunks_exact(2).map(|b| i16::from_le_bytes([b[0], b[1]]) as i32).collect();
        // Speech ends where the clip was last louder than a hundredth of full scale.
        let length = Duration::from_millis(samples.len() as u64 / 16);
        let end = Duration::from_millis(samples.iter().rposition(|s| s.abs() > 330).unwrap() as u64 / 16);
        let (sink, from) = match mic.strip_prefix("play:").map(|s| s.split_once(':').unwrap_or((s, "monitor"))) {
            Some((sink, "monitor")) => (Some(sink), format!("{sink}.monitor")),
            Some((sink, from)) => (Some(sink), from.to_string()),
            None => (None, format!("file:{clip}")),
        };
        let opts = Options {
            source: source.clone(),
            mic: from,
            silence_ms: silence(),
            auto_stop: true,
        };
        let begun = Instant::now();
        let (_capture, events) = Capture::start(opts).unwrap();
        let mut spoken = begun;
        let mut player: Option<std::thread::JoinHandle<Instant>> = None;
        let mut first_partial = None;
        let mut first_likely = None;
        let mut decided = None;
        let mut heard = String::new();
        for event in events {
            let now = Instant::now();
            match event {
                Event::Listening => {
                    listening.push(begun.elapsed().as_millis());
                    if let Some(sink) = sink {
                        let mut p = Command::new("pw-play").args(["--target", sink, clip]).spawn().unwrap();
                        // The player ends with the clip, which tells when the last sound was heard.
                        player = Some(std::thread::spawn(move || {
                            let _ = p.wait();
                            Instant::now()
                        }));
                    }
                }
                Event::Partial(_) => { first_partial.get_or_insert(now); }
                Event::Likely(_) => first_likely = Some(now),
                Event::Resumed => first_likely = None,
                Event::Ended(_) => decided = Some(now),
                Event::Final(t) => {
                    heard = t;
                    spoken = now;
                }
                Event::Nothing | Event::Error(_) => println!("  {event:?}"),
                _ => {}
            }
        }
        let (want, got) = (words(&text), words(&heard));
        let bad = errors(&want, &got);
        total += want.len();
        wrong += bad;
        if heard.is_empty() {
            failed += 1;
            continue;
        }
        let ended = match player {
            Some(p) => p.join().unwrap() - (length - end),
            None => begun + end,
        };
        let since = |t: Instant| t.saturating_duration_since(ended).as_millis();
        fin.push(since(spoken));
        if let Some(p) = first_partial {
            partial.push(p.duration_since(begun).as_millis());
        }
        if let Some(l) = first_likely {
            likely.push(since(l));
        }
        if let Some(at) = decided {
            endpoint.push(since(at));
            after_endpoint.push(spoken.saturating_duration_since(at).as_millis());
        }
        if bad > 0 {
            println!("  {bad} wrong: {heard}");
        }
    }
    println!("{source} through {mic}, silence {} ms, {failed} failed", silence());
    spread("start -> Listening", listening);
    spread("start -> first Partial", partial);
    spread("end of speech -> Likely", likely);
    spread("end of speech -> Ended", endpoint);
    spread("end of speech -> Final", fin);
    spread("Ended -> Final", after_endpoint);
    println!("words right: {} of {total} ({:.1} %)", total - wrong.min(total), 100.0 - wrong as f32 * 100.0 / total as f32);
}
