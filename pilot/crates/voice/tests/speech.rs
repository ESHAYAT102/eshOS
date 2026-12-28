//! The end-of-speech detector, on made-up and recorded sound.
use pilot_voice::{Detector, Heard};

const RATE: usize = 16_000;

/// Repeatable noise, -1..1.
struct Noise(u32);
impl Noise {
    fn next(&mut self) -> f32 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 17;
        self.0 ^= self.0 << 5;
        self.0 as f32 / u32::MAX as f32 * 2.0 - 1.0
    }
}

fn sound(ms: usize, mut f: impl FnMut(f32) -> f32) -> Vec<i16> {
    (0..RATE * ms / 1000).map(|i| (f(i as f32 / RATE as f32).clamp(-1.0, 1.0) * 32767.0) as i16).collect()
}

/// A buzz at a voice's pitch, in syllables of 180 ms with 60 ms between.
fn voice(ms: usize, loud: f32) -> Vec<i16> {
    sound(ms, |t| {
        let pitch = 120.0 + 15.0 * (t * 3.0).sin();
        let tone: f32 = (1..12).map(|h| (t * pitch * h as f32 * std::f32::consts::TAU).sin() / h as f32).sum();
        if t % 0.24 < 0.18 { tone * loud * 0.4 } else { 0.0 }
    })
}

/// A laptop fan: a rumble with a blade tone in it.
fn fan(ms: usize, loud: f32) -> Vec<i16> {
    let (mut n, mut low) = (Noise(7), 0.0);
    sound(ms, |t| {
        low = low * 0.9 + n.next() * 0.1;
        low * loud * 3.0 + (t * 230.0 * std::f32::consts::TAU).sin() * loud * 0.3
    })
}

/// Typing: a burst that dies away in some 15 ms, eight times a second.
fn keys(ms: usize, loud: f32) -> Vec<i16> {
    let mut n = Noise(99);
    sound(ms, |t| n.next() * loud * (-(t % 0.125) / 0.005).exp())
}

fn mix(a: &[i16], b: &[i16]) -> Vec<i16> {
    (0..a.len().max(b.len())).map(|i| a.get(i).unwrap_or(&0).saturating_add(*b.get(i).unwrap_or(&0))).collect()
}

/// When speech starts and when a pause of `silence` ends it, in ms.
fn times(sound: &[i16], silence: u64) -> (Option<usize>, Option<usize>) {
    let mut d = Detector::default();
    let (mut started, mut at) = (None, 0);
    for chunk in sound.chunks(320) {
        at += chunk.len();
        if d.push(chunk) == Heard::Started {
            started = Some(at * 1000 / RATE);
        }
        if started.is_some() && d.quiet_ms() >= silence {
            return (started, Some(at * 1000 / RATE));
        }
    }
    (started, None)
}

#[test]
fn silence_fans_and_typing_are_not_speech() {
    for (name, s) in [
        ("silence", vec![0; RATE * 9]),
        ("quiet fan", fan(9000, 0.003)),
        ("loud fan", fan(9000, 0.03)),
        ("typing", keys(9000, 0.4)),
        ("typing by a fan", mix(&fan(9000, 0.01), &keys(9000, 0.2))),
    ] {
        assert_eq!(times(&s, 900).0, None, "{name}");
    }
}

#[test]
fn a_voice_starts_and_ends() {
    for (name, loud, room) in [
        ("plain", 0.3, vec![0; RATE * 6]),
        ("soft", 0.012, fan(6000, 0.0006)),
        ("by a fan", 0.2, fan(6000, 0.02)),
        ("while typing goes on", 0.3, mix(&fan(6000, 0.003), &keys(6000, 0.1))),
    ] {
        let mut s = vec![0; RATE];
        s.extend(voice(2000, loud));
        let (start, end) = times(&mix(&s, &room), 900);
        let (start, end) = (start.expect(name), end.expect(name));
        assert!((1000..1400).contains(&start), "{name} started at {start}");
        // Speech ends near 3 s, so the pause is over near 3.9 s.
        assert!((3800..4100).contains(&end), "{name} ended at {end}");
    }
}

#[test]
fn speaking_at_once_and_pausing_shortly_is_one_request() {
    let mut s = voice(1000, 0.3);
    s.extend(vec![0; RATE * 6 / 10]);
    s.extend(voice(1000, 0.3));
    s.extend(vec![0; RATE * 2]);
    let (start, end) = times(&s, 900);
    assert!(start.unwrap() < 400);
    assert!((3300..3700).contains(&end.unwrap()), "{end:?}");
}

#[test]
fn a_long_whisper_does_not_end_after_its_first_syllables() {
    let mut n = Noise(47);
    let mut s = vec![0; RATE / 2];
    s.extend(sound(2200, |t| if t % 0.20 < 0.17 { n.next() * 0.015 } else { 0.0 }));
    s.extend(vec![0; RATE * 2]);
    let (start, end) = times(&s, 900);
    assert!(start.unwrap() < 1000);
    assert!((3400..3800).contains(&end.unwrap()), "{end:?}");
}

#[test]
fn a_recorded_sentence() {
    // "Close this window.", 1.4 s, spoken by a computer voice.
    let clip = include_bytes!("close.wav");
    let speech: Vec<i16> = clip[44..].chunks_exact(2).map(|b| i16::from_le_bytes([b[0], b[1]])).collect();
    for (name, scale, room) in [("plain", 1, 0.001), ("soft", 20, 0.0005), ("by a fan", 2, 0.02)] {
        let mut s = vec![0i16; RATE / 2];
        s.extend(speech.iter().map(|v| v / scale));
        s.extend(vec![0; RATE * 2]);
        let (start, end) = times(&mix(&s, &fan(s.len() * 1000 / RATE, room)), 900);
        let end = end.expect(name);
        assert!(start.expect(name) < 1000, "{name}: {start:?}");
        assert!((2300..2900).contains(&end), "{name} ended at {end}");
    }
}
