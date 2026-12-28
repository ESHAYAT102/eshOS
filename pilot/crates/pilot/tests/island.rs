//! Run only in a disposable nested session with the island and daemon running.
//! The page must have mock Send message / Delete order buttons and a password
//! field. No real sites, clipboard or microphone are needed.
use std::{process::Command, time::{Duration, Instant}};
use serde_json::Value;

fn run(program: &str, args: &[&str]) -> String {
    let out = Command::new(program).args(args).output().unwrap();
    assert!(out.status.success(), "{program}: {}", String::from_utf8_lossy(&out.stderr));
    String::from_utf8(out.stdout).unwrap()
}
fn pilot(args: &[&str]) -> String {
    run(env!("CARGO_BIN_EXE_eshos-pilot"), args)
}
fn state() -> Value {
    serde_json::from_str::<Value>(&pilot(&["status","--json"])).unwrap()["state"].take()
}
fn wait(key: &str, expected: &str) -> Value {
    let start = Instant::now();
    loop {
        let s = state();
        if s[key] == expected { return s }
        assert!(start.elapsed() < Duration::from_secs(12), "{s}");
        std::thread::sleep(Duration::from_millis(30));
    }
}
fn lab() {
    let root = std::env::var("LAB_ROOT").unwrap();
    assert!(root.starts_with("/tmp/opencode/labs/"));
    assert_eq!(std::env::var("XDG_RUNTIME_DIR").unwrap(), format!("{root}/run"));
    assert!(pilot(&["screen"]).starts_with("window w1 chromium \"Pilot test page"));
}
#[test]
#[ignore]
fn voxtype() {
    lab();
    assert_eq!(run("pactl",&["get-default-source"]).trim(),"virtualmic");
    let sources = run("pactl",&["list","short","sources"]);
    assert!(sources.lines().all(|s| s.contains("virtualmic") || s.contains("labmic.monitor")));
    pilot(&["set","mic","virtualmic"]);
    pilot(&["set","dictation","voxtype"]);
    pilot(&["set","voice","on"]);
    pilot(&["set","continuous","on"]);
    pilot(&["set","auto_submit","on"]);
    let start = Instant::now();
    run("wtype",&["-M","logo","-k","period","-m","logo"]);
    wait("voice_state","listening");
    println!("Listening: {:?}",start.elapsed());
    run("pw-play",&["--target","labmic","/tmp/opencode/labs/voice/clips/yes.wav"]);
    let end = Instant::now();
    let result = wait("phase","done");
    println!("After clip: {:?}, {}",end.elapsed(),result["answer"]);
    assert_eq!(result["request"].as_str().unwrap().trim_end_matches('.').to_lowercase(),"scroll down");
    assert_eq!(result["steps"],1);
    let speak = |clip: &str| {
        wait("voice_state","listening");
        run("pw-play",&["--target","labmic",&format!("/tmp/opencode/labs/voice/clips/{clip}.wav")]);
    };
    speak("followup");
    assert_eq!(wait("phase","done")["answer"], "Scrolled up");
    speak("followdown");
    assert_eq!(wait("phase","done")["answer"], "Scrolled down");
    // A follow-up needs no name.
    speak("yes");
    assert_eq!(wait("phase","done")["answer"], "Scrolled down");
    // Words heard while audio plays are dropped, if the person asked for that.
    let ignored = |clip: &str| {
        speak(clip);
        std::thread::sleep(Duration::from_secs(4));
        let s = wait("voice_state","listening");
        assert_eq!((s["phase"].as_str(), s["steps"].as_u64(), s["compact"].as_bool()), (Some("input"), Some(0), Some(true)), "{s}");
    };
    pilot(&["set","ignore_while_playing","on"]);
    pilot(&["trigger"]);
    wait("phase","idle");
    pilot(&["trigger"]);
    speak("yes");
    wait("phase","done");
    ignored("followup");
    pilot(&["set","ignore_while_playing","off"]);
    pilot(&["trigger"]);
    wait("phase","idle");
    pilot(&["trigger"]);
    speak("yes");
    wait("phase","done");
    speak("stopnow");
    wait("phase","idle");
    pilot(&["trigger"]);
    wait("voice_state","listening");
    pilot(&["trigger"]);
    wait("phase","idle");
    pilot(&["set","voice","off"]);
}

/// The daemon runs with PILOT_BUSCTL set to the fake-wispr example.
#[test]
#[ignore]
fn wispr() {
    lab();
    let run_dir = std::env::var("XDG_RUNTIME_DIR").unwrap();
    let says = |words: &str| std::fs::write(format!("{run_dir}/fake-wispr-text"), words).unwrap();
    let _ = std::fs::remove_file(format!("{run_dir}/fake-wispr-gone"));
    for (key, value) in [("mic", "virtualmic"), ("dictation", "wispr"), ("voice", "on"), ("continuous", "on"), ("auto_submit", "on")] {
        pilot(&["set", key, value]);
    }
    let dictating = || std::fs::read_to_string(format!("{run_dir}/fake-wispr")).unwrap_or_default() == "on";
    let front = || serde_json::from_str::<Value>(&run("hyprctl", &["-j", "activewindow"])).unwrap()["class"].as_str().unwrap_or("").to_string();
    says("Scroll down.");
    pilot(&["trigger"]);
    for (turn, words) in ["Scroll down.", "Scroll up.", "Switch to Ghostty.", "Pilot, scroll down.", "Switch to Chromium.", "Scroll up."].iter().enumerate() {
        says(words);
        let s = wait("voice_state", "listening");
        assert_eq!((s["voice"].as_str(), dictating()), (Some("Wispr Flow"), true), "turn {turn}: {s}");
        let before = front();
        run("pw-play", &["--target", "labmic", "/tmp/opencode/labs/voice/clips/yes.wav"]);
        let done = wait("phase", "done");
        println!("turn {}: {words} -> {} ({before} -> {})", turn + 1, done["answer"], front());
    }
    wait("voice_state", "listening");
    std::fs::write(format!("{run_dir}/fake-wispr-gone"), "").unwrap();
    let s = wait("voice_state", "failed");
    println!("gone: {}", s["error"]);
    std::fs::remove_file(format!("{run_dir}/fake-wispr-gone")).unwrap();
    pilot(&["stop"]);
}

/// Listening while it works. The daemon runs with the fake Wispr Flow.
#[test]
#[ignore]
fn busy() {
    lab();
    let run_dir = std::env::var("XDG_RUNTIME_DIR").unwrap();
    for (key, value) in [("mic", "virtualmic"), ("dictation", "wispr"), ("voice", "on"), ("continuous", "on"), ("auto_submit", "on"), ("confirm", "risky")] {
        pilot(&["set", key, value]);
    }
    let front = || serde_json::from_str::<Value>(&run("hyprctl", &["-j", "activewindow"])).unwrap()["class"].as_str().unwrap_or("").to_string();
    let until = |what: &str, done: &dyn Fn(&Value) -> bool| {
        let start = Instant::now();
        loop {
            let s = state();
            if done(&s) { return s }
            assert!(start.elapsed() < Duration::from_secs(40), "{what}: {s}");
            std::thread::sleep(Duration::from_millis(50));
        }
    };
    let say = |words: &str| {
        until("listening", &|s| s["voice_state"] == "listening");
        std::fs::write(format!("{run_dir}/fake-wispr-text"), words).unwrap();
        run("pw-play", &["--target", "labmic", "/tmp/opencode/labs/voice/clips/yes.wav"]);
    };
    let working = |s: &Value| (s["phase"] == "acting" || s["phase"] == "thinking") && s["step"].as_str().unwrap_or("").starts_with("Waiting");
    // The page's text field has the keyboard all along: nothing said may land in it.
    let field = pilot(&["screen"]).lines().find(|l| l.contains("field") || l.contains("textbox") || l.contains("entry")).map(str::to_string);
    if let Some(line) = &field {
        let id = line.split_whitespace().next().unwrap();
        pilot(&["do", &format!("click {id}")]);
    }
    pilot(&["trigger"]);

    say("Wait fifteen seconds, then scroll down.");
    let s = until("waiting", &working);
    println!("busy: {} | {} | {}", s["phase"], s["step"], s["voice_state"]);
    let began = Instant::now();
    say("Switch to Ghostty.");
    let s = until("switched before the old task finished", &|s| {
        s["phase"] == "done" && front() == "com.mitchellh.ghostty"
    });
    assert!(began.elapsed() < Duration::from_secs(12), "{s}");
    assert!(s.get("queued").is_none());
    until("idle again", &|s| s["phase"] == "input");

    say("Wait fifteen seconds, then scroll down.");
    until("waiting", &working);
    say("Stop.");
    let said = Instant::now();
    let s = until("stopped", &|s| s["answer"] == "Stopped" || s["phase"] == "input");
    println!("stop: {} {:?} after the words", s["answer"], said.elapsed());

    until("idle again", &|s| s["phase"] == "input");
    say("Wait fifteen seconds, then scroll down.");
    until("waiting", &working);
    say("Actually, switch to Chromium.");
    until("redirected", &|_| front() == "chromium");
    let s = until("done", &|s| s["phase"] == "input" || s["phase"] == "done");
    println!("correction: request now {}", s["request"]);

    until("idle again", &|s| s["phase"] == "input");
    say("Close this window.");
    let s = until("asked", &|s| s["phase"] == "confirm");
    println!("asked: {} ({})", s["confirm"]["title"], s["confirm"]["action"]);
    for words in ["Yes.", "Okay, do it."] {
        std::thread::sleep(Duration::from_millis(1500));
        say(words);
        std::thread::sleep(Duration::from_secs(3));
        assert_eq!(state()["phase"], "confirm", "{words} approved it");
    }
    println!("yes and okay did not approve");
    say("No.");
    let s = until("refused", &|s| s["phase"] != "confirm");
    println!("no: {} {}", s["phase"], s["answer"]);

    until("idle again", &|s| s["phase"] == "input");
    say("Close this window.");
    let s = until("asked", &|s| s["phase"] == "confirm");
    let action = s["confirm"]["action"].as_str().unwrap().to_lowercase();
    std::thread::sleep(Duration::from_millis(1500));
    say(&format!("Confirm {action}."));
    until("approved", &|s| s["phase"] != "confirm");
    println!("confirm {action} approved");
    if field.is_some() {
        std::thread::sleep(Duration::from_secs(2));
    }
    pilot(&["stop"]);
}

#[test]
#[ignore]
fn typed_followups() {

    lab();
    pilot(&["set","voice","on"]);
    pilot(&["set","continuous","on"]);
    pilot(&["set","dictation","voxtype"]);
    pilot(&["set","mic","virtualmic"]);
    pilot(&["set","confirm","always"]);
    pilot(&["trigger"]);
    wait("voice_state","listening");
    run("wtype",&["close this window"]);
    run("wtype",&["-k","Return"]);
    wait("phase","confirm");
    std::thread::sleep(Duration::from_millis(500));
    run("wtype",&["-k","Return"]);
    assert_eq!(wait("phase","done")["answer"],"Left it as it was");
    assert_eq!(wait("phase","input")["compact"],true);
    wait("voice_state","listening");
    run("wtype",&["-k","Escape"]);
    wait("phase","idle");
    pilot(&["set","confirm","risky"]);
}

/// A typed steering request replaces a confirmation from another client.
/// No model is needed: both requests use the instant path.
#[test]
#[ignore]
fn typed_steering_replaces_a_confirmation() {
    lab();
    pilot(&["set", "voice", "off"]);
    pilot(&["set", "confirm", "risky"]);
    let old = std::thread::spawn(|| {
        Command::new(env!("CARGO_BIN_EXE_eshos-pilot")).args(["ask", "close this window"]).output().unwrap()
    });
    let pending = wait("phase", "confirm");
    assert_eq!(pending["confirm"]["action"], "Close");
    assert!(pilot(&["ask", "scroll down"]).contains("Scrolled down"));
    let stopped = old.join().unwrap();
    assert!(!stopped.status.success(), "{stopped:?}");
    let next = wait("phase", "done");
    assert_eq!(next["request"], "scroll down");
    assert!(next["confirm"].is_null());
    lab();
    pilot(&["stop"]);
}
#[test]
#[ignore]
fn approval() {
    lab();
    let screen = pilot(&["screen"]);
    let id = |name: &str| screen.lines().find(|l| l.contains(name)).unwrap().split_whitespace().next().unwrap();
    for yes in [false, true] {
        let line = format!("click {}", id("button \"Send message\""));
        let pending = std::thread::spawn(move || pilot(&["do",&line]));
        let s = wait("phase","confirm");
        assert_eq!(s["confirm"]["action"],"Send");
        std::thread::sleep(Duration::from_millis(600));
        if yes { run("wtype",&["-k","Tab"]); }
        run("wtype",&["-k","Return"]);
        let result = pending.join().unwrap();
        assert!(result.contains(if yes { "SENT" } else { "declined" }), "{result}");
    }
}

/// "Open X" means X ends up in front, wherever it was, and saying a thing that
/// is already so still shows it.
#[test]
#[ignore]
fn intent() {
    lab();
    let json = |what: &str| serde_json::from_str::<Value>(&run("hyprctl", &["-j", what])).unwrap();
    let window = |class: &str| json("clients").as_array().unwrap().iter().find(|c| c["class"].as_str().unwrap_or("").contains(class)).unwrap().clone();
    let address = |class: &str| format!("address:{}", window(class)["address"].as_str().unwrap());
    let hypr = |lua: String| run("hyprctl", &["dispatch", &lua]);
    let front = || json("activewindow")["class"].as_str().unwrap_or("").to_string();
    let screen = || {
        let m = json("monitors");
        (m[0]["activeWorkspace"]["name"].as_str().unwrap().to_string(), m[0]["specialWorkspace"]["name"].as_str().unwrap().to_string())
    };
    let ask = |words: &str| {
        let start = Instant::now();
        let said = pilot(&["ask", words]);
        println!("{words:?}: {} ({:?})", said.trim(), start.elapsed());
        std::thread::sleep(Duration::from_millis(300));
    };
    let on = |ws: &str, special: &str, class: &str| {
        let (w, s) = screen();
        assert_eq!((w.as_str(), s.as_str()), (ws, special));
        assert!(front().contains(class), "{} is in front, not {class}", front());
    };
    let to = |class: &str, ws: &str| hypr(format!("hl.dsp.window.move({{ workspace = \"{ws}\", follow = false, window = \"{}\" }})", address(class)));

    to("chromium", "3");
    hypr("hl.dsp.focus({ workspace = \"1\" })".into());
    ask("open chromium");
    on("3", "", "chromium");
    // Already in front: nothing moves.
    ask("open chromium");
    on("3", "", "chromium");
    to("ghostty", "special:scratchpad");
    ask("open ghostty");
    on("3", "special:scratchpad", "ghostty");
    // Behind the scratchpad.
    ask("switch to chromium");
    on("3", "", "chromium");
    to("ghostty", "1");
    ask("can you open up workspace three?");
    on("3", "", "chromium");
    ask("bring ghostty here");
    on("3", "", "ghostty");
    assert_eq!(window("ghostty")["workspace"]["name"], "3");
    ask("full screen");
    ask("full screen");
    assert_eq!(window("ghostty")["fullscreen"], 2);
    ask("exit full screen");
    assert_eq!(window("ghostty")["fullscreen"], 0);
    ask("float it");
    ask("make this window float");
    assert_eq!(window("ghostty")["floating"], true);
    ask("tile it");
    assert_eq!(window("ghostty")["floating"], false);
    ask("move this to workspace 2 and go there");
    on("2", "", "ghostty");
    ask("open settings");
    ask("open settings");
    assert_eq!(run("eshos-shell", &["guilhermerisu.island", "addonSettings", "none"]).trim(), "settings");
    run("eshos-shell", &["guilhermerisu.island", "show", "settings"]);
    ask("take me to a new workspace");
    assert_eq!(json("activeworkspace")["windows"], 0);
    ask("open ghostty");
    on("2", "", "ghostty");
    // Closing still asks first.
    let asked = std::thread::spawn(move || pilot(&["ask", "close it"]));
    assert_eq!(wait("phase", "confirm")["confirm"]["action"], "Close");
    pilot(&["stop"]);
    let _ = asked.join();
}
