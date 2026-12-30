//! Pictures of the screen, straight from the compositor (wlr-screencopy), with
//! grim as the way out when that does not work.
use crate::Rect;
use crate::hypr::Monitor;
use crate::screen::overlap;
use std::fs::File;
use std::os::fd::AsFd;
use std::os::unix::fs::FileExt;
use wayland_client::protocol::{wl_buffer, wl_output, wl_registry, wl_shm, wl_shm_pool};
use wayland_client::{Connection, Dispatch, EventQueue, QueueHandle, WEnum, delegate_noop};
use wayland_protocols_wlr::screencopy::v1::client::{
    zwlr_screencopy_frame_v1::{self as frame, ZwlrScreencopyFrameV1},
    zwlr_screencopy_manager_v1::ZwlrScreencopyManagerV1,
};

/// Rows of RGB bytes.
#[derive(Debug, PartialEq)]
pub struct Picture {
    pub w: u32,
    pub h: u32,
    pub rgb: Vec<u8>,
}

/// The part of the desktop `area` covers, at most `max_width` pixels wide (0:
/// as sharp as the screen), as a PNG. Only one screen: the one with most of it.
pub fn take(area: Rect, monitors: &[Monitor], max_width: u32) -> Result<Vec<u8>, String> {
    let size = |m: &&Monitor| overlap(area, m.rect).map_or(0, |o| o.w as i64 * o.h as i64);
    let m = monitors.iter().max_by_key(size).filter(|m| size(m) > 0).ok_or("that is not on any screen")?;
    let part = overlap(area, m.rect).ok_or("that is not on any screen")?;
    let picture = capture(m, part).or_else(|why| grim(part).map_err(|e| format!("{why}; {e}")))?;
    png(&shrink(picture, max_width))
}

pub fn within(area: Rect, window: Rect) -> bool {
    area.x >= window.x && area.y >= window.y && area.x + area.w <= window.x + window.w && area.y + area.h <= window.y + window.h
}

/// `area`, from a picture of the one window at `rect` with the pointer on it.
pub fn window(stable: &str, rect: Rect, area: Rect, max_width: u32, mark: Option<(i32, i32)>) -> Result<Vec<u8>, String> {
    let out = std::process::Command::new("grim")
        .args(["-c", "-t", "ppm", "-T", stable, "-"])
        .output()
        .map_err(|e| format!("grim did not start: {e}"))?;
    let whole = ppm(&out.stdout).ok_or("grim gave no picture")?;
    let mut picture = shrink(crop(whole, rect, area)?, max_width);
    if let Some((x, y)) = mark {
        let k = picture.w as f64 / area.w.max(1) as f64;
        ring(&mut picture, (x - area.x) as f64 * k, (y - area.y) as f64 * k, 13.0 * k);
    }
    png(&picture)
}

/// A hollow magenta ring, so the model sees where the pointer is and what is
/// inside it.
fn ring(p: &mut Picture, x: f64, y: f64, radius: f64) {
    let reach = radius + 2.0;
    for row in ((y - reach).max(0.0) as u32)..((y + reach).max(0.0) as u32).min(p.h) {
        for column in ((x - reach).max(0.0) as u32)..((x + reach).max(0.0) as u32).min(p.w) {
            if ((column as f64 - x).hypot(row as f64 - y) - radius).abs() <= 1.5 {
                let at = (row * p.w + column) as usize * 3;
                p.rgb[at..at + 3].copy_from_slice(&[255, 0, 255]);
            }
        }
    }
}

/// The picture is in the screen's own pixels; the rectangles are in points.
fn crop(p: Picture, rect: Rect, area: Rect) -> Result<Picture, String> {
    let k = p.w as f64 / rect.w.max(1) as f64;
    let px = |v: i32| (v.max(0) as f64 * k).round() as usize;
    let (x, y) = (px(area.x - rect.x), px(area.y - rect.y));
    let w = px(area.w).min((p.w as usize).saturating_sub(x));
    let h = px(area.h).min((p.h as usize).saturating_sub(y));
    if w == 0 || h == 0 {
        return Err("that part is not in the window".into());
    }
    let stride = p.w as usize * 3;
    let rgb = (y..y + h).flat_map(|row| p.rgb[row * stride + x * 3..][..w * 3].iter().copied()).collect();
    Ok(Picture { w: w as u32, h: h as u32, rgb })
}

#[derive(Default)]
struct State {
    shm: Option<wl_shm::WlShm>,
    manager: Option<ZwlrScreencopyManagerV1>,
    outputs: Vec<(wl_output::WlOutput, String)>,
    /// Format, width, height and bytes per row of the picture to come.
    layout: Option<(wl_shm::Format, u32, u32, u32)>,
    ready: bool,
    failed: bool,
    upside_down: bool,
}

fn capture(m: &Monitor, part: Rect) -> Result<Picture, String> {
    fn round(q: &mut EventQueue<State>, s: &mut State) -> Result<(), String> {
        q.roundtrip(s).map(|_| ()).map_err(|e| format!("the screen could not be captured: {e}"))
    }
    let conn = Connection::connect_to_env().map_err(|e| format!("no Wayland session: {e}"))?;
    let mut queue = conn.new_event_queue();
    let qh = queue.handle();
    conn.display().get_registry(&qh, ());
    let mut s = State::default();
    round(&mut queue, &mut s)?;
    round(&mut queue, &mut s)?;
    let output = s.outputs.iter().find(|o| o.1 == m.name).ok_or("the screen was not found")?.0.clone();
    let (Some(shm), Some(manager)) = (s.shm.clone(), s.manager.clone()) else {
        return Err("the compositor offers no screen capture".into());
    };
    let shot =
        manager.capture_output_region(0, &output, part.x - m.rect.x, part.y - m.rect.y, part.w, part.h, &qh, ());
    round(&mut queue, &mut s)?;
    let (format, w, h, stride) = s.layout.ok_or("the compositor offers no plain picture")?;
    let size = stride as u64 * h as u64;
    // Memory shared with the compositor. It is read as a file afterwards, so
    // nothing here has to be mapped.
    let memory = rustix::fs::memfd_create("eshos-pilot", rustix::fs::MemfdFlags::CLOEXEC)
        .map_err(|e| format!("no memory for the picture: {e}"))?;
    let memory = File::from(memory);
    memory.set_len(size).map_err(|e| format!("no memory for the picture: {e}"))?;
    let pool = shm.create_pool(memory.as_fd(), size as i32, &qh, ());
    let buffer = pool.create_buffer(0, w as i32, h as i32, stride as i32, format, &qh, ());
    shot.copy(&buffer);
    while !s.ready && !s.failed {
        queue.blocking_dispatch(&mut s).map_err(|e| format!("the screen could not be captured: {e}"))?;
    }
    if s.failed {
        return Err("the screen could not be captured".into());
    }
    let mut raw = vec![0; size as usize];
    memory.read_exact_at(&mut raw, 0).map_err(|e| format!("the picture could not be read: {e}"))?;
    let rgb = to_rgb(&raw, format, w, h, stride).ok_or("the picture has an unknown format")?;
    Ok(Picture { w, h, rgb: if s.upside_down { flip(&rgb, w) } else { rgb } })
}

fn flip(rgb: &[u8], w: u32) -> Vec<u8> {
    rgb.chunks_exact(w as usize * 3).rev().flatten().copied().collect()
}

fn to_rgb(raw: &[u8], format: wl_shm::Format, w: u32, h: u32, stride: u32) -> Option<Vec<u8>> {
    use wl_shm::Format as F;
    let (w, h, stride) = (w as usize, h as usize, stride as usize);
    let mut out = Vec::with_capacity(w * h * 3);
    for row in raw.chunks_exact(stride).take(h) {
        match format {
            F::Argb8888 | F::Xrgb8888 => row.chunks_exact(4).take(w).for_each(|p| out.extend([p[2], p[1], p[0]])),
            F::Abgr8888 | F::Xbgr8888 => row.chunks_exact(4).take(w).for_each(|p| out.extend([p[0], p[1], p[2]])),
            F::Bgr888 => row.chunks_exact(3).take(w).for_each(|p| out.extend([p[0], p[1], p[2]])),
            F::Rgb888 => row.chunks_exact(3).take(w).for_each(|p| out.extend([p[2], p[1], p[0]])),
            // Ten bits a colour: keep the upper eight.
            F::Xrgb2101010 | F::Argb2101010 | F::Xbgr2101010 | F::Abgr2101010 => {
                let blue_first = matches!(format, F::Xrgb2101010 | F::Argb2101010);
                row.chunks_exact(4).take(w).for_each(|p| {
                    let v = u32::from_le_bytes([p[0], p[1], p[2], p[3]]);
                    let c = [(v >> 2) as u8, (v >> 12) as u8, (v >> 22) as u8];
                    out.extend(if blue_first { [c[2], c[1], c[0]] } else { c });
                });
            }
            _ => return None,
        }
    }
    (out.len() == w * h * 3).then_some(out)
}

fn grim(part: Rect) -> Result<Picture, String> {
    let area = format!("{},{} {}x{}", part.x, part.y, part.w, part.h);
    let out = std::process::Command::new("grim")
        .args(["-t", "ppm", "-g", &area, "-"])
        .output()
        .map_err(|e| format!("grim did not start: {e}"))?;
    ppm(&out.stdout).ok_or_else(|| "grim gave no picture".into())
}

/// "P6", width, height and 255, then the bytes.
fn ppm(b: &[u8]) -> Option<Picture> {
    let mut at = 0;
    let mut field = || {
        let start = at + b[at..].iter().position(|c| !c.is_ascii_whitespace())?;
        let end = start + b[start..].iter().position(|c| c.is_ascii_whitespace())?;
        at = end;
        std::str::from_utf8(&b[start..end]).ok()
    };
    if field()? != "P6" {
        return None;
    }
    let (w, h): (u32, u32) = (field()?.parse().ok()?, field()?.parse().ok()?);
    if field()? != "255" {
        return None;
    }
    let rgb = b.get(at + 1..at + 1 + w as usize * h as usize * 3)?.to_vec();
    Some(Picture { w, h, rgb })
}

/// Averages the pixels under each new one, so small text stays readable.
fn shrink(p: Picture, max_width: u32) -> Picture {
    if max_width == 0 || p.w <= max_width {
        return p;
    }
    let (w, h) = (max_width, ((p.h as u64 * max_width as u64) / p.w as u64).max(1) as u32);
    // For each new column or row: the old ones it covers and how much of each.
    let cover = |old: u32, new: u32| -> Vec<Vec<(usize, u32)>> {
        let step = old as f64 / new as f64;
        (0..new)
            .map(|i| {
                let (from, to) = (i as f64 * step, ((i + 1) as f64 * step).min(old as f64));
                (from as usize..(to.ceil() as usize).min(old as usize))
                    .map(|k| (k, (((k as f64 + 1.0).min(to) - (k as f64).max(from)) * 256.0) as u32))
                    .filter(|c| c.1 > 0)
                    .collect()
            })
            .collect()
    };
    let (columns, rows) = (cover(p.w, w), cover(p.h, h));
    let stride = p.w as usize * 3;
    let mut rgb = Vec::with_capacity(w as usize * h as usize * 3);
    let mut line = vec![0u32; stride];
    for r in &rows {
        line.fill(0);
        let mut tall = 0;
        for (y, part) in r {
            tall += part;
            for (sum, v) in line.iter_mut().zip(&p.rgb[y * stride..(y + 1) * stride]) {
                *sum += *v as u32 * part;
            }
        }
        for c in &columns {
            let mut sum = [0u64; 3];
            let mut wide = 0;
            for (x, part) in c {
                wide += *part as u64;
                for k in 0..3 {
                    sum[k] += line[x * 3 + k] as u64 * *part as u64;
                }
            }
            let all = (wide * tall as u64).max(1);
            rgb.extend(sum.map(|s| ((s + all / 2) / all) as u8));
        }
    }
    Picture { w, h, rgb }
}

fn png(p: &Picture) -> Result<Vec<u8>, String> {
    let e = |e: png::EncodingError| format!("the picture could not be saved: {e}");
    let mut out = vec![];
    let mut encoder = png::Encoder::new(&mut out, p.w, p.h);
    encoder.set_color(png::ColorType::Rgb);
    encoder.set_depth(png::BitDepth::Eight);
    encoder.set_compression(png::Compression::Fast);
    let mut writer = encoder.write_header().map_err(e)?;
    writer.write_image_data(&p.rgb).map_err(e)?;
    writer.finish().map_err(e)?;
    Ok(out)
}

impl Dispatch<wl_registry::WlRegistry, ()> for State {
    fn event(s: &mut Self, r: &wl_registry::WlRegistry, e: wl_registry::Event, _: &(), _: &Connection, qh: &QueueHandle<Self>) {
        let wl_registry::Event::Global { name, interface, version } = e else { return };
        match interface.as_str() {
            "wl_shm" => s.shm = Some(r.bind(name, 1, qh, ())),
            "zwlr_screencopy_manager_v1" => s.manager = Some(r.bind(name, version.min(3), qh, ())),
            // Version 4 is the first to say its name.
            "wl_output" if version >= 4 => {
                r.bind::<wl_output::WlOutput, _, _>(name, 4, qh, ());
            }
            _ => {}
        }
    }
}

impl Dispatch<wl_output::WlOutput, ()> for State {
    fn event(s: &mut Self, o: &wl_output::WlOutput, e: wl_output::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        if let wl_output::Event::Name { name } = e {
            s.outputs.push((o.clone(), name));
        }
    }
}

impl Dispatch<ZwlrScreencopyFrameV1, ()> for State {
    fn event(s: &mut Self, _: &ZwlrScreencopyFrameV1, e: frame::Event, _: &(), _: &Connection, _: &QueueHandle<Self>) {
        match e {
            frame::Event::Buffer { format: WEnum::Value(f), width, height, stride } => {
                s.layout = Some((f, width, height, stride));
            }
            frame::Event::Flags { flags: WEnum::Value(f) } => s.upside_down = f.contains(frame::Flags::YInvert),
            frame::Event::Ready { .. } => s.ready = true,
            frame::Event::Failed => s.failed = true,
            _ => {}
        }
    }
}

delegate_noop!(State: ignore wl_shm::WlShm);
delegate_noop!(State: ignore wl_buffer::WlBuffer);
delegate_noop!(State: wl_shm_pool::WlShmPool);
delegate_noop!(State: ZwlrScreencopyManagerV1);

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shrinking_averages() {
        let p = Picture { w: 4, h: 2, rgb: [[0u8; 3], [100; 3], [200; 3], [200; 3]].concat().repeat(2) };
        assert_eq!(shrink(p, 2), Picture { w: 2, h: 1, rgb: vec![50, 50, 50, 200, 200, 200] });
        let p = Picture { w: 5, h: 5, rgb: vec![77; 75] };
        assert_eq!(shrink(p, 3), Picture { w: 3, h: 3, rgb: vec![77; 27] });
    }

    #[test]
    fn formats_and_ppm() {
        let raw = [1, 2, 3, 0, 9, 9, 9, 9];
        assert_eq!(to_rgb(&raw, wl_shm::Format::Xrgb8888, 1, 1, 8), Some(vec![3, 2, 1]));
        assert_eq!(to_rgb(&raw, wl_shm::Format::Xbgr8888, 1, 1, 8), Some(vec![1, 2, 3]));
        assert_eq!(ppm(b"P6\n1 1\n255\nabc"), Some(Picture { w: 1, h: 1, rgb: b"abc".to_vec() }));
        assert_eq!(ppm(b"P6\n9 9\n255\nabc"), None);
        assert!(png(&Picture { w: 1, h: 1, rgb: vec![1, 2, 3] }).unwrap().starts_with(b"\x89PNG"));
    }
}
