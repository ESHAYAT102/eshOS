//! Acts on the desktop: the command grammar, the safety gate, the virtual
//! keyboard and pointer, and opening apps. See DESIGN.md.
mod apps;
mod gate;
mod grammar;
mod hands;
mod input;
mod keys;
pub mod os;
mod paste;
mod shell;
mod words;

pub use apps::{App, app_name, apps, find_app, heard, heard_in};
pub use gate::{Allowed, Verdict, check};
pub use grammar::{At, Command, GRAMMAR, Level, Media, Shape, System, parse_line};
pub use hands::Hands;
pub use input::{Button, Dir};
pub use keys::{Chord, Mods};

use pilot_desktop::{Cancel, Rect, Screen};
use std::time::{Duration, Instant};

/// Sleeps, but wakes within 10 ms of Stop.
pub(crate) fn nap(time: Duration, cancel: &Cancel) -> Result<(), String> {
    let end = Instant::now() + time;
    loop {
        if cancel.stopped() {
            return Err("stopped".into());
        }
        let left = end.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Ok(());
        }
        std::thread::sleep(left.min(Duration::from_millis(10)));
    }
}

/// What a command is about to touch, for the mark on the screen.
pub fn target(cmd: &Command, screen: &Screen) -> Option<Rect> {
    let at = |at: &At| match *at {
        At::Id(id) => screen.element(id).map(|e| e.rect),
        At::Point(x, y) => Some(Rect { x: x - 12, y: y - 12, w: 24, h: 24 }),
    };
    let shown = |r: &Rect| r.w > 0 && r.h > 0;
    match cmd {
        Command::Click { at: a, .. } | Command::Hover(a) | Command::Scroll(_, _, Some(a)) | Command::Drag(a, _) => at(a),
        Command::Set(id, _) | Command::Select(id, _) | Command::ScrollTo(id) => at(&At::Id(*id)),
        Command::Type(_) | Command::Press(..) => screen.focused().map(|e| e.rect),
        _ => None,
    }
    .filter(shown)
}

/// What a command does, in a few words: "Clicking Search", "Opening Zen".
pub fn describe(cmd: &Command, screen: &Screen) -> String {
    let element = |id: u32| screen.element(id).map(hands::called);
    let at = |a: &At, there: &str| match a {
        At::Id(id) => element(*id).map_or(String::new(), |n| format!(" {n}")),
        At::Point(..) => there.to_string(),
    };
    let field = |id: u32| element(id).filter(|n| n != "it").map_or(String::new(), |n| format!(" {n}"));
    let window = |name: &Option<String>| {
        let found = match name {
            Some(n) => hands::pick_window(&screen.windows, n),
            None => screen.windows.iter().find(|w| w.active),
        };
        found.map_or("the window".into(), |w| apps::app_name(&w.class))
    };
    match cmd {
        Command::Click { at: a, button, double, .. } => {
            let how = match (button, double) {
                (_, true) => "Double-clicking",
                (Button::Right, _) => "Right-clicking",
                _ => "Clicking",
            };
            format!("{how}{}", at(a, ""))
        }
        Command::Hover(a) => format!("Pointing at{}", at(a, " a spot")),
        Command::Type(_) => "Typing".into(),
        Command::Set(id, _) => format!("Filling in{}", field(*id)),
        Command::Select(id, option) => format!("Choosing {option} in{}", at(&At::Id(*id), "")),
        Command::Press(chord, _) => format!("Pressing {chord}"),
        Command::Scroll(..) | Command::ScrollTo(_) => "Scrolling".into(),
        Command::Drag(..) => "Dragging".into(),
        Command::Open(what) => match apps::resolve(what) {
            Ok(apps::Target::App(app)) => format!("Opening {}", app.name),
            Ok(apps::Target::Url(url)) => {
                let host = url.split("://").nth(1).unwrap_or(&url).split(['/', '?', '#']).next().unwrap_or("");
                format!("Opening {}", host.trim_start_matches("www."))
            }
            Ok(apps::Target::Path(p)) => format!("Opening {}", p.file_name().map_or("/".into(), |n| n.to_string_lossy())),
            Err(_) => format!("Opening {what}"),
        },
        Command::Focus(name) => format!("Switching to {}", window(&Some(name.clone()))),
        Command::New(what) => format!("Opening another {what}"),
        Command::Bring(what) => format!("Bringing {what} here"),
        Command::Window(..) => "Changing the window".into(),
        Command::Scratchpad(true) => "Showing the scratchpad".into(),
        Command::Scratchpad(false) => "Hiding the scratchpad".into(),
        Command::System(action) => format!("{action:?}").split('(').next().unwrap_or("").to_string(),
        Command::Workspace(which) => match which.parse::<u32>() {
            Ok(n) => format!("Going to workspace {n}"),
            Err(_) => format!("Going to the {which} workspace"),
        },
        Command::Move(name, _) => format!("Moving {}", window(name)),
        Command::Close(name) => format!("Closing {}", window(name)),
        Command::Wait(_) => "Waiting for the screen".into(),
        Command::WaitText(text, _) => format!("Waiting for {text}"),
        Command::Os(args) => format!("eshOS: {}", args.join(" ")),
        Command::Volume(_) => "Changing the volume".into(),
        Command::Mute(true) => "Muting".into(),
        Command::Mute(false) => "Turning the sound on".into(),
        Command::Brightness(_) => "Changing the brightness".into(),
        Command::Media(Media::Next | Media::Previous) => "Changing the track".into(),
        Command::Media(_) => "Playing or pausing".into(),
        Command::Look => "Looking".into(),
        Command::Say(_) => "Answering".into(),
        Command::Mark(_) => "Drawing".into(),
        Command::Ask(_) => "Asking".into(),
        Command::Done(_) => "Done".into(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use pilot_desktop::{Element, Obj, Role};

    #[test]
    fn described_and_marked() {
        let e = Element {
            id: 5, role: Role::Button, name: "Search".into(), hint: "".into(), value: None, rect: Rect { x: 1, y: 2, w: 3, h: 4 }, focused: false,
            enabled: true, checked: None, selected: false, multiline: false, dialog: None, obj: Obj::default(),
        };
        let s = Screen { elements: vec![e], ..Screen::default() };
        let cmd = |l: &str| parse_line(l).unwrap().unwrap();
        for (line, want) in [
            ("click 5", "Clicking Search"), ("click 9", "Clicking"), ("double 5", "Double-clicking Search"), ("type \"secret\"", "Typing"),
            ("set 5 \"secret\"", "Filling in Search"), ("press ctrl+f", "Pressing Ctrl + F"), ("open https://www.example.org/a", "Opening example.org"),
            ("workspace next", "Going to the next workspace"), ("close", "Closing the window"),
        ] {
            assert_eq!(describe(&cmd(line), &s), want, "{line}");
        }
        assert_eq!(target(&cmd("click 5"), &s), Some(Rect { x: 1, y: 2, w: 3, h: 4 }));
        assert_eq!(target(&cmd("click 50,60"), &s), Some(Rect { x: 38, y: 48, w: 24, h: 24 }));
        assert_eq!(target(&cmd("click 9"), &s), None);
    }
}
