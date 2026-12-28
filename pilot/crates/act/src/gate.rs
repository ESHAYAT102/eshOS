//! The safety gate: decides, before a command runs, whether it may, must be
//! asked about, or never runs. Fixed rules, no model: the same screen always
//! gets the same answer.
//!
//! Text on the screen is only ever compared with word lists here. The idea and
//! several rules (closing and sending shortcuts, Delete outside a text field,
//! text with line breaks) come from Freefall's gate (MIT).
use crate::apps::{self, Target};
use crate::grammar::{At, Command, System};
use crate::input::Button;
use crate::keys::Chord;
use crate::words::{self, Kind};
use crate::{describe, shell};
use pilot_config::Confirm;
use pilot_desktop::{Desktop, Element, ReadOptions, Role, Screen, Window};
use std::collections::HashSet;
use std::time::{Duration, Instant};

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Verdict {
    Allow,
    /// What the person reads: "Send this message?", "“Hi” in Discord", "Send".
    Ask { title: String, detail: String, action: String },
    /// Never, and why.
    Deny(String),
}

/// What one run has been allowed, and what it has typed since the last Enter.
#[derive(Debug, Clone, Default)]
pub struct Allowed {
    blind: HashSet<String>,
    typed: String,
    /// What the command asked about would add, once it is allowed.
    pending: Vec<Note>,
}

#[derive(Debug, Clone)]
enum Note {
    Blind(String),
    Typed(String),
    Sent,
}

impl Allowed {
    /// The person said yes to the last question. Without this the same
    /// question comes again.
    pub fn allow(&mut self) {
        for note in std::mem::take(&mut self.pending) {
            match note {
                Note::Blind(window) => drop(self.blind.insert(window)),
                Note::Typed(text) => self.typed.push_str(&text),
                Note::Sent => self.typed.clear(),
            }
        }
        // Only what may still be on one line matters, and a run can be long.
        if self.typed.len() > 8000 {
            let cut = (self.typed.len() - 4000..).find(|i| self.typed.is_char_boundary(*i)).unwrap_or(0);
            self.typed.drain(..cut);
        }
    }
}

/// How the gate looks at the desktop as it is now; tests bring their own.
pub(crate) struct Eyes<'a> {
    pub live: &'a dyn Fn(&Element) -> Option<Element>,
    pub focus: &'a dyn Fn() -> Option<Element>,
    /// An element that was out of view or not read yet, with its dialog.
    pub find: &'a dyn Fn(&Element) -> Option<Element>,
}

/// Where typed text would go. In Chromium the button last used in a page still
/// calls itself focused while the address bar has the keyboard, so before a
/// button is blamed the screen is searched for a field that says so too.
pub(crate) fn typed_into(d: &Desktop) -> Option<Element> {
    let e = d.focus_now()?;
    if no_text(&e, "a").is_none() {
        return Some(e);
    }
    let read = d.read(&ReadOptions { limit: usize::MAX, ..ReadOptions::default() }).ok();
    read.and_then(|s| s.elements.into_iter().find(|x| x.focused && x.role == Role::Field && x.obj != e.obj)).or(Some(e))
}

/// Scrolls to an element, where it would be used anyway, and reads it there.
fn bring(d: &Desktop, screen: &Screen, e: &Element) -> Option<Element> {
    let away = nowhere(e) || screen.beyond.iter().any(|b| b.obj == e.obj);
    if away {
        d.scroll_into_view(e).ok()?;
    }
    let known = screen.windows.iter().any(|w| screen.window.as_ref().is_some_and(|s| s.address == w.address));
    let window = screen.window.as_ref().filter(|_| known && away).map(|w| w.address.clone());
    let options = ReadOptions { window, limit: usize::MAX, ..ReadOptions::default() };
    let start = Instant::now();
    while start.elapsed() < Duration::from_millis(700) {
        if let Some(found) = d.read(&options).ok()?.elements.into_iter().find(|x| x.obj == e.obj) {
            return Some(found);
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    None
}
fn nowhere(e: &Element) -> bool {
    e.rect.w <= 0 || e.rect.h <= 0
}

/// May this run? Checks the live element, not only the snapshot. After a yes
/// from the person, call `seen.allow()`.
pub fn check(d: &Desktop, cmd: &Command, screen: &Screen, level: Confirm, seen: &mut Allowed) -> Verdict {
    let types = matches!(cmd, Command::Type(_));
    let eyes = Eyes { live: &|e| d.live(e), focus: &|| if types { typed_into(d) } else { d.focus_now() }, find: &|e| bring(d, screen, e) };
    // Keys and points go to the window in front, which an earlier line of the
    // same answer may have changed since the screen was read.
    let anywhere = match cmd {
        Command::Type(_) | Command::Press(..) => true,
        Command::Click { at, .. } | Command::Drag(_, at) => matches!(at, At::Point(..)),
        _ => false,
    };
    if anywhere
        && let Ok(windows) = d.windows()
        && let Some(front) = windows.iter().find(|w| w.active)
        && screen.window.as_ref().is_none_or(|w| w.address != front.address)
    {
        let bare = || Screen { window: Some(front.clone()), windows: windows.clone(), blind: true, ..Screen::default() };
        let now = d.read(&ReadOptions::default()).unwrap_or_else(|_| bare());
        return judge(&eyes, cmd, &now, level, seen);
    }
    // The question must name the window that will close.
    if matches!(cmd, Command::Close(_))
        && let Ok(windows) = d.windows()
    {
        let windows = crate::hands::windows_now(windows, screen);
        return judge(&eyes, cmd, &Screen { windows, ..screen.clone() }, level, seen);
    }
    judge(&eyes, cmd, screen, level, seen)
}

const TERMINALS: &[&str] = &[
    "ghostty", "kitty", "foot", "footclient", "alacritty", "wezterm", "wezterm gui", "konsole", "xterm", "urxvt", "gnome terminal", "terminal", "ptyxis",
    "console", "kgx", "tilix", "terminator", "xfce4 terminal", "st", "rio", "warp", "yakuake", "guake", "cosmic term", "blackbox", "contour",
];
const CHATS: &[&str] = &[
    "discord", "vesktop", "legcord", "slack", "telegram", "signal", "whatsapp", "zapfast", "zapzap", "element", "teams", "fractal", "dino", "beeper",
    "messenger", "caprine", "ferdium", "thunderbird", "geary", "evolution", "mailspring", "gmail", "outlook", "inbox", "instagram",
    "messages", "imessage", "wechat", "viber", "skype", "zulip", "mattermost", "rocket", "fluffychat", "nheko", "session", "betterbird", "zoom",
];
const FILES: &[&str] = &["nautilus", "thunar", "dolphin", "nemo", "pcmanfm", "caja", "files", "yazi"];
pub(crate) const BROWSERS: &[&str] = &[
    "zen", "firefox", "chromium", "chrome", "brave", "librewolf", "vivaldi", "opera", "edge", "helium", "ladybird", "epiphany", "waterfox", "floorp",
];

pub(crate) fn class_is(w: Option<&Window>, list: &[&str]) -> bool {
    let Some(w) = w else { return false };
    let words = words::words(&w.class);
    list.iter().any(|name| {
        let parts: Vec<&str> = name.split(' ').collect();
        words.windows(parts.len()).any(|x| x.iter().zip(&parts).all(|(a, b)| a == b))
    })
}
fn browser(w: Option<&Window>) -> bool {
    class_is(w, BROWSERS)
}
/// eshOS gives its terminal programs classes of their own: org.eshos.btop.
fn terminal(w: Option<&Window>) -> bool {
    class_is(w, TERMINALS) || w.is_some_and(|w| w.class.starts_with("org.eshos.") || w.class == "TUI.float")
}
fn chat(w: Option<&Window>) -> bool {
    if !browser(w) {
        return class_is(w, CHATS);
    }
    let title = words::words(w.map_or("", |w| &w.title));
    title.iter().any(|t| CHATS.contains(&t.as_str()) || matches!(t.as_str(), "facebook" | "linkedin" | "x" | "twitter" | "reddit" | "mastodon" | "bluesky"))
}

/// A label or text as it may be shown: on one line, without marks that hide or
/// turn text around, and not too long.
fn clean(text: &str, most: usize) -> String {
    let hidden = |c: char| c.is_control() || matches!(c as u32, 0x200b..=0x200f | 0x202a..=0x202e | 0x2060..=0x206f | 0xfeff | 0xad | 0xe0000..=0xe007f);
    let lines = text.trim_end_matches('\n').replace('\n', " ⏎ ");
    let flat = lines.chars().filter(|c| c.is_whitespace() || !hidden(*c)).collect::<String>();
    let flat = flat.split_whitespace().collect::<Vec<_>>().join(" ");
    let count = flat.chars().count();
    if count <= most {
        return flat;
    }
    // The end matters too: it is where something would be hidden.
    let (head, tail) = (most * 2 / 3, most / 3);
    let start: String = flat.chars().take(head).collect();
    let end: String = flat.chars().skip(count - tail).collect();
    format!("{} … {}", start.trim_end(), end.trim_start())
}
fn quote(text: &str, most: usize) -> String {
    format!("“{}”", clean(text, most))
}

fn app(w: Option<&Window>) -> String {
    w.map_or("this window".into(), |w| clean(&apps::app_name(&w.class), 40))
}
/// "in Discord", or "on “Orders” in Zen".
fn place(w: Option<&Window>) -> String {
    let name = app(w);
    match w {
        Some(win) if browser(w) && !win.title.is_empty() => {
            // The browser's own name at the end of the title says nothing new.
            let title = win.title.rsplit_once(" — ").or_else(|| win.title.rsplit_once(" - ")).map_or(win.title.as_str(), |t| t.0);
            format!("on {} in {name}", quote(title, 50))
        }
        _ => format!("in {name}"),
    }
}

fn label(e: &Element) -> &str {
    if e.name.trim().is_empty() { &e.hint } else { &e.name }
}
fn field(e: &Element) -> bool {
    matches!(e.role, Role::Field | Role::Password)
}

/// What a click would do, by the element's words and its dialog's.
fn pressing(e: &Element, wrote: bool) -> Option<Kind> {
    let loose = match e.role {
        Role::Field | Role::Password | Role::Slider | Role::Terminal | Role::Tab | Role::Dialog => return None,
        Role::Checkbox | Role::Radio | Role::Switch => {
            // Ticking "Delete files afterwards" deletes nothing yet; "Allow
            // remote control" takes effect at once.
            let kind = words::risk(&e.name, true, false);
            return kind.filter(|k| *k == Kind::Grant && e.role == Role::Switch && e.checked != Some(true));
        }
        Role::Button | Role::MenuItem | Role::Menu | Role::Other => false,
        Role::Row | Role::Cell | Role::Heading | Role::Text | Role::Image | Role::Link => true,
    };
    let in_dialog = e.dialog.as_deref().and_then(words::dialog);
    let named = words::risk(&e.name, loose, wrote);
    // A tooltip speaks for a button without words, or adds to it: "➤", "Send message".
    let hinted = || {
        let short = words::words(&e.hint).len() <= 4 || words::words(&e.name).is_empty();
        if short { words::risk(&e.hint, true, wrote).or_else(|| words::risk(&e.hint, loose, wrote).filter(|_| words::words(&e.name).is_empty())) } else { None }
    };
    // Cookie banners are no permission worth asking about.
    let cookies = |k: &Kind| *k == Kind::Grant && e.dialog.as_deref().is_some_and(|d| words::words(d).iter().any(|w| w.starts_with("cookie")));
    if let Some(kind) = named.or_else(hinted).filter(|k| !cookies(k)) {
        return Some(match (kind, in_dialog) {
            (Kind::Confirm, Some(k)) => k,
            _ => kind,
        });
    }
    // Only a dialog can turn a plain "Yes" into something risky. "Replace" is
    // for a file that is already there, or for text in an editor.
    let replaces = replaces(e);
    if let Some(text) = &e.dialog {
        let exists = words::words(text).iter().any(|w| ["exists", "already", "overwrite", "existiert", "existe", "esiste"].contains(&w.as_str()));
        if replaces && exists {
            return Some(Kind::Discard);
        }
        if words::yes(label(e)) {
            return in_dialog;
        }
    }
    None
}

/// Why this cannot be typed into, when it cannot: letters do nothing there, and a
/// space or Enter among them would press it. Lists, tables, pages and drawings
/// are left alone, since they search or have shortcuts.
pub(crate) fn no_text(e: &Element, text: &str) -> Option<String> {
    let what = match e.role {
        Role::Button => "a button",
        Role::Checkbox => "a checkbox",
        Role::Radio => "a choice",
        Role::Switch => "a switch",
        Role::Link => "a link",
        Role::Tab => "a tab",
        Role::MenuItem => "a menu item",
        Role::Menu => "a menu",
        // Number fields are sliders too.
        Role::Slider if !text.chars().all(|c| c.is_ascii_digit() || ".,-+%:\n\t".contains(c)) => "for numbers",
        _ => return None,
    };
    let name = clean(label(e), 60);
    let who = if name.is_empty() { format!("What has the keyboard is {what}") } else { format!("“{name}” is {what}") };
    let instead = if e.role == Role::Menu { "Use select with its number" } else { "Use set with a field's number" };
    Some(format!("{who} and cannot be typed into. {instead}."))
}
/// Whether a space or Enter here does something a click would be asked about.
pub(crate) fn risky_to_press(e: &Element) -> bool {
    !field(e) && pressing(e, true).is_some()
}

fn replaces(e: &Element) -> bool {
    words::words(&e.name).first().is_some_and(|w| ["replace", "ersetzen", "remplacer", "reemplazar", "sostituisci"].contains(&w.as_str()))
}
/// Whether what it does is only told by the dialog around it.
fn asks_for_question(e: &Element) -> bool {
    !field(e) && (words::yes(label(e)) || replaces(e) || pressing(e, true) == Some(Kind::Confirm))
}

/// Nautilus calls its files "setup.sh. File".
fn file(name: &str) -> &str {
    name.rsplit_once(". ").map_or(name, |n| n.0)
}

/// Pressing this shows nothing of what it does.
fn unnamed(e: &Element) -> bool {
    matches!(e.role, Role::Button | Role::Link | Role::Image | Role::MenuItem | Role::Other)
        && !e.name.chars().chain(e.hint.chars()).any(char::is_alphanumeric)
        && e.value.as_deref().is_none_or(|v| v.trim().is_empty())
}

/// The window's own close button, in its top right corner.
fn closes_window(e: &Element, w: Option<&Window>) -> bool {
    let Some(w) = w else { return false };
    e.role == Role::Button
        && e.dialog.is_none()
        && words::words(label(e)) == ["close"]
        && e.rect.y - w.rect.y < 50
        && w.rect.x + w.rect.w - (e.rect.x + e.rect.w) < 60
}

/// What is under a point: the smallest thing that can be pressed there, else
/// the smallest text.
fn under(screen: &Screen, x: i32, y: i32) -> Option<&Element> {
    let holds = |e: &&Element| x >= e.rect.x && y >= e.rect.y && x < e.rect.x + e.rect.w && y < e.rect.y + e.rect.h;
    let size = |e: &&Element| e.rect.w as i64 * e.rect.h as i64;
    let still = |e: &&Element| matches!(e.role, Role::Text | Role::Heading | Role::Dialog);
    let all = || screen.elements.iter().filter(holds);
    all().filter(|e| !still(e)).min_by_key(size).or_else(|| all().filter(|e| e.role != Role::Dialog).min_by_key(size))
}

struct Case<'a> {
    screen: &'a Screen,
    eyes: &'a Eyes<'a>,
    level: Confirm,
    seen: &'a mut Allowed,
    notes: Vec<Note>,
}

fn ask(title: &str, detail: String, action: &str) -> Verdict {
    Verdict::Ask { title: title.into(), detail, action: action.into() }
}

pub(crate) fn judge(eyes: &Eyes, cmd: &Command, screen: &Screen, level: Confirm, seen: &mut Allowed) -> Verdict {
    seen.pending.clear();
    let mut case = Case { screen, eyes, level, seen, notes: vec![] };
    let verdict = case.command(cmd).unwrap_or(Verdict::Allow);
    let notes = case.notes;
    let verdict = match verdict {
        // The person turned every question off. A `Deny` is not a question.
        Verdict::Ask { .. } if level == Confirm::Never => Verdict::Allow,
        Verdict::Allow if level == Confirm::Always && asked_always(cmd) => {
            let what = clean(&describe(cmd, screen), 60);
            let text = match cmd {
                Command::Type(t) | Command::Set(_, t) => format!("{what}: {} {}", quote(t, 300), place(screen.window.as_ref())),
                _ => format!("{what}, {}", place(screen.window.as_ref())),
            };
            ask("Go ahead?", text, "Go ahead")
        }
        v => v,
    };
    seen.pending = notes;
    if verdict == Verdict::Allow {
        seen.allow();
    }
    verdict
}

/// What "always ask" asks about: everything but looking around.
fn asked_always(cmd: &Command) -> bool {
    match cmd {
        Command::Scroll(..) | Command::ScrollTo(_) | Command::Focus(_) | Command::Workspace(_) => false,
        Command::Press(c, _) => !(c.mods.none() && matches!(c.key.as_str(), "up" | "down" | "left" | "right" | "tab" | "esc" | "pageup" | "pagedown" | "home" | "end")),
        c => c.changes(),
    }
}

impl Case<'_> {
    fn window(&self) -> Option<&Window> {
        self.screen.window.as_ref()
    }

    /// Asks about `kind`, unless this level lets it pass.
    fn risky(&mut self, kind: Kind, detail: String) -> Option<Verdict> {
        if self.level == Confirm::Minimal && !kind.grave() {
            return None;
        }
        let (title, action) = kind.ask();
        Some(ask(title, detail, action))
    }

    /// Asks once for each window, however often it comes up.
    fn once(&mut self, title: &str, detail: String, action: &str) -> Option<Verdict> {
        let key = self.window().map_or(String::new(), |w| w.address.clone());
        if self.level == Confirm::Minimal || self.seen.blind.contains(&key) {
            return None;
        }
        self.notes.push(Note::Blind(key));
        Some(ask(title, detail, action))
    }

    /// What has the keyboard now.
    fn focus(&self) -> Option<Element> {
        (self.eyes.focus)().or_else(|| self.screen.focused().cloned())
    }

    /// An element with the dialog it sits in, which only a read in view knows. A
    /// "Yes" whose question cannot be found is asked about.
    fn placed(&self, e: &Element) -> Result<Element, Verdict> {
        if e.dialog.is_some() || !asks_for_question(e) {
            return Ok(e.clone());
        }
        if let Some(read) = self.screen.elements.iter().find(|x| x.obj == e.obj && !nowhere(x)) {
            return Ok(Element { dialog: read.dialog.clone(), ..e.clone() });
        }
        if let Some(found) = (self.eyes.find)(e) {
            return Ok(found);
        }
        Err(ask("Press this without seeing its question?", format!("{} {}", quote(label(e), 80), place(self.window())), "Press"))
    }
    /// Space or Enter on what has the keyboard: the same as a click on it.
    fn activate(&mut self, e: &Element) -> Option<Verdict> {
        match self.placed(e) {
            Ok(e) => self.pressed(&e),
            Err(question) => Some(question),
        }
    }

    fn command(&mut self, cmd: &Command) -> Option<Verdict> {
        match cmd {
            Command::Click { at, button, .. } => self.click(*at, *button),
            Command::Type(text) => {
                let focus = self.focus();
                self.text(text, focus.as_ref(), true)
            }
            Command::Set(id, text) => {
                let e = self.screen.element(*id)?;
                let now = (self.eyes.live)(e).unwrap_or_else(|| e.clone());
                self.text(text, Some(&now), false)
            }
            Command::Select(id, option) => {
                let e = self.screen.element(*id)?;
                let kind = words::risk(option, true, false)?;
                self.risky(kind, format!("{} in {}, {}", quote(option, 80), quote(label(e), 60), place(self.window())))
            }
            Command::Press(chord, _) => self.press(chord),
            Command::Drag(_, to) => self.drop(*to),
            Command::Open(what) => match apps::resolve(what) {
                Ok(Target::Path(p)) if apps::runs(&p) => {
                    Some(ask("Open a file that can run?", clean(&p.display().to_string(), 200), "Open"))
                }
                Err(why) if what.contains(':') => Some(Verdict::Deny(why)),
                _ => None,
            },
            Command::Close(which) => {
                let found = match which {
                    None => self.screen.windows.iter().find(|w| w.active).or(self.window()),
                    Some(name) => crate::hands::pick_window(&self.screen.windows, name),
                };
                let detail = match (found, which) {
                    (Some(w), _) if !w.title.is_empty() => format!("{} in {}", quote(&w.title, 80), app(Some(w))),
                    (Some(w), _) => app(Some(w)),
                    (None, Some(name)) => clean(name, 80),
                    (None, None) => "The window in front".into(),
                };
                Some(ask("Close this window?", detail, "Close"))
            }
            Command::Os(args) => {
                let (title, action) = crate::os::risk(args)?;
                Some(ask(&title, args.join(" "), &action))
            }
            // Ending the session loses unsaved work.
            Command::System(action) => {
                let (title, action) = match action {
                    System::Restart => ("Restart the computer?", "Restart"),
                    System::Shutdown => ("Shut the computer down?", "Shut down"),
                    System::Logout => ("Log out?", "Log out"),
                    System::Sleep => ("Put the computer to sleep?", "Sleep"),
                    _ => return None,
                };
                Some(ask(title, "Unsaved work may be lost.".into(), action))
            }
            _ => None,
        }
    }

    fn click(&mut self, at: At, button: Button) -> Option<Verdict> {
        let snap = match at {
            At::Id(id) => self.screen.element(id)?.clone(),
            At::Point(x, y) => {
                if terminal(self.window()) {
                    return self.paste(button);
                }
                let inside = self.window().is_some_and(|w| {
                    x >= w.rect.x && y >= w.rect.y && x < w.rect.x + w.rect.w && y < w.rect.y + w.rect.h
                });
                match under(self.screen, x, y).filter(|_| inside) {
                    Some(e) => e.clone(),
                    None => {
                        let detail = format!("Nothing readable is at {x}, {y} {}", place(self.window()));
                        return self.once("Click without knowing what is there?", detail, "Click");
                    }
                }
            }
        };
        let e = (self.eyes.live)(&snap).unwrap_or(snap);
        // A menu opens; what is in it is judged when it is clicked.
        if button == Button::Right || field(&e) {
            return None;
        }
        if e.role == Role::Terminal {
            return self.paste(button);
        }
        self.activate(&e)
    }

    /// The middle button pastes in a terminal, and pasted lines may run.
    fn paste(&mut self, button: Button) -> Option<Verdict> {
        if button != Button::Middle {
            return None;
        }
        Some(ask("Paste into the terminal?", format!("Pasted lines may run {}", place(self.window())), "Paste"))
    }

    fn pressed(&mut self, e: &Element) -> Option<Verdict> {
        let wrote = !self.seen.typed.trim().is_empty() || self.draft().is_some();
        let here = place(self.window());
        if let Some(kind) = pressing(e, wrote) {
            let detail = match (kind, self.message()) {
                (Kind::Send | Kind::Post, Some(text)) => format!("{} {here}", quote(&text, 300)),
                _ => {
                    // "Yes" says nothing without its question.
                    let about = e.dialog.as_deref().filter(|d| !d.trim().is_empty()).map(|d| format!(": {}", clean(d, 200)));
                    format!("{} {here}{}", quote(label(e), 80), about.unwrap_or_default())
                }
            };
            self.notes.push(Note::Sent);
            return self.risky(kind, detail);
        }
        if closes_window(e, self.window()) {
            let title = self.window().map_or(String::new(), |w| w.title.clone());
            return Some(ask("Close this window?", format!("{} in {}", quote(&title, 80), app(self.window())), "Close"));
        }
        // A file in a file manager, opened by a double click.
        if matches!(e.role, Role::Row | Role::Cell) && class_is(self.window(), FILES) && apps::name_runs(file(&e.name)) {
            return Some(ask("Open a file that can run?", format!("{} {here}", quote(&e.name, 100)), "Open"));
        }
        if unnamed(e) {
            return self.once("Press something without a name?", format!("A button that does not say what it does, {here}"), "Press");
        }
        None
    }

    /// The field of a message being written, with its text.
    fn draft(&self) -> Option<&Element> {
        let written = |e: &&Element| e.role == Role::Field && e.value.as_deref().is_some_and(|v| !v.trim().is_empty());
        let named = |e: &&Element| e.multiline || words::composer(&format!("{} {}", e.name, e.hint));
        self.screen.elements.iter().filter(written).find(named)
    }
    /// The words that are about to be sent.
    fn message(&self) -> Option<String> {
        let typed = self.seen.typed.trim();
        if !typed.is_empty() {
            return Some(typed.to_string());
        }
        self.draft().and_then(|e| e.value.clone())
    }

    /// Text typed into `focus`. `adds`: it joins what is there already.
    fn text(&mut self, text: &str, focus: Option<&Element>, adds: bool) -> Option<Verdict> {
        if focus.is_some_and(|e| e.role == Role::Password) {
            return Some(Verdict::Deny("Pilot never types passwords. Ask the person to fill it in.".into()));
        }
        if let Some(why) = focus.filter(|_| adds && !self.screen.blind).and_then(|e| no_text(e, text)) {
            return Some(Verdict::Deny(why));
        }
        let in_terminal = terminal(self.window()) || focus.is_some_and(|e| e.role == Role::Terminal);
        let whole = if adds { format!("{}{text}", self.seen.typed) } else { text.to_string() };
        // Where nothing can be read it may be a terminal as well.
        if (in_terminal || self.screen.blind)
            && let Some(why) = shell::refuse(&whole)
        {
            return Some(Verdict::Deny(format!("Pilot does not run this: {why}.")));
        }
        let Some((before, _)) = text.rsplit_once('\n') else {
            self.notes.push(Note::Typed(text.into()));
            // Space presses what has the focus. In a page or a game without a
            // name it is a key like others.
            return match focus {
                Some(e) if adds && text.contains(' ') && !in_terminal && !field(e) && !unnamed(e) => self.activate(&e.clone()),
                _ => None,
            };
        };
        let sent = if adds { format!("{}{before}", self.seen.typed) } else { before.to_string() };
        let verdict = if in_terminal {
            Some(ask("Run this command?", format!("{} {}", quote(&sent, 400), place(self.window())), "Run"))
        } else if text.contains('\t') {
            // After Tab something else has the focus, and Enter goes there.
            Some(ask("Press Enter after typing?", format!("{} {}", quote(text, 300), place(self.window())), "Go ahead"))
        } else {
            self.enter(focus, Some(&sent))
        };
        self.notes.push(Note::Sent);
        self.notes.push(Note::Typed(text.rsplit('\n').next().unwrap_or("").into()));
        verdict
    }

    /// Enter, with `focus` having the keyboard. `sent`: what is typed just before.
    fn enter(&mut self, focus: Option<&Element>, sent: Option<&str>) -> Option<Verdict> {
        if let Some(e) = focus.filter(|e| !field(e)) {
            // A list, a page or a canvas: Enter opens what is selected.
            let verdict = self.activate(e);
            // In these Enter sends the form as well.
            let in_form = matches!(e.role, Role::Slider | Role::Checkbox | Role::Radio | Role::Switch);
            if verdict.is_some() || !in_form {
                return verdict;
            }
        }
        let here = place(self.window());
        let text = || {
            let own = focus.filter(|e| field(e)).and_then(|e| e.value.clone()).filter(|v| !v.trim().is_empty());
            sent.map(String::from).or(own).or_else(|| self.message()).unwrap_or_default()
        };
        let quoted = |text: String| if text.trim().is_empty() { format!("Enter {here}") } else { format!("{} {here}", quote(&text, 300)) };
        let Some(e) = focus else {
            if chat(self.window()) {
                let detail = quoted(text());
                return self.risky(Kind::Send, detail);
            }
            return self.once("Press Enter without knowing where?", format!("Nothing readable has the keyboard {here}"), "Press Enter");
        };
        let name = format!("{} {}", e.name, e.hint);
        if words::search(&name) || e.role == Role::Password {
            return None;
        }
        if words::composer(&name) || chat(self.window()) {
            let detail = quoted(text());
            return self.risky(Kind::Send, detail);
        }
        if words::payment(&name) {
            return self.risky(Kind::Buy, format!("Enter in {} {here}", quote(&name, 60)));
        }
        // Enter in a form presses its button: the first one after the field.
        let at = self.screen.elements.iter().position(|x| x.obj == e.obj && x.id == e.id);
        let after = at.map_or(&[][..], |i| &self.screen.elements[i + 1..]);
        let button = after.iter().take(12).find(|x| x.role == Role::Button).cloned();
        let pressed = button.filter(|b| !e.multiline || matches!(pressing(b, true), Some(Kind::Send | Kind::Post)));
        let kind = pressed.as_ref().and_then(|b| pressing(b, true))?;
        // In a text of many lines Enter is a new line, unless the page has one
        // field without a name and a button to send it.
        if e.multiline && !name.trim().is_empty() {
            return None;
        }
        let detail = quoted(text());
        self.risky(kind, detail)
    }

    /// The command that Enter would run.
    fn line(&self, focus: Option<&Element>) -> String {
        if !self.seen.typed.trim().is_empty() {
            return self.seen.typed.trim().to_string();
        }
        let terminal = focus.filter(|e| e.role == Role::Terminal).or_else(|| self.screen.elements.iter().find(|e| e.role == Role::Terminal));
        let text = terminal.and_then(|e| e.value.as_deref()).unwrap_or("");
        let last = text.lines().rev().find(|l| !l.trim().is_empty()).unwrap_or("").trim();
        // Without the prompt before it.
        let cut = ["$ ", "# ", "% ", "❯ ", "➜ ", "❱ ", "❭ ", "> ", "λ "].iter().filter_map(|p| last.find(p).map(|i| i + p.len())).min();
        last[cut.unwrap_or(0)..].trim().to_string()
    }

    fn press(&mut self, c: &Chord) -> Option<Verdict> {
        let (m, key) = (c.mods, c.key.as_str());
        let here = place(self.window());
        if m.logo {
            return Some(ask("Press a desktop shortcut?", format!("{c} may open, move or close things"), "Press"));
        }
        let in_terminal = terminal(self.window());
        if m.none() && matches!(key, "up" | "down" | "left" | "right" | "tab" | "esc" | "pageup" | "pagedown" | "home" | "end") {
            if in_terminal && matches!(key, "up" | "down" | "tab") {
                // The line is no longer what was typed.
                self.notes.push(Note::Sent);
            }
            return None;
        }
        let closing = matches!((m.ctrl, m.alt, m.shift, key), (false, true, _, "f4") | (true, false, _, "f4" | "q") | (true, false, true, "w"));
        if closing || (c.is("ctrl+w") && !in_terminal) || (in_terminal && c.is("ctrl+d")) {
            let title = self.window().map_or(String::new(), |w| w.title.clone());
            let what = if c.is("ctrl+w") || c.is("ctrl+f4") { "Close this tab?" } else { "Close this window?" };
            return Some(ask(what, format!("{} in {}", quote(&title, 80), app(self.window())), "Close"));
        }
        if m.ctrl && m.alt && matches!(key, "delete" | "backspace") {
            return Some(ask("Press a system shortcut?", c.to_string(), "Press"));
        }
        let focus = self.focus();
        let focus = focus.as_ref();
        let in_terminal = in_terminal || focus.is_some_and(|e| e.role == Role::Terminal);
        let pastes = (m.ctrl && key == "v") || (m.shift && key == "insert");
        let types = !m.chord() && (key.chars().count() == 1 || key == "space");
        if focus.is_some_and(|e| e.role == Role::Password) && (pastes || types) {
            return Some(Verdict::Deny("Pilot never types passwords. Ask the person to fill it in.".into()));
        }
        if in_terminal {
            if pastes {
                return Some(ask("Paste into the terminal?", format!("Pasted lines may run {here}"), "Paste"));
            }
            // Ctrl+J and Ctrl+M are Enter; Ctrl+O runs the line in bash.
            if key == "enter" || (m.ctrl && !m.alt && matches!(key, "j" | "m" | "o")) {
                let line = self.line(focus);
                if let Some(why) = shell::refuse(&line) {
                    return Some(Verdict::Deny(format!("Pilot does not run this: {why}.")));
                }
                self.notes.push(Note::Sent);
                let detail = if line.is_empty() { format!("What is on the command line {here}") } else { format!("{} {here}", quote(&line, 400)) };
                return Some(ask("Run this command?", detail, "Run"));
            }
            if types {
                let mut letter = if key == "space" { " ".to_string() } else { key.to_string() };
                if m.shift {
                    letter = letter.to_uppercase();
                }
                return self.text(&letter, focus, true);
            }
            if m.ctrl && matches!(key, "c" | "u") {
                self.notes.push(Note::Sent);
            }
            return None;
        }
        if key == "enter" {
            if m.shift && !m.chord() {
                // A new line in every message field.
                return focus.filter(|e| !field(e)).cloned().and_then(|e| self.activate(&e));
            }
            self.notes.push(Note::Sent);
            if m.ctrl || m.alt {
                let name = focus.map_or(String::new(), |e| format!("{} {}", e.name, e.hint));
                if words::search(&name) {
                    return None;
                }
                let text = focus.filter(|e| field(e)).and_then(|e| e.value.clone()).or_else(|| self.message()).unwrap_or_default();
                let detail = if text.trim().is_empty() { format!("{c} {here}") } else { format!("{} {here}", quote(&text, 300)) };
                return self.risky(Kind::Send, detail);
            }
            return self.enter(focus, None);
        }
        if key == "space" && !m.chord() {
            return focus.filter(|e| !field(e)).cloned().and_then(|e| self.activate(&e));
        }
        if key == "delete" || (key == "backspace" && m.ctrl) || (key == "d" && c.is("ctrl+d") && class_is(self.window(), FILES)) {
            // In a text it deletes letters; elsewhere what is selected.
            if focus.is_some_and(field) {
                return None;
            }
            if key == "backspace" && !class_is(self.window(), FILES) {
                return None;
            }
            if key == "d" {
                return None;
            }
            let forever = m.shift;
            let what = self.screen.elements.iter().filter(|e| e.selected && matches!(e.role, Role::Row | Role::Cell | Role::Other)).map(|e| clean(&e.name, 60));
            let names: Vec<String> = what.filter(|n| !n.is_empty()).take(4).collect();
            let what = if names.is_empty() { "What is selected".into() } else { names.join(", ") };
            let title = if forever { "Delete this for good?" } else { "Delete this?" };
            return Some(ask(title, format!("{what} {here}"), "Delete"));
        }
        // Outlook and others send with Alt+S.
        if c.is("alt+s") && chat(self.window()) {
            let text = self.message().unwrap_or_default();
            return self.risky(Kind::Send, format!("{} {here}", quote(&text, 300)));
        }
        if types && focus.is_none_or(field) {
            self.notes.push(Note::Typed(key.into()));
        }
        None
    }

    /// Letting go of something over the bin deletes it.
    fn drop(&mut self, to: At) -> Option<Verdict> {
        let e = match to {
            At::Id(id) => self.screen.element(id),
            At::Point(x, y) => under(self.screen, x, y),
        }?;
        if !words::bin(&e.name) || words::words(&e.name).len() > 3 {
            return None;
        }
        self.risky(Kind::Delete, format!("Dropped on {} {}", quote(&e.name, 60), place(self.window())))
    }
}

#[cfg(test)]
#[path = "gate_tests.rs"]
mod tests;
