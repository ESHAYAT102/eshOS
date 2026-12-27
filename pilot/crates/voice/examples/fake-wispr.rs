//! Stands in for busctl and Wispr Flow in a lab (`PILOT_BUSCTL`): keeps a state
//! file, and after Stop delivers as Wispr Flow does without fcitx5. The clipboard
//! is set and marked sensitive, Ctrl+V is pressed, the clipboard is put back.
//! `FAKE_MISS` leaves the key out, as when the paste goes to another window.
use std::fs;
use std::io::Write;
use std::process::{Command, Stdio};
use std::time::Duration;

const TEXT: &str = "Open the settings.";

fn copy(text: &[u8], sensitive: bool) {
    let mut cmd = Command::new("wl-copy");
    if sensitive {
        cmd.arg("--sensitive");
    }
    let mut child = cmd.stdin(Stdio::piped()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().unwrap();
    child.stdin.take().unwrap().write_all(text).unwrap();
    child.wait().unwrap();
}

fn main() {
    let file = std::path::PathBuf::from(std::env::var("XDG_RUNTIME_DIR").unwrap()).join("fake-wispr");
    // A test can change what is said, or make Wispr Flow go away.
    let run = file.parent().unwrap();
    if run.join("fake-wispr-gone").exists() {
        std::process::exit(1);
    }
    let said = fs::read_to_string(run.join("fake-wispr-text")).unwrap_or_else(|_| TEXT.into());
    let state = || fs::read_to_string(&file).unwrap_or_default();
    match std::env::args().last().unwrap().as_str() {
        "Dictating" => println!("b {}", state() == "on"),
        "Start" => fs::write(&file, "on").unwrap(),
        "Cancel" => fs::write(&file, "off").unwrap(),
        "Stop" if state() == "on" => {
            fs::write(&file, "working").unwrap();
            let me = std::env::current_exe().unwrap();
            Command::new(me).arg("deliver").stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().unwrap();
        }
        "deliver" => {
            std::thread::sleep(Duration::from_millis(600));
            if state() != "working" {
                return;
            }
            let old = Command::new("wl-paste").arg("--no-newline").output().unwrap().stdout;
            copy(said.as_bytes(), true);
            if std::env::var_os("FAKE_MISS").is_none() {
                Command::new("wtype").args(["-M", "ctrl", "v", "-m", "ctrl"]).status().unwrap();
            }
            std::thread::sleep(Duration::from_millis(300));
            copy(&old, false);
            // Unless the next dictation has begun meanwhile.
            if state() == "working" {
                fs::write(&file, "off").unwrap();
            }
        }
        _ => {}
    }
}
