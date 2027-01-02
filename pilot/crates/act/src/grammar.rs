//! The command language: one line, one command. Models write it, so spelling is
//! forgiven; meaning is not, and an unknown line is an error.
use crate::input::{Button, Dir};
use crate::keys::{Chord, parse_chord};
use std::time::Duration;

/// The grammar, for prompts and tool descriptions.
pub const GRAMMAR: &str = r#"click 12 | click 12 right | double 12 | click 340,220 | hover 12
type "text"            types into what has focus (\n is Enter, \t Tab)
set 12 "text"          replaces a field's text
select 12 "Medium"     picks from a list or combo box
press ctrl+f           keys: ctrl shift alt super enter esc tab up f5 ...
scroll down 3 | scroll up 2 12 | scroll to 12
drag 100,200 300,400
open firefox | open https://example.org | open ~/Documents
new firefox            another window of it, only when one is asked for
bring firefox          move it to the workspace in front
focus w2 | focus firefox | workspace 3 | workspace empty | move w2 3 | move w2 scratchpad | close | close w2
move w2 screen         to the other screen; workspace numbers are per screen
fullscreen on | fullscreen off | float on | float off | swap left | resize bigger | scratchpad show | scratchpad hide
system lock | system screenshot | system settings | system launcher | system clipboard | system emoji | system nightlight on | system dnd off
system sleep | system restart | system shutdown | system logout
os timer 5 (live countdown in minutes, optional quoted label) | os timer pause | os timer resume | os timer show | os timer cancel
os alarm set 07:30 weekdays (24h local time; once, tomorrow, daily or weekdays) | os alarm in 20 (minutes) | os alarm show | os alarm skip (next occurrence only) | os alarm skip-tomorrow | os alarm snooze | os alarm dismiss
os remind 3 "tea" | os remind 17:30 "call" (24-hour clock) | os remind show | os remind clear | os install jq | os remove jq | os sudo on 15 | os sudo off
os wifi off | os bluetooth on | os theme "nord" | os font "Hack" | os power balanced | os record start | os record stop
os find night light | os trigger.toggle.nightlight-on
wait 500 | wait "text" 5
volume 40 | volume up | mute | brightness up | media next
look                   ask for a fresh read before going on
look picture           see a picture of the window, when the text is not enough
say "text"             tell the person something
mark 12 circle red "here" | mark 340,220 arrow | mark 12 box | mark clear
ask "question"         ask the person something, and stop
done "text"            finished"#;

/// An element's number, or a point in global logical pixels.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum At {
    Id(u32),
    Point(i32, i32),
}

/// A volume or brightness: a percentage, or a step.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Level {
    To(u32),
    By(i32),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Media {
    Toggle,
    Play,
    Pause,
    Stop,
    Next,
    Previous,
}

/// What is done to a window where it is.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Shape {
    /// On, off, or the other one when None.
    Fullscreen(Option<bool>),
    Float(Option<bool>),
    Swap(Dir),
    Resize(bool),
}

/// eshOS's own actions: a fixed list, so nothing else can be run by name.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum System {
    Lock,
    Screenshot,
    Settings,
    Clipboard,
    Emoji,
    Launcher,
    Nightlight(bool),
    DoNotDisturb(bool),
    Sleep,
    Restart,
    Shutdown,
    Logout,
}

impl System {
    fn parse(words: &[&str]) -> Option<System> {
        let on = || match words.get(1) {
            Some(&"on") | None => Some(true),
            Some(&"off") => Some(false),
            _ => None,
        };
        Some(match *words.first()? {
            "lock" => System::Lock,
            "screenshot" => System::Screenshot,
            "settings" => System::Settings,
            "clipboard" => System::Clipboard,
            "emoji" => System::Emoji,
            "launcher" => System::Launcher,
            "nightlight" => System::Nightlight(on()?),
            "dnd" => System::DoNotDisturb(on()?),
            "sleep" | "suspend" => System::Sleep,
            "restart" | "reboot" => System::Restart,
            "shutdown" => System::Shutdown,
            "logout" => System::Logout,
            _ => return None,
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Command {
    /// `mouse`: with the pointer, even when the element has its own action.
    Click { at: At, button: Button, double: bool, mouse: bool },
    Hover(At),
    Type(String),
    Set(u32, String),
    Select(u32, String),
    Press(Chord, u32),
    /// Notches of the wheel, over an element or the window's middle.
    Scroll(Dir, u32, Option<At>),
    ScrollTo(u32),
    Drag(At, At),
    Open(String),
    /// Another window of an app.
    New(String),
    /// An app, moved to the workspace in front.
    Bring(String),
    /// A window, None for the active one.
    Window(Shape, Option<String>),
    /// Show or hide the scratchpad.
    Scratchpad(bool),
    System(System),
    /// A window's id, or part of its app or title.
    Focus(String),
    /// A number, "next" or "previous".
    Workspace(String),
    /// A window, None for the active one, and a workspace.
    Move(Option<String>, String),
    /// Closes a window, the active one when None.
    Close(Option<String>),
    Wait(Duration),
    WaitText(String, Duration),
    /// One of eshOS's own features, by name. See `os.rs`.
    Os(Vec<String>),
    Volume(Level),
    Mute(bool),
    Brightness(Level),
    Media(Media),
    Look,
    /// Draws on the screen to show the person something; `None` wipes it all.
    Mark(Option<(At, String, String, String)>),
    Say(String),
    Ask(String),
    Done(String),
}

impl Command {
    /// The command's word, without anything it was given.
    pub fn verb(&self) -> &'static str {
        match self {
            Command::Click { double: false, .. } => "click",
            Command::Click { .. } => "double",
            Command::Hover(_) => "hover",
            Command::Type(_) => "type",
            Command::Set(..) => "set",
            Command::Select(..) => "select",
            Command::Press(..) => "press",
            Command::Scroll(..) | Command::ScrollTo(_) => "scroll",
            Command::Drag(..) => "drag",
            Command::Open(_) => "open",
            Command::New(_) => "new",
            Command::Bring(_) => "bring",
            Command::Window(..) => "window",
            Command::Scratchpad(_) => "scratchpad",
            Command::System(_) => "system",
            Command::Os(_) => "os",
            Command::Focus(_) => "focus",
            Command::Workspace(_) => "workspace",
            Command::Move(..) => "move",
            Command::Close(_) => "close",
            Command::Wait(_) | Command::WaitText(..) => "wait",
            Command::Volume(_) => "volume",
            Command::Mute(_) => "mute",
            Command::Brightness(_) => "brightness",
            Command::Media(_) => "media",
            Command::Look => "look",
            Command::Say(_) => "say",
            Command::Mark(_) => "mark",
            Command::Ask(_) => "ask",
            Command::Done(_) => "done",
        }
    }

    /// Whether the desktop may look different afterwards.
    pub fn changes(&self) -> bool {
        use Command::*;
        if matches!(self, Os(args) if args.first().is_some_and(|a| a == "find")) {
            return false;
        }
        !matches!(self, Look | Mark(_) | Say(_) | Ask(_) | Done(_) | Wait(_) | WaitText(..) | Hover(_))
    }
}

/// Quoted text and what follows it, or None when it does not start with a quote.
fn quoted(s: &str) -> Option<(String, &str)> {
    let open = s.chars().next()?;
    let closes = |c: char| match open {
        '"' | '“' | '”' | '„' => matches!(c, '"' | '“' | '”'),
        '\'' | '‘' => matches!(c, '\'' | '’'),
        '`' => c == '`',
        '«' => c == '»',
        _ => false,
    };
    if !matches!(open, '"' | '“' | '”' | '„' | '\'' | '‘' | '`' | '«') {
        return None;
    }
    let body = &s[open.len_utf8()..];
    let mut ends = vec![];
    let mut skip = false;
    for (i, c) in body.char_indices() {
        if skip {
            skip = false;
        } else if c == '\\' {
            skip = true;
        } else if closes(c) {
            ends.push((i, i + c.len_utf8()));
        }
    }
    // The first closing quote with nothing odd after it; quotes inside the text
    // that were not escaped are part of it. No closing quote: all of it.
    let end = ends.iter().find(|e| tail(&body[e.1..]).is_some()).or(ends.last());
    Some(match end {
        Some(&(from, to)) => (unescape(&body[..from]), &body[to..]),
        None => (unescape(body), ""),
    })
}

/// What may follow a quoted text: nothing, a comment, punctuation, or a number.
fn tail(s: &str) -> Option<Option<f64>> {
    let s = comment_off(s).trim().trim_matches([',', '.', ';', ')', ']', '`']).trim();
    if s.is_empty() {
        return Some(None);
    }
    let number = s.trim_end_matches(|c: char| c.is_alphabetic()).trim();
    let unit = s[number.len()..].trim();
    let value: f64 = number.parse().ok()?;
    match unit {
        "" | "s" | "sec" | "secs" | "second" | "seconds" => Some(Some(value)),
        "ms" => Some(Some(value / 1000.0)),
        _ => None,
    }
}

/// Without a trailing "# …" or "// …" that stands on its own.
fn comment_off(s: &str) -> &str {
    let cut = ["#", "//", "--", "—"].iter().filter_map(|mark| {
        s.match_indices(mark)
            .find(|(i, m)| {
                let before = s[..*i].chars().next_back().is_none_or(char::is_whitespace);
                before && s[i + m.len()..].chars().next().is_none_or(char::is_whitespace)
            })
            .map(|(i, _)| i)
    });
    &s[..cut.min().unwrap_or(s.len())]
}

fn unescape(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars();
    while let Some(c) = chars.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        match chars.next() {
            Some('n') => out.push('\n'),
            Some('t') => out.push('\t'),
            Some('r') => {}
            Some(q @ ('"' | '\'' | '\\' | '`' | '/')) => out.push(q),
            Some('u') => {
                let rest = chars.as_str();
                let (hex, used) = match rest.strip_prefix('{').and_then(|r| r.split_once('}')) {
                    Some((hex, _)) => (hex, hex.len() + 2),
                    None => (rest.get(..4).unwrap_or(""), 4),
                };
                let code = u32::from_str_radix(hex, 16).ok();
                // Emoji as JSON writes them: two halves.
                let low = code.filter(|c| (0xd800..0xdc00).contains(c)).and_then(|_| {
                    u32::from_str_radix(rest.get(4..)?.strip_prefix("\\u")?.get(..4)?, 16).ok()
                });
                let pair = low.filter(|l| (0xdc00..0xe000).contains(l)).map(|l| 0x10000 + ((code.unwrap() - 0xd800) << 10) + (l - 0xdc00));
                match pair.or(code).and_then(char::from_u32) {
                    Some(c) => {
                        out.push(c);
                        chars = rest[if pair.is_some() { 10 } else { used }..].chars();
                    }
                    None => out.push_str("\\u"),
                }
            }
            Some(other) => {
                out.push('\\');
                out.push(other);
            }
            None => out.push('\\'),
        }
    }
    // Control characters would press keys no one can see in the text.
    out.replace("\r\n", "\n").replace('\r', "\n").chars().filter(|c| matches!(c, '\n' | '\t') || !c.is_control()).collect()
}

/// A command's text: quoted, or the rest of the line as it stands.
fn text(rest: &str, verb: &str) -> Result<String, String> {
    match quoted(rest) {
        Some((text, after)) if tail(after).is_some() => Ok(text),
        Some(_) => Err(format!("{verb} takes one quoted text")),
        None => Ok(unescape(rest)),
    }
}

fn number(word: &str) -> Option<u32> {
    let w = word.trim_matches(['[', ']', '(', ')', '#', ',', '.', ':', '*', '<', '>', '"', '\'']);
    w.strip_prefix("id=").unwrap_or(w).parse().ok()
}

fn point(s: &str) -> Option<At> {
    let s = s.trim().trim_matches(['(', ')', '[', ']', '.']);
    let (x, y) = s.split_once(',').or_else(|| s.split_once(char::is_whitespace))?;
    let int = |v: &str| v.trim().trim_start_matches(['x', 'y', '=', ':']).parse::<f64>().ok().filter(|v| v.abs() < 1e6).map(|v| v.round() as i32);
    Some(At::Point(int(x)?, int(y)?))
}

/// Small words between a verb and what it is about.
const FILLER: &[&str] = &["on", "at", "the", "element", "button", "link", "field", "to", "id", "into", "in", "over", "window", "from"];

/// Takes an element or a point off the front of `words`.
fn at(words: &mut Vec<&str>) -> Option<At> {
    while words.len() > 1 && FILLER.contains(&words[0].to_lowercase().as_str()) {
        words.remove(0);
    }
    let first = *words.first()?;
    if first.trim_end_matches(')').ends_with(',') && words.len() > 1 && point(&format!("{first}{}", words[1])).is_some() {
        let both = format!("{first}{}", words[1]);
        words.drain(..2);
        return point(&both);
    }
    let found = if first.contains(',') && !first.ends_with(',') { point(first) } else { number(first).map(At::Id) }?;
    words.remove(0);
    Some(found)
}

fn level(words: &[&str], verb: &str) -> Result<Level, String> {
    let how = || format!("{verb} takes a percentage, up or down, like: {verb} 40");
    let value = |w: Option<&&str>| w.and_then(|w| w.trim_matches(['%', '+', '"']).parse::<u32>().ok());
    let words: Vec<&str> = words.iter().copied().filter(|w| !matches!(*w, "to" | "by" | "set" | "=")).collect();
    let first = *words.first().ok_or_else(how)?;
    let step = |w| value(w).unwrap_or(10).min(100) as i32;
    match first {
        "up" | "raise" | "increase" => Ok(Level::By(step(words.get(1)))),
        "down" | "lower" | "decrease" => Ok(Level::By(-step(words.get(1)))),
        "max" | "full" => Ok(Level::To(100)),
        "min" => Ok(Level::To(0)),
        w if w.starts_with('+') => value(Some(&w)).map(|v| Level::By(v.min(100) as i32)).ok_or_else(how),
        w if w.starts_with('-') => value(Some(&&w[1..])).map(|v| Level::By(-(v.min(100) as i32))).ok_or_else(how),
        w => value(Some(&w)).filter(|v| *v <= 100).map(Level::To).ok_or_else(how),
    }
}

fn workspace(word: &str) -> Result<String, String> {
    let w = word.trim_matches(['"', '\'', '#', '.']).to_lowercase();
    match w.as_str() {
        "next" | "previous" | "empty" => Ok(w),
        "new" => Ok("empty".into()),
        "prev" | "last" | "back" => Ok("previous".into()),
        _ if w.parse::<u32>().is_ok_and(|n| (1..=99).contains(&n)) => Ok(w),
        _ => Err("workspace takes a number, next or previous".into()),
    }
}

/// Where a window can be moved: a workspace, the other screen, or the scratchpad.
fn destination(word: &str) -> Result<String, String> {
    if matches!(word.to_lowercase().as_str(), "screen" | "monitor" | "display") {
        return Ok("screen".into());
    }
    if word.eq_ignore_ascii_case("scratchpad") { Ok("special:scratchpad".into()) } else { workspace(word) }
}

/// Reads one line. None: a blank line, a comment, or a code fence.
pub fn parse_line(line: &str) -> Result<Option<Command>, String> {
    let mut line = line.trim().trim_start_matches('\u{feff}').trim();
    for bullet in ["- ", "* ", "• ", "+ ", "> ", "$ "] {
        line = line.strip_prefix(bullet).unwrap_or(line).trim_start();
    }
    // "1. click 12" and "2) click 14"
    let digits = line.len() - line.trim_start_matches(|c: char| c.is_ascii_digit()).len();
    if digits > 0
        && let Some(rest) = line[digits..].strip_prefix(['.', ')'])
        && rest.starts_with(' ')
    {
        line = rest.trim_start();
    }
    if line.is_empty() || line.starts_with("```") || line.starts_with('#') || line.starts_with("//") || line.starts_with("~~~") {
        return Ok(None);
    }
    // `click 12` as inline code
    if line.len() > 2 && line.starts_with('`') && line.ends_with('`') {
        line = line.trim_matches('`').trim();
    }
    let end = line.find(|c: char| !c.is_alphabetic() && c != '_').unwrap_or(line.len());
    let verb = line[..end].to_lowercase();
    let after = &line[end..];
    // click(12) and type("a") as a function call
    let rest = match after.strip_prefix('(').filter(|_| !after.contains(") ")) {
        Some(inside) => inside.trim_end().strip_suffix(')').unwrap_or(inside),
        None => after,
    };
    let rest = rest.strip_prefix(':').unwrap_or(rest).trim();
    let plain = comment_off(rest).trim();
    let lower = plain.to_lowercase();
    let mut words: Vec<&str> = lower.split_whitespace().collect();
    let command = match verb.as_str() {
        "click" | "double" | "doubleclick" | "double_click" | "rightclick" | "right_click" | "tap" => {
            let double = verb.starts_with("double") || words.first() == Some(&"double") || words.last() == Some(&"double");
            let mut button = if verb.starts_with("right") { Button::Right } else { Button::Left };
            let mut mouse = false;
            // The label some models add: click 12 "Search"
            let bare = lower.split(['"', '“']).next().unwrap_or("").to_string();
            words = bare.split_whitespace().collect();
            words.retain(|w| match *w {
                "right" => { button = Button::Right; false }
                "middle" => { button = Button::Middle; false }
                "mouse" => { mouse = true; false }
                "left" | "double" | "click" => false,
                _ => true,
            });
            let at = at(&mut words).ok_or("click takes an element's number or a point, like: click 12")?;
            if !words.is_empty() {
                return Err(format!("click does not take \"{}\"", words.join(" ")));
            }
            Command::Click { at, button, double, mouse }
        }
        "hover" => Command::Hover(at(&mut words).ok_or("hover takes an element's number, like: hover 12")?),
        "type" | "write" => {
            if rest.is_empty() {
                return Err("type takes a text, like: type \"hello\"".into());
            }
            Command::Type(text(rest, "type")?)
        }
        "set" | "fill" | "select" | "choose" => {
            let (word, like) = if matches!(verb.as_str(), "set" | "fill") { ("set", "set 12 \"text\"") } else { ("select", "select 12 \"Medium\"") };
            let how = || format!("{word} takes an element's number and a text, like: {like}");
            let mut left = rest;
            let id = loop {
                let cut = left.find(char::is_whitespace).ok_or_else(how)?;
                let (first, more) = (&left[..cut], left[cut..].trim_start());
                left = more;
                if !FILLER.contains(&first.to_lowercase().as_str()) {
                    break number(first).ok_or_else(how)?;
                }
            };
            for joint in ["to ", "= ", "as "] {
                left = left.strip_prefix(joint).unwrap_or(left).trim_start();
            }
            let value = text(left, word)?;
            if word == "set" { Command::Set(id, value) } else { Command::Select(id, value) }
        }
        "press" | "key" | "keys" | "hotkey" => {
            let last = words.last().and_then(|w| w.trim_start_matches('x').parse::<u32>().ok());
            // "press down 3" three times; "press ctrl 3" and "press 3" are the key 3.
            if let Some(times) = last
                && words.len() > 1
                && !plain.contains("+ ")
                && let Ok(chord) = parse_chord(&words[..words.len() - 1].join(" "))
            {
                if !(1..=50).contains(&times) {
                    return Err("press repeats a key 1 to 50 times".into());
                }
                return Ok(Some(Command::Press(chord, times)));
            }
            Command::Press(parse_chord(plain)?, 1)
        }
        "scroll" => {
            words.retain(|w| !matches!(*w, "by" | "times" | "in" | "on" | "at" | "over"));
            let how = "scroll takes a direction and a count, like: scroll down 3";
            let dir = match words.first().copied() {
                Some("up") => Dir::Up,
                Some("down") => Dir::Down,
                Some("left") => Dir::Left,
                Some("right") => Dir::Right,
                Some("to") => {
                    return match at(&mut words) {
                        Some(At::Id(id)) if words.is_empty() => Ok(Some(Command::ScrollTo(id))),
                        _ => Err("scroll to takes an element's number".into()),
                    };
                }
                _ => return Err(how.into()),
            };
            words.remove(0);
            let count = match words.first() {
                None => 3,
                Some(w) => w.parse::<u32>().map_err(|_| how)?,
            };
            if !words.is_empty() {
                words.remove(0);
            }
            let over = if words.is_empty() { None } else { Some(at(&mut words).ok_or(how)?) };
            if !words.is_empty() || count == 0 {
                return Err(how.into());
            }
            Command::Scroll(dir, count.min(100), over)
        }
        "drag" => {
            words.retain(|w| !matches!(*w, "->" | "→"));
            let how = "drag takes two places, like: drag 100,200 300,400";
            let from = at(&mut words).ok_or(how)?;
            let to = at(&mut words).ok_or(how)?;
            if !words.is_empty() {
                return Err(how.into());
            }
            Command::Drag(from, to)
        }
        "open" | "launch" | "start" => {
            let what = if quoted(rest).is_some() { text(rest, "open")? } else { plain.to_string() };
            if what.trim().is_empty() {
                return Err("open takes an app, a web address or a file".into());
            }
            Command::Open(what.trim().to_string())
        }
        "new" | "bring" => {
            let what = if quoted(rest).is_some() { text(rest, "new")? } else { plain.to_string() };
            let what = what.trim().to_string();
            if what.is_empty() {
                return Err("new and bring take an app".into());
            }
            if verb.eq_ignore_ascii_case("new") { Command::New(what) } else { Command::Bring(what) }
        }
        "fullscreen" | "float" | "swap" | "resize" => {
            let on = match words.first().copied() {
                Some("on") => Some(true),
                Some("off") => Some(false),
                _ => None,
            };
            let shape = match verb.to_ascii_lowercase().as_str() {
                "fullscreen" => Shape::Fullscreen(on),
                "float" => Shape::Float(on),
                "swap" => Shape::Swap(match words.first().copied() {
                    Some("left") => Dir::Left,
                    Some("right") => Dir::Right,
                    Some("up") => Dir::Up,
                    Some("down") => Dir::Down,
                    _ => return Err("swap takes left, right, up or down".into()),
                }),
                _ => Shape::Resize(match words.first().copied() {
                    Some("bigger") => true,
                    Some("smaller") => false,
                    _ => return Err("resize takes bigger or smaller".into()),
                }),
            };
            let named = words.iter().find(|w| !matches!(**w, "on" | "off" | "toggle" | "left" | "right" | "up" | "down" | "bigger" | "smaller"));
            Command::Window(shape, named.map(|w| w.to_string()))
        }
        "scratchpad" => Command::Scratchpad(match words.first().copied() {
            Some("show") | None => true,
            Some("hide") => false,
            _ => return Err("scratchpad takes show or hide".into()),
        }),
        "system" => Command::System(System::parse(&words).ok_or("that is not one of eshOS's actions")?),
        "os" => {
            let args = crate::os::split(rest.trim());
            if args.is_empty() {
                return Err("os needs what to do, or os find WORDS".into());
            }
            Command::Os(args)
        }
        "focus" | "switch" => {
            let what = if quoted(rest).is_some() { text(rest, "focus")? } else { plain.to_string() };
            let what = what.trim().trim_start_matches("to ").trim_matches(['[', ']']).to_string();
            if what.is_empty() {
                return Err("focus takes a window, like: focus w2".into());
            }
            Command::Focus(what)
        }
        "workspace" => {
            words.retain(|w| *w != "to");
            match words[..] {
                [one] => Command::Workspace(workspace(one)?),
                _ => return Err("workspace takes a number, next or previous".into()),
            }
        }
        "move" => {
            words.retain(|w| !matches!(*w, "to" | "workspace" | "window" | "the" | "other"));
            let window = |w: &str| w.trim_matches(['[', ']', '"', '\'']).to_string();
            match words[..] {
                [space] => Command::Move(None, destination(space)?),
                [w, space] => Command::Move(Some(window(w)), destination(space)?),
                _ => return Err("move takes a window and a workspace, like: move w2 3".into()),
            }
        }
        "close" => {
            let what = if quoted(rest).is_some() { text(rest, "close")? } else { lower.clone() };
            let what = what.trim_start_matches("the ").trim_start_matches("window").trim().trim_matches(['[', ']']);
            Command::Close(Some(what.to_string()).filter(|w| !w.is_empty()))
        }
        "wait" | "sleep" => {
            if let Some((what, after)) = quoted(rest) {
                let seconds = tail(after).ok_or("wait takes a text and seconds, like: wait \"Done\" 5")?.unwrap_or(5.0);
                if what.trim().is_empty() {
                    return Err("wait needs a text to wait for".into());
                }
                Command::WaitText(what, Duration::from_secs_f64(seconds.clamp(0.0, 60.0)))
            } else {
                words.retain(|w| *w != "for");
                let joined = words.join("");
                let digits = joined.trim_end_matches(|c: char| c.is_alphabetic());
                let value: f64 = digits.parse().map_err(|_| "wait takes milliseconds or a quoted text, like: wait 500")?;
                let ms = match &joined[digits.len()..] {
                    "" | "ms" | "milliseconds" => value,
                    "s" | "sec" | "second" | "seconds" => value * 1000.0,
                    _ => return Err("wait takes milliseconds, like: wait 500".into()),
                };
                Command::Wait(Duration::from_millis(ms.clamp(0.0, 60_000.0) as u64))
            }
        }
        "volume" => match words.first().copied() {
            Some("mute" | "off") => Command::Mute(true),
            Some("unmute" | "on") => Command::Mute(false),
            _ => Command::Volume(level(&words, "volume")?),
        },
        "mute" => Command::Mute(words.first() != Some(&"off")),
        "unmute" => Command::Mute(false),
        "brightness" => Command::Brightness(level(&words, "brightness")?),
        "media" => Command::Media(match words.first().copied() {
            Some("toggle" | "play-pause" | "playpause" | "play/pause") => Media::Toggle,
            Some("play" | "resume") => Media::Play,
            Some("pause") => Media::Pause,
            Some("stop") => Media::Stop,
            Some("next" | "skip") => Media::Next,
            Some("previous" | "prev" | "back") => Media::Previous,
            _ => return Err("media takes toggle, play, pause, stop, next or previous".into()),
        }),
        "look" | "read" | "refresh" if words.is_empty() => Command::Look,
        "look" => Command::Look,
        "mark" if words.as_slice() == ["clear"] => Command::Mark(None),
        "mark" => {
            let (head, note) = rest.split_once('"').map_or((rest, ""), |(h, n)| (h, n.trim().trim_end_matches('"')));
            let mut head = head.split_whitespace();
            let at = head.next().unwrap_or("");
            let at = match at.split_once(',') {
                Some((x, y)) => x.parse().ok().zip(y.parse().ok()).map(|(x, y)| At::Point(x, y)),
                None => at.parse().ok().map(At::Id),
            }
            .ok_or("mark takes an element number or x,y, or clear")?;
            let (mut shape, mut color) = ("circle".to_string(), String::new());
            for word in head {
                match word {
                    "circle" | "box" | "arrow" => shape = word.into(),
                    "red" | "orange" | "yellow" | "green" | "blue" | "purple" | "white" => color = word.into(),
                    _ => return Err("mark takes circle, box or arrow, a color, then a note in quotes".into()),
                }
            }
            Command::Mark(Some((at, shape, color, note.into())))
        }
        "say" | "tell" => Command::Say(text(rest, "say")?),
        "ask" => Command::Ask(text(rest, "ask")?),
        "done" | "finished" => Command::Done(text(rest, "done")?),
        "" => return Err("a line starts with a command, like: click 12".into()),
        _ => return Err(format!("no command called \"{}\"", verb.chars().take(20).collect::<String>())),
    };
    Ok(Some(command))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ok(line: &str) -> Command {
        parse_line(line).unwrap_or_else(|e| panic!("{line}: {e}")).unwrap_or_else(|| panic!("{line}: nothing"))
    }
    fn click(at: At) -> Command {
        Command::Click { at, button: Button::Left, double: false, mouse: false }
    }

    #[test]
    fn the_grammar_itself_parses() {
        for line in GRAMMAR.lines() {
            // The text after two spaces explains the command.
            let line = line.split("   ").next().unwrap();
            for one in line.split(" | ") {
                ok(one);
            }
        }
    }

    #[test]
    fn clicks_as_models_write_them() {
        for line in [
            "click 12", "Click 12", "click #12", "click [12]", "click(12)", "click 12.", "- click 12", "* click 12", "3. click 12",
            "2) click 12", "`click 12`", "click 12 # the search button", "click 12 // search", "click 12 \"Search\"", "click on 12",
            "click element 12", "click: 12", "  click   12  ", "click 12 left", "CLICK 12",
        ] {
            assert_eq!(ok(line), click(At::Id(12)), "{line}");
        }
        for line in ["click 340,220", "click 340, 220", "click (340,220)", "click(340, 220)", "click at 340,220", "click 340.4,219.6"] {
            assert_eq!(ok(line), click(At::Point(340, 220)), "{line}");
        }
        assert_eq!(ok("double 12"), ok("double click 12"));
        assert_eq!(ok("click 12 double"), ok("double 12"));
        assert_eq!(ok("click 12 right"), Command::Click { at: At::Id(12), button: Button::Right, double: false, mouse: false });
        assert_eq!(ok("right_click 12"), ok("click 12 right"));
        assert_eq!(ok("click 12 mouse"), Command::Click { at: At::Id(12), button: Button::Left, double: false, mouse: true });
        for bad in ["click", "click Search", "click \"Search\"", "click 12 13", "click 12 please now"] {
            assert!(parse_line(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn texts() {
        let t = |s: &str| Command::Type(s.into());
        for (line, want) in [
            (r#"type "hello""#, "hello"),
            (r#"type "hello\nworld\t!""#, "hello\nworld\t!"),
            (r#"type "say \"hi\"""#, "say \"hi\""),
            (r#"type "say "hi" to Bob""#, "say \"hi\" to Bob"),
            ("type “smart quotes”", "smart quotes"),
            ("type 'single'", "single"),
            ("type hello world", "hello world"),
            (r#"type "no end"#, "no end"),
            (r#"type "a" # comment "b""#, "a"),
            (r##"type "# not a comment""##, "# not a comment"),
            (r#"type "C:\dir""#, "C:\\dir"),
            (r#"type "\ud83d\ude00 \u00e9""#, "😀 é"),
            (r#"type("x")"#, "x"),
            (r#"type "it's 5""#, "it's 5"),
            (r#"type "f(x) = 1""#, "f(x) = 1"),
        ] {
            assert_eq!(ok(line), t(want), "{line}");
        }
        assert_eq!(ok("type \"a\u{3}\u{1b}b\""), t("ab"));
        assert_eq!(ok(r#"set 12 "text""#), Command::Set(12, "text".into()));
        assert_eq!(ok(r#"set [12] to "text""#), Command::Set(12, "text".into()));
        assert_eq!(ok(r#"set 12 """#), Command::Set(12, "".into()));
        assert_eq!(ok("set 12 a b"), Command::Set(12, "a b".into()));
        assert_eq!(ok(r#"select 12 "Medium""#), Command::Select(12, "Medium".into()));
        assert!(parse_line("type").is_err() && parse_line("set \"a\"").is_err() && parse_line("set 12").is_err());
    }

    #[test]
    fn keys_and_scrolling() {
        let key = |line: &str| match ok(line) {
            Command::Press(c, n) => format!("{c} x{n}"),
            other => panic!("{other:?}"),
        };
        for (line, want) in [
            ("press ctrl+f", "Ctrl + F x1"), ("press Ctrl + F", "Ctrl + F x1"), ("press ctrl f", "Ctrl + F x1"), ("press Enter", "Enter x1"),
            ("press \"ctrl+l\"", "Ctrl + L x1"), ("press down 3", "Down x3"), ("press 3", "3 x1"), ("press ctrl 3", "Ctrl + 3 x1"),
            ("press ctrl+3", "Ctrl + 3 x1"), ("press tab x4", "Tab x4"), ("press ctrl+shift+t # reopen", "Ctrl + Shift + T x1"),
        ] {
            assert_eq!(key(line), want, "{line}");
        }
        assert!(parse_line("press").is_err() && parse_line("press ctrl+foo").is_err() && parse_line("press down 900").is_err());
        assert_eq!(ok("scroll down 5"), Command::Scroll(Dir::Down, 5, None));
        assert_eq!(ok("scroll down"), Command::Scroll(Dir::Down, 3, None));
        assert_eq!(ok("scroll up 2 12"), Command::Scroll(Dir::Up, 2, Some(At::Id(12))));
        assert_eq!(ok("scroll to 12"), Command::ScrollTo(12));
        assert!(parse_line("scroll").is_err() && parse_line("scroll to bottom").is_err());
        assert_eq!(ok("drag 100,200 300,400"), Command::Drag(At::Point(100, 200), At::Point(300, 400)));
        assert_eq!(ok("drag from 100, 200 to 300, 400"), ok("drag 100,200 300,400"));
        assert_eq!(ok("drag 4 7"), Command::Drag(At::Id(4), At::Id(7)));
        assert!(parse_line("drag 100,200").is_err());
    }

    #[test]
    fn windows_and_the_rest() {
        assert_eq!(ok("open https://example.org/#top"), Command::Open("https://example.org/#top".into()));
        assert_eq!(ok("open \"Visual Studio\""), Command::Open("Visual Studio".into()));
        assert_eq!(ok("open ~/Documents"), Command::Open("~/Documents".into()));
        assert_eq!(ok("focus w2"), Command::Focus("w2".into()));
        assert_eq!(ok("workspace 3"), Command::Workspace("3".into()));
        assert_eq!(ok("workspace next"), Command::Workspace("next".into()));
        assert_eq!(ok("workspace previous"), Command::Workspace("previous".into()));
        assert_eq!(ok("move w2 3"), Command::Move(Some("w2".into()), "3".into()));
        assert_eq!(ok("move w2 to the other monitor"), Command::Move(Some("w2".into()), "screen".into()));
        assert_eq!(ok("move screen"), Command::Move(None, "screen".into()));
        assert_eq!(ok("close"), Command::Close(None));
        assert_eq!(ok("close w2"), Command::Close(Some("w2".into())));
        assert_eq!(ok("wait 500"), Command::Wait(Duration::from_millis(500)));
        assert_eq!(ok("wait 2s"), Command::Wait(Duration::from_secs(2)));
        assert_eq!(ok("wait \"text\" 5"), Command::WaitText("text".into(), Duration::from_secs(5)));
        assert_eq!(ok("wait \"5 files\""), Command::WaitText("5 files".into(), Duration::from_secs(5)));
        assert_eq!(ok("volume 40"), Command::Volume(Level::To(40)));
        assert_eq!(ok("volume 40%"), Command::Volume(Level::To(40)));
        assert_eq!(ok("volume up"), Command::Volume(Level::By(10)));
        assert_eq!(ok("volume -5"), Command::Volume(Level::By(-5)));
        assert_eq!(ok("mute"), Command::Mute(true));
        assert_eq!(ok("unmute"), Command::Mute(false));
        assert_eq!(ok("brightness 40"), Command::Brightness(Level::To(40)));
        assert_eq!(ok("media next"), Command::Media(Media::Next));
        assert_eq!(ok("media toggle"), Command::Media(Media::Toggle));
        assert_eq!(ok("look"), Command::Look);
        assert_eq!(ok("say \"Found it\""), Command::Say("Found it".into()));
        assert_eq!(ok("ask \"Which one?\""), Command::Ask("Which one?".into()));
        assert_eq!(ok("done"), Command::Done("".into()));
        for bad in ["volume 400", "volume", "media", "workspace foo", "workspace 0", "move", "rm -rf /", "I will click 12", "<click>", "12", "open"] {
            assert!(parse_line(bad).is_err(), "{bad}");
        }
        for nothing in ["", "  ", "```", "```text", "# a comment", "// so"] {
            assert_eq!(parse_line(nothing), Ok(None), "{nothing}");
        }
    }

    #[test]
    fn verbs_hold_no_text() {
        assert_eq!(ok("type \"secret\"").verb(), "type");
        assert_eq!(ok("double 4").verb(), "double");
        assert!(ok("click 1").changes() && ok("close").changes());
        for quiet in ["look", "say \"a\"", "ask \"a\"", "done", "wait 1", "wait \"a\"", "hover 1"] {
            assert!(!ok(quiet).changes(), "{quiet}");
        }
    }
}
