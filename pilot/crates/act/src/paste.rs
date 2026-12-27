//! Emoji for Chromium and Electron apps, which drop them when typed: a key
//! there holds one 16-bit character and an emoji needs two. They are pasted
//! instead, and what was on the clipboard is put back afterwards.
use crate::nap;
use pilot_desktop::Cancel;
use rustix::event::{PollFd, PollFlags, poll};
use std::io::{Read, Write};
use std::os::fd::{AsFd, OwnedFd};
use std::time::{Duration, Instant};
use wayland_client::globals::{GlobalListContents, registry_queue_init};
use wayland_client::protocol::{wl_registry, wl_seat};
use wayland_client::{Connection, Dispatch, EventQueue, Proxy, QueueHandle, delegate_noop, event_created_child};
use wayland_protocols_wlr::data_control::v1::client::{
    zwlr_data_control_device_v1::{self as device, ZwlrDataControlDeviceV1},
    zwlr_data_control_manager_v1::ZwlrDataControlManagerV1,
    zwlr_data_control_offer_v1::{self as offer, ZwlrDataControlOfferV1},
    zwlr_data_control_source_v1::{self as source, ZwlrDataControlSourceV1},
};

/// Clipboard histories (eshOS's too) leave out what carries this.
const PRIVATE: &str = "x-kde-passwordManagerHint";
const TEXT: [&str; 4] = ["text/plain;charset=utf-8", "UTF8_STRING", "text/plain", "STRING"];
/// More than this is not worth holding up the typing for.
const MOST: u64 = 32 << 20;

type Data = Vec<(String, Vec<u8>)>;

#[derive(Default)]
struct State {
    offers: Vec<(ZwlrDataControlOfferV1, Vec<String>)>,
    selection: Option<ZwlrDataControlOfferV1>,
    /// When an app last asked for the text.
    served: Option<Instant>,
    /// How often since the key was pressed.
    times: u32,
    replaced: bool,
}

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
    fn event(_: &mut Self, _: &wl_registry::WlRegistry, _: wl_registry::Event, _: &GlobalListContents, _: &Connection, _: &QueueHandle<Self>) {}
}
delegate_noop!(State: ignore wl_seat::WlSeat);
delegate_noop!(State: ZwlrDataControlManagerV1);

impl Dispatch<ZwlrDataControlDeviceV1, ()> for State {
    fn event(s: &mut Self, _: &ZwlrDataControlDeviceV1, event: device::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        match event {
            device::Event::DataOffer { id } => s.offers.push((id, vec![])),
            device::Event::Selection { id } => {
                s.selection = id;
                let keep = s.selection.clone();
                s.offers.retain(|(o, _)| Some(o) == keep.as_ref() || { o.destroy(); false });
            }
            _ => {}
        }
    }
    event_created_child!(State, ZwlrDataControlDeviceV1, [device::EVT_DATA_OFFER_OPCODE => (ZwlrDataControlOfferV1, ())]);
}
impl Dispatch<ZwlrDataControlOfferV1, ()> for State {
    fn event(s: &mut Self, o: &ZwlrDataControlOfferV1, event: offer::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if let offer::Event::Offer { mime_type } = event
            && let Some(known) = s.offers.iter_mut().find(|k| k.0 == *o)
        {
            known.1.push(mime_type);
        }
    }
}
impl Dispatch<ZwlrDataControlSourceV1, Data> for State {
    fn event(s: &mut Self, o: &ZwlrDataControlSourceV1, event: source::Event, data: &Data, _: &Connection, _: &QueueHandle<Self>) {
        match event {
            source::Event::Send { mime_type, fd } => {
                if let Some((_, bytes)) = data.iter().find(|d| d.0 == mime_type) {
                    // Another app may read slowly, or never: not on this thread.
                    let (bytes, mut to) = (bytes.clone(), std::fs::File::from(fd));
                    std::thread::spawn(move || to.write_all(&bytes));
                    s.served = Some(Instant::now());
                    s.times += 1;
                }
            }
            source::Event::Cancelled => {
                o.destroy();
                s.replaced = true;
            }
            _ => {}
        }
    }
}

pub(crate) struct Clipboard {
    conn: Connection,
    queue: EventQueue<State>,
    state: State,
    manager: ZwlrDataControlManagerV1,
    device: ZwlrDataControlDeviceV1,
    before: Data,
}

impl Clipboard {
    /// Remembers what is on the clipboard now.
    pub fn open() -> Result<Clipboard, String> {
        let conn = crate::input::open()?;
        let (globals, mut queue) = registry_queue_init::<State>(&conn).map_err(|e| e.to_string())?;
        let q = queue.handle();
        let seat: wl_seat::WlSeat = globals.bind(&q, 1..=1, ()).map_err(|e| e.to_string())?;
        let manager: ZwlrDataControlManagerV1 = globals.bind(&q, 1..=2, ()).map_err(|e| e.to_string())?;
        let device = manager.get_data_device(&seat, &q, ());
        let mut state = State::default();
        queue.roundtrip(&mut state).map_err(|e| e.to_string())?;
        let mut before = Data::new();
        if let Some(offer) = &state.selection {
            let kinds = state.offers.iter().find(|o| o.0 == *offer).map(|o| o.1.clone()).unwrap_or_default();
            let limit = Instant::now() + Duration::from_millis(500);
            for kind in kinds {
                if let Some(bytes) = fetch(&conn, offer, &kind, limit) {
                    before.push((kind, bytes));
                }
            }
        }
        Ok(Clipboard { conn, queue, state, manager, device, before })
    }

    fn offer(&mut self, data: Data) -> Result<(), String> {
        let kinds: Vec<String> = data.iter().map(|d| d.0.clone()).collect();
        let source = self.manager.create_data_source(&self.queue.handle(), data);
        for kind in kinds {
            source.offer(kind);
        }
        self.device.set_selection(Some(&source));
        self.queue.roundtrip(&mut self.state).map_err(|e| e.to_string())?;
        self.state.replaced = false;
        Ok(())
    }

    fn pump(&mut self, wait: Duration) -> Result<(), String> {
        let err = |e: &dyn std::fmt::Display| e.to_string();
        self.queue.dispatch_pending(&mut self.state).map_err(|e| err(&e))?;
        self.conn.flush().map_err(|e| err(&e))?;
        let Some(read) = self.queue.prepare_read() else { return Ok(()) };
        let fd = read.connection_fd();
        let wait = rustix::time::Timespec { tv_sec: wait.as_secs() as _, tv_nsec: wait.subsec_nanos() as _ };
        if matches!(poll(&mut [PollFd::new(&fd, PollFlags::IN)], Some(&wait)), Ok(n) if n > 0) {
            read.read().map_err(|e| err(&e))?;
        }
        self.queue.dispatch_pending(&mut self.state).map(|_| ()).map_err(|e| err(&e))
    }

    /// Puts `text` on the clipboard, has `press` paste it, and waits for it to be fetched.
    /// `settle`: how long after the last fetch the app is surely done.
    pub fn paste(&mut self, text: &str, settle: Duration, cancel: &Cancel, press: impl FnOnce() -> Result<(), String>) -> Result<(), String> {
        let mut data: Data = TEXT.iter().map(|t| (t.to_string(), text.as_bytes().to_vec())).collect();
        data.push((PRIVATE.into(), b"secret".to_vec()));
        self.offer(data)?;
        // A clipboard history reads along at once; only what comes after the
        // key is the app.
        self.pump(Duration::from_millis(5))?;
        press()?;
        let pressed = Instant::now();
        (self.state.served, self.state.times) = (None, 0);
        while pressed.elapsed() < Duration::from_secs(3) {
            if cancel.stopped() {
                return Err("stopped".into());
            }
            self.pump(Duration::from_millis(5))?;
            // Chromium looks at the clipboard as the key arrives, and again when
            // the page gets to it, after all it was typed before.
            let quiet = if self.state.times > 1 { settle } else { Duration::from_millis(1200) };
            if self.state.served.is_some_and(|t| t.elapsed() > quiet) {
                return Ok(());
            }
        }
        Err("the app did not take the pasted text".into())
    }

    /// Puts the old contents back, from a thread that serves them until
    /// something else is copied.
    pub fn restore(mut self) {
        let before = std::mem::take(&mut self.before);
        std::thread::spawn(move || {
            let _ = nap(Duration::from_millis(600), &Cancel::default());
            if self.pump(Duration::ZERO).is_err() || self.state.replaced {
                return;
            }
            if before.is_empty() {
                self.device.set_selection(None);
                let _ = self.queue.roundtrip(&mut self.state);
                return;
            }
            if self.offer(before).is_ok() {
                while !self.state.replaced && self.pump(Duration::from_secs(3600)).is_ok() {}
            }
        });
    }
}

fn fetch(conn: &Connection, offer: &ZwlrDataControlOfferV1, kind: &str, limit: Instant) -> Option<Vec<u8>> {
    let (from, to): (OwnedFd, OwnedFd) = rustix::pipe::pipe_with(rustix::pipe::PipeFlags::CLOEXEC).ok()?;
    if !offer.is_alive() {
        return None;
    }
    offer.receive(kind.into(), to.as_fd());
    conn.flush().ok()?;
    drop(to);
    let mut bytes = vec![];
    let mut part = vec![0; 64 << 10];
    let mut file = std::fs::File::from(from);
    loop {
        let left = limit.saturating_duration_since(Instant::now());
        let wait = rustix::time::Timespec { tv_sec: 0, tv_nsec: left.subsec_nanos() as _ };
        if left.is_zero() || !matches!(poll(&mut [PollFd::new(&file, PollFlags::IN)], Some(&wait)), Ok(n) if n > 0) {
            return None;
        }
        match file.read(&mut part).ok()? {
            0 => return Some(bytes),
            n => bytes.extend(&part[..n]),
        }
        if bytes.len() as u64 > MOST {
            return None;
        }
    }
}
