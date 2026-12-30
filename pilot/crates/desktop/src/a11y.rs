//! The accessibility bus (AT-SPI): which application a window belongs to, and
//! its visible objects, with as few calls as the toolkit allows.
//!
//! Browsers answer one "everything that is showing" question. GTK 4 hands over
//! its whole tree at once. Anything else is walked level by level. What an
//! object is and where it sits never changes, so that is asked once and kept;
//! names, states and places are asked every time.
use crate::bus::{Args, Body, Call, Conn, Fail, Reply, bus_call};
use crate::{Obj, Rect, Window, screen};
use std::collections::{HashMap, HashSet};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

const REGISTRY: &str = "org.a11y.atspi.Registry";
const ROOT: &str = "/org/a11y/atspi/accessible/root";
const ACCESSIBLE: &str = "org.a11y.atspi.Accessible";
const COMPONENT: &str = "org.a11y.atspi.Component";
const COLLECTION: &str = "org.a11y.atspi.Collection";
const TEXT: &str = "org.a11y.atspi.Text";
const ACTION: &str = "org.a11y.atspi.Action";
const VALUE: &str = "org.a11y.atspi.Value";
const PROPERTIES: &str = "org.freedesktop.DBus.Properties";

/// The longest one read may wait for an application that does not answer.
const PATIENCE: Duration = Duration::from_millis(1000);
/// The same, right after it kept us waiting.
const LITTLE_PATIENCE: Duration = Duration::from_millis(200);
/// More objects than this are not worth reading as text.
const MAX_NODES: usize = 6000;
/// A terminal's text is its whole history: only the end is of use.
const TERMINAL_TAIL: i32 = 3000;

/// Numbers from atspi-constants.h (AtspiRole).
pub mod role {
    pub const ALERT: u32 = 2;
    pub const CHECK_BOX: u32 = 7;
    pub const CHECK_MENU_ITEM: u32 = 8;
    pub const COLUMN_HEADER: u32 = 10;
    pub const COMBO_BOX: u32 = 11;
    pub const DIALOG: u32 = 16;
    pub const FILE_CHOOSER: u32 = 19;
    pub const FRAME: u32 = 23;
    pub const ICON: u32 = 26;
    pub const IMAGE: u32 = 27;
    pub const LABEL: u32 = 29;
    pub const LIST_ITEM: u32 = 32;
    pub const MENU: u32 = 33;
    pub const MENU_ITEM: u32 = 35;
    pub const PAGE_TAB: u32 = 37;
    pub const PASSWORD_TEXT: u32 = 40;
    pub const POPUP_MENU: u32 = 41;
    pub const PROGRESS_BAR: u32 = 42;
    pub const BUTTON: u32 = 43;
    pub const RADIO_BUTTON: u32 = 44;
    pub const RADIO_MENU_ITEM: u32 = 45;
    pub const SCROLL_BAR: u32 = 48;
    pub const SCROLL_PANE: u32 = 49;
    pub const SEPARATOR: u32 = 50;
    pub const SLIDER: u32 = 51;
    pub const SPIN_BUTTON: u32 = 52;
    pub const TABLE_CELL: u32 = 56;
    pub const TABLE_COLUMN_HEADER: u32 = 57;
    pub const TEAROFF_MENU_ITEM: u32 = 59;
    pub const TERMINAL: u32 = 60;
    pub const TEXT: u32 = 61;
    pub const TOGGLE_BUTTON: u32 = 62;
    pub const TOOL_TIP: u32 = 64;
    pub const WINDOW: u32 = 69;
    pub const PARAGRAPH: u32 = 73;
    pub const APPLICATION: u32 = 75;
    pub const EDITBAR: u32 = 77;
    pub const ENTRY: u32 = 79;
    pub const CAPTION: u32 = 81;
    pub const DOCUMENT_FRAME: u32 = 82;
    pub const HEADING: u32 = 83;
    pub const LINK: u32 = 88;
    pub const TABLE_ROW: u32 = 90;
    pub const TREE_ITEM: u32 = 91;
    pub const DOCUMENT_SPREADSHEET: u32 = 92;
    pub const DOCUMENT_EMAIL: u32 = 96;
    pub const STATIC: u32 = 116;
    pub const PUSH_BUTTON_MENU: u32 = 129;
    pub const SWITCH: u32 = 130;
}

/// Bits of a state set (AtspiStateType).
pub mod state {
    pub const ACTIVE: u64 = 1 << 1;
    pub const BUSY: u64 = 1 << 3;
    pub const CHECKED: u64 = 1 << 4;
    pub const DEFUNCT: u64 = 1 << 6;
    pub const EDITABLE: u64 = 1 << 7;
    pub const ENABLED: u64 = 1 << 8;
    pub const EXPANDED: u64 = 1 << 10;
    pub const FOCUSABLE: u64 = 1 << 11;
    pub const FOCUSED: u64 = 1 << 12;
    pub const MULTI_LINE: u64 = 1 << 17;
    pub const PRESSED: u64 = 1 << 20;
    pub const SELECTABLE: u64 = 1 << 22;
    pub const SELECTED: u64 = 1 << 23;
    pub const SENSITIVE: u64 = 1 << 24;
    pub const SHOWING: u64 = 1 << 25;
    pub const VISIBLE: u64 = 1 << 30;
    pub const CHECKABLE: u64 = 1 << 41;
}

/// Roles looked for out of view: what holds an answer or a choice, and what is
/// only pressed.
const TO_FILL: [u32; 11] = [
    role::CHECK_BOX, role::COMBO_BOX, role::PAGE_TAB, role::PASSWORD_TEXT, role::RADIO_BUTTON, role::SLIDER,
    role::SPIN_BUTTON, role::TEXT, role::EDITBAR, role::ENTRY, role::SWITCH,
];
const TO_PRESS: [u32; 4] = [role::BUTTON, role::TOGGLE_BUTTON, role::PUSH_BUTTON_MENU, role::LINK];

/// What an object needs asked about it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Class {
    /// Something to click, pick or type in.
    Control,
    /// Words, or a picture's description.
    Words,
    /// Holds other things.
    Holder,
}

pub fn class(r: u32) -> Class {
    use role::*;
    match r {
        CHECK_BOX | CHECK_MENU_ITEM | COMBO_BOX | ICON | LIST_ITEM | MENU | MENU_ITEM | PAGE_TAB | PASSWORD_TEXT
        | BUTTON | RADIO_BUTTON | RADIO_MENU_ITEM | SLIDER | SPIN_BUTTON | TABLE_CELL | TEAROFF_MENU_ITEM | TERMINAL
        | TEXT | TOGGLE_BUTTON | EDITBAR | ENTRY | LINK | TABLE_ROW | TREE_ITEM | PUSH_BUTTON_MENU | SWITCH
        | COLUMN_HEADER | TABLE_COLUMN_HEADER => Class::Control,
        IMAGE | LABEL | HEADING | STATIC | CAPTION | PROGRESS_BAR | TOOL_TIP => Class::Words,
        _ => Class::Holder,
    }
}

/// Can scrolling the page up or down show it? Closed drawers are parked beside
/// the page; words for screen readers only are a pixel large, but so are the
/// real boxes behind drawn ones.
fn reachable(r: u32, at: Rect, page: Rect) -> bool {
    let least = if matches!(r, role::CHECK_BOX | role::RADIO_BUTTON | role::SWITCH) { 1 } else { 2 };
    at.w >= least && at.h >= least && at.x < page.x + page.w && at.x + at.w > page.x
}

pub fn is_dialog(r: u32) -> bool {
    matches!(r, role::ALERT | role::DIALOG | role::FILE_CHOOSER)
}

pub fn is_document(r: u32) -> bool {
    r == role::DOCUMENT_FRAME || (role::DOCUMENT_SPREADSHEET..=role::DOCUMENT_EMAIL).contains(&r)
}

/// Roles whose text is typed by the person.
pub fn is_field(r: u32) -> bool {
    matches!(r, role::ENTRY | role::TEXT | role::EDITBAR)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Toolkit {
    Gecko,
    Chromium,
    /// Hands over its tree, and measures places without the padding around them.
    Gtk4,
    Other,
}

/// One object of the window. `rect` is relative to the window.
#[derive(Debug, Clone, Default)]
pub struct Node {
    pub obj: Obj,
    pub parent: Option<usize>,
    pub kids: Vec<usize>,
    pub role: u32,
    pub states: u64,
    pub name: String,
    /// Description, tooltip or placeholder.
    pub hint: String,
    /// What the Text interface gives, with U+FFFC where a child sits.
    pub text: String,
    /// A slider's number or a combo box's choice.
    pub value: Option<String>,
    pub rect: Option<Rect>,
    /// GTK 4: one page of a stack, of which only one can be seen.
    pub page: bool,
}

impl Node {
    pub fn has(&self, s: u64) -> bool {
        self.states & s != 0
    }
}

/// A window's objects, parents before children, in reading order.
#[derive(Debug, Clone)]
pub struct Tree {
    pub toolkit: Toolkit,
    pub nodes: Vec<Node>,
    /// Browsers: what to use in the page that is scrolled out of view, the
    /// most useful of it; each on its own, without parents or places.
    pub away: Vec<Node>,
    /// How much more of that there is.
    pub away_more: usize,
    /// A page is still loading.
    pub busy: bool,
}

/// What never changes about an object.
#[derive(Debug)]
struct Fixed {
    role: u32,
    parent: Obj,
    hint: String,
    focusable: bool,
}

/// What was learned about something scrolled out of view.
struct Away {
    role: u32,
    name: String,
    /// Scrolling can bring it into view: it is not parked beside the page.
    fits: bool,
}

/// The last answer about a slow page.
struct LastAway {
    at: Instant,
    showing: Vec<Obj>,
    out: Vec<Node>,
    more: usize,
}

#[derive(Clone)]
struct App {
    bus: String,
    toolkit: Toolkit,
}

#[derive(Default)]
struct Known {
    address: String,
    /// The bus names of each process.
    apps: HashMap<i32, Vec<App>>,
    fixed: HashMap<Obj, Arc<Fixed>>,
    away: HashMap<Obj, Away>,
    last_away: Option<LastAway>,
    /// GTK 4: how many children an object had when they were last asked for.
    /// Asking is what makes GTK include them in its tree.
    expanded: HashMap<Obj, i32>,
    /// GTK 4: how far the children of an object really are from where it says.
    shift: HashMap<Obj, (i32, i32)>,
    /// Chromium: how much larger pages report themselves than they are.
    zoom: HashMap<String, f64>,
    /// The object of each window, by Hyprland's address.
    frames: HashMap<String, (App, Obj)>,
    /// Which action presses an object; None: it has none.
    press: HashMap<Obj, Option<i32>>,
    slow: HashMap<String, Instant>,
    /// By when the last press will have done what it does.
    pressed: Option<Instant>,
}

#[derive(Default)]
pub struct A11y {
    /// Connections not in use: every thread reads over its own.
    idle: Mutex<Vec<Conn>>,
    known: Mutex<Known>,
}

/// One read's connection and time limit.
struct Ask {
    conn: Conn,
    end: Instant,
    timed_out: bool,
}

impl Ask {
    fn all(&mut self, calls: &[Call]) -> Vec<Reply> {
        let left = self.end.saturating_duration_since(Instant::now()).max(Duration::from_millis(1));
        let out = self.conn.batch(calls, left);
        self.timed_out |= out.iter().any(|r| matches!(r, Err(Fail::Timeout)));
        out
    }
    fn one(&mut self, call: Call) -> Reply {
        self.all(&[call]).pop().unwrap_or(Err(Fail::Closed))
    }
}

fn call<'a>(o: &'a Obj, iface: &'a str, method: &'a str, args: Args) -> Call<'a> {
    Call { dest: &o.bus, path: &o.path, iface, method, args }
}
fn property<'a>(o: &'a Obj, iface: &str, name: &str) -> Call<'a> {
    call(o, PROPERTIES, "Get", Args::new().str(iface).str(name))
}
fn matching(o: &Obj, states: u64) -> Call<'_> {
    // Sort order 1 is the document's own; no limit; whole subtree.
    call(o, COLLECTION, "GetMatches", Args::new().match_rule(states, &[]).u32(1).i32(0).bool(true))
}
/// The first `most` objects of these roles that are not hidden. Reaching the
/// limit ends the search, which matters on a long page.
fn first_of<'a>(o: &'a Obj, roles: &[u32], most: i32) -> Call<'a> {
    call(o, COLLECTION, "GetMatches", Args::new().match_rule(state::VISIBLE, roles).u32(1).i32(most).bool(true))
}

fn to_obj(pair: (String, String)) -> Obj {
    Obj { bus: pair.0, path: pair.1 }
}
fn objects(r: Reply) -> Option<Vec<Obj>> {
    r.ok()?.array(8, |b| b.obj().map(to_obj))
}
fn states(r: Reply) -> Option<u64> {
    let words = r.ok()?.array(4, Body::u32)?;
    Some(words.first().copied().unwrap_or(0) as u64 | (words.get(1).copied().unwrap_or(0) as u64) << 32)
}
fn rect(r: Reply) -> Option<Rect> {
    let mut b = r.ok()?;
    b.obj_align();
    let (x, y, w, h) = (b.i32()?, b.i32()?, b.i32()?, b.i32()?);
    // Objects that are not laid out answer -1, or whatever was in memory.
    let sane = |v: i32| (-100_000..100_000).contains(&v);
    (w >= 0 && h >= 0 && [x, y, w, h].into_iter().all(sane)).then_some(Rect { x, y, w, h })
}
fn string(r: Reply) -> Option<String> {
    r.ok()?.str()
}
fn string_property(r: Reply) -> Option<String> {
    let mut b = r.ok()?;
    (b.variant()? == "s").then(|| b.str())?
}
fn number_property(r: Reply) -> Option<f64> {
    let mut b = r.ok()?;
    match b.variant()?.as_str() {
        "d" => b.f64(),
        "i" => b.i32().map(f64::from),
        _ => None,
    }
}
/// Attributes of interest: a placeholder, and a list's shown choice.
fn attributes(r: Reply) -> (String, String) {
    let (mut placeholder, mut value) = (String::new(), String::new());
    if let Ok(mut b) = r {
        for (k, v) in b.array(8, Body::obj).unwrap_or_default() {
            match k.as_str() {
                "placeholder-text" | "placeholder" => placeholder = v,
                "valuetext" => value = v,
                _ => {}
            }
        }
    }
    (placeholder, value)
}

pub fn plain_number(v: f64) -> String {
    let s = format!("{v:.2}");
    s.trim_end_matches('0').trim_end_matches('.').to_string()
}

impl A11y {
    fn known(&self) -> MutexGuard<'_, Known> {
        self.known.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn ask(&self) -> Result<Ask, String> {
        let ready = self.idle.lock().unwrap_or_else(|e| e.into_inner()).pop();
        let conn = match ready {
            Some(c) => c,
            None => self.dial()?,
        };
        Ok(Ask { conn, end: Instant::now() + PATIENCE, timed_out: false })
    }

    /// Connects, which also turns accessibility on.
    pub fn wake(&self) -> Result<(), String> {
        let ask = self.ask()?;
        self.done(ask);
        Ok(())
    }

    fn done(&self, ask: Ask) {
        let mut idle = self.idle.lock().unwrap_or_else(|e| e.into_inner());
        if ask.conn.dead() {
            // The others lead to the same bus, which is gone.
            idle.clear();
        } else if idle.len() < 4 {
            idle.push(ask.conn);
        }
    }

    fn dial(&self) -> Result<Conn, String> {
        let mut session = Conn::session().map_err(|e| format!("the session bus did not answer: {e}"))?;
        let bus = Obj { bus: "org.a11y.Bus".into(), path: "/org/a11y/bus".into() };
        // Applications put themselves on the bus only once this is on.
        let on = Args::new().str("org.a11y.Status").str("IsEnabled").variant_bool(true);
        let replies = session.batch(
            &[call(&bus, PROPERTIES, "Set", on), call(&bus, "org.a11y.Bus", "GetAddress", Args::new())],
            Duration::from_secs(3),
        );
        let address = replies.into_iter().nth(1).and_then(string).filter(|a| !a.is_empty());
        let address = address.ok_or("the accessibility service is not running")?;
        let conn = Conn::open(&address).map_err(|e| format!("the accessibility bus did not answer: {e}"))?;
        let mut known = self.known();
        if known.address != address {
            // Another bus: every name on it means something else now.
            *known = Known { address, ..Default::default() };
        }
        Ok(conn)
    }

    /// The applications of a process, asked for again when none is known.
    fn apps(&self, ask: &mut Ask, pid: i32) -> Vec<App> {
        if let Some(a) = self.known().apps.get(&pid) {
            return a.clone();
        }
        let registry = Obj { bus: REGISTRY.into(), path: ROOT.into() };
        let roots = objects(ask.one(call(&registry, ACCESSIBLE, "GetChildren", Args::new()))).unwrap_or_default();
        let calls: Vec<Call> =
            roots.iter().map(|o| bus_call("GetConnectionUnixProcessID", Args::new().str(&o.bus))).collect();
        let pids: Vec<Option<i32>> = ask.all(&calls).into_iter().map(|r| r.ok()?.i32()).collect();
        let mut found: HashMap<i32, Vec<App>> = HashMap::new();
        for (o, p) in roots.iter().zip(&pids) {
            let Some(p) = *p else { continue };
            // Only this window's application is asked anything itself: another
            // one may be stuck.
            let toolkit = if p == pid { self.toolkit(ask, o) } else { continue };
            found.entry(p).or_default().push(App { bus: o.bus.clone(), toolkit });
        }
        let mine = found.remove(&pid).unwrap_or_default();
        let mut known = self.known();
        let live: HashSet<&str> = roots.iter().map(|o| o.bus.as_str()).collect();
        known.frames.retain(|_, f| live.contains(f.0.bus.as_str()));
        known.zoom.retain(|b, _| live.contains(b.as_str()));
        known.apps.retain(|_, a| a.iter().all(|a| live.contains(a.bus.as_str())));
        known.fixed.retain(|o, _| live.contains(o.bus.as_str()));
        known.expanded.retain(|o, _| live.contains(o.bus.as_str()));
        known.away.retain(|o, _| live.contains(o.bus.as_str()));
        known.shift.retain(|o, _| live.contains(o.bus.as_str()));
        known.press.retain(|o, _| live.contains(o.bus.as_str()));
        if !mine.is_empty() {
            known.apps.insert(pid, mine.clone());
        }
        mine
    }

    fn toolkit(&self, ask: &mut Ask, root: &Obj) -> Toolkit {
        const APPLICATION: &str = "org.a11y.atspi.Application";
        let mut r = ask
            .all(&[property(root, APPLICATION, "ToolkitName"), property(root, APPLICATION, "Version")])
            .into_iter()
            .map(|r| string_property(r).unwrap_or_default());
        let (name, version) = (r.next().unwrap_or_default().to_lowercase(), r.next().unwrap_or_default());
        match name.as_str() {
            "gecko" => Toolkit::Gecko,
            "chromium" | "chrome" | "electron" => Toolkit::Chromium,
            "gtk" if version.starts_with('4') => Toolkit::Gtk4,
            _ => Toolkit::Other,
        }
    }

    /// The object of a window, found once.
    fn frame(&self, ask: &mut Ask, w: &Window) -> Option<(App, Obj)> {
        if let Some(f) = self.known().frames.get(&w.address) {
            return Some(f.clone());
        }
        let found = self.find_frame(ask, w)?;
        self.known().frames.insert(w.address.clone(), found.clone());
        Some(found)
    }

    /// Looks among the windows of its application.
    fn find_frame(&self, ask: &mut Ask, w: &Window) -> Option<(App, Obj)> {
        for second_try in [false, true] {
            let mut best: Option<(i32, App, Obj)> = None;
            for app in self.apps(ask, w.pid) {
                let root = Obj { bus: app.bus.clone(), path: ROOT.into() };
                let tops = objects(ask.one(call(&root, ACCESSIBLE, "GetChildren", Args::new()))).unwrap_or_default();
                let calls: Vec<Call> = tops
                    .iter()
                    .flat_map(|t| [property(t, ACCESSIBLE, "Name"), call(t, ACCESSIBLE, "GetState", Args::new())])
                    .collect();
                let mut replies = ask.all(&calls).into_iter();
                for t in &tops {
                    let name = replies.next().and_then(string_property).unwrap_or_default();
                    let s = replies.next().and_then(states).unwrap_or(0);
                    let score = 4 * (name == w.title) as i32
                        + 2 * (!name.is_empty() && (w.title.contains(&name) || name.contains(&w.title))) as i32
                        + (s & state::ACTIVE != 0) as i32;
                    if best.as_ref().is_none_or(|b| score > b.0) {
                        best = Some((score, app.clone(), t.clone()));
                    }
                }
            }
            if let Some((_, app, frame)) = best {
                return Some((app, frame));
            }
            // It may have restarted, or joined the bus only now.
            if second_try || ask.timed_out || self.known().apps.remove(&w.pid).is_none() {
                break;
            }
        }
        None
    }

    /// Everything showing in a window, or also what is scrolled away.
    /// None: the application says nothing.
    pub fn tree(&self, w: &Window, all: bool, scale: f64) -> Result<Option<Tree>, String> {
        for last in [false, true] {
            let mut ask = self.ask()?;
            let out = self.tree_with(&mut ask, w, all, scale);
            let (dead, late) = (ask.conn.dead(), ask.timed_out);
            self.done(ask);
            if !dead || last {
                if late && out.as_ref().is_none_or(|t| t.nodes.is_empty()) {
                    return Err("the application is not answering".into());
                }
                return Ok(out);
            }
        }
        Ok(None)
    }

    fn tree_with(&self, ask: &mut Ask, w: &Window, all: bool, scale: f64) -> Option<Tree> {
        let key = w.pid.to_string();
        if self.known().slow.get(&key).is_some_and(|t| t.elapsed() < Duration::from_secs(5)) {
            ask.end = Instant::now() + LITTLE_PATIENCE;
        }
        let read = |ask: &mut Ask| self.frame(ask, w).map(|(app, frame)| {
            let wanted = if all { state::VISIBLE } else { state::SHOWING };
            let start = Instant::now();
            let mut nodes = match app.toolkit {
                Toolkit::Gecko | Toolkit::Chromium => self.matched(ask, &frame, wanted, app.toolkit, w, scale),
                Toolkit::Gtk4 => self.handed_over(ask, &frame, wanted, w),
                Toolkit::Other => self.walked(ask, &frame, wanted),
            };
            link(&mut nodes);
            let busy = nodes.iter().any(|n| is_document(n.role) && n.has(state::BUSY));
            let browser = matches!(app.toolkit, Toolkit::Gecko | Toolkit::Chromium);
            let (away, away_more) = if browser && !all && !ask.timed_out {
                self.away(ask, &nodes, w.xwayland, start.elapsed())
            } else {
                (vec![], 0)
            };
            Tree { toolkit: app.toolkit, nodes, away, away_more, busy }
        });
        let mut out = read(ask);
        if out.as_ref().is_some_and(|t| t.nodes.is_empty()) && !ask.timed_out && self.forget(w) {
            // The window has another object now: look for it again.
            out = read(ask);
        }
        let mut known = self.known();
        if ask.timed_out {
            known.slow.insert(key, Instant::now());
        } else {
            known.slow.remove(&key);
        }
        out
    }

    /// Drops what is known about a window. False: nothing was.
    pub(crate) fn forget(&self, w: &Window) -> bool {
        let mut known = self.known();
        known.apps.remove(&w.pid);
        known.frames.remove(&w.address).is_some()
    }

    /// Role, parent and description of objects not met before.
    fn learn(&self, ask: &mut Ask, objs: &[Obj]) -> Vec<Option<Arc<Fixed>>> {
        let mut out: Vec<Option<Arc<Fixed>>> = {
            let known = self.known();
            objs.iter().map(|o| known.fixed.get(o).cloned()).collect()
        };
        let new: Vec<usize> = (0..objs.len()).filter(|i| out[*i].is_none()).collect();
        if new.is_empty() {
            return out;
        }
        let calls: Vec<Call> = new
            .iter()
            .flat_map(|i| {
                let o = &objs[*i];
                [
                    call(o, ACCESSIBLE, "GetRole", Args::new()),
                    call(o, ACCESSIBLE, "GetState", Args::new()),
                    call(o, PROPERTIES, "GetAll", Args::new().str(ACCESSIBLE)),
                ]
            })
            .collect();
        let mut replies = ask.all(&calls).into_iter();
        let mut known = self.known();
        for i in new {
            let r = replies.next().and_then(|r| r.ok()?.u32());
            let s = replies.next().and_then(states).unwrap_or(0);
            let all = replies.next();
            let Some(r) = r else { continue };
            let (mut parent, mut hint, mut help) = (Obj::default(), String::new(), String::new());
            if let Some(Ok(mut b)) = all {
                b.dict(|k, sig, b| {
                    match (k, sig) {
                        ("Parent", "(so)") => parent = to_obj(b.obj()?),
                        ("Description", "s") => hint = b.str()?,
                        ("HelpText", "s") => help = b.str()?,
                        _ => {}
                    }
                    Some(())
                });
            }
            let hint = if hint.is_empty() { help } else { hint };
            let f = Arc::new(Fixed { role: r, parent, hint, focusable: s & state::FOCUSABLE != 0 });
            if known.fixed.len() > 100_000 {
                // Endless pages; what still shows is learned again.
                known.fixed.clear();
            }
            known.fixed.insert(objs[i].clone(), f.clone());
            out[i] = Some(f);
        }
        out
    }

    /// Browsers: one question finds every showing object.
    fn matched(&self, ask: &mut Ask, frame: &Obj, wanted: u64, toolkit: Toolkit, window: &Window, scale: f64) -> Vec<Node> {
        let xwayland = window.xwayland;
        let mut objs = objects(ask.one(matching(frame, wanted))).unwrap_or_default();
        objs.truncate(MAX_NODES);
        let fixed = self.learn(ask, &objs);
        // A hidden parent is not in the list, but its own parent may be.
        let listed: HashSet<&Obj> = objs.iter().collect();
        let mut above: Vec<Obj> = fixed.iter().flatten().map(|f| f.parent.clone()).collect();
        for _ in 0..8 {
            above.retain(|p| !p.path.is_empty() && !p.path.ends_with("/root") && !listed.contains(p));
            above.sort_by(|a, b| a.path.cmp(&b.path));
            above.dedup();
            if above.is_empty() {
                break;
            }
            above = self.learn(ask, &above).into_iter().flatten().map(|f| f.parent.clone()).collect();
        }
        let index: HashMap<&Obj, usize> = objs.iter().enumerate().map(|(i, o)| (o, i)).collect();
        let mut nodes: Vec<Node> = objs
            .iter()
            .zip(&fixed)
            .map(|(o, f)| Node {
                obj: o.clone(),
                role: f.as_ref().map_or(0, |f| f.role),
                hint: f.as_ref().map_or(String::new(), |f| f.hint.clone()),
                states: wanted,
                ..Default::default()
            })
            .collect();
        {
            let known = self.known();
            for i in 0..nodes.len() {
                let mut at = fixed[i].as_ref().map(|f| &f.parent);
                for _ in 0..64 {
                    let Some(p) = at else { break };
                    if let Some(j) = index.get(p) {
                        nodes[i].parent = (*j < i).then_some(*j);
                        break;
                    }
                    at = known.fixed.get(p).map(|f| &f.parent);
                }
            }
        }
        let focusable: HashSet<Obj> = objs
            .iter()
            .zip(&fixed)
            .filter(|(_, f)| f.as_ref().is_some_and(|f| f.focusable))
            .map(|(o, _)| o.clone())
            .collect();
        // The objects pages sit in: see `zoom`.
        let around: HashSet<Obj> = nodes
            .iter()
            .filter(|n| toolkit == Toolkit::Chromium && is_document(n.role))
            .filter_map(|n| n.parent.map(|p| nodes[p].obj.clone()))
            .collect();
        // On Wayland a browser's "screen" starts at its own window, and unlike
        // the window's, those places also hold for its menus.
        let coordinates = Args::new().u32(if xwayland { 1 } else { 0 });
        let gecko = toolkit == Toolkit::Gecko;
        self.details(ask, &mut nodes, coordinates, |n| {
            let mut want = match class(n.role) {
                Class::Control => Want { name: true, states: true, rect: true, text: false },
                Class::Words => Want { name: true, text: gecko && n.role == role::LABEL, ..Want::default() },
                Class::Holder => Want { text: gecko, ..Want::default() },
            };
            if n.role == role::IMAGE || is_document(n.role) || around.contains(&n.obj) {
                want.states = true;
                want.rect = true;
            }
            if is_dialog(n.role) {
                want.name = true;
            }
            if class(n.role) != Class::Control && focusable.contains(&n.obj) {
                want = Want { name: true, states: true, rect: true, text: want.text };
            }
            // Table cells and list items of a page hold their own words.
            want.text |= gecko && matches!(n.role, role::LIST_ITEM | role::TABLE_CELL | role::LINK);
            want
        });
        if toolkit == Toolkit::Chromium {
            self.unzoom(frame, &mut nodes, scale, window.rect.w);
        }
        nodes
    }

    /// Browsers: what to use in the showing page that is scrolled out of view,
    /// the most useful of it, and how much more there is. Only the page: around
    /// it are other tabs' pages and closed menus.
    fn away(&self, ask: &mut Ask, nodes: &[Node], xwayland: bool, took: Duration) -> (Vec<Node>, usize) {
        /// On a longer page, only its first so many are looked at.
        const FIRST: i32 = 250;
        /// Reading what shows took longer: a long page, or a slow one. Each
        /// look at all of it takes about as long again.
        const SLOW: Duration = Duration::from_millis(15);
        /// How long a slow page's answer is used again while the same shows.
        const REUSE: Duration = Duration::from_secs(1);
        let mut inside = vec![false; nodes.len()];
        let mut pages = vec![];
        for (i, n) in nodes.iter().enumerate() {
            let within = n.parent.is_some_and(|p| inside[p]);
            inside[i] = within || is_document(n.role);
            if inside[i] && !within && let Some(r) = n.rect.filter(|r| r.w > 0 && r.h > 0) {
                pages.push((&n.obj, r));
            }
        }
        if pages.is_empty() {
            return (vec![], 0);
        }
        let showing: Vec<Obj> = nodes.iter().map(|n| n.obj.clone()).collect();
        if let Some(l) = &self.known().last_away
            && l.at.elapsed() < REUSE
            && l.showing == showing
        {
            return (l.out.clone(), l.more);
        }
        let roles = [&TO_FILL[..], &TO_PRESS].concat();
        let calls: Vec<Call> = pages.iter().map(|(p, _)| first_of(p, &roles, FIRST)).collect();
        let mut lists: Vec<Vec<Obj>> = ask.all(&calls).into_iter().map(|r| objects(r).unwrap_or_default()).collect();
        let long: Vec<usize> = (0..pages.len()).filter(|i| lists[*i].len() >= FIRST as usize).collect();
        if took < SLOW {
            // Fields matter most: look for them in the rest of the page too.
            let calls: Vec<Call> = long.iter().map(|i| first_of(pages[*i].0, &TO_FILL, FIRST)).collect();
            for (i, r) in long.iter().zip(ask.all(&calls)) {
                lists[*i].extend(objects(r).unwrap_or_default());
            }
        }
        let mut seen: HashSet<&Obj> = showing.iter().collect();
        let found: Vec<(Obj, Rect)> = lists
            .iter()
            .zip(&pages)
            .flat_map(|(l, (_, r))| l.iter().map(|o| (o, *r)))
            .filter(|(o, _)| seen.insert(o))
            .map(|(o, r)| (o.clone(), r))
            .collect();
        let new: Vec<&(Obj, Rect)> = {
            let known = self.known();
            found.iter().filter(|(o, _)| !known.away.contains_key(o)).collect()
        };
        let coordinates = Args::new().u32(if xwayland { 1 } else { 0 });
        let calls: Vec<Call> = new
            .iter()
            .flat_map(|(o, _)| {
                [
                    call(o, ACCESSIBLE, "GetRole", Args::new()),
                    property(o, ACCESSIBLE, "Name"),
                    call(o, COMPONENT, "GetExtents", coordinates.clone()),
                ]
            })
            .collect();
        let mut replies = ask.all(&calls).into_iter();
        let mut known = self.known();
        if known.away.len() > 50_000 {
            // Endless pages: what is left out now is learned at the next read.
            known.away.clear();
        }
        for (o, page) in new {
            let r = replies.next().and_then(|r| r.ok()?.u32());
            let name = replies.next().and_then(string_property).unwrap_or_default();
            let place = replies.next().and_then(rect);
            let (Some(role), Some(place)) = (r, place) else { continue };
            let zoom = known.zoom.get(&o.bus).copied().unwrap_or(1.0);
            let fits = reachable(role, smaller(place, zoom), *page);
            known.away.insert(o.clone(), Away { role, name, fits });
        }
        let can: Vec<(Node, String)> = found
            .into_iter()
            .filter_map(|(obj, _)| {
                let a = known.away.get(&obj).filter(|a| a.fits)?;
                Some((Node { obj, role: a.role, states: state::FOCUSABLE, ..Default::default() }, a.name.clone()))
            })
            .collect();
        drop(known);
        let (picked, more) = screen::pick(can, |(n, name)| Some((screen::control(n)?, screen::clean(name))));
        let mut out: Vec<Node> = picked.into_iter().map(|(n, _)| n).collect();
        self.details(ask, &mut out, coordinates, |_| Want { name: true, states: true, ..Want::default() });
        let more = if long.is_empty() { more } else { more.max(screen::MANY) };
        let keep = took >= SLOW && !ask.timed_out;
        self.known().last_away = keep.then(|| LastAway { at: Instant::now(), showing, out: out.clone(), more });
        (out, more)
    }

    /// Chromium gives the places in a page in the screen's own pixels, but
    /// those of its buttons and tabs in scaled ones. A page is as large as
    /// what it sits in, which tells whether this version does so.
    fn unzoom(&self, frame: &Obj, nodes: &mut [Node], scale: f64, window_wide: i32) {
        let page = nodes.iter().find(|n| is_document(n.role) && n.rect.is_some_and(|r| r.w > 0 && r.h > 0));
        let Some(page) = page else { return };
        let Some(outer) = page.parent.and_then(|p| nodes[p].rect).filter(|r| r.w > 0) else { return };
        let inner = page.rect.unwrap_or_default();
        let off = |f: f64| {
            let d = |a: i32, b: i32| (a as f64 / f - b as f64).abs();
            d(inner.x, outer.x) + d(inner.y, outer.y) + d(inner.w, outer.w) + d(inner.h, outer.h)
        };
        // An Electron app gives everything that way, what the page sits in too:
        // then only the window's real width tells.
        let zoom = if off(scale) < off(1.0) || in_screen_pixels(outer.w, window_wide, scale) { scale } else { 1.0 };
        self.known().zoom.insert(frame.bus.clone(), zoom);
        if zoom == 1.0 {
            return;
        }
        let mut inside = vec![false; nodes.len()];
        for i in 0..nodes.len() {
            inside[i] = is_document(nodes[i].role) || nodes[i].parent.is_some_and(|p| inside[p]);
            if inside[i] && let Some(r) = &mut nodes[i].rect {
                *r = smaller(*r, zoom);
            }
        }
    }

    /// The parts that change, for the objects that need them.
    fn details(&self, ask: &mut Ask, nodes: &mut [Node], coordinates: Args, want: impl Fn(&Node) -> Want) {
        let wants: Vec<Want> = nodes.iter().map(want).collect();
        let mut calls = vec![];
        for (n, w) in nodes.iter().zip(&wants) {
            let o = &n.obj;
            if w.name {
                calls.push(property(o, ACCESSIBLE, "Name"));
            }
            if w.states {
                calls.push(call(o, ACCESSIBLE, "GetState", Args::new()));
            }
            if w.rect {
                calls.push(call(o, COMPONENT, "GetExtents", coordinates.clone()));
            }
            if w.text {
                calls.push(call(o, TEXT, "GetText", Args::new().i32(0).i32(-1)));
            }
            if may_type(n.role) {
                calls.push(call(o, ACCESSIBLE, "GetRole", Args::new()));
            }
        }
        let mut replies = ask.all(&calls).into_iter();
        let mut next = || replies.next().unwrap_or(Err(Fail::Closed));
        for (n, w) in nodes.iter_mut().zip(&wants) {
            if w.name {
                n.name = string_property(next()).unwrap_or_default();
            }
            if w.states {
                n.states = states(next()).unwrap_or(0);
            }
            if w.rect {
                n.rect = rect(next());
            }
            if w.text {
                n.text = string(next()).unwrap_or_default();
            }
            if may_type(n.role) {
                // "Show password" turns a field into another kind and back. Not
                // knowing which it is now counts as a password.
                n.role = next().ok().and_then(|mut b| b.u32()).unwrap_or(role::PASSWORD_TEXT);
            }
        }
        self.values(ask, nodes);
    }

    /// What is in fields, sliders and lists. Never a password: the roles were
    /// asked again just before this.
    fn values(&self, ask: &mut Ask, nodes: &mut [Node]) {
        #[derive(PartialEq)]
        enum Get {
            Attributes,
            Text,
            Number,
            Choice,
            Length,
        }
        let mut calls = vec![];
        let mut gets = vec![];
        for (i, n) in nodes.iter().enumerate() {
            let typed = is_field(n.role) || (class(n.role) != Class::Words && n.has(state::EDITABLE));
            if n.role == role::PASSWORD_TEXT {
                gets.push((i, Get::Attributes));
                calls.push(call(&n.obj, ACCESSIBLE, "GetAttributes", Args::new()));
            } else if n.role == role::TERMINAL {
                gets.push((i, Get::Length));
                calls.push(property(&n.obj, TEXT, "CharacterCount"));
            } else if matches!(n.role, role::SLIDER | role::SPIN_BUTTON | role::PROGRESS_BAR) {
                gets.push((i, Get::Number));
                calls.push(property(&n.obj, VALUE, "CurrentValue"));
            } else if typed || n.role == role::COMBO_BOX {
                gets.push((i, Get::Attributes));
                calls.push(call(&n.obj, ACCESSIBLE, "GetAttributes", Args::new()));
                if typed {
                    gets.push((i, Get::Text));
                    calls.push(call(&n.obj, TEXT, "GetText", Args::new().i32(0).i32(-1)));
                } else {
                    gets.push((i, Get::Choice));
                    calls.push(matching(&n.obj, state::SELECTED));
                }
            }
        }
        let replies = ask.all(&calls);
        drop(calls);
        let mut chosen = vec![];
        let mut terminals = vec![];
        for ((i, get), reply) in gets.into_iter().zip(replies) {
            let n = &mut nodes[i];
            match get {
                Get::Attributes => {
                    let (placeholder, value) = attributes(reply);
                    if !placeholder.is_empty() {
                        n.hint = placeholder;
                    }
                    if !value.is_empty() && n.role != role::PASSWORD_TEXT {
                        n.value = Some(value);
                    }
                }
                Get::Text => n.value = string(reply).map(|t| t.replace('\u{fffc}', " ")).or(n.value.take()),
                Get::Number => n.value = number_property(reply).map(plain_number),
                Get::Choice => {
                    if let Some(o) = objects(reply).and_then(|v| v.into_iter().next()) {
                        chosen.push((i, o));
                    }
                }
                Get::Length => terminals.push((i, number_property(reply).unwrap_or(0.0) as i32)),
            }
        }
        if chosen.is_empty() && terminals.is_empty() {
            return;
        }
        let objs: Vec<Obj> = terminals.iter().map(|(i, _)| nodes[*i].obj.clone()).collect();
        let mut calls: Vec<Call> = chosen.iter().map(|(_, o)| property(o, ACCESSIBLE, "Name")).collect();
        for (o, (_, n)) in objs.iter().zip(&terminals) {
            calls.push(call(o, TEXT, "GetText", Args::new().i32((n - TERMINAL_TAIL).max(0)).i32(*n)));
        }
        let mut replies = ask.all(&calls).into_iter();
        for (i, _) in &chosen {
            if let Some(name) = replies.next().and_then(string_property).filter(|n| !n.is_empty()) {
                nodes[*i].value = Some(name);
            }
        }
        for (i, _) in &terminals {
            nodes[*i].value = replies.next().and_then(string);
        }
    }

    /// GTK 4: its whole tree in one answer. It only holds objects that were
    /// asked for before, so new branches are opened up first.
    fn handed_over(&self, ask: &mut Ask, frame: &Obj, wanted: u64, w: &Window) -> Vec<Node> {
        let cache = Obj { bus: frame.bus.clone(), path: "/org/a11y/atspi/cache".into() };
        let mut items = vec![];
        for _ in 0..4 {
            let reply = ask.one(call(&cache, "org.a11y.atspi.Cache", "GetItems", Args::new()));
            items = reply.ok().and_then(|mut b| b.array(8, item)).unwrap_or_default();
            if items.is_empty() {
                return self.walked(ask, frame, wanted);
            }
            let have: HashSet<&Obj> = items.iter().map(|i| &i.node.obj).collect();
            let mut count: HashMap<&Obj, i32> = HashMap::new();
            for i in &items {
                *count.entry(&i.parent).or_default() += 1;
            }
            let mut open: Vec<Obj> = {
                let known = self.known();
                items
                    .iter()
                    .filter(|i| i.node.has(wanted) && i.children > count.get(&i.node.obj).copied().unwrap_or(0))
                    .filter(|i| known.expanded.get(&i.node.obj) != Some(&i.children))
                    .map(|i| i.node.obj.clone())
                    .collect()
            };
            if !have.contains(frame) {
                open.push(frame.clone());
            }
            if open.is_empty() {
                break;
            }
            let children: HashMap<&Obj, i32> = items.iter().map(|i| (&i.node.obj, i.children)).collect();
            self.known().expanded.extend(open.iter().map(|o| (o.clone(), children.get(o).copied().unwrap_or(-1))));
            let mut seen = 0;
            while !open.is_empty() && seen < MAX_NODES && !ask.timed_out {
                seen += open.len();
                let calls: Vec<Call> =
                    open.iter().map(|o| call(o, ACCESSIBLE, "GetChildren", Args::new())).collect();
                open = ask.all(&calls).into_iter().filter_map(objects).flatten().filter(|o| !have.contains(o)).collect();
            }
        }
        // Into reading order, from the window down, leaving out what is hidden.
        let mut kids: HashMap<&Obj, Vec<usize>> = HashMap::new();
        for (i, it) in items.iter().enumerate() {
            kids.entry(&it.parent).or_default().push(i);
        }
        // Its answer also keeps objects that have left the window. Where there
        // are more children than there should be, ask which are real. And what
        // is on a page of libadwaita's stack claims to be in the stack itself.
        for i in items.iter().filter(|i| i.children == 0) {
            kids.remove(&i.node.obj);
        }
        let unsure: Vec<&Obj> = items
            .iter()
            .filter(|i| i.node.has(wanted))
            .filter(|i| {
                let found = kids.get(&i.node.obj).map_or(0, |k| k.len() as i32);
                found > i.children || i.node.page && found < i.children
            })
            .map(|i| &i.node.obj)
            .collect();
        let calls: Vec<Call> = unsure.iter().map(|o| call(o, ACCESSIBLE, "GetChildren", Args::new())).collect();
        let place: HashMap<&Obj, usize> = items.iter().enumerate().map(|(i, it)| (&it.node.obj, i)).collect();
        for (o, real) in unsure.iter().zip(ask.all(&calls)) {
            if let Some(real) = objects(real) {
                kids.insert(o, real.iter().filter_map(|r| place.get(r).copied()).collect());
            }
        }
        for k in kids.values_mut() {
            k.sort_by_key(|i| items[*i].at);
        }
        let mut nodes: Vec<Node> = vec![];
        let mut stack: Vec<(usize, Option<usize>)> =
            items.iter().position(|i| i.node.obj == *frame).map(|i| (i, None)).into_iter().collect();
        while let Some((i, parent)) = stack.pop() {
            let n = &items[i].node;
            if !n.has(wanted) || nodes.len() >= MAX_NODES {
                continue;
            }
            let me = nodes.len();
            nodes.push(Node { parent, ..n.clone() });
            stack.extend(kids.get(&n.obj).into_iter().flatten().rev().map(|k| (*k, Some(me))));
        }
        // Where the words in a button are does not matter.
        let mut covered = vec![false; nodes.len()];
        for i in 0..nodes.len() {
            covered[i] = nodes[i].parent.is_some_and(|p| covered[p] || class(nodes[p].role) == Class::Control);
        }
        let covered: HashSet<Obj> =
            nodes.iter().zip(covered).filter(|(_, c)| *c).map(|(n, _)| n.obj.clone()).collect();
        // Boxes are measured once: see `line_up`.
        let measured: HashSet<Obj> = {
            let known = self.known();
            nodes.iter().filter(|n| known.shift.contains_key(&n.obj)).map(|n| n.obj.clone()).collect()
        };
        self.details(ask, &mut nodes, Args::new().u32(1), |n| Want {
            rect: class(n.role) == Class::Control
                || (class(n.role) == Class::Words && !covered.contains(&n.obj))
                || (class(n.role) == Class::Holder && (n.page || !measured.contains(&n.obj)))
                || matches!(n.role, role::SCROLL_PANE | role::FRAME)
                || n.has(state::FOCUSABLE),
            ..Want::default()
        });
        self.line_up(&mut nodes, w);
        self.name_after_id(ask, &mut nodes);
        nodes
    }

    /// Buttons with only an icon, and no name for those who cannot see it,
    /// usually still have one for the programmer: "show_sidebar_button".
    fn name_after_id(&self, ask: &mut Ask, nodes: &mut [Node]) {
        let nameless: Vec<usize> = (0..nodes.len())
            .filter(|i| {
                let n = &nodes[*i];
                matches!(n.role, role::BUTTON | role::TOGGLE_BUTTON) && n.name.is_empty() && n.hint.is_empty()
            })
            .collect();
        let calls: Vec<Call> = nameless.iter().map(|i| property(&nodes[*i].obj, ACCESSIBLE, "AccessibleId")).collect();
        let ids: Vec<_> = ask.all(&calls).into_iter().map(string_property).collect();
        for (i, id) in nameless.into_iter().zip(ids) {
            // GTK makes up "___object_3___" where there is none.
            if let Some(id) = id.filter(|id| !id.starts_with("___")) {
                nodes[i].hint = id.replace(['_', '-'], " ");
            }
        }
    }

    /// Any other toolkit: level by level.
    fn walked(&self, ask: &mut Ask, frame: &Obj, wanted: u64) -> Vec<Node> {
        let mut found: Vec<Node> = vec![];
        let mut level: Vec<(Obj, Option<usize>)> = vec![(frame.clone(), None)];
        let mut seen: HashSet<Obj> = HashSet::from([frame.clone()]);
        while !level.is_empty() && found.len() < MAX_NODES && !ask.timed_out {
            let calls: Vec<Call> = level
                .iter()
                .flat_map(|(o, _)| {
                    [
                        call(o, ACCESSIBLE, "GetRole", Args::new()),
                        call(o, ACCESSIBLE, "GetState", Args::new()),
                        property(o, ACCESSIBLE, "Name"),
                        property(o, ACCESSIBLE, "Description"),
                        call(o, ACCESSIBLE, "GetChildren", Args::new()),
                        call(o, COMPONENT, "GetExtents", Args::new().u32(1)),
                    ]
                })
                .collect();
            let mut replies = ask.all(&calls).into_iter();
            drop(calls);
            let mut next = || replies.next().unwrap_or(Err(Fail::Closed));
            let mut below = vec![];
            for (obj, parent) in level {
                let r = next().ok().and_then(|mut b| b.u32());
                let n = Node {
                    obj,
                    parent,
                    role: r.unwrap_or(0),
                    states: states(next()).unwrap_or(0),
                    name: string_property(next()).unwrap_or_default(),
                    hint: string_property(next()).unwrap_or_default(),
                    ..Default::default()
                };
                let kids = objects(next()).unwrap_or_default();
                let n = Node { rect: rect(next()), ..n };
                if r.is_none() || (parent.is_some() && !n.has(wanted)) {
                    continue;
                }
                if n.role != role::PASSWORD_TEXT {
                    below.extend(kids.into_iter().filter(|k| seen.insert(k.clone())).map(|k| (k, Some(found.len()))));
                }
                found.push(n);
            }
            level = below;
        }
        let mut nodes = depth_first(found);
        self.values(ask, &mut nodes);
        nodes
    }

    /// GTK 4 forgets the padding of everything around an object when it says
    /// where that is, so things are reported up to 20 pixels off. The padding
    /// still shows in the sizes: what is in a box sits in its middle, so the
    /// space left over says how far in it starts. Worked out once for each box.
    fn line_up(&self, nodes: &mut [Node], w: &Window) {
        let mut kids: Vec<Option<Rect>> = vec![None; nodes.len()];
        for n in nodes.iter() {
            if let (Some(p), Some(r)) = (n.parent, n.rect.filter(|r| r.w > 0 && r.h > 0)) {
                kids[p] = Some(kids[p].map_or(r, |k| around(k, r)));
            }
        }
        let mut known = self.known();
        let mut shift = vec![(0, 0); nodes.len()];
        for i in 0..nodes.len() {
            let before = nodes[i].parent.map_or((0, 0), |p| shift[p]);
            shift[i] = match known.shift.get(&nodes[i].obj) {
                Some(s) => *s,
                None => {
                    let own = match (nodes[i].rect, kids[i]) {
                        (Some(r), Some(k)) => (padding(r.x, r.w, k.x, k.w), padding(r.y, r.h, k.y, k.h)),
                        _ => (None, None),
                    };
                    // A list longer than its window says nothing about its top;
                    // its sides are the best guess, and the other way round.
                    let own = (own.0.or(own.1).unwrap_or(0), own.1.or(own.0).unwrap_or(0));
                    // A menu says where its content is, arrow and shadow counted.
                    let own = if nodes[i].role == role::MENU { (0, 0) } else { own };
                    let s = (before.0 + own.0, before.1 + own.1);
                    if nodes[i].rect.is_some() {
                        known.shift.insert(nodes[i].obj.clone(), s);
                    }
                    s
                }
            };
        }
        drop(known);
        // The shadow around a floating window is part of GTK's window but not
        // of Hyprland's.
        let shadow = match nodes.first().and_then(|n| n.rect) {
            Some(f) if f.w > w.rect.w && f.h > w.rect.h => ((f.w - w.rect.w) / 2, (f.h - w.rect.h) / 2),
            _ => (0, 0),
        };
        // A stack's hidden pages call themselves showing, but have no place.
        let mut hidden = vec![false; nodes.len()];
        for i in 0..nodes.len() {
            let parent = nodes[i].parent;
            hidden[i] = parent.is_some_and(|p| hidden[p]) || (nodes[i].page && nodes[i].rect.is_none());
            let s = parent.map_or((0, 0), |p| shift[p]);
            nodes[i].rect = nodes[i].rect.filter(|_| !hidden[i]).map(|r| Rect {
                x: r.x + s.0 - shadow.0,
                y: r.y + s.1 - shadow.1,
                ..r
            });
            if hidden[i] {
                nodes[i].name.clear();
            }
        }
    }

    /// One object as it is now, without its children. None once it is gone.
    pub fn node(&self, obj: &Obj, w: &Window) -> Option<(Node, Toolkit)> {
        let mut ask = self.ask().ok()?;
        let out = self.node_with(&mut ask, obj, w);
        self.done(ask);
        out
    }

    fn node_with(&self, ask: &mut Ask, obj: &Obj, w: &Window) -> Option<(Node, Toolkit)> {
        let app = self.apps(ask, w.pid).into_iter().find(|a| a.bus == obj.bus)?;
        let browser = matches!(app.toolkit, Toolkit::Gecko | Toolkit::Chromium);
        let coordinates = Args::new().u32(if browser && !w.xwayland { 0 } else { 1 });
        let mut replies = ask
            .all(&[
                call(obj, ACCESSIBLE, "GetRole", Args::new()),
                call(obj, ACCESSIBLE, "GetState", Args::new()),
                property(obj, ACCESSIBLE, "Name"),
                property(obj, ACCESSIBLE, "Description"),
                call(obj, COMPONENT, "GetExtents", coordinates),
                property(obj, ACCESSIBLE, "Parent"),
            ])
            .into_iter();
        let mut next = || replies.next().unwrap_or(Err(Fail::Closed));
        let mut n = Node { obj: obj.clone(), role: next().ok()?.u32()?, states: states(next())?, ..Default::default() };
        n.name = string_property(next()).unwrap_or_default();
        n.hint = string_property(next()).unwrap_or_default();
        n.rect = rect(next());
        let parent = next().ok().and_then(|mut b| b.variant().and_then(|_| b.obj())).map(to_obj);
        if n.has(state::DEFUNCT) {
            return None;
        }
        if app.toolkit == Toolkit::Chromium && self.in_page(obj)
            && let (Some(z), Some(r)) = (self.known().zoom.get(&obj.bus), &mut n.rect)
        {
            *r = smaller(*r, *z);
        }
        if let (Toolkit::Gtk4, Some(p), Some(r)) = (app.toolkit, parent, &mut n.rect)
            && let Some(s) = self.known().shift.get(&p)
        {
            r.x += s.0;
            r.y += s.1;
        }
        let mut one = [n];
        self.values(ask, &mut one);
        let [n] = one;
        Some((n, app.toolkit))
    }

    /// Is it part of a web page? Goes by what was learned while reading.
    fn in_page(&self, obj: &Obj) -> bool {
        let known = self.known();
        if known.away.contains_key(obj) {
            return true;
        }
        let mut at = known.fixed.get(obj);
        for _ in 0..200 {
            let Some(f) = at else { break };
            if is_document(f.role) {
                return true;
            }
            at = known.fixed.get(&f.parent);
        }
        false
    }

    /// The object with keyboard focus, where one question finds it.
    /// Err: this toolkit has no such question.
    pub fn focused(&self, w: &Window) -> Result<Option<(Node, Toolkit)>, ()> {
        let mut ask = self.ask().map_err(|_| ())?;
        let out = self.focused_with(&mut ask, w);
        self.done(ask);
        out
    }

    fn focused_with(&self, ask: &mut Ask, w: &Window) -> Result<Option<(Node, Toolkit)>, ()> {
        let (app, frame) = self.frame(ask, w).ok_or(())?;
        if !matches!(app.toolkit, Toolkit::Gecko | Toolkit::Chromium) {
            return Err(());
        }
        let found = objects(ask.one(matching(&frame, state::FOCUSED))).unwrap_or_default();
        // The page itself has focus together with what is focused in it.
        for o in found.iter().rev() {
            if let Some((n, t)) = self.node_with(ask, o, w)
                && !is_document(n.role)
                && n.role != role::FRAME
            {
                return Ok(Some((n, t)));
            }
        }
        Ok(None)
    }

    /// Does the object's own press action.
    pub fn press(&self, obj: &Obj) -> Result<(), String> {
        let mut ask = self.ask()?;
        let out = self.press_with(&mut ask, obj);
        self.done(ask);
        let mut known = self.known();
        let toolkit = known.apps.values().flatten().find(|a| a.bus == obj.bus).map(|a| a.toolkit);
        // GTK 4 first shows the button pressed down for a quarter of a second,
        // Qt for a tenth; only then does it do anything.
        let wait = match toolkit {
            Some(Toolkit::Gtk4) => 300,
            Some(Toolkit::Other) => 160,
            _ => 0,
        };
        known.pressed = out.is_ok().then(|| Instant::now() + Duration::from_millis(wait));
        out
    }

    /// Something pressed may not have done anything yet.
    pub fn still_pressing(&self) -> bool {
        self.known().pressed.is_some_and(|until| Instant::now() < until)
    }

    fn press_with(&self, ask: &mut Ask, obj: &Obj) -> Result<(), String> {
        let known = self.known().press.get(obj).copied();
        let action = match known {
            Some(a) => a,
            None => {
                let n = number_property(ask.one(property(obj, ACTION, "NActions"))).unwrap_or(0.0) as i32;
                // One name at a time, never GetActions: some GTK 3 versions
                // answer that wrongly and crash (found by Freefall, MIT).
                let calls: Vec<Call> =
                    (0..n.clamp(0, 16)).map(|i| call(obj, ACTION, "GetName", Args::new().i32(i))).collect();
                let names: Vec<String> =
                    ask.all(&calls).into_iter().map(|r| string(r).unwrap_or_default().to_lowercase()).collect();
                let a = press_action(&names);
                if !ask.timed_out {
                    self.known().press.insert(obj.clone(), a);
                }
                a
            }
        };
        let action = action.ok_or("it has no press action")?;
        match ask.one(call(obj, ACTION, "DoAction", Args::new().i32(action))) {
            Ok(mut b) => b.bool().filter(|yes| *yes).map(|_| ()).ok_or("it did not accept the press".into()),
            // It was sent: an application that opens a dialog may answer late,
            // and pressing again would be worse than believing it.
            Err(Fail::Timeout) => Ok(()),
            Err(Fail::Closed) => Err("the accessibility bus closed".into()),
            _ => Err("it did not accept the press".into()),
        }
    }

    pub fn grab_focus(&self, obj: &Obj) -> Result<(), String> {
        self.yes(call(obj, COMPONENT, "GrabFocus", Args::new()), "it did not take the focus")
    }

    pub fn scroll_to(&self, obj: &Obj) -> Result<(), String> {
        /// ATSPI_SCROLL_ANYWHERE: whatever way brings it into view.
        const ANYWHERE: u32 = 6;
        let scrolled = self.yes(call(obj, COMPONENT, "ScrollTo", Args::new().u32(ANYWHERE)), "it cannot be scrolled to");
        if scrolled.is_ok() {
            return Ok(());
        }
        // GTK's lists have an action for it; elsewhere focus scrolls too.
        let mut ask = self.ask()?;
        let name = string(ask.one(call(obj, ACTION, "GetName", Args::new().i32(0))));
        self.done(ask);
        if name.as_deref() == Some("listitem.scroll-to") {
            return self.yes(call(obj, ACTION, "DoAction", Args::new().i32(0)), "it cannot be scrolled to");
        }
        self.grab_focus(obj).map_err(|_| "it cannot be scrolled to".to_string())
    }

    fn yes(&self, c: Call, no: &str) -> Result<(), String> {
        let mut ask = self.ask()?;
        let reply = ask.one(c);
        self.done(ask);
        if reply.is_ok_and(|mut b| b.bool() == Some(true)) { Ok(()) } else { Err(no.to_string()) }
    }
}

/// The action that does what a click would. The order, and choosing only from
/// known names, follow Freefall (MIT): the first action of an unknown object
/// could do anything.
fn press_action(names: &[String]) -> Option<i32> {
    const PRESSES: [&str; 13] = [
        "click", "press", "activate", "toggle", "jump", "open", "check", "uncheck", "select", "switch", "clicked",
        "expand or collapse", "dodefault",
    ];
    PRESSES.iter().find_map(|p| names.iter().position(|n| n == p)).map(|i| i as i32)
}

/// The rectangle around both.
fn around(a: Rect, b: Rect) -> Rect {
    let (x, y) = (a.x.min(b.x), a.y.min(b.y));
    Rect { x, y, w: (a.x + a.w).max(b.x + b.w) - x, h: (a.y + a.h).max(b.y + b.h) - y }
}

/// How far in a box's content starts, going by the space around it; None when
/// that space is not padding.
fn padding(box_at: i32, box_size: i32, at: i32, size: i32) -> Option<i32> {
    /// More than this is content that does not fill its box.
    const MOST: i32 = 24;
    let p = (box_size - size) / 2 - (at - box_at);
    (size <= box_size && (0..=MOST).contains(&p)).then_some(p)
}

fn smaller(r: Rect, by: f64) -> Rect {
    let at = |v: i32| (v as f64 / by).round() as i32;
    let (x, y) = (at(r.x), at(r.y));
    Rect { x, y, w: at(r.x + r.w) - x, h: at(r.y + r.h) - y }
}

/// Roles that can turn into a password field and back.
fn may_type(r: u32) -> bool {
    is_field(r) || matches!(r, role::PASSWORD_TEXT | role::COMBO_BOX)
}

#[derive(Default, Clone, Copy)]
struct Want {
    name: bool,
    states: bool,
    rect: bool,
    text: bool,
}

/// One entry of GTK's answer: ((so)(so)(so)iiassusau).
struct Item {
    node: Node,
    parent: Obj,
    at: i32,
    children: i32,
}

fn item(b: &mut Body) -> Option<Item> {
    let obj = to_obj(b.obj()?);
    b.obj()?;
    let parent = to_obj(b.obj()?);
    let (at, children) = (b.i32()?, b.i32()?);
    let can = b.array(4, Body::str)?;
    let name = b.str()?;
    let role = b.u32()?;
    let hint = b.str()?;
    let words = b.array(4, Body::u32)?;
    let states = words.first().copied().unwrap_or(0) as u64 | (words.get(1).copied().unwrap_or(0) as u64) << 32;
    // Every widget has actions; a stack's page is not a widget.
    let page = class(role) == Class::Holder && role != role::APPLICATION && !can.iter().any(|i| i == ACTION);
    Some(Item { node: Node { obj, role, states, name, hint, page, ..Default::default() }, parent, at, children })
}

/// Level order to reading order.
fn depth_first(found: Vec<Node>) -> Vec<Node> {
    let mut kids: Vec<Vec<usize>> = vec![vec![]; found.len()];
    for (i, n) in found.iter().enumerate() {
        if let Some(p) = n.parent {
            kids[p].push(i);
        }
    }
    let mut out: Vec<Node> = Vec::with_capacity(found.len());
    let mut stack = if found.is_empty() { vec![] } else { vec![(0, None)] };
    while let Some((i, parent)) = stack.pop() {
        let me = out.len();
        out.push(Node { parent, ..found[i].clone() });
        stack.extend(kids[i].iter().rev().map(|k| (*k, Some(me))));
    }
    out
}

fn link(nodes: &mut [Node]) {
    for i in 0..nodes.len() {
        if let Some(p) = nodes[i].parent {
            nodes[p].kids.push(i);
        }
    }
}

/// Whether a width is in the screen's own pixels and not the desktop's points,
/// judged against the window it fills.
fn in_screen_pixels(wide: i32, window_wide: i32, scale: f64) -> bool {
    scale > 1.01 && f64::from(wide) > f64::from(window_wide) * (1.0 + scale) / 2.0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_known_presses_are_chosen() {
        let names = |n: &[&str]| n.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert_eq!(press_action(&names(&["showcontextmenu", "press"])), Some(1));
        assert_eq!(press_action(&names(&["toggle", "click"])), Some(1));
        assert_eq!(press_action(&names(&["delete"])), None);
        assert_eq!(press_action(&[]), None);
    }

    #[test]
    fn padding_is_what_centres_the_content() {
        // Measured on Nautilus: a header bar, and a grid of files.
        assert_eq!(padding(-1, 575, -1, 561), Some(7));
        assert_eq!(padding(0, 573, 15, 506), Some(18));
        // Margins are already counted, and a short row does not fill its box.
        assert_eq!(padding(0, 100, 12, 76), Some(0));
        assert_eq!(padding(0, 573, 0, 40), None);
        assert_eq!(padding(0, 100, 0, 300), None);
    }

    #[test]
    fn what_is_parked_beside_the_page_cannot_be_reached() {
        let page = Rect { x: 0, y: 80, w: 1000, h: 500 };
        let at = |x, y, w| Rect { x, y, w, h: w };
        assert!(reachable(role::LINK, at(10, 4000, 50), page) && reachable(role::LINK, at(10, -900, 50), page));
        assert!(!reachable(role::LINK, at(-9999, 90, 50), page) && !reachable(role::LINK, at(1000, 90, 50), page));
        assert!(!reachable(role::LINK, at(10, 90, 1), page) && reachable(role::CHECK_BOX, at(10, 90, 1), page));
    }

    #[test]
    fn a_whole_window_in_screen_pixels_is_noticed() {
        assert!(in_screen_pixels(1914, 1196, 1.6));
        assert!(!in_screen_pixels(1196, 1196, 1.6));
        assert!(!in_screen_pixels(900, 1196, 1.6));
        assert!(!in_screen_pixels(1196, 1196, 1.0));
    }

    #[test]
    fn page_places_are_scaled_back() {
        assert_eq!(smaller(Rect { x: 101, y: 266, w: 287, h: 35 }, 1.6), Rect { x: 63, y: 166, w: 180, h: 22 });
    }
}
