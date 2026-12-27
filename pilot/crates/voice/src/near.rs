//! Whether the person is speaking over what the speakers play.
//!
//! The echo canceller can erase a voice that is no louder than a video, so the
//! cleaned microphone cannot tell. The raw one can: the speakers' own signal is
//! known, and so, from the last seconds, is how loud it arrives at the
//! microphone. Sound well above that is someone in the room.
use std::collections::VecDeque;

/// 16 kHz sound: a frame of 100 ms, a new one every 50 ms.
const FRAME: usize = 1600;
const STEP: usize = 800;
/// The speakers reach the microphone a little late: their loudest of this many
/// frames is what may be arriving now.
const LATE: usize = 7;
/// How the speakers usually arrive is learned over this many frames, 6 s.
const PAST: usize = 120;
/// This far above the usual, for this many frames in a row, is a voice.
const OVER_DB: f32 = 4.0;
const RUN: u32 = 3;
/// Quieter than this at the microphone is nobody speaking to it (-25 dB).
const AUDIBLE: f32 = 0.003;
/// With the speakers quieter than this they are not playing (-50 dB).
const PLAYING: f32 = 0.00001;

#[derive(Default)]
struct Power {
    rest: Vec<f32>,
    last: (f32, f32),
}

impl Power {
    /// The power of each new frame, without rumble and hum.
    fn push(&mut self, sound: &[i16]) -> Vec<f32> {
        for &s in sound {
            let x = f32::from(s) / 32768.0;
            let y = 0.9 * (self.last.1 + x - self.last.0);
            self.last = (x, y);
            self.rest.push(y);
        }
        let mut out = Vec::new();
        while self.rest.len() >= FRAME {
            out.push(self.rest[..FRAME].iter().map(|v| v * v).sum::<f32>() / FRAME as f32);
            self.rest.drain(..STEP);
        }
        out
    }
}

#[derive(Default)]
pub struct Near {
    mic: Power,
    speakers: Power,
    played: VecDeque<f32>,
    usual: VecDeque<f32>,
    run: u32,
}

impl Near {
    /// What the speakers are playing, as it comes.
    pub fn speakers(&mut self, sound: &[i16]) {
        for power in self.speakers.push(sound) {
            self.played.push_back(power);
            if self.played.len() > LATE {
                self.played.pop_front();
            }
        }
    }

    /// Whether the speakers are playing something now.
    pub fn playing(&self) -> bool {
        self.played.iter().any(|&power| power >= PLAYING)
    }

    /// What the raw microphone hears. True while someone speaks over the speakers.
    pub fn mic(&mut self, sound: &[i16]) -> bool {
        let mut speaking = false;
        for power in self.mic.push(sound) {
            let expected = self.played.iter().copied().fold(0.0, f32::max);
            if expected < PLAYING {
                self.run = 0;
                continue;
            }
            let ratio = 10.0 * ((power + 1e-9) / (expected + 1e-9)).log10();
            let mut sorted: Vec<f32> = self.usual.iter().copied().collect();
            sorted.sort_by(f32::total_cmp);
            let usual = sorted.get(sorted.len() * 3 / 4).copied().unwrap_or(ratio);
            self.run = if ratio - usual > OVER_DB && power > AUDIBLE { self.run + 1 } else { 0 };
            speaking |= self.run >= RUN;
            self.usual.push_back(ratio);
            if self.usual.len() > PAST {
                self.usual.pop_front();
            }
        }
        speaking
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn noise(seed: &mut u32, level: f32, n: usize) -> Vec<f32> {
        (0..n)
            .map(|_| {
                *seed ^= *seed << 13;
                *seed ^= *seed >> 17;
                *seed ^= *seed << 5;
                (*seed as f32 / u32::MAX as f32 - 0.5) * 2.0 * level
            })
            .collect()
    }

    fn pcm(sound: &[f32]) -> Vec<i16> {
        sound.iter().map(|v| (v.clamp(-1.0, 1.0) * 32767.0) as i16).collect()
    }

    /// Seconds in which someone was found speaking: the video arrives at the
    /// microphone at 0.8 of its level, and a voice is added from 4 s to 6 s.
    fn found(voice: f32, video: impl Fn(usize) -> f32) -> Vec<usize> {
        let mut near = Near::default();
        let (mut a, mut b) = (7, 99);
        let mut out = Vec::new();
        for tenth in 0..80 {
            let played = noise(&mut a, video(tenth), 1600);
            let mut heard: Vec<f32> = played.iter().map(|v| v * 0.8).collect();
            if (40..60).contains(&tenth) {
                for (h, v) in heard.iter_mut().zip(noise(&mut b, voice, 1600)) {
                    *h += v;
                }
            }
            near.speakers(&pcm(&played));
            if near.mic(&pcm(&heard)) && out.last() != Some(&(tenth / 10)) {
                out.push(tenth / 10);
            }
        }
        out
    }

    #[test]
    fn a_voice_over_a_video_is_found() {
        assert_eq!(found(0.8, |_| 0.4), [4, 5]);
        // The video alone, also when it gets louder and quieter or is turned down.
        assert!(found(0.0, |t| if t % 7 < 3 { 0.5 } else { 0.2 }).is_empty());
        assert!(found(0.0, |t| if t < 40 { 0.5 } else { 0.15 }).is_empty());
        // Nothing playing: nothing to tell apart.
        assert!(found(0.8, |_| 0.0).is_empty());
    }
}
