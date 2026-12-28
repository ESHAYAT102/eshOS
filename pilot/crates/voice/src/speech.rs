//! Finds where speech starts and ends in 16 kHz sound.
//!
//! A frame counts as voiced when it repeats itself at a voice's pitch and rises
//! above the room's own noise. A fan is steady, so the noise floor swallows it;
//! a key click is loud but short and has no pitch.
use std::collections::VecDeque;

pub const RATE: usize = 16_000;
/// 10 ms.
const HOP: usize = 160;
/// Sound for the pitch: 40 ms at a quarter of the rate.
const PITCH: usize = 160;
/// How far back the quietest moment is looked for: 3 s, in steps of 100 ms.
const FLOOR_STEPS: usize = 30;
/// Never end on a short gap between syllables, even with a very low setting.
const MIN_QUIET_MS: u64 = 650;
const PAUSE_MARGIN_MS: u64 = 250;
const MAX_EXTRA_MS: u64 = 400;

/// What the newest sound changed.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Heard {
    Nothing,
    /// Speech began.
    Started,
}

pub struct Detector {
    strict: bool,
    rest: Vec<i16>,
    // High-pass filter, against rumble and mains hum.
    x: [f32; 2],
    y: [f32; 2],
    slow: VecDeque<f32>,
    power: VecDeque<f32>,
    steps: VecDeque<f32>,
    frames: u64,
    /// Of the last 40 frames: (voiced, clearly louder than the room).
    recent: VecDeque<(bool, bool)>,
    loud_run: u32,
    voiced_total: u32,
    started: Option<u64>,
    whispering: bool,
    last: u64,
    last_voiced: u64,
    longest_pause_ms: u64,
    db: f32,
}

impl Default for Detector {
    fn default() -> Self {
        Detector {
            strict: false,
            rest: Vec::new(),
            x: [0.0; 2],
            y: [0.0; 2],
            slow: VecDeque::from(vec![0.0; PITCH]),
            power: VecDeque::new(),
            steps: VecDeque::new(),
            frames: 0,
            recent: VecDeque::new(),
            loud_run: 0,
            voiced_total: 0,
            started: None,
            whispering: false,
            last: 0,
            last_voiced: 0,
            longest_pause_ms: 0,
            db: -90.0,
        }
    }
}

impl Detector {
    pub(crate) fn new(strict: bool) -> Self {
        Self { strict, ..Self::default() }
    }

    pub fn push(&mut self, sound: &[i16]) -> Heard {
        let mut rest = std::mem::take(&mut self.rest);
        rest.extend_from_slice(sound);
        let before = self.started.is_some();
        let mut frames = rest.chunks_exact(HOP);
        for frame in &mut frames {
            self.frame(frame);
        }
        self.rest = frames.remainder().to_vec();
        if !before && self.started.is_some() { Heard::Started } else { Heard::Nothing }
    }

    fn frame(&mut self, frame: &[i16]) {
        // Second-order Butterworth high-pass at 100 Hz.
        const B: f32 = 0.972_613;
        const A1: f32 = -1.944_477;
        const A2: f32 = 0.945_976;
        let (mut sum, mut quarter) = (0.0, 0.0);
        for (i, &s) in frame.iter().enumerate() {
            let x = s as f32 / 32768.0;
            let y = B * (x - 2.0 * self.x[0] + self.x[1]) - A1 * self.y[0] - A2 * self.y[1];
            self.x = [x, self.x[0]];
            self.y = [y, self.y[0]];
            sum += y * y;
            quarter += y;
            if i % 4 == 3 {
                self.slow.pop_front();
                self.slow.push_back(quarter / 4.0);
                quarter = 0.0;
            }
        }
        self.frames += 1;
        let power = sum / HOP as f32;
        self.db = 10.0 * (power + 1e-9).log10();
        self.power.push_back(power);
        if self.power.len() > 5 {
            self.power.pop_front();
        }
        let smooth = 10.0 * (self.power.iter().sum::<f32>() / self.power.len() as f32 + 1e-9).log10();
        // The first frames hold the filter settling and are no measure of the room.
        if self.frames > 3 {
            if self.steps.is_empty() || self.frames % 10 == 0 {
                self.steps.push_back(smooth);
                if self.steps.len() > FLOOR_STEPS {
                    self.steps.pop_front();
                }
            } else if let Some(step) = self.steps.back_mut() {
                *step = step.min(smooth);
            }
        }
        let over = self.db - self.floor();
        let voiced = over > 7.0 && self.db > -62.0 && self.pitch() > 0.5;
        let loud = over > 10.0 && self.db > -58.0;
        self.loud_run = if loud { self.loud_run + 1 } else { 0 };
        self.recent.push_back((voiced, loud));
        if self.recent.len() > 40 {
            self.recent.pop_front();
        }
        let newest = |n: usize, f: fn(&(bool, bool)) -> bool| self.recent.iter().rev().take(n).filter(|r| f(r)).count();
        if voiced {
            self.voiced_total += 1;
        }
        // One voiced frame can be chance; three of the last six are a voice.
        let voice = voiced && newest(6, |r| r.0) >= 3;
        if voice {
            if self.started.is_some() {
                let pause_ms = (self.frames - self.last) * 10;
                self.longest_pause_ms = self.longest_pause_ms.max(pause_ms);
            }
            self.last = self.frames;
            self.last_voiced = self.frames;
            self.whispering = false;
        } else if self.loud_run >= 5 && (self.whispering || self.frames - self.last_voiced < 30) {
            // Whispers and the "s" that ends a word have no pitch.
            self.last = self.frames;
        }
        if self.started.is_none() {
            // Speech without much pitch, such as a whisper, is steadier than typing.
            let pitched = newest(25, |r| r.0) >= 8;
            let whispered = !self.strict && newest(40, |r| r.1) >= 32;
            if pitched || whispered {
                self.whispering = whispered && !pitched;
                self.started = Some(self.frames.saturating_sub(if whispered { 40 } else { 25 }));
                self.last = self.frames;
                self.last_voiced = self.frames;
            }
        }
    }

    /// The room's own noise, in dB: the quietest moment of the last seconds.
    fn floor(&self) -> f32 {
        self.steps.iter().copied().fold(0.0, f32::min).max(-72.0)
    }

    /// How well the last 40 ms repeat at 70 to 400 Hz, 0..1.
    fn pitch(&self) -> f32 {
        let mut s = [0.0f32; PITCH];
        for (to, from) in s.iter_mut().zip(&self.slow) {
            *to = *from;
        }
        let mut best = 0.0f32;
        for lag in 10..=57 {
            let (a, b) = (&s[lag..], &s[..PITCH - lag]);
            let (mut ab, mut aa, mut bb) = (0.0, 1e-9, 1e-9);
            for (x, y) in a.iter().zip(b) {
                ab += x * y;
                aa += x * x;
                bb += y * y;
            }
            best = best.max(ab / (aa * bb as f32).sqrt());
        }
        best
    }

    /// Where speech began, in samples, a little early so that no sound is cut.
    pub fn started(&self) -> Option<usize> {
        self.started.map(|f| (f as usize * HOP).saturating_sub(RATE / 5))
    }

    /// Where speech last was, in samples.
    pub fn last_speech(&self) -> usize {
        self.last as usize * HOP
    }

    /// How long it has been quiet, in ms of sound.
    pub fn quiet_ms(&self) -> u64 {
        (self.frames - self.last) * 10
    }

    /// Give a speaker who already paused mid-request room for another such
    /// pause. At the deadline also give newly voiced frames time to confirm.
    pub(crate) fn at_end(&self, silence_ms: u64) -> bool {
        let base = silence_ms.max(MIN_QUIET_MS);
        let deadline = base.max((self.longest_pause_ms + PAUSE_MARGIN_MS).min(base.saturating_add(MAX_EXTRA_MS)));
        let quiet = self.quiet_ms();
        quiet >= deadline && (quiet >= deadline.saturating_add(60) || !self.recent.iter().rev().take(3).any(|r| r.0))
    }

    /// Whether anything at all was above the room's noise, for a person who
    /// says by hand that they are done.
    pub fn anything(&self) -> bool {
        self.started.is_some() || self.voiced_total >= 3
    }

    /// What was taken for speech was none: wait for it again.
    pub fn reset(&mut self) {
        self.started = None;
        self.whispering = false;
        self.voiced_total = 0;
        self.longest_pause_ms = 0;
        self.recent.clear();
    }

    /// Loudness for the meter, 0..1.
    pub fn level(&self) -> f32 {
        ((self.db - self.floor().max(-60.0) - 3.0) / 32.0).clamp(0.0, 1.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn observed_pauses_extend_the_deadline_and_reset_for_a_new_request() {
        let mut d = Detector { frames: 91, last: 20, longest_pause_ms: 680, ..Detector::default() };
        assert!(!d.at_end(700));
        d.frames = 113;
        assert!(d.at_end(700));
        d.reset();
        assert!(d.at_end(700));
        assert!(!d.at_end(1000));
    }

    #[test]
    fn waits_for_a_possible_resumption_but_not_a_run_of_stray_frames() {
        let mut d = Detector { frames: 65, ..Detector::default() };
        assert!(!d.at_end(900));
        assert!(d.at_end(100));
        d.recent.push_back((true, false));
        assert!(!d.at_end(100));
        d.frames = 71;
        assert!(d.at_end(100));
    }
}
