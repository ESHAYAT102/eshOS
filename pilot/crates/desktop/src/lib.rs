//! Reads the desktop as text, and works its elements. See DESIGN.md.
mod a11y;
mod bus;
mod hypr;
mod screen;
mod shot;

use a11y::A11y;
use hypr::Hypr;
use screen::Numbers;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

/// Global logical pixels, as Hyprland places windows.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub w: i32,
    pub h: i32,
}

/// Set to stop whatever is running; checked between keys and while waiting.
#[derive(Debug, Clone, Default)]
pub struct Cancel(pub Arc<AtomicBool>);
impl Cancel {
    pub fn stop(&self) {
        self.0.store(true, Ordering::SeqCst)
    }
    pub fn stopped(&self) -> bool {
        self.0.load(Ordering::SeqCst)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    Button, Field, Password, Checkbox, Radio, Switch, Link, Tab, MenuItem, Menu,
    Row, Cell, Slider, Terminal, Image, Heading, Text, Dialog, Other,
}

/// An accessible object: its application's bus name and object path.
#[derive(Debug, Clone, PartialEq, Eq, Hash, Default)]
pub struct Obj {
    pub bus: String,
    pub path: String,
}

#[derive(Debug, Clone)]
pub struct Element {
    /// The number agents use; 0 for plain text, which is not listed with one.
    pub id: u32,
    pub role: Role,
    pub name: String,
    /// Tooltip or description, when the name is empty or it adds something.
    pub hint: String,
    /// A field's text, a slider's number, a combo box's choice. Never a password.
    pub value: Option<String>,
    pub rect: Rect,
    pub focused: bool,
    pub enabled: bool,
    pub checked: Option<bool>,
    pub selected: bool,
    pub multiline: bool,
    /// Title and text of the dialog it sits in, if any.
    pub dialog: Option<String>,
    pub obj: Obj,
}

#[derive(Debug, Clone, Default)]
pub struct Window {
    /// "w1": stays with the window while it is open.
    pub id: String,
    /// Hyprland's address, "0x…".
    pub address: String,
    /// What screen capture calls the window.
    pub stable: String,
    pub class: String,
    pub title: String,
    pub pid: i32,
    pub workspace: String,
    pub rect: Rect,
    pub active: bool,
    pub xwayland: bool,
}

#[derive(Debug, Clone, Default)]
pub struct Screen {
    /// The window that was read: the active one unless another was asked for.
    pub window: Option<Window>,
    pub windows: Vec<Window>,
    pub elements: Vec<Element>,
    /// Elements left out for length.
    pub more: usize,
    /// The most useful named elements scrolled out of view, numbered like the
    /// others. Their `rect` is empty: scroll to them first.
    pub beyond: Vec<Element>,
    /// How many more are out of view; a guess when it is large.
    pub beyond_more: usize,
    /// The window offers no text at all: only a picture (or OCR) helps.
    pub blind: bool,
}

#[derive(Debug, Clone, Default)]
pub struct ReadOptions {
    /// "w2", or part of a class or title; the active window when None.
    pub window: Option<String>,
    /// Only elements holding this text, scrolled out of view or not.
    pub find: Option<String>,
    /// Also what is scrolled out of view.
    pub all: bool,
    /// 0 for the default limit.
    pub limit: usize,
}

#[derive(Debug, Clone)]
pub enum ShotOf {
    Screen,
    Window,
    Element(u32),
    Region(Rect),
}

impl Screen {
    pub fn element(&self, id: u32) -> Option<&Element> {
        self.elements.iter().chain(&self.beyond).find(|e| e.id == id && id != 0)
    }
    pub fn focused(&self) -> Option<&Element> {
        self.elements.iter().find(|e| e.focused)
    }
    /// The text agents read.
    pub fn render(&self) -> String {
        screen::render(self)
    }
    /// What changed, as lines to add, drop or update; "" for nothing.
    pub fn diff(&self, newer: &Screen) -> String {
        screen::diff(self, newer)
    }
}

pub struct Desktop {
    hypr: Hypr,
    a11y: A11y,
    numbers: Mutex<Numbers>,
}

/// How long the screen must stay the same after a change.
const STILL: Duration = Duration::from_millis(20);
/// How long nothing at all may happen before nothing is expected to.
const NOTHING: Duration = Duration::from_millis(60);

impl Desktop {
    pub fn connect() -> Result<Desktop, String> {
        let d = Desktop { hypr: Hypr::default(), a11y: A11y::default(), numbers: Mutex::default() };
        d.hypr.request("j/version")?;
        // Turns accessibility on now, so that applications opened from here on
        // can be read. Without it there are still windows and pictures.
        if let Err(e) = d.a11y.wake() {
            eprintln!("eshos-pilot: reading windows does not work yet: {e}");
        }
        Ok(d)
    }

    pub fn read(&self, opts: &ReadOptions) -> Result<Screen, String> {
        self.read_with(opts).map(|r| r.0)
    }

    /// Also says whether a page is still loading.
    fn read_with(&self, opts: &ReadOptions) -> Result<(Screen, bool), String> {
        let hypr::State { windows, monitors } = self.hypr.state()?;
        let window = match &opts.window {
            None => windows.iter().find(|w| w.active).cloned(),
            Some(name) => Some(pick(&windows, name).ok_or_else(|| format!("there is no window \"{name}\""))?.clone()),
        };
        let mut s = Screen { window, windows, ..Default::default() };
        let Some(w) = s.window.clone() else { return Ok((s, false)) };
        let find = opts.find.as_deref().map(|f| screen::clean(f).to_lowercase()).filter(|f| !f.is_empty());
        let all = opts.all || find.is_some();
        let scale = monitors.iter().find(|m| screen::overlap(w.rect, m.rect).is_some()).map_or(1.0, |m| m.scale);
        // An application that hangs, or a missing accessibility bus, still
        // leaves the windows.
        let read = || {
            let tree = self.a11y.tree(&w, all, scale).ok().flatten()?;
            let found = screen::elements(&tree, &screen::Place { window: &w, all });
            Some((tree, found))
        };
        let mut first = read();
        // A new window can get the address of one just closed, and what was
        // kept under it shows nothing: look for the window afresh.
        if first.as_ref().is_some_and(|(_, found)| found.elements.is_empty()) && self.a11y.forget(&w) {
            first = read();
        }
        let Some((tree, found)) = first else {
            s.blind = true;
            return Ok((s, false));
        };
        let (mut elements, mut in_page) = (found.elements, found.in_page);
        (s.beyond, s.beyond_more) = (found.beyond, found.beyond_more);
        s.blind = elements.is_empty();
        if let Some(f) = &find {
            let holds = |e: &Element| {
                [&e.name, &e.hint].into_iter().chain(&e.value).any(|t| t.to_lowercase().contains(f.as_str()))
            };
            let keep: Vec<bool> = elements.iter().map(holds).collect();
            let mut k = keep.iter();
            in_page.retain(|_| *k.next().unwrap_or(&false));
            let mut k = keep.iter();
            elements.retain(|_| *k.next().unwrap_or(&false));
        }
        let limit = if opts.limit == 0 { screen::LIMIT } else { opts.limit };
        (s.elements, s.more) = screen::shorten(elements, &in_page, limit);
        let mut numbers = self.numbers();
        numbers.keep_windows(&s.windows);
        numbers.assign(&mut s.elements, &w.address, tree.toolkit);
        numbers.assign(&mut s.beyond, &w.address, tree.toolkit);
        Ok((s, tree.busy))
    }

    /// Reads until the screen has changed and then stayed as it is for a
    /// moment, or until it is clear that nothing is going to happen.
    pub fn settle(&self, before: &Screen, max: Duration) -> Result<Screen, String> {
        self.settle_until(before, max, &Cancel::default())
    }

    /// Steering must not wait for the abandoned action's screen to settle.
    pub fn settle_until(&self, before: &Screen, max: Duration, cancel: &Cancel) -> Result<Screen, String> {
        let start = Instant::now();
        // The same window as before, unless that was simply the active one.
        let window = before.window.as_ref().filter(|w| !w.active).map(|w| w.address.clone());
        let mut opts = ReadOptions { window, ..Default::default() };
        let mut last: Option<Screen> = None;
        let mut changed = false;
        let mut since = start;
        loop {
            let left = max.saturating_sub(start.elapsed());
            let until = Instant::now() + STILL.min(left);
            loop {
                if cancel.stopped() {
                    return Err("Stopped.".into());
                }
                let remaining = until.saturating_duration_since(Instant::now());
                if remaining.is_zero() { break; }
                std::thread::sleep(remaining.min(Duration::from_millis(10)));
            }
            let (now, busy) = match self.read_with(&opts) {
                Ok(r) => r,
                // The window was closed.
                Err(_) if opts.window.is_some() => {
                    opts.window = None;
                    continue;
                }
                Err(e) => return Err(e),
            };
            changed |= !screen::same_screen(before, &now);
            if last.as_ref().is_some_and(|l| !screen::same_screen(l, &now)) {
                since = Instant::now();
            }
            let quiet = since.elapsed() >= if changed { STILL } else { NOTHING };
            let still = last.is_some() && quiet && (changed || !self.a11y.still_pressing());
            if (still && !busy) || start.elapsed() >= max {
                return Ok(now);
            }
            last = Some(now);
        }
    }

    /// The element as it is this moment, or None once it is gone. Cheap.
    pub fn live(&self, element: &Element) -> Option<Element> {
        let address = self.numbers().find(&element.obj)?.1;
        let windows = self.hypr.state().ok()?.windows;
        let w = windows.iter().find(|w| w.address == address)?;
        let (node, toolkit) = self.a11y.node(&element.obj, w)?;
        let mut e = screen::single(node, toolkit, w, element.rect)?;
        if e.name.is_empty() {
            // It was named after what is in it, which was not read now.
            e.name = element.name.clone();
        }
        // GTK shows one thing after another in the same row. A row of a table
        // was named after its cells, the first of which names the row itself.
        if toolkit == a11y::Toolkit::Gtk4 && matches!(e.role, Role::Row | Role::Cell) {
            if !e.name.contains(element.name.split(" | ").next().unwrap_or("")) {
                return None;
            }
            e.name = element.name.clone();
        }
        // Telegram lists a chat by the parts of its row but names it in another
        // order. It is the same chat while it still begins with who it is.
        if toolkit != a11y::Toolkit::Gtk4
            && e.role == Role::Row
            && element.name.split_once(" | ").is_some_and(|(who, _)| !who.is_empty() && e.name.starts_with(&format!("{who}, ")))
        {
            e.name = element.name.clone();
        }
        Some(Element { id: element.id, dialog: element.dialog.clone(), ..e })
    }

    /// What has keyboard focus right now, in the active window.
    pub fn focus_now(&self) -> Option<Element> {
        let windows = self.hypr.state().ok()?.windows;
        let w = windows.iter().find(|w| w.active)?;
        let Ok(found) = self.a11y.focused(w) else {
            return self.read(&ReadOptions::default()).ok()?.focused().cloned();
        };
        let (node, toolkit) = found?;
        let mut e = [screen::single(node, toolkit, w, Rect::default())?];
        self.numbers().assign(&mut e, &w.address, toolkit);
        let [e] = e;
        Some(e)
    }

    /// Its own press action, without the pointer. Err when it offers none.
    pub fn press(&self, element: &Element) -> Result<(), String> {
        self.a11y.press(&element.obj)
    }
    pub fn grab_focus(&self, element: &Element) -> Result<(), String> {
        self.a11y.grab_focus(&element.obj)
    }
    pub fn scroll_into_view(&self, element: &Element) -> Result<(), String> {
        self.a11y.scroll_to(&element.obj)
    }
    pub fn windows(&self) -> Result<Vec<Window>, String> {
        Ok(self.hypr.state()?.windows)
    }
    /// One Hyprland request ("j/activewindow", "dispatch hl.dsp…") over its socket.
    pub fn hypr(&self, request: &str) -> Result<String, String> {
        self.hypr.request(request)
    }

    /// The next window to open, or to take focus, after `since` windows.
    pub fn wait_window(&self, known: &[Window], max: Duration, cancel: &Cancel) -> Option<Window> {
        let end = Instant::now() + max;
        // Listening starts before looking, so nothing falls in between.
        let events = self.hypr.events().ok();
        loop {
            if let Ok(s) = self.hypr.state() {
                let new = s.windows.iter().find(|w| known.iter().all(|k| k.address != w.address));
                let focused = s.windows.iter().find(|w| w.active && known.iter().any(|k| k.address == w.address && !k.active));
                if let Some(w) = new.or(focused) {
                    return Some(w.clone());
                }
            }
            loop {
                let left = end.saturating_duration_since(Instant::now());
                if left.is_zero() || cancel.stopped() {
                    return None;
                }
                if hypr::window_event(events.as_ref(), left.min(Duration::from_millis(50))) {
                    break;
                }
            }
        }
    }

    pub fn shot(&self, what: &ShotOf, screen: &Screen, max_width: u32) -> Result<Vec<u8>, String> {
        let now = self.hypr.state()?;
        let window = |address: &str| now.windows.iter().find(|w| w.address == address).cloned();
        let area = match what {
            ShotOf::Region(r) => *r,
            ShotOf::Element(id) => {
                let e = screen.element(*id).ok_or_else(|| format!("there is no element {id}"))?;
                // It may have moved since; a picture shows it as it is now.
                self.live(e).ok_or_else(|| format!("element {id} is gone"))?.rect
            }
            ShotOf::Window => match &screen.window {
                Some(w) => window(&w.address).ok_or("the window is gone")?.rect,
                None => return Err("no window is active".into()),
            },
            ShotOf::Screen => {
                now.monitors.iter().find(|m| m.focused).or(now.monitors.first()).ok_or("there is no screen")?.rect
            }
        };
        if matches!(what, ShotOf::Window | ShotOf::Element(_)) {
            let shown = |w: &Window| now.monitors.iter().any(|m| m.shows(&w.workspace));
            let w = screen.window.as_ref().and_then(|w| window(&w.address));
            if w.is_some_and(|w| !shown(&w)) {
                return Err("that window is on a workspace that is not showing".into());
            }
        }
        // A window by itself has nothing drawn over it: not the island, not
        // Pilot's own pill. The screen as composited is the way out.
        let own = match (what, &screen.window) {
            (ShotOf::Screen, _) | (_, None) => None,
            (_, Some(w)) => window(&w.address),
        };
        // Only the whole window is marked: a chosen part needs no pointing.
        let mark = matches!(what, ShotOf::Window).then(|| self.pointer()).flatten()
            .filter(|&(x, y)| shot::within(Rect { x, y, w: 1, h: 1 }, area));
        if let Some(w) = own.filter(|w| !w.stable.is_empty() && shot::within(area, w.rect)) {
            if let Ok(png) = shot::window(&w.stable, w.rect, area, max_width, mark) {
                return Ok(png);
            }
        }
        shot::take(area, &now.monitors, max_width)
    }

    /// Where the user's pointer is, in screen points.
    pub fn pointer(&self) -> Option<(i32, i32)> {
        let out = std::process::Command::new("hyprctl").arg("cursorpos").output().ok()?;
        let text = String::from_utf8(out.stdout).ok()?;
        let (x, y) = text.trim().split_once(',')?;
        Some((x.trim().parse().ok()?, y.trim().parse().ok()?))
    }

    fn numbers(&self) -> MutexGuard<'_, Numbers> {
        self.numbers.lock().unwrap_or_else(|e| e.into_inner())
    }
}

/// "w2", an address, or part of a class or title; the most recently used first.
fn pick<'a>(windows: &'a [Window], name: &str) -> Option<&'a Window> {
    let low = name.trim().to_lowercase();
    if low.is_empty() {
        return None;
    }
    windows
        .iter()
        .find(|w| w.id == low || w.address == low)
        .or_else(|| windows.iter().find(|w| w.class.to_lowercase().contains(&low)))
        .or_else(|| windows.iter().find(|w| w.title.to_lowercase().contains(&low)))
}
