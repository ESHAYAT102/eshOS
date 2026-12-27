//! The speakers play into a laptop's own microphone, so a video is heard as if
//! the person said it. PipeWire's WebRTC echo canceller takes what the speakers
//! play out of what the microphone hears, and reduces steady noise.
//!
//! It runs as a `pipewire` process of its own for as long as Pilot listens. It
//! reads the speakers' monitor, so no program's sound is rerouted. Its clean
//! microphone is the default one for that time, which is how VoxType and Wispr
//! Flow get it too. If Pilot dies the process dies with it, the node goes and
//! PipeWire falls back to the real microphone; `recover` tidies the choice.
use serde_json::Value;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc::{Sender, channel};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

/// The clean microphone's name.
pub const NODE: &str = "eshos_pilot_mic";
const KEY: &str = "default.configured.audio.source";

pub struct Echo {
    stop: Option<Sender<()>>,
    keeper: Option<JoinHandle<()>>,
}

impl Echo {
    /// Starts it for this microphone (empty: the default one). None when it is
    /// not needed or cannot run: then the plain microphone is heard.
    pub fn start(mic: &str, runtime: &Path) -> Option<Echo> {
        if mic.starts_with("file:") || mic.ends_with(".monitor") || !speakers() {
            return None;
        }
        recover(runtime);
        let real = if mic.is_empty() { run("pactl", &["get-default-source"])? } else { mic.to_string() };
        // The name goes into a configuration file.
        if real.is_empty() || real == NODE || real.ends_with(".monitor") || real.contains(['"', '\\', '\n']) {
            return None;
        }
        std::fs::create_dir_all(runtime).ok()?;
        let file = runtime.join("echo.conf");
        std::fs::write(&file, config(&real)).ok()?;
        let saved = saved(runtime);
        let (ready, started) = channel();
        let (stop, stopped) = channel::<()>();
        // The child is tied to the thread that starts it, so one thread owns it.
        let keeper = std::thread::spawn(move || {
            let child = Command::new("setpriv")
                .args(["--pdeathsig", "TERM", "pipewire", "-c"])
                .arg(&file)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn();
            let Ok(mut child) = child else { return };
            let begun = Instant::now();
            let listed = || run("pactl", &["list", "short", "sources"]).is_some_and(|s| s.split_whitespace().any(|w| w == NODE));
            while !listed() {
                if begun.elapsed() > Duration::from_secs(2) || child.try_wait().ok().flatten().is_some() {
                    let _ = child.kill();
                    let _ = child.wait();
                    return;
                }
                std::thread::sleep(Duration::from_millis(20));
            }
            // What to put back, written first in case this process dies.
            let before = configured().unwrap_or_default();
            if std::fs::write(&saved, &before).is_ok() && run("pactl", &["set-default-source", NODE]).is_some() {
                let _ = ready.send(());
                let _ = stopped.recv();
            }
            restore(&saved);
            let _ = child.kill();
            let _ = child.wait();
        });
        let echo = Echo { stop: Some(stop), keeper: Some(keeper) };
        started.recv_timeout(Duration::from_secs(3)).ok().map(|()| echo)
    }
}

impl Drop for Echo {
    fn drop(&mut self) {
        drop(self.stop.take());
        if let Some(keeper) = self.keeper.take() {
            let _ = keeper.join();
        }
    }
}

/// Puts the chosen microphone back after a run that did not end cleanly.
pub fn recover(runtime: &Path) {
    let saved = saved(runtime);
    // Left mid-session: Wispr Flow was never told to stop, and goes on recording.
    if saved.exists() {
        crate::wispr::cancel();
    }
    restore(&saved);
}

fn saved(runtime: &Path) -> PathBuf {
    runtime.join("echo.previous")
}

fn restore(saved: &Path) {
    let Ok(before) = std::fs::read_to_string(saved) else { return };
    // Left alone if the person has since chosen another.
    if configured().is_some_and(|now| now.contains(NODE)) {
        if before.is_empty() || before.contains(NODE) {
            run("pw-metadata", &["-n", "default", "-d", "0", KEY]);
        } else {
            run("pw-metadata", &["-n", "default", "0", KEY, &before, "Spa:String:JSON"]);
        }
    }
    let _ = std::fs::remove_file(saved);
}

/// The person's chosen default microphone, as PipeWire keeps it.
fn configured() -> Option<String> {
    let all = run("pw-metadata", &["-n", "default", "0", KEY])?;
    let value = all.lines().find(|l| l.contains(KEY))?.split("value:'").nth(1)?;
    Some(value.split("' type:").next()?.to_string())
}

/// Sound that reaches the microphone through the air: not headphones, and not
/// an output with no socket at all.
fn speakers() -> bool {
    let Some(name) = run("pactl", &["get-default-sink"]) else { return false };
    let Some(all) = run("pactl", &["-f", "json", "list", "sinks"]) else { return false };
    let Ok(all) = serde_json::from_str::<Value>(&all) else { return false };
    all.as_array().and_then(|a| a.iter().find(|s| s["name"] == name.as_str())).is_some_and(loud)
}

fn loud(sink: &Value) -> bool {
    let port = sink["active_port"].as_str().unwrap_or("").to_lowercase();
    let form = sink["properties"]["device.form_factor"].as_str().unwrap_or("").to_lowercase();
    !port.is_empty() && ![&port, &form].iter().any(|s| s.contains("head") || s.contains("hands-free"))
}

fn config(mic: &str) -> String {
    format!(
        r#"context.spa-libs = {{ audio.convert.* = audioconvert/libspa-audioconvert  support.* = support/libspa-support }}
context.modules = [
  {{ name = libpipewire-module-rt args = {{ }} flags = [ ifexists nofail ] }}
  {{ name = libpipewire-module-protocol-native }}
  {{ name = libpipewire-module-client-node }}
  {{ name = libpipewire-module-adapter }}
  {{ name = libpipewire-module-echo-cancel
    args = {{
      library.name = aec/libspa-aec-webrtc
      monitor.mode = true
      audio.rate = 48000
      audio.channels = 1
      node.latency = 480/48000
      aec.args = {{ webrtc.noise_suppression = true webrtc.high_pass_filter = true webrtc.gain_control = false webrtc.extended_filter = true webrtc.delay_agnostic = true }}
      capture.props = {{ node.name = "{NODE}.capture" node.passive = true target.object = "{mic}" }}
      source.props = {{ node.name = "{NODE}" node.description = "Pilot microphone (echo cancelled)" }}
      sink.props = {{ node.name = "{NODE}.reference" node.passive = true }}
    }}
  }}
]
"#
    )
}

fn run(program: &str, args: &[&str]) -> Option<String> {
    let out = Command::new(program).args(args).stdin(Stdio::null()).stderr(Stdio::null()).output().ok()?;
    out.status.success().then(|| String::from_utf8_lossy(&out.stdout).trim().to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn only_speakers_need_it() {
        assert!(loud(&json!({"active_port": "analog-output-speaker"})));
        assert!(loud(&json!({"active_port": "hdmi-output-0"})));
        for sink in [json!({"active_port": "analog-output-headphones"}), json!({"active_port": "headset-output"}), json!({"active_port": null})] {
            assert!(!loud(&sink), "{sink}");
        }
    }
}
