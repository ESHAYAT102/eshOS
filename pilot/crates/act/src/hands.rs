//! Runs commands on the desktop.
use crate::apps::{self, App, Target};
use crate::grammar::{Shape, System, At, Command, Level, Media};
use crate::gate::{BROWSERS, class_is, no_text, risky_to_press, typed_into};
use crate::input::{Button, Dir, Input};
use crate::keys::{Chord, parse_chord};
use crate::{nap, words};
use pilot_desktop::{Cancel, Desktop, Element, ReadOptions, Rect, Role, Screen, Window};
use std::process::{Command as Process, Stdio};
use std::time::{Duration, Instant};

const READ_AGAIN: &str = "read the screen again";

/// The virtual keyboard and pointer.
pub struct Hands {
    input: Input,
}

impl Hands {
    pub fn connect() -> Result<Hands, String> {
        Ok(Hands { input: Input::connect()? })
    }

    /// Lets go of every held key and button.
    pub fn release_all(&self) {
        self.input.release_all();
    }

    /// Runs one command and says what it did. The gate is not asked here.
    pub fn run(&self, d: &Desktop, cmd: &Command, screen: &Screen, cancel: &Cancel) -> Result<String, String> {
        if cancel.stopped() {
            return Err("stopped".into());
        }
        let at = Act { input: &self.input, d, screen, cancel };
        let result = at.run(cmd);
        if result.is_err() {
            self.release_all();
        }
        result
    }
}

/// The windows open now, called as they were when the screen was read: "w2" goes
/// to another window as soon as the focus moves.
pub(crate) fn windows_now(mut now: Vec<Window>, read: &Screen) -> Vec<Window> {
    for w in &mut now {
        w.id = read.windows.iter().find(|r| r.address == w.address).map_or(String::new(), |r| r.id.clone());
    }
    now
}

/// "w2", an address, an app, or part of a class or title.
pub(crate) fn pick_window<'a>(windows: &'a [Window], name: &str) -> Option<&'a Window> {
    let low = name.trim().to_lowercase();
    if low.is_empty() {
        return None;
    }
    let by = |test: &dyn Fn(&Window) -> bool| windows.iter().find(|w| test(w));
    by(&|w| w.id == low || w.address == low)
        .or_else(|| by(&|w| w.class.to_lowercase() == low))
        .or_else(|| apps::find_app(name).and_then(|a| windows.iter().find(|w| a.owns(w))))
        .or_else(|| by(&|w| w.class.to_lowercase().contains(&low)))
        .or_else(|| by(&|w| w.title.to_lowercase().contains(&low)))
}

fn quoted(text: &str) -> String {
    let flat = text.split_whitespace().collect::<Vec<_>>().join(" ");
    let short: String = flat.chars().take(60).collect();
    if short.len() < flat.len() { format!("“{short}…”") } else { format!("“{short}”") }
}

/// What to call an element in a sentence.
pub(crate) fn called(e: &Element) -> String {
    let name = if e.name.trim().is_empty() { &e.hint } else { &e.name };
    let flat = name.split_whitespace().collect::<Vec<_>>().join(" ");
    if flat.is_empty() {
        let what = match e.role {
            Role::Button => "a button",
            Role::Field => "a field",
            Role::Password => "the password field",
            Role::Checkbox => "a checkbox",
            Role::Link => "a link",
            Role::Image => "a picture",
            Role::Terminal => "the terminal",
            _ => "it",
        };
        return what.into();
    }
    let short: String = flat.chars().take(50).collect();
    if short.len() < flat.len() { format!("{}…", short.trim_end()) } else { short }
}

/// The same words, whatever happened to a counter in them.
fn same_name(a: &str, b: &str) -> bool {
    let words = |s: &str| words::words(s).into_iter().filter(|w| !w.chars().all(char::is_numeric)).collect::<Vec<_>>();
    a == b || words(a) == words(b)
}

fn inside(r: Rect, x: i32, y: i32) -> bool {
    x >= r.x && y >= r.y && x < r.x + r.w && y < r.y + r.h
}
fn middle(r: Rect) -> (i32, i32) {
    (r.x + r.w / 2, r.y + r.h / 2)
}

/// Text as a field may hand it back: without the spaces at its ends, and with
/// one kind of line break and space.
fn settled(text: &str) -> String {
    text.replace("\r\n", "\n").replace('\u{a0}', " ").replace(['\u{200b}', '\u{fffc}'], "").trim().to_string()
}

fn in_path(program: &str) -> bool {
    use std::os::unix::fs::PermissionsExt;
    let runs = |p: std::path::PathBuf| p.metadata().is_ok_and(|m| m.is_file() && m.permissions().mode() & 0o111 != 0);
    std::env::split_paths(&std::env::var_os("PATH").unwrap_or_default()).any(|dir| runs(dir.join(program)))
}

/// Whether the session runs under uwsm, which eshOS starts every app through.
fn uwsm() -> bool {
    let run = std::env::var_os("XDG_RUNTIME_DIR").map(std::path::PathBuf::from).unwrap_or_default();
    run.join("systemd/private").exists() && in_path("uwsm-app")
}

fn shell_word(word: &str) -> String {
    if !word.is_empty() && word.chars().all(|c| c.is_ascii_alphanumeric() || "-_./=:,+@%".contains(c)) {
        word.into()
    } else {
        format!("'{}'", word.replace('\'', "'\\''"))
    }
}

fn lua(text: &str) -> String {
    format!("\"{}\"", text.replace('\\', "\\\\").replace('"', "\\\"").replace('\n', "\\n"))
}

/// Chromium and what is built on it: Electron apps keep the same file.
fn chromium(w: &Window) -> bool {
    let Ok(exe) = std::fs::read_link(format!("/proc/{}/exe", w.pid)) else { return false };
    exe.parent().is_some_and(|dir| dir.join("chrome_100_percent.pak").exists())
}

/// Whether it was started to work with an input method: keys take a detour then,
/// and it pastes later.
fn input_method(w: &Window) -> bool {
    let line = std::fs::read(format!("/proc/{}/cmdline", w.pid)).unwrap_or_default();
    line.split(|b| *b == 0).any(|word| word == b"--enable-wayland-ime")
}

struct Act<'a> {
    input: &'a Input,
    d: &'a Desktop,
    screen: &'a Screen,
    cancel: &'a Cancel,
}

impl Act<'_> {
    fn run(&self, cmd: &Command) -> Result<String, String> {
        match cmd {
            Command::Click { at: At::Id(id), button, double, mouse } => self.click(*id, *button, *double, *mouse),
            Command::Click { at: At::Point(x, y), button, double, .. } => {
                self.go(*x, *y)?;
                self.input.click(*button, 1 + *double as u32)?;
                Ok(format!("Clicked at {x}, {y}"))
            }
            Command::Hover(at) => {
                self.front_for(*at)?;
                let (x, y, name) = self.place(*at)?;
                self.go(x, y)?;
                Ok(format!("Pointing at {name}"))
            }
            Command::Type(text) => self.write(text),
            Command::Set(id, text) => self.set(*id, text),
            Command::Select(id, option) => self.select(*id, option),
            Command::Press(chord, times) => self.press(chord, *times),
            Command::Scroll(dir, count, over) => self.scroll(*dir, *count, *over),
            Command::ScrollTo(id) => {
                let e = self.element(*id)?;
                self.d.scroll_into_view(&e)?;
                Ok(format!("Scrolled to {}", called(&e)))
            }
            Command::Drag(from, to) => self.drag(*from, *to),
            Command::Open(what) => self.open(what),
            Command::Focus(name) => {
                let windows = self.windows()?;
                let w = pick_window(&windows, name).ok_or_else(|| format!("there is no window \"{name}\", try: open {name}"))?;
                self.reveal(w)
            }
            Command::New(what) => self.another(what),
            Command::Bring(what) => self.bring(what),
            Command::Window(shape, name) => self.shape(*shape, name.as_deref()),
            Command::Scratchpad(show) => self.scratchpad(*show),
            Command::System(action) => self.system(*action),
            Command::Os(args) => {
                let launch = |line: &[String]| self.launch(line);
                crate::os::Run { launch: &launch, cancel: self.cancel }.run(args)
            }
            Command::Workspace(which) => {
                let to = match which.as_str() {
                    "next" => "m+1",
                    "previous" => "m-1",
                    n => n,
                };
                let (_, special) = self.shown_workspaces()?;
                if !special.is_empty() {
                    self.dispatch(&format!("hl.dsp.workspace.toggle_special({})", lua(special.trim_start_matches("special:"))))?;
                }
                self.dispatch(&match which.parse::<u32>() {
                    Ok(n) => numbered(n),
                    Err(_) => format!("hl.dsp.focus({{ workspace = {} }})", lua(to)),
                })?;
                Ok(match which.parse::<u32>() {
                    Ok(n) => format!("On workspace {n}"),
                    Err(_) if which == "empty" => "On an empty workspace".into(),
                    Err(_) => format!("On the {which} workspace"),
                })
            }
            Command::Move(name, to) => {
                let windows = self.windows()?;
                let w = self.window(&windows, name.as_deref())?;
                let place = match to.parse::<u32>() {
                    Ok(n) => format!("workspace {n}"),
                    Err(_) if to == "special:scratchpad" => "the scratchpad".into(),
                    Err(_) if to == "screen" => "the other screen".into(),
                    Err(_) => format!("the {to} workspace"),
                };
                let dest = match to.as_str() {
                    "screen" => format!("monitor = {}", lua(&self.other_screen(&w.address)?)),
                    "next" => "workspace = \"+1\"".into(),
                    "previous" => "workspace = \"-1\"".into(),
                    n => match n.parse::<u32>() {
                        Ok(n) => format!("workspace = tostring({})", workspace_id(n)),
                        Err(_) => format!("workspace = {}", lua(n)),
                    },
                };
                self.dispatch(&format!("hl.dsp.window.move({{ {dest}, follow = false, window = {} }})", lua(&format!("address:{}", w.address))))?;
                Ok(format!("Moved {} to {place}", apps::app_name(&w.class)))
            }
            Command::Close(name) => self.close(name.as_deref()),
            Command::Wait(time) => {
                nap(*time, self.cancel)?;
                Ok("Waited".into())
            }
            Command::WaitText(text, time) => self.wait(text, *time),
            Command::Volume(level) => self.volume(*level),
            Command::Mute(on) => self.mute(*on),
            Command::Brightness(level) => {
                let step = match level {
                    Level::To(v) => format!("{}%", (*v).max(1)),
                    Level::By(v) if *v >= 0 => format!("+{v}%"),
                    Level::By(v) => format!("{}%-", -v),
                };
                self.tool("eshos-brightness-display", &[&step]).map_err(|_| "the brightness of this screen cannot be changed")?;
                Ok("Changed the brightness".into())
            }
            Command::Media(what) => {
                let (word, said) = match what {
                    Media::Toggle => ("play-pause", "Played or paused"),
                    Media::Play => ("play", "Playing"),
                    Media::Pause => ("pause", "Paused"),
                    Media::Stop => ("stop", "Stopped the music"),
                    Media::Next => ("next", "Skipped to the next one"),
                    Media::Previous => ("previous", "Went back to the previous one"),
                };
                self.tool("playerctl", &[word]).map_err(|_| "nothing is playing")?;
                Ok(said.into())
            }
            Command::Look | Command::Mark(_) | Command::Say(_) | Command::Ask(_) | Command::Done(_) => Err(format!("{} is not for the desktop", cmd.verb())),
        }
    }

    // ---- finding things

    /// The element as it is now, if it is still the one that was read.
    fn element(&self, id: u32) -> Result<Element, String> {
        let was = self.screen.element(id).ok_or_else(|| format!("there is no element {id}, {READ_AGAIN}"))?;
        let now = self.d.live(was).ok_or_else(|| format!("{} is gone, {READ_AGAIN}", called(was)))?;
        let text = matches!(now.role, Role::Field | Role::Password | Role::Terminal);
        if now.role != was.role || (!text && !same_name(&now.name, &was.name)) {
            return Err(format!("{} is now {}, {READ_AGAIN}", called(was), called(&now)));
        }
        Ok(now)
    }

    /// Whether it was out of view when the screen was read.
    fn away(&self, id: u32) -> bool {
        self.screen.element(id).is_some_and(|e| e.rect.w <= 0 || e.rect.h <= 0)
    }

    fn place(&self, at: At) -> Result<(i32, i32, String), String> {
        match at {
            At::Point(x, y) => Ok((x, y, format!("{x}, {y}"))),
            At::Id(id) => {
                let e = self.element(id)?;
                let (x, y) = self.reach(&e)?;
                Ok((x, y, called(&e)))
            }
        }
    }

    /// Brings an element into view and says where to point. Only a read of the
    /// window knows what is in view: something scrolled away still has a place,
    /// under a toolbar or over the edge of its list.
    fn reach(&self, e: &Element) -> Result<(i32, i32), String> {
        let window = self.screen.window.as_ref().map(|w| w.address.clone());
        let options = ReadOptions { window, limit: usize::MAX, ..ReadOptions::default() };
        let mut scrolled = false;
        let mut last = Some(e.rect);
        let start = Instant::now();
        let mut still = start;
        loop {
            let seen = self.d.read(&options)?.elements.into_iter().find(|x| x.obj == e.obj).map(|x| x.rect);
            match seen.filter(|r| r.w > 0 && r.h > 0) {
                // Pages scroll smoothly, and tell where things are only now and then.
                Some(r) if last == Some(r) && (!scrolled || still.elapsed() > Duration::from_millis(150)) => return Ok(middle(r)),
                Some(r) if last == Some(r) => {}
                None if !scrolled => {
                    self.d.scroll_into_view(e).map_err(|_| format!("{} is out of view, scroll to it first", called(e)))?;
                    scrolled = true;
                }
                r => (last, still) = (r, Instant::now()),
            }
            if start.elapsed() > Duration::from_millis(1500) {
                return Err(format!("{} is out of view, scroll to it first", called(e)));
            }
            nap(Duration::from_millis(8), self.cancel)?;
        }
    }

    fn windows(&self) -> Result<Vec<Window>, String> {
        Ok(windows_now(self.d.windows()?, self.screen))
    }

    fn window<'w>(&self, windows: &'w [Window], name: Option<&str>) -> Result<&'w Window, String> {
        match name {
            Some(n) => pick_window(windows, n).ok_or_else(|| format!("there is no window \"{n}\"")),
            None => windows.iter().find(|w| w.active).ok_or_else(|| "no window is active".into()),
        }
    }

    // ---- windows

    /// The workspace on the focused screen, and the special one over it, if any.
    fn shown_workspaces(&self) -> Result<(String, String), String> {
        let monitors: serde_json::Value = serde_json::from_str(&self.d.hypr("j/monitors")?).map_err(|e| e.to_string())?;
        let m = monitors
            .as_array()
            .and_then(|a| a.iter().find(|m| m["focused"] == true).or(a.first()))
            .ok_or("there is no screen")?;
        let name = |k: &str| m[k]["name"].as_str().unwrap_or("").to_string();
        Ok((name("activeWorkspace"), name("specialWorkspace")))
    }

    /// Puts a window in front of the person, wherever it is, and makes sure of
    /// it before saying so.
    fn reveal(&self, w: &Window) -> Result<String, String> {
        let app = apps::app_name(&w.class);
        let target = format!("address:{}", w.address);
        let front = |act: &Self| -> Result<bool, String> {
            let now: serde_json::Value = serde_json::from_str(&act.d.hypr("j/activewindow")?).unwrap_or_default();
            let (workspace, special) = act.shown_workspaces()?;
            let on = now["workspace"]["name"].as_str().unwrap_or("");
            Ok(now["address"] == w.address.as_str() && if on.starts_with("special") { on == special } else { on == workspace && special.is_empty() })
        };
        if front(self)? {
            return Ok(format!("{app} is in front"));
        }
        self.dispatch(&format!("hl.dsp.focus({{ window = {} }})", lua(&target)))?;
        let start = Instant::now();
        while start.elapsed() < Duration::from_millis(800) {
            if front(self)? {
                return Ok(format!("Switched to {app}"));
            }
            // A scratchpad over a window on the workspace below hides it.
            let (_, special) = self.shown_workspaces()?;
            if !special.is_empty() && !w.workspace.starts_with("special") {
                self.dispatch(&format!("hl.dsp.workspace.toggle_special({})", lua(special.trim_start_matches("special:"))))?;
                self.dispatch(&format!("hl.dsp.focus({{ window = {} }})", lua(&target)))?;
            }
            nap(Duration::from_millis(15), self.cancel)?;
        }
        Err(format!("could not bring {app} to the front"))
    }

    fn installed(what: &str) -> Result<App, String> {
        match apps::resolve(what)? {
            Target::App(app) => Ok(app),
            _ => Err(format!("{what} is not an app")),
        }
    }

    fn another(&self, what: &str) -> Result<String, String> {
        let app = Self::installed(what)?;
        let known = self.d.windows()?;
        self.launch(&self.app(&app))?;
        match self.d.wait_window(&known, Duration::from_secs(10), self.cancel) {
            Some(w) => {
                self.reveal(&w)?;
                Ok(format!("Opened a new {}", app.name))
            }
            None => Err(format!("{} opened no new window", app.name)),
        }
    }

    fn bring(&self, what: &str) -> Result<String, String> {
        let windows = self.windows()?;
        let (here, _) = self.shown_workspaces()?;
        let app = apps::find_app(what);
        let found = windows
            .iter()
            .find(|w| app.as_ref().is_some_and(|a| a.owns(w)) && w.workspace == here)
            .or_else(|| pick_window(&windows, what));
        let Some(w) = found else { return self.open(what) };
        if w.workspace != here {
            self.dispatch(&format!("hl.dsp.window.move({{ workspace = {}, follow = false, window = {} }})", lua(&here), lua(&format!("address:{}", w.address))))?;
        }
        let moved = Window { workspace: here, ..w.clone() };
        self.reveal(&moved)?;
        Ok(format!("{} is here", apps::app_name(&w.class)))
    }

    fn shape(&self, shape: Shape, name: Option<&str>) -> Result<String, String> {
        let windows = self.windows()?;
        let w = self.window(&windows, name)?;
        let target = lua(&format!("address:{}", w.address));
        let now = || -> Result<(bool, bool), String> {
            let all: serde_json::Value = serde_json::from_str(&self.d.hypr("j/clients")?).map_err(|e| e.to_string())?;
            let c = all.as_array().and_then(|a| a.iter().find(|c| c["address"] == w.address.as_str())).ok_or("that window was closed")?;
            Ok((c["fullscreen"].as_i64().unwrap_or(0) != 0, c["floating"] == true))
        };
        let (full, floating) = now()?;
        match shape {
            // Said as a state, so saying it twice changes nothing.
            Shape::Fullscreen(want) => {
                let want = want.unwrap_or(!full);
                if want != full {
                    let action = if want { "set" } else { "unset" };
                    self.dispatch(&format!("hl.dsp.window.fullscreen({{ mode = \"fullscreen\", action = \"{action}\", window = {target} }})"))?;
                }
                if now()?.0 != want {
                    return Err("full screen did not change".into());
                }
                Ok(if want { "Full screen".into() } else { "Left full screen".into() })
            }
            Shape::Float(want) => {
                let want = want.unwrap_or(!floating);
                if want != floating {
                    let action = if want { "enable" } else { "disable" };
                    self.dispatch(&format!("hl.dsp.window.float({{ action = \"{action}\", window = {target} }})"))?;
                }
                Ok(if want { "Floating".into() } else { "Tiled".into() })
            }
            Shape::Swap(way) => {
                self.reveal(w)?;
                let letter = match way {
                    Dir::Left => "l",
                    Dir::Right => "r",
                    Dir::Up => "u",
                    Dir::Down => "d",
                };
                self.dispatch(&format!("hl.dsp.window.swap({{ direction = \"{letter}\" }})")).map_err(|_| "there is no window to swap with that way")?;
                Ok("Swapped".into())
            }
            Shape::Resize(bigger) => {
                self.reveal(w)?;
                let by = if bigger { 100 } else { -100 };
                self.dispatch(&format!("hl.dsp.window.resize({{ x = {by}, y = {by}, relative = true }})"))?;
                Ok(if bigger { "Made it bigger".into() } else { "Made it smaller".into() })
            }
        }
    }

    fn scratchpad(&self, show: bool) -> Result<String, String> {
        let (_, special) = self.shown_workspaces()?;
        if (special == "special:scratchpad") != show {
            self.dispatch("hl.dsp.workspace.toggle_special(\"scratchpad\")")?;
        }
        Ok(if show { "Scratchpad shown".into() } else { "Scratchpad hidden".into() })
    }

    /// Shows a view of the island. Asking for one already open would close it,
    /// so then it is asked for again.
    fn show(&self, view: &str) -> Result<(), String> {
        let ask = || self.tool("eshos-shell", &["guilhermerisu.island", "show", view]);
        if ask()? != view && ask()? != view {
            return Err(format!("{view} did not open"));
        }
        Ok(())
    }

    fn system(&self, action: System) -> Result<String, String> {
        let run = |line: &[&str]| self.launch(&line.iter().map(|w| w.to_string()).collect::<Vec<_>>());
        Ok(match action {
            System::Lock => {
                run(&["eshos-system-lock"])?;
                "Locking".into()
            }
            System::Screenshot => {
                run(&["eshos-capture-screenshot"])?;
                "Screenshot".into()
            }
            System::Settings => {
                self.show("settings")?;
                "Opened Settings".into()
            }
            System::Launcher => {
                self.show("apps")?;
                "Opened the launcher".into()
            }
            System::Clipboard => {
                run(&["eshos-shell", "shell", "summon", "eshos.clipboard"])?;
                "Clipboard history".into()
            }
            System::Emoji => {
                run(&["eshos-shell", "shell", "summon", "eshos.emojis"])?;
                "Emoji".into()
            }
            System::Nightlight(on) => {
                let is = self.tool("eshos-toggle-nightlight", &["--status"])?.contains("\"enabled\":true");
                if is != on {
                    self.tool("eshos-toggle-nightlight", &[])?;
                }
                format!("Night light {}", if on { "on" } else { "off" })
            }
            System::DoNotDisturb(on) => {
                let is = self.tool("eshos-shell", &["notifications", "isDnd"])? == "on";
                if is != on {
                    self.tool("eshos-toggle-notification-silencing", &[])?;
                }
                format!("Do not disturb {}", if on { "on" } else { "off" })
            }
            System::Sleep => {
                run(&["systemctl", "suspend"])?;
                "Going to sleep".into()
            }
            System::Restart => {
                run(&["eshos-system", "reboot"])?;
                "Restarting".into()
            }
            System::Shutdown => {
                run(&["eshos-system", "shutdown"])?;
                "Shutting down".into()
            }
            System::Logout => {
                run(&["eshos-system", "logout"])?;
                "Logging out".into()
            }
        })
    }

    fn dispatch(&self, what: &str) -> Result<(), String> {
        match self.d.hypr(&format!("dispatch {what}"))?.trim() {
            "ok" | "" => Ok(()),
            other => Err(other.lines().next().unwrap_or("Hyprland refused").to_string()),
        }
    }

    fn focus(&self, w: &Window) -> Result<(), String> {
        self.reveal(w).map(drop)
    }

    /// The window an element is in comes to the front, so what is typed next goes
    /// there. Keys and points have no window of their own: they go to the one in
    /// front, which an earlier line may have chosen.
    fn front(&self) -> Result<(), String> {
        let Some(read) = &self.screen.window else { return Ok(()) };
        let windows = self.windows()?;
        let w = windows.iter().find(|w| w.address == read.address).ok_or_else(|| format!("that window was closed, {READ_AGAIN}"))?;
        self.focus(w)
    }

    fn front_for(&self, at: At) -> Result<(), String> {
        if matches!(at, At::Id(_)) { self.front() } else { Ok(()) }
    }

    fn close(&self, name: Option<&str>) -> Result<String, String> {
        let windows = self.windows()?;
        let w = self.window(&windows, name)?;
        self.dispatch(&format!("hl.dsp.window.close({{ window = {} }})", lua(&format!("address:{}", w.address))))?;
        let app = apps::app_name(&w.class);
        let start = Instant::now();
        while start.elapsed() < Duration::from_millis(1500) {
            if self.d.windows()?.iter().all(|x| x.address != w.address) {
                return Ok(format!("Closed {app}"));
            }
            nap(Duration::from_millis(10), self.cancel)?;
        }
        Err(format!("{app} did not close, it may be asking something"))
    }

    /// The screen after the one the window is on. Hyprland's own "+1" counts
    /// from the screen in front, which need not be the window's.
    fn other_screen(&self, address: &str) -> Result<String, String> {
        let ask = |what: &str| -> Result<serde_json::Value, String> {
            serde_json::from_str(&self.d.hypr(what)?).map_err(|e| e.to_string())
        };
        let (monitors, clients) = (ask("j/monitors")?, ask("j/clients")?);
        let monitors = monitors.as_array().filter(|a| a.len() > 1).ok_or("there is only one screen")?;
        let on = clients.as_array().into_iter().flatten().find(|c| c["address"] == address).ok_or("the window is gone")?;
        let at = monitors.iter().position(|m| m["id"] == on["monitor"]).unwrap_or(0);
        Ok(monitors[(at + 1) % monitors.len()]["name"].as_str().unwrap_or("").to_string())
    }

    // ---- the pointer

    fn go(&self, x: i32, y: i32) -> Result<(), String> {
        let text = self.d.hypr("j/monitors")?;
        let monitors: serde_json::Value = serde_json::from_str(&text).map_err(|e| e.to_string())?;
        let rects: Vec<Rect> = monitors.as_array().into_iter().flatten().filter_map(monitor).collect();
        if !rects.iter().any(|r| inside(*r, x, y)) {
            return Err(format!("{x}, {y} is not on the screen"));
        }
        let (left, top) = (rects.iter().map(|r| r.x).min().unwrap(), rects.iter().map(|r| r.y).min().unwrap());
        let (right, bottom) = (rects.iter().map(|r| r.x + r.w).max().unwrap(), rects.iter().map(|r| r.y + r.h).max().unwrap());
        self.yield_pointer()?;
        self.input.move_to(x, y, Rect { x: left, y: top, w: right - left, h: bottom - top })
    }

    /// The person's mouse comes first: waits for it to rest before taking it.
    fn yield_pointer(&self) -> Result<(), String> {
        let at = || self.d.hypr("j/cursorpos").ok();
        let mut was = at();
        for _ in 0..80 {
            nap(Duration::from_millis(120), self.cancel)?;
            let is = at();
            if is == was {
                return Ok(());
            }
            was = is;
        }
        Err("Your mouse is moving, so I left it alone".into())
    }

    /// Puts the pointer on an element, and looks once more whether it is there:
    /// Firefox tells late where a page scrolled to.
    fn point(&self, e: &Element) -> Result<(), String> {
        for _ in 0..4 {
            let (x, y) = self.reach(e)?;
            self.go(x, y)?;
            if self.d.live(e).is_some_and(|n| inside(n.rect, x, y)) {
                return Ok(());
            }
        }
        Err(format!("{} keeps moving, {READ_AGAIN}", called(e)))
    }

    fn click(&self, id: u32, button: Button, double: bool, mouse: bool) -> Result<String, String> {
        let e = self.element(id)?;
        if !e.enabled {
            return Err(format!("{} cannot be used right now", called(&e)));
        }
        self.front()?;
        let writes = matches!(e.role, Role::Field | Role::Password | Role::Terminal | Role::Slider);
        let own = button == Button::Left && !double && !mouse && !writes;
        if own && self.away(id) {
            // The person should see what is pressed.
            let _ = self.d.scroll_into_view(&e);
        }
        if own && self.d.press(&e).is_ok() {
            return Ok(format!("Clicked {}", called(&e)));
        }
        self.point(&e)?;
        self.input.click(button, 1 + double as u32)?;
        if writes && button == Button::Left {
            // Firefox handles keys sooner than clicks: what is typed next would
            // go to the field before.
            self.within(150, &|| self.d.focus_now().is_some_and(|f| f.obj == e.obj))?;
        }
        let how = match (button, double) {
            (_, true) => "Double-clicked",
            (Button::Right, _) => "Right-clicked",
            (Button::Middle, _) => "Middle-clicked",
            _ => "Clicked",
        };
        Ok(format!("{how} {}", called(&e)))
    }

    fn scroll(&self, dir: Dir, count: u32, over: Option<At>) -> Result<String, String> {
        if let Some(at) = over {
            self.front_for(at)?;
        }
        let (x, y) = match over {
            Some(At::Point(x, y)) => (x, y),
            Some(At::Id(id)) => {
                let e = self.element(id)?;
                self.reach(&e)?
            }
            None => {
                let windows = self.windows()?;
                middle(self.window(&windows, None)?.rect)
            }
        };
        self.go(x, y)?;
        // Firefox scrolls the page instead of the list when the wheel turns too
        // soon after the pointer came.
        nap(Duration::from_millis(20), self.cancel)?;
        for notch in 0..count {
            if self.cancel.stopped() {
                return Err("stopped".into());
            }
            self.input.wheel(dir)?;
            // Don't flood the application with wheel events it will animate
            // long after Stop. Check cancellation between individual notches.
            if notch + 1 < count {
                nap(Duration::from_millis(50), self.cancel)?;
            }
        }
        let way = match dir {
            Dir::Up => "up",
            Dir::Down => "down",
            Dir::Left => "left",
            Dir::Right => "right",
        };
        Ok(format!("Scrolled {way}"))
    }

    fn drag(&self, from: At, to: At) -> Result<String, String> {
        self.front_for(from)?;
        let (x, y, name) = self.place(from)?;
        let (tx, ty) = match to {
            At::Point(x, y) => (x, y),
            // Not scrolled to: that would move what is being dragged.
            At::Id(id) => middle(self.element(id)?.rect),
        };
        self.go(x, y)?;
        self.input.button(Button::Left, true)?;
        // Apps start a drag after some distance, and look where it goes on the way.
        let steps = 12;
        let moved = (1..=steps).try_for_each(|i| {
            nap(Duration::from_millis(8), self.cancel)?;
            self.go(x + (tx - x) * i / steps, y + (ty - y) * i / steps)
        });
        let settled = moved.and_then(|_| nap(Duration::from_millis(40), self.cancel));
        self.input.button(Button::Left, false)?;
        settled?;
        Ok(format!("Dragged {name} to {tx}, {ty}"))
    }

    // ---- the keyboard

    fn active(&self) -> Result<Option<Window>, String> {
        Ok(self.d.windows()?.into_iter().find(|w| w.active))
    }

    fn no_password(e: Option<&Element>) -> Result<(), String> {
        match e {
            Some(e) if e.role == Role::Password => Err("Pilot never types passwords, ask the person to fill it in".into()),
            _ => Ok(()),
        }
    }

    fn takes_text(e: &Element, text: &str) -> Result<(), String> {
        no_text(e, text).map_or(Ok(()), Err)
    }

    fn keys(&self, text: &str, focus: Option<&Element>) -> Result<(), String> {
        let emoji = self.active()?.filter(chromium).map(|w| Duration::from_millis(if input_method(&w) { 300 } else { 20 }));
        // Tab, and Enter in a form, move the keyboard to another field, which
        // may be one for a password.
        let multiline = |e: &Element| e.multiline || e.role == Role::Terminal;
        let mut many = focus.is_some_and(multiline);
        let mut moved = false;
        self.input.text(text, emoji, self.cancel, |c| {
            if std::mem::take(&mut moved) {
                nap(Duration::from_millis(40), self.cancel)?;
                let now = typed_into(self.d);
                Self::no_password(now.as_ref())?;
                many = now.as_ref().is_some_and(multiline);
                // What comes next could press what is there now.
                if let Some(e) = &now {
                    Self::takes_text(e, text)?;
                    if risky_to_press(e) {
                        return Err(format!("the keyboard is on {} now, {READ_AGAIN}", called(e)));
                    }
                }
            }
            moved = c == '\t' || (c == '\n' && !many);
            Ok(())
        })
    }

    fn write(&self, text: &str) -> Result<String, String> {
        let focus = typed_into(self.d);
        Self::no_password(focus.as_ref())?;
        if let Some(e) = &focus {
            Self::takes_text(e, text)?;
        }
        self.keys(text, focus.as_ref())?;
        let into = focus.filter(|e| !called(e).starts_with("a ") && called(e) != "it").map_or(String::new(), |e| format!(" in {}", called(&e)));
        Ok(format!("Typed {}{into}", quoted(text)))
    }

    fn press(&self, chord: &Chord, times: u32) -> Result<String, String> {
        let types = !chord.mods.chord() && chord.key.chars().count() == 1 || chord.key == "space";
        if types || chord.is("ctrl+v") || chord.is("shift+insert") || chord.is("ctrl+shift+v") {
            Self::no_password(self.d.focus_now().as_ref())?;
        }
        self.input.chord(chord, times, self.cancel)?;
        Ok(format!("Pressed {chord}"))
    }

    /// Gives an element the keyboard: by asking, else with a click.
    fn take_focus(&self, e: &Element) -> Result<(), String> {
        let has = || self.d.live(e).is_some_and(|n| n.focused) || self.d.focus_now().is_some_and(|f| f.obj == e.obj);
        let within = |time: u64| -> Result<bool, String> {
            let start = Instant::now();
            loop {
                if has() {
                    return Ok(true);
                }
                if start.elapsed() > Duration::from_millis(time) {
                    return Ok(false);
                }
                nap(Duration::from_millis(5), self.cancel)?;
            }
        };
        if has() || (self.d.grab_focus(e).is_ok() && within(80)?) {
            return Ok(());
        }
        self.point(e)?;
        self.input.click(Button::Left, 1)?;
        // Some fields hand the keyboard to a part of themselves: not finding it
        // is no reason to stop, but a password field is.
        within(150)?;
        Self::no_password(self.d.focus_now().as_ref())
    }

    fn set(&self, id: u32, text: &str) -> Result<String, String> {
        let e = self.element(id)?;
        Self::no_password(Some(&e))?;
        if !e.enabled {
            return Err(format!("{} cannot be used right now", called(&e)));
        }
        if e.role == Role::Menu {
            return Err(format!("{} is a menu, use select", called(&e)));
        }
        if !matches!(e.role, Role::Field | Role::Slider | Role::Other | Role::Text) {
            return Err(format!("{} is not a field", called(&e)));
        }
        self.front()?;
        if self.away(id) {
            self.reach(&e)?;
        }
        self.take_focus(&e)?;
        // It may have gone to a button beside it, which a space would press.
        let focus = typed_into(self.d);
        Self::no_password(focus.as_ref())?;
        if let Some(other) = focus.filter(|f| f.obj != e.obj && no_text(f, text).is_some()) {
            return Err(format!("{} did not take the keyboard, {} has it", called(&e), called(&other)));
        }
        let all = parse_chord("ctrl+a")?;
        let mut shows = String::new();
        // Digits and letters all there: the field only writes them its own way.
        let bare = |s: &str| s.chars().filter(|c| c.is_alphanumeric()).collect::<String>().to_lowercase();
        let formatted = |s: &str| !bare(text).is_empty() && bare(s) == bare(text);
        let done = |shown: &str| Ok(format!("Set {} to {}", called(&e), quoted(shown)));
        for again in [false, true] {
            self.input.chord(&all, 1, self.cancel)?;
            if again || text.is_empty() {
                self.input.chord(&parse_chord("backspace")?, 1, self.cancel)?;
            }
            self.keys(text, Some(&e))?;
            // Apps take a moment to say what they hold.
            let start = Instant::now();
            loop {
                let Some(now) = self.d.live(&e) else { return Ok(format!("Set {} to {}", called(&e), quoted(text))) };
                let Some(value) = now.value else {
                    if text.is_empty() {
                        return Ok(format!("Emptied {}", called(&e)));
                    }
                    if start.elapsed() > Duration::from_millis(400) {
                        shows.clear();
                        break;
                    }
                    nap(Duration::from_millis(5), self.cancel)?;
                    continue;
                };
                // Enter may have emptied it, and an address bar completes it.
                let (have, want) = (settled(&value), settled(text));
                if have == want || text.contains('\n') && !e.multiline || (!want.is_empty() && have.starts_with(&want) && have.len() < want.len() + 200) {
                    let done = if text.is_empty() { format!("Emptied {}", called(&e)) } else { format!("Set {} to {}", called(&e), quoted(text)) };
                    return Ok(done);
                }
                shows = value;
                if formatted(&shows) && start.elapsed() > Duration::from_millis(80) {
                    return done(&shows);
                }
                if start.elapsed() > Duration::from_millis(700 + 2 * text.chars().count() as u64) {
                    break;
                }
                nap(Duration::from_millis(5), self.cancel)?;
            }
            if formatted(&shows) {
                return done(&shows);
            }
            // Twice would send it twice.
            if text.contains('\n') {
                break;
            }
        }
        Err(if shows.is_empty() { format!("{} stayed empty", called(&e)) } else { format!("{} shows {} instead", called(&e), quoted(&shows)) })
    }

    fn select(&self, id: u32, option: &str) -> Result<String, String> {
        let e = self.element(id)?;
        if !e.enabled {
            return Err(format!("{} cannot be used right now", called(&e)));
        }
        let same = |a: &str| words::words(a) == words::words(option);
        let chosen = || self.d.live(&e).is_some_and(|n| n.value.as_deref().is_some_and(same));
        let done = || Ok(format!("Chose {} in {}", option.trim(), called(&e)));
        if e.value.as_deref().is_some_and(same) {
            return done();
        }
        self.front()?;
        if self.away(id) {
            self.reach(&e)?;
        }
        let find = || -> Option<Element> {
            let found = self.d.read(&ReadOptions { find: Some(option.into()), all: true, ..ReadOptions::default() }).ok()?.elements;
            let mut other: Vec<Element> = found.into_iter().filter(|x| x.obj != e.obj && !matches!(x.role, Role::Dialog | Role::Heading | Role::Field)).collect();
            other.retain(|x| x.id != 0 && same(&x.name));
            let known = |x: &Element| self.screen.elements.iter().any(|s| s.obj == x.obj);
            // An option that just appeared, before a button that was there all along.
            other.sort_by_key(|x| (known(x), !matches!(x.role, Role::MenuItem | Role::Row | Role::Cell | Role::Radio)));
            other.into_iter().next().filter(|x| !known(x) || matches!(x.role, Role::MenuItem | Role::Row | Role::Cell | Role::Radio))
        };
        let menu = matches!(e.role, Role::Menu | Role::Button | Role::Field | Role::Other);
        if menu && self.d.press(&e).is_err() {
            self.point(&e)?;
            self.input.click(Button::Left, 1)?;
        }
        let start = Instant::now();
        // With a value, typing the option works too: no use in waiting long.
        let patience = Duration::from_millis(if e.value.is_some() { 300 } else { 700 });
        while start.elapsed() < patience {
            if let Some(o) = find() {
                let pressed = self.d.press(&o).is_ok();
                if pressed && (e.value.is_none() || self.within(200, &chosen)?) {
                    return done();
                }
                if let Ok((x, y)) = self.reach(&o) {
                    self.go(x, y)?;
                    self.input.click(Button::Left, 1)?;
                    if e.value.is_none() || self.within(300, &chosen)? {
                        return done();
                    }
                }
                break;
            }
            nap(Duration::from_millis(20), self.cancel)?;
        }
        // Lists take typing: it goes to the option that starts so.
        if menu && e.value.is_some() {
            self.keys(option, Some(&e))?;
            self.input.chord(&parse_chord("enter")?, 1, self.cancel)?;
            if self.within(400, &chosen)? {
                return done();
            }
        }
        if menu {
            self.input.chord(&parse_chord("esc")?, 1, self.cancel)?;
        }
        Err(format!("there is no {} in {}", quoted(option), called(&e)))
    }

    fn within(&self, ms: u64, test: &dyn Fn() -> bool) -> Result<bool, String> {
        let start = Instant::now();
        loop {
            if test() {
                return Ok(true);
            }
            if start.elapsed() > Duration::from_millis(ms) {
                return Ok(false);
            }
            nap(Duration::from_millis(10), self.cancel)?;
        }
    }

    fn wait(&self, text: &str, time: Duration) -> Result<String, String> {
        let start = Instant::now();
        let low = text.to_lowercase();
        loop {
            let s = self.d.read(&ReadOptions { find: Some(text.into()), ..ReadOptions::default() })?;
            if !s.elements.is_empty() || s.window.is_some_and(|w| w.title.to_lowercase().contains(&low)) {
                return Ok(format!("{} is there", quoted(text)));
            }
            if start.elapsed() >= time {
                return Err(format!("{} did not appear in {} seconds", quoted(text), time.as_secs()));
            }
            nap(Duration::from_millis(50), self.cancel)?;
        }
    }

    // ---- opening things

    /// Started by Hyprland, so it goes on when Pilot stops.
    fn launch(&self, command: &[String]) -> Result<(), String> {
        let line = command.iter().map(|w| shell_word(w)).collect::<Vec<_>>().join(" ");
        let line = if uwsm() { format!("uwsm-app -- {line}") } else { line };
        self.dispatch(&format!("hl.dsp.exec_cmd({})", lua(&line)))
    }

    fn app(&self, app: &App) -> Vec<String> {
        let mut command = app.command();
        if app.browser() {
            // Without it Chromium keeps the text of its pages to itself.
            command.push("--force-renderer-accessibility".into());
        }
        if app.terminal {
            command.insert(0, "xdg-terminal-exec".into());
        }
        command
    }

    fn open(&self, what: &str) -> Result<String, String> {
        let known = self.d.windows()?;
        match apps::resolve(what)? {
            Target::App(app) => {
                // Running already: the one here if there is one, else the last used.
                let (here, _) = self.shown_workspaces()?;
                let mine = |w: &&Window| app.owns(w);
                let found = known.iter().filter(mine).find(|w| w.active).or_else(|| known.iter().filter(mine).find(|w| w.workspace == here));
                if let Some(w) = found.or_else(|| known.iter().find(mine)) {
                    return self.reveal(w);
                }
                self.launch(&self.app(&app))?;
                match self.d.wait_window(&known, Duration::from_secs(15), self.cancel) {
                    Some(w) => {
                        self.focus(&w)?;
                        Ok(format!("Opened {}", app.name))
                    }
                    None if self.cancel.stopped() => Err("stopped".into()),
                    None => Err(format!("{} was started but shows no window yet, wait and {READ_AGAIN}", app.name)),
                }
            }
            Target::Url(url) => {
                let all = apps::apps();
                let browser = apps::default_browser(&all);
                let tabs = |w: &&Window| browser.as_ref().is_some_and(|b| b.owns(w)) || class_is(Some(w), BROWSERS);
                let mut open: Vec<&Window> = known.iter().filter(tabs).collect();
                open.sort_by_key(|w| !browser.as_ref().is_some_and(|b| b.owns(w)));
                match &browser {
                    Some(b) if b.browser() && !known.iter().any(|w| b.owns(w)) => {
                        let mut command = self.app(b);
                        command.push(url.clone());
                        self.launch(&command)?;
                    }
                    _ => self.launch(&["xdg-open".into(), url.clone()])?,
                }
                Ok(if self.shown(&known, &open, Duration::from_millis(2500))? { format!("Opened {url}") } else { format!("Opening {url}, it is not on the screen yet") })
            }
            Target::Path(path) => {
                let path = path.display().to_string();
                self.launch(&["xdg-open".into(), path.clone()])?;
                if !self.shown(&known, &[], Duration::from_secs(8))? {
                    return Err(format!("{path} was opened but shows no window yet, wait and {READ_AGAIN}"));
                }
                Ok(format!("Opened {path}"))
            }
        }
    }

    /// Waits for a new window, for one that was there to come to the front, or
    /// for one of `tabs` to show another title.
    fn shown(&self, known: &[Window], tabs: &[&Window], max: Duration) -> Result<bool, String> {
        let start = Instant::now();
        while start.elapsed() < max {
            let now = self.d.windows()?;
            let new = now.iter().find(|w| known.iter().all(|k| k.address != w.address));
            let changed = || now.iter().find(|w| tabs.iter().any(|t| t.address == w.address && t.title != w.title));
            let raised = || now.iter().find(|w| w.active && known.iter().any(|k| k.address == w.address && !k.active));
            if let Some(w) = new.or_else(changed).or_else(raised) {
                self.focus(w)?;
                return Ok(true);
            }
            nap(Duration::from_millis(15), self.cancel)?;
        }
        // The same page again changes nothing one could see.
        if let Some(w) = tabs.first() {
            self.focus(w)?;
        }
        Ok(!tabs.is_empty())
    }

    // ---- sound and light

    fn tool(&self, program: &str, args: &[&str]) -> Result<String, String> {
        let mut child = Process::new(program)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|_| format!("{program} is not installed"))?;
        let start = Instant::now();
        loop {
            if let Some(status) = child.try_wait().map_err(|e| e.to_string())? {
                let mut text = String::new();
                if let Some(mut out) = child.stdout.take() {
                    let _ = std::io::Read::read_to_string(&mut out, &mut text);
                }
                return if status.success() { Ok(text.trim().to_string()) } else { Err(format!("{program} did not work")) };
            }
            if self.cancel.stopped() || start.elapsed() > Duration::from_secs(5) {
                let _ = child.kill();
                let _ = child.wait();
                return Err(if self.cancel.stopped() { "stopped".into() } else { format!("{program} takes too long") });
            }
            std::thread::sleep(Duration::from_millis(3));
        }
    }

    fn sink(&self) -> Result<String, String> {
        self.tool("eshos-audio-output-sink", &[]).ok().filter(|s| !s.is_empty()).ok_or_else(|| "there is no sound output".into())
    }

    fn volume(&self, level: Level) -> Result<String, String> {
        let step = match level {
            Level::By(v) => v,
            // The command only knows steps, so the way there is worked out here.
            Level::To(v) => {
                let text = self.tool("pactl", &["get-sink-volume", &self.sink()?])?;
                let now = text.split('%').next().and_then(|t| t.rsplit(|c: char| !c.is_ascii_digit()).next()).and_then(|n| n.parse::<i32>().ok());
                v as i32 - now.ok_or("the volume cannot be read")?
            }
        };
        self.tool("eshos-audio-output-volume", &[&format!("{step:+}")]).map_err(|_| "the volume cannot be changed")?;
        Ok(match level {
            Level::To(v) => format!("Volume at {v}%"),
            Level::By(v) if v < 0 => "Turned the volume down".into(),
            Level::By(_) => "Turned the volume up".into(),
        })
    }

    fn mute(&self, on: bool) -> Result<String, String> {
        // The labels are translated, but for this one.
        let text = self.tool("env", &["LC_ALL=C", "pactl", "get-sink-mute", &self.sink()?])?;
        if text.ends_with("yes") != on {
            self.tool("eshos-audio-output-volume", &["mute-toggle"]).map_err(|_| "the sound cannot be muted")?;
        }
        Ok(if on { "Muted" } else { "Sound is on" }.into())
    }
}

/// Each screen has workspaces 1-10 of its own on eshOS (see
/// monitor-workspaces.lua): the Hyprland id of number `n` on the screen in
/// front. Lua, as it is run by Hyprland; without that module it is `n` itself.
fn workspace_id(n: u32) -> String {
    format!("o and o.workspaces and o.workspaces.workspace_id(hl.get_active_monitor(), {n}) or {n}")
}

/// Goes to that workspace, unless it is in front already: asking again must not
/// jump back to the one before.
fn numbered(n: u32) -> String {
    format!(
        "function() local w, id = hl.get_active_workspace(), {} if w and w.id == id then return end if o and o.workspaces then o.workspaces.focus({n})() else hl.dispatch(hl.dsp.focus({{ workspace = tostring(id) }})) end end",
        workspace_id(n)
    )
}

/// A monitor's place in logical pixels.
fn monitor(m: &serde_json::Value) -> Option<Rect> {
    let n = |k: &str| m[k].as_f64();
    if m["disabled"].as_bool() == Some(true) {
        return None;
    }
    let scale = n("scale").filter(|s| *s > 0.0).unwrap_or(1.0);
    let (mut w, mut h) = (n("width")?, n("height")?);
    if n("transform")? as i32 % 2 == 1 {
        std::mem::swap(&mut w, &mut h);
    }
    let side = |v: f64| (v / scale).round() as i32;
    Some(Rect { x: n("x")? as i32, y: n("y")? as i32, w: side(w), h: side(h) })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_and_quotes() {
        assert!(same_name("Inbox (3)", "Inbox (4)") && same_name("Play", "play") && !same_name("Next", "Pay now"));
        assert_eq!(shell_word("a b'c"), "'a b'\\''c'");
        assert_eq!(shell_word("https://a.b/c?d=1&e"), "'https://a.b/c?d=1&e'");
        assert_eq!(lua("a\"b\\"), "\"a\\\"b\\\\\"");
    }

    #[test]
    fn monitors() {
        let m = serde_json::json!({"x": -1080, "y": 0, "width": 1920, "height": 1080, "scale": 1.0, "transform": 1, "disabled": false});
        assert_eq!(monitor(&m), Some(Rect { x: -1080, y: 0, w: 1080, h: 1920 }));
        let m = serde_json::json!({"x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1.6, "transform": 0});
        assert_eq!(monitor(&m), Some(Rect { x: 0, y: 0, w: 1200, h: 675 }));
    }

    #[test]
    fn windows_by_name() {
        let w = |id: &str, class: &str, title: &str| Window { id: id.into(), class: class.into(), title: title.into(), ..Window::default() };
        let all = [w("w1", "com.mitchellh.ghostty", "zen notes"), w("w2", "zen", "Orders"), w("w3", "discord", "#general")];
        for (name, id) in [("w2", "w2"), ("zen", "w2"), ("ghostty", "w1"), ("Discord", "w3"), ("orders", "w2")] {
            assert_eq!(pick_window(&all, name).map(|w| w.id.as_str()), Some(id), "{name}");
        }
        // The focus moved since: the names stay, the order does not.
        let at = |id: &str, address: &str| Window { id: id.into(), address: address.into(), ..Window::default() };
        let read = Screen { windows: vec![at("w1", "0xa"), at("w2", "0xb")], ..Screen::default() };
        let now = windows_now(vec![at("w1", "0xb"), at("w2", "0xc"), at("w3", "0xa")], &read);
        assert_eq!(pick_window(&now, "w2").map(|w| w.address.as_str()), Some("0xb"));
        assert!(pick_window(&now, "w3").is_none());
        assert!(pick_window(&all, "").is_none() && pick_window(&all, "spotify").is_none());
    }
}
