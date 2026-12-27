//! The virtual keyboard and pointer: one Wayland connection that stays open.
use crate::keys::{self, Change, Chord, Extra, Mods};
use crate::paste::Clipboard;
use pilot_desktop::{Cancel, Rect};
use rustix::event::{PollFd, PollFlags, poll};
use std::io::Write;
use std::os::fd::AsFd;
use std::sync::{Mutex, MutexGuard};
use std::time::{Duration, Instant};
use wayland_client::globals::{GlobalListContents, registry_queue_init};
use wayland_client::protocol::{wl_callback, wl_keyboard, wl_pointer, wl_registry, wl_seat};
use wayland_client::{Connection, Dispatch, EventQueue, QueueHandle, delegate_noop};
use wayland_protocols_misc::zwp_virtual_keyboard_v1::client::{
    zwp_virtual_keyboard_manager_v1::ZwpVirtualKeyboardManagerV1, zwp_virtual_keyboard_v1::ZwpVirtualKeyboardV1,
};
use wayland_protocols_wlr::virtual_pointer::v1::client::{
    zwlr_virtual_pointer_manager_v1::ZwlrVirtualPointerManagerV1, zwlr_virtual_pointer_v1::ZwlrVirtualPointerV1,
};

/// Between two keys. Apps keep up without it; it leaves the compositor time for
/// its own work, and Stop time to take effect.
const KEY_GAP: Duration = Duration::from_micros(250);
/// The compositor confirms it has everything up to here this often.
const KEYS_PER_SYNC: usize = 24;
const NO_ANSWER: &str = "the desktop did not take the input, try again";

#[derive(Default)]
struct State {
    synced: u32,
}

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
    fn event(_: &mut Self, _: &wl_registry::WlRegistry, _: wl_registry::Event, _: &GlobalListContents, _: &Connection, _: &QueueHandle<Self>) {}
}
impl Dispatch<wl_callback::WlCallback, u32> for State {
    fn event(state: &mut Self, _: &wl_callback::WlCallback, _: wl_callback::Event, n: &u32, _: &Connection, _: &QueueHandle<Self>) {
        state.synced = *n;
    }
}
delegate_noop!(State: ignore wl_seat::WlSeat);
delegate_noop!(State: ZwpVirtualKeyboardManagerV1);
delegate_noop!(State: ZwpVirtualKeyboardV1);
delegate_noop!(State: ZwlrVirtualPointerManagerV1);
delegate_noop!(State: ZwlrVirtualPointerV1);

struct Link {
    conn: Connection,
    queue: EventQueue<State>,
    seat: wl_seat::WlSeat,
    keyboards: ZwpVirtualKeyboardManagerV1,
    state: State,
    asked: u32,
    keyboard: ZwpVirtualKeyboardV1,
    pointer: ZwlrVirtualPointerV1,
    extra: Extra,
    start: Instant,
    keys_down: Vec<u32>,
    buttons_down: Vec<u32>,
    /// When the last key went out: apps read a keymap change a moment later.
    typed: Instant,
}

/// The socket named in the environment, else the newest one there is: a
/// compositor that restarted may have another name.
pub(crate) fn open() -> Result<Connection, String> {
    if let Ok(c) = Connection::connect_to_env() {
        return Ok(c);
    }
    let dir = std::env::var_os("XDG_RUNTIME_DIR").ok_or("no desktop session")?;
    let mut found: Vec<_> = std::fs::read_dir(dir)
        .map_err(|e| e.to_string())?
        .flatten()
        .filter(|f| f.file_name().to_str().is_some_and(|n| n.starts_with("wayland-") && !n.ends_with(".lock")))
        .filter_map(|f| Some((f.metadata().ok()?.modified().ok()?, f.path())))
        .collect();
    found.sort();
    found
        .iter()
        .rev()
        .find_map(|(_, path)| Connection::from_socket(std::os::unix::net::UnixStream::connect(path).ok()?).ok())
        .ok_or_else(|| "the desktop is not running".into())
}

impl Link {
    fn connect() -> Result<Link, String> {
        let conn = open()?;
        let (globals, queue) = registry_queue_init::<State>(&conn).map_err(|e| e.to_string())?;
        let q = queue.handle();
        let seat: wl_seat::WlSeat = globals.bind(&q, 1..=1, ()).map_err(|e| e.to_string())?;
        let keyboards: ZwpVirtualKeyboardManagerV1 = globals.bind(&q, 1..=1, ()).map_err(|_| "this desktop has no virtual keyboard")?;
        let pointers: ZwlrVirtualPointerManagerV1 = globals.bind(&q, 1..=1, ()).map_err(|_| "this desktop has no virtual pointer")?;
        let keyboard = keyboards.create_virtual_keyboard(&seat, &q, ());
        let pointer = pointers.create_virtual_pointer(Some(&seat), &q, ());
        let now = Instant::now();
        let mut link = Link {
            conn, queue, seat, keyboards, state: State::default(), asked: 0, keyboard, pointer, extra: Extra::default(), start: now,
            keys_down: vec![], buttons_down: vec![], typed: now,
        };
        link.put_keymap()?;
        link.sync()?;
        Ok(link)
    }

    fn time(&self) -> u32 {
        // Not 0: some apps take that for "no time given".
        self.start.elapsed().as_millis() as u32 + 1
    }

    /// Hyprland tells apps about a keyboard's first keymap only, so new
    /// characters come on a new keyboard.
    fn send_keymap(&mut self) -> Result<(), String> {
        let new = self.keyboards.create_virtual_keyboard(&self.seat, &self.queue.handle(), ());
        std::mem::replace(&mut self.keyboard, new).destroy();
        self.put_keymap()
    }

    fn put_keymap(&mut self) -> Result<(), String> {
        let text = self.extra.keymap() + "\0";
        let fd = rustix::fs::memfd_create("pilot-keymap", rustix::fs::MemfdFlags::CLOEXEC).map_err(|e| e.to_string())?;
        let mut file = std::fs::File::from(fd);
        file.write_all(text.as_bytes()).map_err(|e| e.to_string())?;
        self.keyboard.keymap(wl_keyboard::KeymapFormat::XkbV1 as u32, file.as_fd(), text.len() as u32);
        self.keyboard.modifiers(0, 0, 0, 0);
        self.flush()
    }

    fn flush(&self) -> Result<(), String> {
        self.conn.flush().map_err(|e| e.to_string())
    }

    /// Waits until the compositor has handled everything sent so far.
    fn sync(&mut self) -> Result<(), String> {
        self.asked += 1;
        self.conn.display().sync(&self.queue.handle(), self.asked);
        let limit = Instant::now() + Duration::from_secs(3);
        loop {
            self.queue.dispatch_pending(&mut self.state).map_err(|e| e.to_string())?;
            if self.state.synced == self.asked {
                return Ok(());
            }
            self.flush()?;
            let Some(read) = self.queue.prepare_read() else { continue };
            let fd = read.connection_fd();
            let wait = rustix::time::Timespec { tv_sec: 0, tv_nsec: 100_000_000 };
            let ready = poll(&mut [PollFd::new(&fd, PollFlags::IN)], Some(&wait));
            if matches!(ready, Ok(n) if n > 0) {
                read.read().map_err(|e| e.to_string())?;
            }
            if Instant::now() > limit {
                return Err(NO_ANSWER.into());
            }
        }
    }

    fn key(&mut self, code: u32, down: bool) {
        self.keys_down.retain(|&k| k != code);
        if down {
            self.keys_down.push(code);
        }
        self.keyboard.key(self.time(), code, down as u32);
        self.typed = Instant::now();
    }

    /// Presses or lets go of modifiers. Wayland apps read the state, X11 apps
    /// the keys, so both are sent.
    fn mods(&mut self, from: Mods, to: Mods) {
        for code in from.codes().filter(|c| !to.codes().any(|t| t == *c)) {
            self.key(code, false);
        }
        for code in to.codes().filter(|c| !from.codes().any(|f| f == *c)) {
            self.key(code, true);
        }
        self.keyboard.modifiers(to.bits(), 0, 0, 0);
    }

    fn button(&mut self, code: u32, down: bool) {
        self.buttons_down.retain(|&b| b != code);
        if down {
            self.buttons_down.push(code);
        }
        let state = if down { wl_pointer::ButtonState::Pressed } else { wl_pointer::ButtonState::Released };
        self.pointer.button(self.time(), code, state);
        self.pointer.frame();
    }

    fn release(&mut self) {
        for code in std::mem::take(&mut self.buttons_down) {
            self.button(code, false);
        }
        for code in std::mem::take(&mut self.keys_down) {
            self.key(code, false);
        }
        self.keyboard.modifiers(0, 0, 0, 0);
        let _ = self.flush();
    }
}

/// Which way the wheel turns.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Dir {
    Up,
    Down,
    Left,
    Right,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Button {
    Left,
    Right,
    Middle,
}

impl Button {
    fn code(self) -> u32 {
        match self {
            Button::Left => 0x110,
            Button::Right => 0x111,
            Button::Middle => 0x112,
        }
    }
}

pub(crate) struct Input {
    link: Mutex<Option<Link>>,
}

impl Input {
    pub fn connect() -> Result<Input, String> {
        Ok(Input { link: Mutex::new(Some(Link::connect()?)) })
    }

    fn lock(&self) -> MutexGuard<'_, Option<Link>> {
        self.link.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Runs one short step. The lock is let go between steps, so `release_all`
    /// gets through while a long text is being typed.
    fn step<T>(&self, f: impl FnOnce(&mut Link) -> Result<T, String>) -> Result<T, String> {
        let mut slot = self.lock();
        if slot.is_none() {
            *slot = Some(Link::connect()?);
        }
        let done = f(slot.as_mut().unwrap());
        if done.is_err() {
            *slot = None;
        }
        done
    }

    /// Makes sure someone is listening: the compositor may have restarted.
    pub fn ready(&self) -> Result<(), String> {
        self.step(|l| l.sync()).or_else(|_| self.step(|l| l.sync()))
    }

    pub fn release_all(&self) {
        if let Some(link) = self.lock().as_mut() {
            link.release();
        }
    }

    /// `each` is asked before every character and may stop the typing.
    /// `paste_emoji`: the app cannot take them from a keyboard, and needs this long
    /// after it last looked at the clipboard.
    pub fn text(
        &self, text: &str, paste_emoji: Option<Duration>, cancel: &Cancel, mut each: impl FnMut(char) -> Result<(), String>,
    ) -> Result<(), String> {
        let wide = |c: char| c as u32 > 0xffff;
        let Some(settle) = paste_emoji.filter(|_| text.contains(wide)) else {
            return self.keys(text, cancel, &mut each);
        };
        let mut clipboard = Clipboard::open()?;
        let mut rest = text;
        let mut result = Ok(());
        while result.is_ok() && !rest.is_empty() {
            let (part, emoji) = if rest.starts_with(wide) {
                // Joiners and variation marks belong to the emoji around them.
                let end = rest.find(|c| !wide(c) && !matches!(c, '\u{200d}' | '\u{fe0f}' | '\u{20e3}'));
                (&rest[..end.unwrap_or(rest.len())], true)
            } else {
                (&rest[..rest.find(wide).unwrap_or(rest.len())], false)
            };
            result = if emoji {
                part.chars().try_for_each(&mut each).and_then(|_| {
                    clipboard.paste(part, settle, cancel, || self.chord(&keys::parse_chord("ctrl+v")?, 1, cancel))
                })
            } else {
                self.keys(part, cancel, &mut each)
            };
            rest = &rest[part.len()..];
        }
        clipboard.restore();
        result
    }

    fn keys(&self, text: &str, cancel: &Cancel, each: &mut impl FnMut(char) -> Result<(), String>) -> Result<(), String> {
        self.ready()?;
        let text: Vec<char> = text.chars().collect();
        let mut from = 0;
        while from < text.len() {
            // As much as fits in one keymap: nearly always all of it.
            let mut extra = vec![];
            let mut to = from;
            while to < text.len() {
                let c = text[to];
                if keys::ascii(c).is_none() && !extra.contains(&c) {
                    if extra.len() == keys::ROOM {
                        break;
                    }
                    extra.push(c);
                }
                to += 1;
            }
            let (typed, mut keymap) = self.step(|l| Ok((l.typed, l.extra.clone())))?;
            match keymap.add(&extra) {
                Change::None => {}
                change => {
                    if change == Change::Moved {
                        // What was typed before must have been read with the old keys.
                        crate::nap(Duration::from_millis(400).saturating_sub(typed.elapsed()), cancel)?;
                    }
                    self.step(|l| {
                        l.extra = keymap;
                        l.send_keymap()?;
                        l.sync()
                    })?;
                }
            }
            self.run_of_keys(&text[from..to], cancel, each)?;
            from = to;
        }
        Ok(())
    }

    fn run_of_keys(&self, text: &[char], cancel: &Cancel, each: &mut impl FnMut(char) -> Result<(), String>) -> Result<(), String> {
        let mut held = Mods::default();
        let mut result = Ok(());
        for (i, &c) in text.iter().enumerate() {
            if cancel.stopped() {
                result = Err("stopped".into());
                break;
            }
            result = each(c);
            if result.is_err() {
                break;
            }
            result = self.step(|l| {
                let plain = keys::ascii(c);
                let Some((code, shift)) = plain.or_else(|| l.extra.key(c)) else { return Err(format!("cannot type {c:?}")) };
                let want = Mods { shift, level3: plain.is_none(), ..Mods::default() };
                if want != held {
                    l.mods(held, want);
                    held = want;
                }
                l.key(code, true);
                l.key(code, false);
                if i % KEYS_PER_SYNC == KEYS_PER_SYNC - 1 { l.sync() } else { l.flush() }
            });
            if result.is_err() {
                break;
            }
            std::thread::sleep(KEY_GAP);
        }
        let end = self.step(|l| {
            l.mods(held, Mods::default());
            l.sync()
        });
        result.and(end)
    }

    pub fn chord(&self, chord: &Chord, times: u32, cancel: &Cancel) -> Result<(), String> {
        self.ready()?;
        for _ in 0..times {
            if cancel.stopped() {
                return Err("stopped".into());
            }
            self.step(|l| {
                if chord.key == "super" {
                    l.mods(Mods::default(), chord.mods);
                } else {
                    let code = keys::code(&chord.key).ok_or("no such key")?;
                    l.mods(Mods::default(), chord.mods);
                    l.key(code, true);
                    l.key(code, false);
                }
                l.mods(chord.mods, Mods::default());
                l.sync()
            })?;
        }
        Ok(())
    }

    /// Moves to a point in global logical pixels. `space` is the box around all monitors.
    pub fn move_to(&self, x: i32, y: i32, space: Rect) -> Result<(), String> {
        self.ready()?;
        self.step(|l| {
            // The middle of the pixel, in tenths.
            let at = |v: i32, from: i32, len: i32| ((v - from).clamp(0, len - 1) * 10 + 5) as u32;
            let (px, py) = (at(x, space.x, space.w), at(y, space.y, space.h));
            l.pointer.motion_absolute(l.time(), px, py, space.w as u32 * 10, space.h as u32 * 10);
            l.pointer.frame();
            l.sync()
        })
    }

    pub fn button(&self, button: Button, down: bool) -> Result<(), String> {
        self.step(|l| {
            l.button(button.code(), down);
            l.sync()
        })
    }

    pub fn click(&self, button: Button, count: u32) -> Result<(), String> {
        for n in 0..count {
            if n > 0 {
                // X11 apps take two clicks in the same millisecond for one.
                std::thread::sleep(Duration::from_millis(15));
            }
            self.button(button, true)?;
            self.button(button, false)?;
        }
        Ok(())
    }

    /// One notch of the wheel.
    pub fn wheel(&self, dir: Dir) -> Result<(), String> {
        let (axis, sign) = match dir {
            Dir::Up => (wl_pointer::Axis::VerticalScroll, -1),
            Dir::Down => (wl_pointer::Axis::VerticalScroll, 1),
            Dir::Left => (wl_pointer::Axis::HorizontalScroll, -1),
            Dir::Right => (wl_pointer::Axis::HorizontalScroll, 1),
        };
        self.step(|l| {
            l.pointer.axis_source(wl_pointer::AxisSource::Wheel);
            l.pointer.axis_discrete(l.time(), axis, 15.0 * sign as f64, sign);
            l.pointer.frame();
            l.sync()
        })
    }
}
