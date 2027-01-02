//! phrases.tsv was written apart from the parser: what a person says, the lines
//! wanted (or MODEL), and whether a browser is in front.
use super::*;
use pilot_act::App;

struct Desk {
    apps: Vec<App>,
    browser: bool,
}

fn apps() -> Vec<App> {
    [
        ("firefox", "Firefox"), ("zen", "Zen Browser"), ("spotify", "Spotify"), ("ai.opencode.desktop", "OpenCode"),
        ("org.gnome.Nautilus", "Files"), ("com.mitchellh.ghostty", "Ghostty"), ("code", "Visual Studio Code"), ("discord", "Discord"),
        ("obsidian", "Obsidian"), ("org.gnome.Calculator", "Calculator"), ("mpv", "mpv Media Player"), ("org.gnome.TextEditor", "Text Editor"),
    ]
    .iter()
    .map(|(id, name)| {
        let program = id.rsplit('.').next().unwrap().to_lowercase();
        App { id: id.to_string(), name: name.to_string(), exec: program, ..App::default() }
    })
    .collect()
}

impl Around for Desk {
    fn app(&self, name: &str) -> Option<String> {
        match name {
            "terminal" => return Some("terminal".into()),
            "browser" => return Some("zen".into()),
            _ => {}
        }
        pilot_act::heard_in(&self.apps, name).map(|a| a.name)
    }
    fn window(&self, name: &str) -> bool {
        self.app(name).is_some()
    }
    fn element(&self, _: &str) -> Option<u32> {
        None
    }
    fn browser(&self) -> bool {
        self.browser
    }
}

/// One spelling for each app, so "open Zen Browser" and "open zen" agree.
fn same(line: &str) -> String {
    line.to_lowercase()
        .replace("zen browser", "zen")
        .replace("visual studio code", "code")
        .replace("ghostty", "terminal")
        .replace(" toggle", " toggle")
}

#[test]
fn phrases() {
    score("tuned on", include_str!("phrases.tsv"));
    score("second", include_str!("phrases2.tsv"));
    score("third, unseen", include_str!("phrases3.tsv"));
}

fn score(set: &str, cases: &str) {
    println!("=== {set}");
    let (mut total, mut wanted, mut handled, mut right) = (0, 0, 0, 0);
    let (mut wrong, mut missed) = (Vec::new(), Vec::new());
    let mut slowest = std::time::Duration::ZERO;
    let mut spent = std::time::Duration::ZERO;
    for line in cases.lines() {
        let mut fields = line.split('\t');
        let (Some(said), Some(expected), context) = (fields.next(), fields.next(), fields.next()) else { continue };
        let desk = Desk { apps: apps(), browser: context == Some("browser") };
        let begun = std::time::Instant::now();
        let got = lines(said, &desk).map(|l| l.join(" ; "));
        let took = begun.elapsed();
        spent += took;
        slowest = slowest.max(took);
        total += 1;
        let basic = expected != "MODEL";
        wanted += basic as u32;
        match got {
            Some(got) => {
                handled += 1;
                if same(&got) == same(expected) {
                    right += 1;
                } else {
                    wrong.push(format!("{said:?} wanted {expected:?} got {got:?}"));
                }
            }
            None if basic => missed.push(format!("{said:?} wanted {expected:?}")),
            None => {}
        }
    }
    println!("cases {total}, basic {wanted}, done without a model {handled} (right {right}, wrong {}), basic passed on {}", wrong.len(), missed.len());
    println!("share of basic handled {:.1}%, errors among handled {:.1}%", 100.0 * f64::from(right) / f64::from(wanted.max(1)), 100.0 * wrong.len() as f64 / f64::from(handled.max(1)));
    println!("parse time: average {:?}, slowest {:?}", spent / total.max(1), slowest);
    println!("--- wrong\n{}\n--- passed to the model\n{}", wrong.join("\n"), missed.join("\n"));
}

struct Small(bool);
impl Around for Small {
    fn app(&self, name: &str) -> Option<String> {
        ["spotify", "firefox", "opencode", "terminal"].contains(&name).then(|| name.into())
    }
    fn window(&self, name: &str) -> bool {
        matches!(name, "spotify" | "opencode")
    }
    fn element(&self, name: &str) -> Option<u32> {
        (name == "search").then_some(6)
    }
    fn browser(&self) -> bool {
        self.0
    }
    fn last(&self) -> Vec<String> {
        vec!["scroll down 5".into()]
    }
}

#[test]
fn understood() {
    for (said, want) in [
        ("Can you open up workspace three?", "workspace 3"),
        ("Take me to 3.", "workspace 3"),
        ("Pull up Spotify please", "open spotify"),
        ("open Firefox on workspace 2 and go there", "workspace 2 ; bring firefox"),
        ("Um, open OpenCode.", "open opencode"),
        ("bring Spotify here", "bring spotify"),
        ("Open a new Firefox window", "new firefox"),
        ("close it", "close"),
        ("Unmute.", "unmute"),
        ("pause", "media pause"),
        ("Exit full screen.", "fullscreen off"),
        ("move this to workspace 4 and go there", "move 4 ; workspace 4"),
        ("type Hello, and welcome", "type \"Hello, and welcome\""),
        ("click search", "click 6"),
        ("a bit more", "scroll down 2"),
        ("lock the screen", "system lock"),
    ] {
        assert_eq!(lines(said, &Small(false)).map(|l| l.join(" ; ")).as_deref(), Some(want), "{said}");
    }
}

#[test]
fn left_to_the_model() {
    for said in [
        "", "next tab", "open the first result", "open readme.md", "don't close it", "what is the volume", "click delete",
        "type hello into the search box", "scroll down until you see the footer", "open spotify and play something calm",
        "search for tax 2026", "send it", "workspace 44", "close the deal email", "open the second email",
    ] {
        assert_eq!(lines(said, &Small(false)), None, "{said}");
    }
}

#[test]
fn eshos_features_need_no_model() {
    let os = |said: &str| super::os(said).map(|l| l.join(" ; "));
    for (said, line) in [
        ("set a reminder for 3 minutes", "os remind 3"),
        ("Set a timer for three minutes.", "os timer 3"),
        ("5 minute timer", "os timer 5"),
        ("start a timer for half an hour called Tea", "os timer 30 \"Tea\""),
        ("pause the timer", "os timer pause"),
        ("resume my timer", "os timer resume"),
        ("show timers", "os timer show"),
        ("cancel the timer", "os timer cancel"),
        ("cancel reminders", "os remind clear"),
        ("wake me up at 7 every weekday", "os alarm set 07:00 weekdays"),
        ("wake me up tomorrow at 7 AM", "os alarm set 07:00 tomorrow"),
        ("set an alarm for 6:30 pm", "os alarm set 18:30 once"),
        ("set an alarm for 12 am", "os alarm set 00:00 once"),
        ("wake me up in ten minutes", "os alarm in 10"),
        ("cancel tomorrow's alarm", "os alarm skip-tomorrow"),
        ("set an alarm for 15 minutes", "os alarm in 15"),
        ("snooze the alarm", "os alarm snooze"),
        ("remind me in an hour to Call Mum and Dad", "os remind 60 \"Call Mum and Dad\""),
        ("remind me to stretch in 10 minutes", "os remind 10 \"stretch\""),
        ("install ripgrep", "os install ripgrep"),
        ("update the system", "os update.eshos"),
        ("uninstall steam", "os remove steam"),
        ("turn off passwordless sudo", "os sudo off"),
    ] {
        assert_eq!(os(said).as_deref(), Some(line), "{said}");
    }
    for said in ["remove this line", "install it", "set a reminder for tomorrow", "how do I install ripgrep", "don't turn off wifi"] {
        assert_eq!(os(said), None, "{said}");
    }
}

#[test]
fn only_finished_harmless_steps_start_while_speaking() {
    let desk = Desk { apps: apps(), browser: false };
    let early = |s: &str| super::early(s, &desk);
    assert_eq!(early("open firefox and search for"), ["open Firefox"]);
    assert_eq!(early("open spotify and then open discord and play"), ["open Spotify", "open Discord"]);
    assert!(early("open firefox").is_empty(), "the name may still go on");
    assert!(early("close spotify and open firefox").is_empty());
    assert!(early("don't open firefox and wait").is_empty());
}

struct Folders(bool, bool);
impl Around for Folders {
    fn app(&self, _: &str) -> Option<String> { None }
    fn window(&self, _: &str) -> bool { false }
    fn element(&self, _: &str) -> Option<u32> { None }
    fn browser(&self) -> bool { self.1 }
    fn folder(&self, name: &str) -> Option<(u32, bool)> { (name == "essentials").then_some((7, self.0)) }
}

#[test]
fn a_folder_that_says_its_state_needs_no_model() {
    assert_eq!(lines("Open the Essentials folder.", &Folders(false, true)).unwrap(), ["click 7"]);
    assert_eq!(lines("close the essentials folder", &Folders(true, true)).unwrap(), ["click 7"]);
    assert_eq!(lines("close the essentials folder", &Folders(false, true)).unwrap(), ["done \"Already so\""]);
    assert!(lines("open the essentials folder", &Folders(false, false)).is_none(), "a file manager's folder");
}
