//! Requests plain enough to need no model: "can you open up workspace three",
//! "pull up Spotify please", "close it". Each becomes command lines, which pass
//! the same safety gate. A wrong action is worse than a slow one, so anything
//! not fully understood is None and goes to the model: every word has to be
//! accounted for. The idea and part of the phrase list come from Freefall (MIT).

/// What a phrase may refer to right now.
pub trait Around {
    /// The installed app a name means, when there is little doubt.
    fn app(&self, name: &str) -> Option<String>;
    fn window(&self, name: &str) -> bool;
    /// The number of the only element with exactly this name.
    fn element(&self, name: &str) -> Option<u32>;
    fn browser(&self) -> bool;
    /// The click that opens a row of the list in front (see `notes`).
    fn tap(&self, _noun: &str, _which: &crate::notes::Which, _select: bool) -> Option<String> {
        None
    }
    /// The shortcut the app in front has for exactly these words.
    fn app_key(&self, _said: &str) -> Option<&'static str> {
        None
    }
    /// The only button of this name that says whether it is open, and whether it is.
    fn folder(&self, _name: &str) -> Option<(u32, bool)> {
        None
    }
    /// The lines of the last request done this way, for "a bit more".
    fn last(&self) -> Vec<String> {
        Vec::new()
    }
}

/// The command lines for a request, when every part of it is understood.
pub fn lines(request: &str, around: &dyn Around) -> Option<Vec<String>> {
    let text = clean(request);
    if text.is_empty() {
        return None;
    }
    // "Terminal, please.": a name alone counts only when politely asked for.
    if request.to_lowercase().contains("please")
        && let Some(a) = app(&text.to_lowercase(), around)
    {
        return one(format!("open {a}"));
    }
    // Before splitting: a reminder's words may hold "and".
    if let Some(found) = os(&text) {
        return Some(found);
    }
    // Typed text may hold "and", and capitals that matter: it is never split.
    if let Some(one) = typing(&text) {
        return Some(one);
    }
    // "Do not disturb" is a name, not a refusal.
    let low = text.to_lowercase().replace("do not disturb", "dnd");
    let low = ["but stay here", "and stay here", "but stay", "but don't follow", "but stay on this one"]
        .iter()
        .find_map(|s| low.strip_suffix(s).filter(|head| head.starts_with("move ") || head.starts_with("send ")))
        .map(clean)
        .unwrap_or(low);
    // "Don't close it" must never close it.
    if low.split(' ').any(|w| matches!(w, "don't" | "dont" | "not" | "never" | "without" | "unless" | "if" | "until" | "when" | "after" | "before")) {
        return None;
    }
    if let Some(one) = single(&low, around) {
        return Some(one);
    }
    let parts = split(&low);
    if parts.len() < 2 || parts.len() > 4 {
        return None;
    }
    let mut all: Vec<String> = Vec::new();
    for part in parts {
        let part = clean(&part);
        // "… and go there": the line before already did.
        if !all.is_empty() && matches!(part.as_str(), "go there" | "switch there" | "take me there" | "switch to it" | "go to it" | "focus it" | "show it" | "show me" | "follow it" | "follow") {
            let last = all.last()?.clone();
            if let Some(n) = last.strip_prefix("move ").and_then(|r| r.rsplit(' ').next()) {
                all.push(format!("workspace {n}"));
            }
            continue;
        }
        let found = single(&part, around).or_else(|| {
            // "open Discord and Spotify": the verb carries over to a bare name.
            let verb = match all.last()?.split(' ').next()? {
                v @ ("open" | "close") => v,
                _ => return None,
            };
            app(&part, around)?;
            single(&format!("{verb} {part}"), around)
        })?;
        // A number read from this window is no use once another is in front.
        if all.iter().any(|l| l.starts_with("open ") || l.starts_with("focus ")) && found.iter().any(|l| l.starts_with("click ") || l.starts_with("double ")) {
            return None;
        }
        all.extend(found);
    }
    // "It's too loud, turn it down" is one step, not two.
    all.dedup_by(|a, b| a == b && (a.starts_with("volume ") || a.starts_with("brightness ")));
    // The same thing said twice must not be done twice.
    if all.iter().any(|l| l.starts_with("press page")) && all.iter().any(|l| l.starts_with("scroll ")) {
        return None;
    }
    (!all.is_empty()).then_some(all)
}

/// The steps of a request still being spoken that can run now: opening,
/// focusing and switching workspace, each already followed by more words.
pub fn early(partial: &str, around: &dyn Around) -> Vec<String> {
    let low = clean(partial).to_lowercase();
    if low.split(' ').any(|w| matches!(w, "don't" | "dont" | "not" | "never" | "without" | "unless" | "if" | "until" | "when" | "after" | "before")) {
        return Vec::new();
    }
    let mut parts = split(&low);
    parts.pop();
    parts
        .iter()
        .map_while(|part| {
            let mut lines = single(&clean(part), around)?;
            let harmless = |l: &String| ["open ", "focus ", "workspace "].iter().any(|v| l.starts_with(v)) && !l.contains("://");
            (lines.len() == 1 && harmless(&lines[0])).then(|| lines.remove(0))
        })
        .collect()
}

/// eshOS's own features asked for plainly: `os …` lines, done without a model.
fn os(text: &str) -> Option<Vec<String>> {
    let low = text.to_lowercase();
    let low = low.trim_end_matches(['.', '!', '?']);
    if let Some(command) = alarm(low) {
        return one(format!("os alarm {command}"));
    }
    if let Some(found) = reminder(text.trim_end_matches(['.', '!', '?']), low) {
        return Some(found);
    }
    let line = match low {
        "update the system" | "update my system" | "update system" | "update eshos" | "update the computer" | "update my computer" => "os update.eshos",
        "cancel reminders" | "cancel all reminders" | "cancel my reminders" | "clear reminders" | "clear all reminders" | "clear my reminders" | "cancel the reminder" => "os remind clear",
        "show reminders" | "show my reminders" | "list reminders" => "os remind show",
        "cancel timer" | "cancel the timer" | "cancel my timer" | "stop the timer" | "stop timer" | "cancel all timers" => "os timer cancel",
        "pause timer" | "pause the timer" | "pause my timer" => "os timer pause",
        "resume timer" | "resume the timer" | "resume my timer" => "os timer resume",
        "show timer" | "show the timer" | "show my timer" | "show timers" | "show my timers" => "os timer show",
        "enable passwordless sudo" | "turn on passwordless sudo" | "passwordless sudo on" => "os sudo on",
        "disable passwordless sudo" | "turn off passwordless sudo" | "passwordless sudo off" => "os sudo off",
        "turn on wifi" | "turn wifi on" | "turn on wi-fi" | "turn wi-fi on" | "enable wifi" | "enable wi-fi" | "wifi on" => "os wifi on",
        "turn off wifi" | "turn wifi off" | "turn off wi-fi" | "turn wi-fi off" | "disable wifi" | "disable wi-fi" | "wifi off" => "os wifi off",
        "turn on bluetooth" | "turn bluetooth on" | "enable bluetooth" | "bluetooth on" => "os bluetooth on",
        "turn off bluetooth" | "turn bluetooth off" | "disable bluetooth" | "bluetooth off" => "os bluetooth off",
        "start screen recording" | "start a screen recording" | "record my screen" | "record the screen" | "start recording my screen" => "os record start",
        "stop screen recording" | "stop the screen recording" | "stop recording my screen" | "stop the recording" => "os record stop",
        "performance mode" | "switch to performance mode" => "os power performance",
        "balanced mode" | "switch to balanced mode" => "os power balanced",
        "power saver mode" | "turn on power saver" | "switch to power saver" => "os power power-saver",
        _ => "",
    };
    if !line.is_empty() {
        return one(line.to_string());
    }
    let plain = |name: &str| !name.is_empty() && name.split(' ').count() == 1 && !["it", "this", "that", "them", "all", "everything", "updates"].contains(&name);
    if let Some(name) = low.strip_prefix("install ") {
        let name = name.strip_prefix("the package ").unwrap_or(name);
        let name = name.strip_suffix(" package").map_or(name, |n| n.strip_prefix("the ").unwrap_or(n));
        return plain(name).then(|| vec![format!("os install {name}")]);
    }
    if let Some(name) = low.strip_prefix("uninstall ") {
        return plain(name).then(|| vec![format!("os remove {name}")]);
    }
    if let Some(name) = low.strip_prefix("remove the ").and_then(|r| r.strip_suffix(" package")) {
        return plain(name).then(|| vec![format!("os remove {name}")]);
    }
    let theme = low.strip_prefix("set the theme to ").or_else(|| low.strip_prefix("change the theme to ")).or_else(|| low.strip_prefix("set theme to "));
    theme.map(|name| vec![format!("os theme \"{}\"", name.replace('"', ""))])
}

fn alarm(text: &str) -> Option<String> {
    match text {
        "show alarms" | "show my alarms" | "list alarms" => return Some("show".into()),
        "dismiss alarm" | "dismiss the alarm" | "stop the alarm" => return Some("dismiss".into()),
        "snooze" | "snooze alarm" | "snooze the alarm" => return Some("snooze".into()),
        "cancel tomorrow's alarm" | "skip tomorrow's alarm" => return Some("skip-tomorrow".into()),
        "cancel the next alarm" | "cancel my next alarm" => return Some("skip".into()),
        _ => {}
    }
    let s = ["wake me up ", "wake me ", "set an alarm ", "set alarm ", "alarm "]
        .iter().find_map(|p| text.strip_prefix(p))?;
    let s = s.strip_prefix("for ").unwrap_or(s);
    if [" minute", " minutes", " hour", " hours"].iter().any(|unit| s.ends_with(unit)) {
        let after = s.strip_prefix("in ").unwrap_or(s);
        let (count, unit) = after.rsplit_once(' ')?;
        let n = match count {
            "a" | "an" => 1,
            "half an" if unit == "hour" => return Some("in 30".into()),
            _ => number(count)?,
        };
        let minutes = match unit {
            "minute" | "minutes" => n,
            "hour" | "hours" => n.checked_mul(60)?,
            _ => return None,
        };
        return Some(format!("in {minutes}"));
    }
    let mut clock = s;
    let mut repeat = "once";
    for (phrase, mode) in [("every weekday", "weekdays"), ("on weekdays", "weekdays"), ("weekdays", "weekdays"),
        ("every day", "daily"), ("daily", "daily"), ("tomorrow", "tomorrow")] {
        if let Some(rest) = s.strip_suffix(&format!(" {phrase}")).or_else(|| s.strip_prefix(&format!("{phrase} "))) {
            clock = rest;
            repeat = mode;
            break;
        }
    }
    let clock = clock.strip_prefix("at ").unwrap_or(clock).replace("a.m", "am").replace("p.m", "pm");
    let raw = clock.strip_suffix("am").or_else(|| clock.strip_suffix("pm")).unwrap_or(&clock).trim();
    let (h, m) = raw.split_once(':').or_else(|| raw.split_once(' ')).unwrap_or((raw, "0"));
    let mut h = number(h)?;
    let m = number(m)?;
    if raw != clock {
        if !(1..=12).contains(&h) { return None; }
        h = h % 12 + if clock.ends_with("pm") { 12 } else { 0 };
    }
    (h < 24 && m < 60).then(|| format!("set {h:02}:{m:02} {repeat}"))
}

/// "set a reminder for 3 minutes to check the oven", "5 minute timer", "remind me to call in an hour".
fn reminder(text: &str, low: &str) -> Option<Vec<String>> {
    // Byte positions are shared with `text`, whose capitals the message keeps.
    if low.len() != text.len() {
        return None;
    }
    let mut rest = low;
    for verb in ["set ", "create ", "add ", "start ", "make ", "give me "] {
        rest = rest.strip_prefix(verb).unwrap_or(rest);
    }
    for article in ["a ", "an ", "another "] {
        rest = rest.strip_prefix(article).unwrap_or(rest);
    }
    let minutes = |amount: &str, unit: &str| -> Option<u32> {
        let each = match unit {
            "minute" | "minutes" | "min" | "mins" => 1,
            "hour" | "hours" => 60,
            _ => return None,
        };
        let count = match amount {
            "a" | "an" | "one" => 1,
            "half an" if each == 60 => return Some(30),
            other => number(other)?,
        };
        u32::try_from(count).ok().filter(|n| *n > 0)?.checked_mul(each)
    };
    // How long, from the start of `s`: the minutes and what follows.
    let long = |s: &str| -> Option<(u32, usize)> {
        let words: Vec<&str> = s.splitn(4, ' ').collect();
        let pair = |n: usize| -> Option<(u32, usize)> {
            let amount = words.get(..n)?.join(" ");
            let unit = words.get(n)?;
            Some((minutes(&amount, unit)?, amount.len() + 1 + unit.len()))
        };
        pair(1).or_else(|| pair(2))
    };
    let message_after = |tail: &str| -> Option<String> {
        if tail.trim().is_empty() {
            return Some(String::new());
        }
        let tail_low = tail.trim_start();
        ["to ", "about ", "that says ", "saying ", "called ", "for "]
            .iter()
            .find_map(|cue| tail_low.strip_prefix(cue))
            .map(|m| text[text.len() - m.len()..].to_string())
    };
    let line = |kind: &str, n: u32, message: String| {
        let message = message.replace(['"', '”', '“', '\n'], " ");
        let message = message.trim();
        one(if message.is_empty() { format!("os {kind} {n}") } else { format!("os {kind} {n} \"{message}\"") })
    };
    // "reminder for 3 minutes …", "remind me in 3 minutes …"
    for head in ["reminder for ", "reminder in ", "timer for ", "timer of ", "reminder of ", "remind me in ", "remind me after "] {
        if let Some(after) = rest.strip_prefix(head) {
            let (n, used) = long(after)?;
            return line(if head.starts_with("timer ") { "timer" } else { "remind" }, n, message_after(&after[used..])?);
        }
    }
    // "3 minute timer"
    if let Some((n, used)) = long(rest) {
        if let Some(tail) = rest[used..].strip_prefix(" timer") {
            return line("timer", n, message_after(tail)?);
        }
        return line("remind", n, message_after(rest[used..].strip_prefix(" reminder")?)?);
    }
    // "remind me to call mum in 10 minutes"
    let after = rest.strip_prefix("remind me to ")?;
    let at = after.rfind(" in ")?;
    let (n, used) = long(&after[at + 4..])?;
    if at + 4 + used != after.len() {
        return None;
    }
    let start = text.len() - after.len();
    line("remind", n, text[start..start + at].to_string())
}

fn split(text: &str) -> Vec<String> {
    let mut out = vec![text.to_string()];
    for by in [", and then ", " and then ", ", then ", " then ", ". then ", ". ", ", and ", " and ", ", "] {
        out = out.iter().flat_map(|s| s.split(by).map(str::to_string).collect::<Vec<_>>()).collect();
    }
    out.retain(|s| !clean(s).is_empty());
    out
}

const BEFORE: &[&str] = &[
    "please", "pilot", "hey", "hi", "ok", "okay", "alright", "all right", "um", "uh", "umm", "erm", "so", "now", "just", "also", "and", "yeah",
    "yes", "cool", "great", "good", "nice", "hold on", "would you mind", "do you mind", "can you", "could you", "would you", "will you", "can we", "can i", "could i", "may i",
    "i want you to", "i need you to", "i'd like you to", "i want to", "i wanna", "i need to", "i'd like to", "i would like to",
    "let's", "lets", "let us", "go ahead and", "kindly", "quickly", "then",
];
const AFTER: &[&str] = &[
    "please", "for me", "now", "thanks", "thank you", "real quick", "quickly", "quick", "would you", "will you", "can you", "if you can",
    "right now", "again for me", "would ya",
];

/// Without politeness, filler and the punctuation dictation adds.
fn clean(text: &str) -> String {
    let mut t = text
        .split_whitespace()
        .filter(|w| !matches!(w.trim_matches([',', '.']).to_lowercase().as_str(), "um" | "uh" | "umm" | "erm" | "please"))
        .collect::<Vec<_>>()
        .join(" ")
        .replace('’', "'");
    loop {
        let before = t.len();
        t = t.trim_end_matches(['.', '!', '?', ',', ';', ' ']).trim_start_matches([',', '.', ' ']).to_string();
        for start in BEFORE {
            if cut_start(&t, start).is_some_and(|rest| !rest.is_empty()) {
                t = cut_start(&t, start).unwrap_or_default().to_string();
                break;
            }
        }
        for end in AFTER {
            let at = t.len().checked_sub(end.len());
            if let Some(at) = at.filter(|&at| at > 0 && t.is_char_boundary(at) && t[at..].eq_ignore_ascii_case(end) && t[..at].ends_with([' ', ','])) {
                t.truncate(at);
                break;
            }
        }
        if t.len() == before {
            return t;
        }
    }
}

/// What follows `start` as whole words, ignoring case.
fn cut_start<'a>(text: &'a str, start: &str) -> Option<&'a str> {
    let head = text.get(..start.len())?;
    let rest = &text[start.len()..];
    (head.eq_ignore_ascii_case(start) && (rest.is_empty() || rest.starts_with([' ', ',']))).then(|| rest.trim_start_matches([' ', ',']))
}

fn quote(text: &str) -> String {
    serde_json::to_string(text).unwrap_or_default()
}

fn typing(text: &str) -> Option<Vec<String>> {
    let rest = ["type out", "type in", "type up", "type", "dictate", "write out"].iter().find_map(|p| cut_start(text, p))?;
    let mut rest = rest;
    let mut enter = false;
    for tail in [" and press enter", " and hit enter", " then press enter", " and press return"] {
        let at = rest.len().checked_sub(tail.len()).filter(|&at| at > 0 && rest.is_char_boundary(at));
        if let Some(at) = at.filter(|&at| rest[at..].eq_ignore_ascii_case(tail)) {
            rest = rest[..at].trim_end_matches(',');
            enter = true;
            break;
        }
    }
    let low = rest.to_lowercase();
    // "type hello into the search box" needs someone to find the box.
    let known = [" into ", " in the ", " in my ", " and press ", " and send", " then ", " and hit ", " to the "];
    if known.iter().any(|k| low.contains(k)) || low.starts_with("of ") {
        return None;
    }
    // "type a polite reply" asks for one to be written.
    let asks = ["a ", "an ", "the ", "something", "my "].iter().any(|p| low.starts_with(p));
    let writing = ["reply", "message", "email", "response", "summary", "note", "letter", "poem", "answer", "address", "password"];
    if asks && low.split(' ').any(|w| writing.contains(&w.trim_matches([',', '.']))) {
        return None;
    }
    let rest = rest.trim_start_matches(':').trim().trim_matches(['"', '“', '”', '\'']);
    (!rest.is_empty()).then(|| {
        let mut out = vec![format!("type {}", quote(rest))];
        if enter {
            out.push("press enter".into());
        }
        out
    })
}

/// "three", "twenty five", "40%", "3".
fn number(said: &str) -> Option<u32> {
    let said = said.trim().trim_end_matches('%').trim_end_matches(" percent").replace('-', " ");
    if let Ok(n) = said.parse() {
        return Some(n);
    }
    if matches!(said.as_str(), "hundred" | "a hundred" | "one hundred") {
        return Some(100);
    }
    let ones = [
        "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen",
        "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
    ];
    let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"];
    let mut words = said.split(' ');
    let first = words.next()?;
    let value = if let Some(n) = ones.iter().position(|w| *w == first) {
        n as u32
    } else if let Some(n) = tens.iter().position(|w| *w == first) {
        let unit = match words.next() {
            Some(w) => ones[1..10].iter().position(|o| *o == w)? as u32 + 1,
            None => 0,
        };
        20 + 10 * n as u32 + unit
    } else {
        return None;
    };
    words.next().is_none().then_some(value)
}

fn one(line: impl Into<String>) -> Option<Vec<String>> {
    Some(vec![line.into()])
}

fn other_screen(place: &str) -> bool {
    let Some(kind) = ["screen", "monitor", "display"].iter().find_map(|k| place.strip_suffix(k)) else { return false };
    matches!(kind.trim(), "other" | "next" | "my other")
}

/// A workspace named after "workspace" or in "take me to 3".
fn space(said: &str) -> Option<String> {
    let said = said.strip_prefix("number ").unwrap_or(said);
    match said {
        "next" | "the next one" => Some("next".into()),
        "previous" | "last" | "the previous one" | "the last one" => Some("previous".into()),
        "new" | "empty" | "blank" | "fresh" | "clean" | "fresh blank" | "fresh, blank" | "a new one" | "an empty one" | "a blank one" => Some("empty".into()),
        // Dictation writes these for the digits.
        "won" => Some("1".into()),
        "to" | "too" => Some("2".into()),
        "for" => Some("4".into()),
        _ => number(said).filter(|n| (1..=10).contains(n)).map(|n| n.to_string()),
    }
}

/// "workspace 3", "the third workspace", "the next workspace".
fn workspace_phrase(said: &str) -> Option<String> {
    let said = ["the ", "a ", "an ", "my "].iter().find_map(|p| said.strip_prefix(p)).unwrap_or(said);
    if let Some(rest) = ["workspace ", "work space ", "desktop "].iter().find_map(|p| said.strip_prefix(p)) {
        return space(rest);
    }
    let head = [" workspace", " work space", " desktop"].iter().find_map(|s| said.strip_suffix(s))?;
    let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"];
    ordinals.iter().position(|o| *o == head).map(|n| (n + 1).to_string()).or_else(|| space(head))
}

/// The thing just spoken of, or in front.
fn this(said: &str) -> bool {
    matches!(
        said,
        "" | "it" | "this" | "that" | "this one" | "that one" | "window" | "the window" | "this window" | "that window" | "the current window"
            | "current window" | "the active window" | "this app" | "the app" | "that app"
    )
}

fn open_verb(text: &str) -> Option<(&str, &'static str)> {
    // Longest first: "open up" before "open".
    const VERBS: &[&str] = &[
        "switch over to", "jump over to", "take me over to", "bring me to", "take me to", "get me to", "go over to", "head over to", "switch to",
        "jump to", "go to", "head to", "flip to", "swap to", "focus on", "open up", "pull up", "bring up", "fire up", "start up",
        "boot up", "show me", "launch", "opening", "open", "start", "focus", "show", "run", "visit", "i need", "use", "hop over to", "see", "get me",
    ];
    VERBS.iter().find_map(|v| cut_start(text, v).map(|rest| (rest, *v)))
}

/// An app's name as said, without the words around it.
fn bare(said: &str) -> &str {
    let said = ["the ", "my ", "a ", "an "].iter().find_map(|p| said.strip_prefix(p)).unwrap_or(said);
    [" app", " application", " window", " thing"].iter().find_map(|s| said.strip_suffix(s)).unwrap_or(said)
}

fn app(name: &str, around: &dyn Around) -> Option<String> {
    let name = bare(name);
    // Long names are sentences.
    (!name.is_empty() && name.split(' ').count() <= 3).then(|| around.app(name)).flatten()
}

/// "another terminal window", "a new Firefox", "new terminal".
fn another(text: &str, around: &dyn Around) -> Option<Vec<String>> {
    let asked = ["give me ", "i'd like ", "i want ", "i need ", "get me ", "spawn ", "make me ", "make ", "create "];
    let rest = asked.iter().find_map(|p| text.strip_prefix(p)).unwrap_or(text);
    let name = ["a new ", "a second ", "a fresh ", "another ", "new "].iter().find_map(|p| rest.strip_prefix(p))?;
    let name = [" window", " instance"].iter().find_map(|s| name.strip_suffix(s)).unwrap_or(name);
    app(name, around).map(|a| vec![format!("new {a}")])
}

fn open(text: &str, around: &dyn Around) -> Option<Vec<String>> {
    if let Some(found) = another(text, around) {
        return Some(found);
    }
    if let Some(name) = text.strip_prefix("get ").and_then(|r| r.strip_suffix(" up")) {
        return app(name, around).map(|a| vec![format!("open {a}")]);
    }
    let (rest, verb) = open_verb(text)?;
    // Another one, asked for by name.
    for new in ["a new window of ", "a new instance of ", "another window of ", "another instance of ", "a new ", "another "] {
        if let Some(name) = rest.strip_prefix(new) {
            let name = [" window", " instance"].iter().find_map(|s| name.strip_suffix(s)).unwrap_or(name);
            if name == "tab" {
                return around.browser().then(|| vec!["press ctrl+t".into()]);
            }
            if matches!(name, "workspace" | "desktop" | "work space") {
                return one("workspace empty");
            }
            return app(name, around).map(|a| vec![format!("new {a}")]);
        }
    }
    if let Some(name) = [" in a new window", " in another window"].iter().find_map(|s| rest.strip_suffix(s)) {
        return app(name, around).map(|a| vec![format!("new {a}")]);
    }
    // "open Firefox on workspace 2", "open Spotify in a new workspace".
    for on in [" on ", " in ", " onto ", " into "] {
        if let Some((name, place)) = rest.rsplit_once(on)
            && let Some(n) = workspace_phrase(place)
            && let Some(a) = app(name, around)
        {
            return Some(vec![format!("workspace {n}"), format!("bring {a}")]);
        }
    }
    if let Some(n) = workspace_phrase(rest) {
        return one(format!("workspace {n}"));
    }
    // "take me to 3": a bare number only after a word of going.
    if ["hop over to", "switch over to", "jump over to", "take me over to", "take me to", "get me to", "go over to", "head over to", "switch to", "jump to", "go to", "head to", "flip to"].contains(&verb)
        && let Some(n) = number(rest).filter(|n| (1..=10).contains(n))
    {
        return one(format!("workspace {n}"));
    }
    match bare(rest) {
        "settings" | "system settings" | "setting" => return one("system settings"),
        "scratchpad" | "scratch pad" => return one("scratchpad show"),
        "clipboard" | "clipboard history" => return one("system clipboard"),
        "emoji" | "emojis" | "emoji picker" | "an emoji" => return one("system emoji"),
        "launcher" | "app launcher" | "application launcher" => return one("system launcher"),
        _ => {}
    }
    if let Some(address) = site(rest) {
        return one(format!("open {address}"));
    }
    // "start" and "run" are ordinary words: only an app will do.
    if let Some(a) = app(rest, around) {
        return Some(vec![format!("open {a}")]);
    }
    let known = [("youtube", "youtube.com"), ("github", "github.com"), ("gmail", "mail.google.com"), ("reddit", "reddit.com"), ("google", "google.com"), ("wikipedia", "wikipedia.org")];
    if let Some((_, address)) = known.iter().find(|(name, _)| *name == rest) {
        return one(format!("open https://{address}"));
    }
    let moving = !matches!(verb, "launch" | "start" | "run" | "boot up" | "fire up" | "start up");
    (moving && rest.split(' ').count() <= 3 && around.window(bare(rest))).then(|| vec![format!("focus {}", bare(rest))])
}

fn windows(text: &str, around: &dyn Around) -> Option<Vec<String>> {
    // Full screen, said as the state wanted.
    let full = text.replace("full screen", "fullscreen").replace("full-screen", "fullscreen").replace("fullscreen mode", "fullscreen");
    match full.as_str() {
        "fullscreen" | "make it fullscreen" | "make this fullscreen" | "make that fullscreen" | "go fullscreen" | "enter fullscreen"
        | "fullscreen it" | "fullscreen this" | "put it in fullscreen" | "put this in fullscreen" | "make the window fullscreen"
        | "maximize this to fullscreen" | "maximize it to fullscreen"
        | "make this window fullscreen" | "maximize" | "maximize it" | "maximize this" | "maximize the window" | "maximize this window" => {
            return one("fullscreen on");
        }
        "exit fullscreen" | "leave fullscreen" | "close fullscreen" | "get out of fullscreen" | "exit out of fullscreen" | "turn off fullscreen"
        | "unfullscreen" | "unfullscreen it" | "unmaximize" | "unmaximize it" | "stop fullscreen" | "out of fullscreen" | "take it out of fullscreen" => {
            return one("fullscreen off");
        }
        "toggle fullscreen" => return one("fullscreen toggle"),
        _ => {}
    }
    match text {
        "float" | "float it" | "float this" | "float the window" | "float this window" | "make it float" | "make it floating" | "make this float"
        | "make this floating" | "make this window float" | "make this window floating" | "make the window floating" | "pop it out"
        | "pop this out" | "pop this out as a floating window" | "pop it out as a floating window" => return one("float on"),
        "tile" | "tile it" | "tile this" | "tile the window" | "tile this window" | "unfloat" | "unfloat it" | "stop floating" | "make it tiled"
        | "make this tiled" | "make this window tiled" | "put it back in the tiles" | "stop floating this" | "stop floating this one" | "stop floating this window"
        | "stop floating it" | "tile this window again" | "tile it again" => return one("float off"),
        "make it bigger" | "make this bigger" | "make the window bigger" | "make this window bigger" | "make it larger" | "bigger window" => {
            return one("resize bigger");
        }
        "make it smaller" | "make this smaller" | "make the window smaller" | "make this window smaller" | "smaller window" => {
            return one("resize smaller");
        }
        "show the scratchpad" | "show scratchpad" | "scratchpad" => return one("scratchpad show"),
        "hide the scratchpad" | "hide scratchpad" | "close the scratchpad" | "close scratchpad" | "put the scratchpad away"
        | "put away the scratchpad" => return one("scratchpad hide"),
        _ => {}
    }
    for (verbs, line) in [(&["enlarge", "grow"][..], "resize bigger"), (&["shrink"][..], "resize smaller")] {
        if let Some(rest) = verbs.iter().find_map(|v| cut_start(text, v)) {
            let rest = [" a bit", " a little"].iter().find_map(|s| rest.strip_suffix(s)).unwrap_or(rest);
            return this(rest).then(|| vec![line.into()]);
        }
    }
    // "swap this with the window on the left", "swap with the one below".
    if let Some(rest) = cut_start(text, "swap") {
        let what = ["this with ", "it with ", "with ", "this window with "].iter().find_map(|p| rest.strip_prefix(p));
        if let Some(other) = what {
            for (way, tails) in [("left", ["on the left", "to the left"]), ("right", ["on the right", "to the right"]), ("up", ["above", "on top"]), ("down", ["below", "underneath"])] {
                let named = |t: &&str| other.strip_suffix(*t).is_some_and(|o| matches!(o.trim(), "the window" | "the one" | "that one" | "whatever is" | "what's"));
                if tails.iter().any(named) {
                    return one(format!("swap {way}"));
                }
            }
        }
    }
    // "swap it left", "move this window to the right".
    for verb in ["swap", "move", "push", "shift", "nudge"] {
        if let Some(rest) = cut_start(text, verb) {
            for way in ["left", "right", "up", "down"] {
                for tail in [format!("to the {way}"), format!("{way}ward"), format!("{way}wards"), way.to_string()] {
                    if rest.strip_suffix(&tail).is_some_and(|what| this(what.trim())) {
                        return one(format!("swap {way}"));
                    }
                }
            }
        }
    }
    // "move it to workspace 3", "send firefox to 2", "put this on the scratchpad".
    for verb in ["move", "send", "put", "throw", "push", "shift", "shove", "stash", "toss", "yank"] {
        let Some(rest) = cut_start(text, verb) else { continue };
        for to in [" to ", " on ", " onto ", " into ", " over to ", " in "] {
            let Some((what, place)) = rest.rsplit_once(to) else { continue };
            let place = place.strip_prefix("the ").unwrap_or(place);
            let dest = if matches!(place, "scratchpad" | "scratch pad") {
                Some("scratchpad".to_string())
            } else if other_screen(place) {
                Some("screen".to_string())
            } else {
                workspace_phrase(place).or_else(|| number(place).filter(|n| (1..=10).contains(n)).map(|n| n.to_string()))
            };
            let what = what.trim_end_matches(" over").trim();
            if let Some(dest) = dest {
                if this(what) {
                    return one(format!("move {dest}"));
                }
                if let Some(a) = app(what, around).filter(|_| around.window(bare(what))) {
                    return one(format!("move {a} {dest}"));
                }
                // "… to this workspace" is bringing it here.
                if !matches!(place, "this workspace" | "my workspace" | "current workspace") {
                    return None;
                }
            }
        }
    }
    // "bring Spotify here".
    if let Some(rest) = ["bring", "move", "get", "pull", "send", "fetch", "yank"].iter().find_map(|v| cut_start(text, v)) {
        let here = [
            " here", " to me", " to this workspace", " to my workspace", " to the current workspace", " onto this workspace",
            " into this workspace", " over to this workspace", " onto my current workspace", " to my current workspace", " to where i am",
        ];
        if let Some(what) = here.iter().find_map(|s| rest.strip_suffix(s)) {
            let what = what.strip_suffix(" over").unwrap_or(what);
            return app(what, around).map(|a| vec![format!("bring {a}")]);
        }
    }
    // "Get rid of that" could mean anything: only a named app.
    if let Some(rest) = cut_start(text, "get rid of") {
        return app(rest, around).filter(|_| around.window(bare(rest))).map(|a| vec![format!("close {a}")]);
    }
    if let Some(rest) = ["close down", "close out of", "close", "quit", "exit", "kill", "shut down", "shut"].iter().find_map(|v| cut_start(text, v)) {
        let rest = rest.strip_suffix(" down").unwrap_or(rest);
        if matches!(rest, "tab" | "the tab" | "this tab" | "that tab" | "current tab" | "the current tab") {
            return around.browser().then(|| vec!["press ctrl+w".into()]);
        }
        if this(rest) && !rest.is_empty() {
            return one("close");
        }
        // Closing by name only when that app has a window.
        return app(rest, around).filter(|_| around.window(bare(rest))).map(|a| vec![format!("close {a}")]);
    }
    None
}

fn workspaces(text: &str) -> Option<Vec<String>> {
    if let Some(n) = workspace_phrase(text) {
        return one(format!("workspace {n}"));
    }
    match text {
        "back to the previous workspace" | "go back a workspace" | "previous workspace please" => one("workspace previous"),
        "next one over" | "go one workspace to the right" | "one workspace to the right" => one("workspace next"),
        "go one workspace to the left" | "one workspace to the left" | "go one workspace over to the left" => one("workspace previous"),
        "go one workspace over to the right" => one("workspace next"),
        _ => {
            let verbs = ["go back to", "back to", "change to", "move over to", "go on to", "onto", "be on", "give me"];
            let rest = verbs.iter().find_map(|v| cut_start(text, v))?;
            workspace_phrase(rest).and_then(|n| one(format!("workspace {n}")))
        }
    }
}

/// Volume and brightness, however they are put.
fn levels(text: &str) -> Option<Vec<String>> {
    let text = [" a bit", " a little", " for a sec", " for a second", " a notch"].iter().find_map(|s| text.strip_suffix(s)).unwrap_or(text);
    let text = text.replace(" all the way to ", " to ");
    let text = text.as_str();
    match text {
        "mute" | "mute it" | "mute the sound" | "mute the volume" | "mute the audio" | "mute everything" | "be quiet" | "silence" | "sound off"
        | "turn off the sound" | "turn the sound off" | "shut the sound off" | "kill the sound" => return one("mute"),
        "unmute" | "unmute it" | "unmute the sound" | "unmute the volume" | "unmute the audio" | "sound on" | "turn the sound on"
        | "turn the sound back on" | "turn on the sound" => return one("unmute"),
        "louder" | "make it louder" | "turn it up" | "turn it up a bit" | "crank it up" | "a bit louder" | "a little louder" => return one("volume up"),
        "quieter" | "make it quieter" | "turn it down" | "turn it down a bit" | "a bit quieter" | "a little quieter" | "softer" => return one("volume down"),
        "brighter" | "make it brighter" | "a bit brighter" | "a little brighter" | "make the screen brighter" | "brighten the screen" => {
            return one("brightness up");
        }
        "dimmer" | "make it dimmer" | "dim the screen" | "a bit dimmer" | "a little dimmer" | "make the screen dimmer" | "dim it"
        | "dim the screen a bit" | "dim the display" | "dim the display a bit" | "the screen's too bright" | "the screen is too bright"
        | "it's too bright" | "it's a bit too bright" => return one("brightness down"),
        "it's too loud" | "it's a bit too loud" | "it's way too loud" | "that's too loud" | "too loud" => return one("volume down"),
        "it's too quiet" | "it's a bit too quiet" | "i can't hear it" | "too quiet" => return None,
        _ => {}
    }
    if let Some(said) = ["dim the screen to ", "dim the display to ", "dim to "].iter().find_map(|p| text.strip_prefix(p)) {
        return number(said).filter(|n| *n <= 100).map(|n| vec![format!("brightness {n}")]);
    }
    let thing = |w: &str| match w {
        "volume" | "sound" | "audio" => Some("volume"),
        "brightness" | "screen brightness" => Some("brightness"),
        _ => None,
    };
    let strip = |s: &'_ str| ["the ", "my "].iter().find_map(|p| s.strip_prefix(p)).unwrap_or(s).to_string();
    let amount = |said: &str| match said {
        "max" | "maximum" | "full" | "all the way up" | "a hundred" => Some(100),
        "half" | "halfway" | "fifty percent" => Some(50),
        "zero" => Some(0),
        _ => number(said).filter(|n| *n <= 100),
    };
    // "turn up the volume", "increase brightness", "volume up".
    for (verbs, way) in [(["turn up", "increase", "raise", "boost"], "up"), (["turn down", "decrease", "lower", "reduce"], "down")] {
        for verb in verbs {
            if let Some(rest) = cut_start(text, verb) {
                let rest = strip(rest);
                // "lower the brightness to twenty".
                if let Some((name, said)) = rest.split_once(" to ") {
                    return thing(name).zip(amount(said)).map(|(t, n)| vec![format!("{t} {n}")]);
                }
                let rest = [" a bit", " a little"].iter().find_map(|s| rest.strip_suffix(s)).unwrap_or(&rest);
                return thing(rest).map(|t| vec![format!("{t} {way}")]);
            }
        }
    }
    for way in ["up", "down"] {
        if let Some(t) = text.strip_suffix(way).map(str::trim).and_then(|s| {
            let s = ["turn ", "crank "].iter().find_map(|p| s.strip_prefix(p)).unwrap_or(s);
            thing(&strip(s))
        }) {
            return one(format!("{t} {way}"));
        }
        if let Some(t) = text.strip_prefix("turn ").and_then(|s| s.strip_prefix(way)).and_then(|s| thing(&strip(s.trim()))) {
            return one(format!("{t} {way}"));
        }
    }
    // "set the volume to forty percent", "volume 40", "brightness at max".
    let rest = ["set", "put", "change", "turn", "make", "adjust"].iter().find_map(|v| cut_start(text, v)).unwrap_or(text);
    let rest = strip(rest);
    for name in ["screen brightness", "brightness", "volume", "sound"] {
        if let Some(said) = cut_start(&rest, name) {
            let said = ["to ", "at ", "up to ", "down to "].iter().find_map(|p| said.strip_prefix(p)).unwrap_or(said);
            return amount(said).map(|n| vec![format!("{} {n}", thing(name).unwrap_or("volume"))]);
        }
    }
    None
}

fn media(text: &str) -> Option<Vec<String>> {
    let line = match text {
        "play" | "resume" | "play music" | "play the music" | "resume the music" | "resume music" | "unpause" | "unpause it" | "continue playing"
        | "resume playback" | "play the video" | "resume the video" | "start the music" | "hit play" | "press play" | "keep playing" => "media play",
        "stop the song" | "pause that video" | "pause" | "pause it" | "pause the music" | "pause music" | "stop the music" | "stop music" | "pause the video" | "pause playback"
        | "pause the song" | "stop playing" | "hit pause" | "press pause" => "media pause",
        "next song" | "next track" | "skip" | "skip this" | "skip this song" | "skip song" | "skip the song" | "skip this track"
        | "skip track" | "play the next song" | "play the next one" | "next one" => "media next",
        "previous song" | "previous track" | "last song" | "play the previous song" | "go back a song" | "play the last song again"
        | "go back to the last song" | "go back to the previous song" => "media previous",
        _ => return None,
    };
    one(line)
}

fn system(text: &str) -> Option<Vec<String>> {
    let text = text.replace("screen shot", "screenshot").replace("night light", "nightlight").replace("do not disturb", "dnd");
    let line = match text.as_str() {
        "screenshot" | "take a screenshot" | "take screenshot" | "grab a screenshot" | "capture the screen" | "capture my screen" | "take a picture of the screen"
        | "screenshot this" | "screenshot the screen" | "get a screenshot" | "snap a screenshot" => "system screenshot",
        "lock" | "lock the screen" | "lock screen" | "lock my screen" | "lock the computer" | "lock my computer" | "lock it" | "lock the pc"
        | "lock up" => "system lock",
        "settings" | "open settings" | "show settings" => "system settings",
        "turn on nightlight" | "turn nightlight on" | "enable nightlight" | "nightlight on" | "switch on nightlight" | "turn on the nightlight"
        | "turn the nightlight on" => "system nightlight on",
        "turn off nightlight" | "turn nightlight off" | "disable nightlight" | "nightlight off" | "switch off nightlight"
        | "turn off the nightlight" | "turn the nightlight off" => "system nightlight off",
        "turn on dnd" | "turn dnd on" | "enable dnd" | "dnd on" | "silence notifications" | "mute notifications" | "silence my notifications" => {
            "system dnd on"
        }
        "turn off dnd" | "turn dnd off" | "disable dnd" | "dnd off" | "unmute notifications" | "turn notifications back on"
        | "turn on notifications" => "system dnd off",
        "go to sleep" | "sleep the computer" | "put the computer to sleep" | "suspend" | "suspend the computer" | "suspend the machine" | "sleep mode" => "system sleep",
        "restart the computer" | "reboot" | "reboot the computer" | "restart my computer" | "reboot my computer" | "restart the pc" => "system restart",
        "shut down" | "shutdown" | "shut down the computer" | "shut the computer down" | "shut down my computer" | "power off"
        | "power off the computer" | "turn off the computer" => "system shutdown",
        "log out" | "logout" | "log me out" | "sign out" | "sign me out" => "system logout",
        "show my clipboard" | "clipboard history" => "system clipboard",
        _ => return None,
    };
    one(line)
}

fn scroll(text: &str) -> Option<Vec<String>> {
    match text {
        "go up a page" => return one("scroll up 12"),
        "go down a page" => return one("scroll down 12"),
        _ => {}
    }
    let rest = cut_start(text, "scroll")?;
    let rest = ["the page ", "page ", "back "].iter().find_map(|p| rest.strip_prefix(p)).unwrap_or(rest);
    let words: Vec<&str> = rest.split(' ').collect();
    let way = words.iter().find(|w| matches!(**w, "up" | "down" | "left" | "right"))?;
    let other: Vec<&str> = words.iter().filter(|w| *w != way).copied().collect();
    let much = match other.join(" ").as_str() {
        "" | "some" | "the page" | "a bit more" => 5,
        "a bit" | "a little" | "slightly" | "a little bit" | "a tiny bit" | "just a bit" | "just a little" => 2,
        "further" => 5,
        "a lot" | "more" | "a page" | "page" | "one page" | "a whole page" | "a full page" | "way" => 12,
        other => number(other.trim_end_matches(" times").trim_end_matches(" notches")).filter(|n| (1..=50).contains(n))?,
    };
    one(format!("scroll {way} {much}"))
}

fn keys(text: &str, around: &dyn Around) -> Option<Vec<String>> {
    if let Some(rest) = ["press", "hit"].iter().find_map(|v| cut_start(text, v)) {
        let rest = rest.strip_prefix("the ").unwrap_or(rest);
        let rest = rest.strip_suffix(" key").unwrap_or(rest);
        let keys = rest.replace(" plus ", "+").replace("control", "ctrl").replace("page down", "pagedown").replace("page up", "pageup").replace("return", "enter").replace(' ', "+");
        let known = |k: &str| {
            k.len() == 1 && k.chars().all(|c| c.is_ascii_alphanumeric())
                || k.strip_prefix('f').is_some_and(|n| n.parse::<u8>().is_ok_and(|n| (1..=12).contains(&n)))
                || matches!(
                    k,
                    "ctrl" | "shift" | "alt" | "super" | "enter" | "escape" | "esc" | "tab" | "space" | "backspace" | "delete"
                        | "up" | "down" | "left" | "right" | "home" | "end" | "pageup" | "pagedown"
                )
        };
        if keys.split('+').all(known) {
            return one(format!("press {keys}"));
        }
    }
    let anywhere = match text {
        "scroll to the top" | "scroll to top" | "go to the top" | "top of the page" | "scroll all the way up" | "go to the top of the page" => "ctrl+home",
        "scroll to the bottom" | "scroll to bottom" | "go to the bottom" | "bottom of the page" | "scroll all the way down"
        | "go to the bottom of the page" => "ctrl+end",
        "page down" => "pagedown",
        "page up" => "pageup",
        "copy" | "copy that" | "copy this" | "copy it" | "copy the selection" => "ctrl+c",
        "paste" | "paste it" | "paste that" | "paste here" | "paste it here" | "paste that here" | "paste the clipboard" => "ctrl+v",
        "cut" | "cut that" | "cut this" => "ctrl+x",
        "undo" | "undo that" | "undo it" => "ctrl+z",
        "redo" | "redo that" | "redo it" => "ctrl+shift+z",
        "select all" | "select everything" | "select it all" => "ctrl+a",
        "save" | "save it" | "save this" | "save the file" | "save that" | "save the document" => "ctrl+s",
        "enter" | "hit return" => "enter",
        "escape" => "escape",
        _ => "",
    };
    if !anywhere.is_empty() {
        return one(format!("press {anywhere}"));
    }
    if let Some(keys) = around.app_key(text) {
        return one(format!("press {keys}"));
    }
    // These mean other things outside a browser.
    if !around.browser() {
        return None;
    }
    let tab = match text {
        "new tab" | "open a new tab" | "open new tab" | "make a new tab" | "open another tab" => "ctrl+t",
        "next tab" | "go to the next tab" | "switch to the next tab" | "go to next tab" => "ctrl+tab",
        "previous tab" | "last tab" | "go to the previous tab" | "switch to the previous tab" | "go back a tab" => "ctrl+shift+tab",
        "close tab" | "close this tab" | "close the tab" => "ctrl+w",
        "reopen tab" | "reopen the tab" | "reopen closed tab" | "reopen the closed tab" | "restore tab" | "bring back that tab"
        | "reopen the last tab" => "ctrl+shift+t",
        "go back" | "back" | "go back a page" | "previous page" => "alt+left",
        "go forward" | "forward" | "go forward a page" => "alt+right",
        "reload" | "refresh" | "reload the page" | "refresh the page" | "reload page" | "refresh page" | "reload this page" | "refresh this page"
        | "reload this" | "refresh this" => "ctrl+r",
        "zoom in" => "ctrl+equal",
        "zoom out" => "ctrl+minus",
        "reset zoom" | "reset the zoom" => "ctrl+0",
        "find on page" | "find in page" | "find on this page" => "ctrl+f",
        _ => {
            let rest = ["go to", "switch to", "open", "jump to"].iter().find_map(|v| cut_start(text, v)).unwrap_or(text);
            let rest = rest.strip_prefix("the ").unwrap_or(rest);
            let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth"];
            let n = rest
                .strip_suffix(" tab")
                .and_then(|o| ordinals.iter().position(|w| *w == o).map(|n| n as u32 + 1))
                .or_else(|| rest.strip_prefix("tab ").and_then(number).filter(|n| (1..=8).contains(n)))?;
            return one(format!("press ctrl+{n}"));
        }
    };
    one(format!("press {tab}"))
}

/// "a bit more", "again": the last scroll or step of volume, once more.
fn again(text: &str, around: &dyn Around) -> Option<Vec<String>> {
    let less = match text {
        "a bit more" | "a little more" | "a little bit more" | "bit more" => true,
        "more" | "again" | "do that again" | "once more" | "one more time" | "keep going" | "some more" => false,
        _ => return None,
    };
    let last = around.last();
    let [line] = &last[..] else { return None };
    if let Some(rest) = line.strip_prefix("scroll ") {
        let way = rest.split(' ').next()?;
        return one(format!("scroll {way} {}", if less { 2 } else { 5 }));
    }
    (line.ends_with(" up") || line.ends_with(" down")).then(|| vec![line.clone()])
}

fn single(text: &str, around: &dyn Around) -> Option<Vec<String>> {
    if let Some(found) = again(text, around) {
        return Some(found);
    }
    // A question is answered, not acted on.
    let first = text.split(' ').next().unwrap_or("");
    if ["what", "what's", "which", "who", "why", "how", "is", "are", "does", "did", "when", "where", "where's", "should", "do", "am"].contains(&first) {
        return None;
    }
    if let Some(found) = media(text)
        .or_else(|| levels(text))
        .or_else(|| system(text))
        .or_else(|| keys(text, around))
        .or_else(|| scroll(text))
        .or_else(|| windows(text, around))
        .or_else(|| workspaces(text))
    {
        return Some(found);
    }
    if let Some(rest) = ["click on", "click the", "click", "press the", "tap"].iter().find_map(|v| cut_start(text, v)) {
        let name = [" button", " link", " tab"].iter().find_map(|s| rest.strip_suffix(s)).unwrap_or(rest);
        return around.element(rest).or_else(|| around.element(name)).map(|id| vec![format!("click {id}")]);
    }
    row(text, around)
        .or_else(|| folder(text, around))
        .or_else(|| open(text, around))
        .or_else(|| part(text, around))
}

/// "open the first chat", "open chat with Sam", "open Sam's chat in ZapFast".
fn row(text: &str, around: &dyn Around) -> Option<Vec<String>> {
    use crate::notes::Which;
    let (verb, rest) = ["open up", "open", "show me", "show", "select", "go to", "switch to", "click on", "click", "play"]
        .iter()
        .find_map(|v| cut_start(text, v).map(|rest| (*v, rest)))?;
    let select = verb == "select";
    // The app may be named, at the end.
    let (rest, app) = match rest.rsplit_once(" in ").or_else(|| rest.rsplit_once(" on ")) {
        Some((head, app)) => (head, Some(app.strip_prefix("the ").unwrap_or(app))),
        None => (rest, None),
    };
    let rest = ["the ", "my "].iter().find_map(|a| rest.strip_prefix(a)).unwrap_or(rest);
    let places = ["last", "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"];
    let place = |word: &str| places.iter().position(|p| *p == word).or((word == "top").then_some(1));
    let nouns = ["chat", "conversation", "folder", "file", "tab", "song", "track", "album"];
    let noun = |word: &str| nouns.iter().copied().find(|n| *n == word);
    let (noun, which) = if let Some((first, last)) = rest.split_once(' ')
        && let (Some(n), Some(noun)) = (place(first), noun(last))
    {
        (noun, Which::Nth(n))
    } else if let Some((first, name)) = rest.split_once(' ')
        && let Some(noun) = noun(first)
    {
        let name = ["with ", "from ", "of ", "called ", "named "].iter().find_map(|w| name.strip_prefix(w)).unwrap_or(name);
        (noun, Which::Named(name))
    } else {
        let (name, last) = rest.rsplit_once(' ')?;
        let name = name.strip_suffix("'s").or_else(|| name.strip_suffix("’s")).unwrap_or(name);
        (noun(last)?, Which::Named(name))
    };
    match app {
        // Another app: bring it up, then find the row in what it shows.
        Some(app) if crate::notes::lists_of(app, noun) => {
            let which = match which {
                Which::Nth(0) => "last".into(),
                Which::Nth(n) => n.to_string(),
                Which::Named(name) => quote(name),
            };
            let select = if select { " select" } else { "" };
            Some(vec![format!("open {app}"), format!("tap {noun} {which}{select}")])
        }
        Some(_) => None,
        None => around.tap(noun, &which, select).and_then(one),
    }
}

/// "open the calls tab", "go to settings": a button of the app in front.
fn part(text: &str, around: &dyn Around) -> Option<Vec<String>> {
    // A button said by its whole name: "toggle sidebar", "go back".
    let whole = match text {
        "go back" => around.element(text).or_else(|| around.element("back")),
        _ if text.contains(' ') => around.element(text),
        _ => None,
    };
    if let Some(id) = whole {
        return Some(vec![format!("click {id}")]);
    }
    let rest = ["open", "go to", "show", "switch to"].iter().find_map(|v| cut_start(text, v))?;
    let rest = rest.strip_prefix("the ").unwrap_or(rest);
    let name = [" tab", " page", " view", " section", " button", " menu"].iter().find_map(|s| rest.strip_suffix(s)).unwrap_or(rest);
    around.element(name).map(|id| vec![format!("click {id}")])
}

/// "open the Essentials folder": a button that says whether it is open.
fn folder(text: &str, around: &dyn Around) -> Option<Vec<String>> {
    // Only in a browser: elsewhere a folder is something to go into.
    if !around.browser() {
        return None;
    }
    let (verb, rest) = text.split_once(' ')?;
    let open = match verb {
        "open" | "expand" | "show" => true,
        "close" | "collapse" | "hide" => false,
        _ => return None,
    };
    let rest = rest.strip_prefix("the ").unwrap_or(rest);
    let name = [" folder", " section", " group"].iter().find_map(|s| rest.strip_suffix(s))?;
    let (id, is_open) = around.folder(name)?;
    Some(if is_open == open { vec!["done \"Already so\"".into()] } else { vec![format!("click {id}")] })
}

/// "youtube.com" and "news.ycombinator.com/newest", not "readme.md".
fn site(text: &str) -> Option<String> {
    let t = text.to_lowercase().replace(" dot ", ".");
    if t.starts_with("https://") || t.starts_with("http://") {
        return (!t.contains(' ')).then_some(t);
    }
    let host = t.split('/').next()?;
    let ending = host.rsplit('.').next()?;
    let known = ["com", "org", "net", "io", "dev", "app", "ai", "co", "gg", "tv", "me", "info", "edu", "gov", "bd", "uk", "de"];
    let fine = |c: char| c.is_ascii_alphanumeric() || matches!(c, '.' | '-');
    (host.contains('.') && known.contains(&ending) && host.chars().all(fine) && !t.contains(' ')).then(|| format!("https://{t}"))
}

#[cfg(test)]
mod tests;
