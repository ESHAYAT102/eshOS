//! Prints what the reader sees and how long that takes. For a lab session:
//! `look` | `look all` | `look find TEXT` | `look in WINDOW` | `look shot FILE [ID]` | `look bench [PRESS NAME]`
use pilot_desktop::*;
use std::time::{Duration, Instant};

fn ms(mut v: Vec<Duration>) -> String {
    v.sort();
    let at = |p: usize| v[(v.len() * p / 100).min(v.len() - 1)].as_secs_f64() * 1000.0;
    format!("median {:.1} ms, p95 {:.1} ms, worst {:.1} ms ({} runs)", at(50), at(95), at(100), v.len())
}

fn time<T>(runs: usize, mut f: impl FnMut() -> T) -> (Vec<Duration>, T) {
    let mut out = f();
    let times = (0..runs)
        .map(|_| {
            let t = Instant::now();
            out = f();
            t.elapsed()
        })
        .collect();
    (times, out)
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let arg = |i: usize| args.get(i).cloned();
    let d = Desktop::connect().expect("connect");
    let mut opts = ReadOptions::default();
    match arg(0).as_deref() {
        Some("all") => opts.all = true,
        Some("find") => opts.find = arg(1),
        Some("in") => opts.window = arg(1),
        _ => {}
    }
    let t = Instant::now();
    let s = d.read(&opts).expect("read");
    let first = t.elapsed();
    match arg(0).as_deref() {
        Some("shot") => {
            let what = arg(2).map_or(ShotOf::Window, |i| match i.parse() {
                Ok(n) => ShotOf::Element(n),
                Err(_) => {
                    ShotOf::Element(s.elements.iter().find(|e| e.id != 0 && e.name == i).expect("no such element").id)
                }
            });
            let t = Instant::now();
            let png = d.shot(&what, &s, 0).expect("shot");
            println!("{} bytes in {:?}", png.len(), t.elapsed());
            std::fs::write(arg(1).expect("a file"), png).expect("write");
        }
        Some("press" | "scroll" | "focus") => {
            let name = arg(1).expect("a name");
            let opts = ReadOptions { find: Some(name.clone()), ..Default::default() };
            let found = d.read(&opts).expect("read");
            let e = found.elements.iter().find(|e| e.id != 0 && e.name == name).expect("no such element");
            println!("before: {e:?}");
            let t = Instant::now();
            let done = match arg(0).as_deref() {
                Some("press") => d.press(e),
                Some("scroll") => d.scroll_into_view(e),
                _ => d.grab_focus(e),
            };
            println!("{done:?} in {:?}", t.elapsed());
            let after = d.settle(&s, Duration::from_secs(2)).expect("settle");
            println!("settled after {:?}\n--\n{}", t.elapsed(), s.diff(&after));
            println!("live: {:?}\nfocus: {:?}", d.live(e).map(|e| e.rect), d.focus_now().map(|e| (e.id, e.role, e.name)));
        }
        Some("bench") => {
            println!("window {:?}, {} elements", s.window.as_ref().map(|w| &w.class), s.elements.len());
            println!("windows: {}", ms(time(50, || d.windows()).0));
            println!("read:    {} (the first took {:.1} ms)", ms(time(50, || d.read(&opts)).0), first.as_secs_f64() * 1e3);
            if let Some(e) = s.elements.iter().find(|e| e.id != 0) {
                println!("live:    {}", ms(time(50, || d.live(e)).0));
            }
            println!("focus:   {}", ms(time(50, || d.focus_now()).0));
            println!("settle, nothing happens: {}", ms(time(30, || d.settle(&s, Duration::from_secs(2))).0));
            println!("shot of the window: {}", ms(time(30, || d.shot(&ShotOf::Window, &s, 1200)).0));
            if let Some(e) = arg(1).and_then(|n| s.elements.iter().find(|e| e.id != 0 && e.name == n)) {
                let (mut press, mut settle, mut seen) = (vec![], vec![], 0);
                for _ in 0..30 {
                    let before = d.read(&opts).expect("read");
                    let t = Instant::now();
                    d.press(e).expect("press");
                    press.push(t.elapsed());
                    let after = d.settle(&before, Duration::from_secs(2)).expect("settle");
                    settle.push(t.elapsed());
                    seen += !before.diff(&after).is_empty() as u32;
                }
                println!("press:   {}", ms(press));
                println!("press and settle: {}, the change was seen {seen} times", ms(settle));
            }
        }
        _ => {
            println!("{}\n-- {:.1} ms, {} bytes", s.render(), first.as_secs_f64() * 1e3, s.render().len());
            if arg(0).as_deref() == Some("rects") {
                s.elements.iter().for_each(|e| println!("{} {:?} {:?} {:?}", e.id, e.role, e.name, e.rect));
            }
        }
    }
}
