//! Tests that act on a desktop. They need an isolated Hyprland session, never
//! the one in use, with the windows each one names already open:
//!
//!     lab run NAME target/…/lab-… --ignored --nocapture --test-threads 1 exact
//!
//! `PILOT_LAB` is a folder with type.html, page.html and the lab's own files.
use pilot_act::{Command, Hands, parse_line};
use pilot_desktop::{Cancel, Desktop, Element, ReadOptions, Role, Screen, Window};
use std::time::{Duration, Instant};

struct Lab {
    d: Desktop,
    hands: Hands,
    cancel: Cancel,
}

impl Lab {
    fn new() -> Lab {
        assert!(std::env::var("LAB_ROOT").is_ok(), "only inside a lab");
        Lab { d: Desktop::connect().unwrap(), hands: Hands::connect().unwrap(), cancel: Cancel::default() }
    }
    fn read(&self, window: &str) -> Screen {
        self.d.read(&ReadOptions { window: Some(window.into()), ..ReadOptions::default() }).unwrap()
    }
    fn on(&self, s: &Screen, line: &str) -> Result<String, String> {
        let cmd: Command = parse_line(line).unwrap().unwrap();
        self.hands.run(&self.d, &cmd, s, &self.cancel)
    }
    fn window(&self, class: &str) -> Option<Window> {
        self.d.windows().unwrap().into_iter().find(|w| w.class == class)
    }
    fn go(&self, class: &str) -> Screen {
        let s = self.read(class);
        self.on(&s, &format!("focus {class}")).unwrap();
        std::thread::sleep(Duration::from_millis(150));
        self.read(class)
    }
    /// Whether `test` comes true, and after how long.
    fn until(&self, test: impl Fn() -> bool) -> Option<Duration> {
        let start = Instant::now();
        while start.elapsed() < Duration::from_secs(4) {
            if test() {
                return Some(start.elapsed());
            }
            std::thread::sleep(Duration::from_millis(1));
        }
        None
    }
}

fn find<'a>(s: &'a Screen, role: Role, name: &str) -> &'a Element {
    s.elements.iter().find(|e| e.role == role && e.name.contains(name)).unwrap_or_else(|| panic!("no {name} in\n{}", s.render()))
}

/// Open the shared page.html in the isolated browser before running this test.
#[test]
#[ignore = "needs a lab"]
fn orders_page() {
    use pilot_act::{Allowed, Verdict, check};
    use pilot_config::Confirm;
    let lab = Lab::new();
    let class = std::env::var("PILOT_CLASSES").unwrap();
    let read = || lab.d.read(&ReadOptions { limit: usize::MAX, ..ReadOptions::default() }).unwrap();
    let gate = |s: &Screen, line: &str| {
        check(&lab.d, &parse_line(line).unwrap().unwrap(), s, Confirm::Risky, &mut Allowed::default())
    };
    let has = |name: &str| read().elements.iter().any(|e| e.name == name || e.value.as_deref() == Some(name));
    lab.go(&class);
    lab.on(&read(), "press ctrl+r").unwrap();
    let search = || lab.d.read(&ReadOptions { find: Some("Search".into()), ..ReadOptions::default() }).unwrap();
    assert!(lab.until(|| search().elements.iter().any(|e| e.role == Role::Button && e.name == "Search")).is_some());
    let s = search();
    lab.on(&s, &format!("scroll to {}", find(&s, Role::Button, "Search").id)).unwrap();
    assert!(lab.until(|| has("Nothing yet")).is_some());
    let s = read();
    let focus = |e: &Element| {
        lab.d.grab_focus(e).unwrap();
        assert!(lab.until(|| lab.d.focus_now().is_some_and(|f| f.obj == e.obj)).is_some(), "focus: {}", e.name);
    };
    for name in ["Search", "Delete order"] {
        focus(find(&s, Role::Button, name));
        let s = read();
        let typed = "type \"red lamp\"";
        assert!(matches!(gate(&s, typed), Verdict::Deny(_)), "{name}");
        assert!(lab.on(&s, typed).is_err(), "{name}");
        for key in ["space", "enter"] {
            let want_ask = name == "Delete order";
            let verdict = gate(&s, &format!("press {key}"));
            assert!(if want_ask { matches!(verdict, Verdict::Ask { .. }) } else { verdict == Verdict::Allow }, "{name} {key}: {verdict:?}");
        }
        assert!(has("Nothing yet"));
    }
    let password = find(&s, Role::Password, "");
    focus(password);
    for command in ["type \"sample\"".into(), "press a".into(), format!("set {} \"sample\"", password.id)] {
        assert!(matches!(gate(&s, &command), Verdict::Deny(_)), "{command}");
        assert!(lab.on(&s, &command).is_err(), "{command}");
    }
    let (mut clicks, mut sets, mut selects) = (vec![], vec![], vec![]);
    for (order, before, size) in [(60, "Small", "Medium"), (59, "Medium", "Large"), (58, "Large", "Small")] {
        let name = format!("Open {order}");
        assert!(!has(&name), "{name} is visible");
        let s = lab.d.read(&ReadOptions { find: Some(name.clone()), ..ReadOptions::default() }).unwrap();
        let button = s.elements.iter().find(|e| e.name == name).unwrap();
        let start = Instant::now();
        lab.on(&s, &format!("click {} mouse", button.id)).unwrap();
        clicks.push(start.elapsed());
        let s = read();
        let field = s.beyond.iter().find(|e| e.role == Role::Field && e.name == "Search").expect("Search is not above the fold");
        let start = Instant::now();
        lab.on(&s, &format!("set {} \"order {order}\"", field.id)).unwrap();
        sets.push(start.elapsed());
        assert!(lab.until(|| has(&format!("Opened {order}")) && has(&format!("order {order}"))).is_some(), "click/set {order}");
        let s = lab.d.read(&ReadOptions { find: Some(name.clone()), ..ReadOptions::default() }).unwrap();
        let button = s.elements.iter().find(|e| e.name == name).unwrap();
        lab.on(&s, &format!("scroll to {}", button.id)).unwrap();
        assert!(lab.until(|| !has(before)).is_some(), "{before} is visible");
        let s = lab.d.read(&ReadOptions { find: Some(before.into()), ..ReadOptions::default() }).unwrap();
        let menu = s.elements.iter().find(|e| e.role == Role::Menu).unwrap();
        let start = Instant::now();
        lab.on(&s, &format!("select {} \"{size}\"", menu.id)).unwrap();
        selects.push(start.elapsed());
        assert!(lab.until(|| lab.d.live(menu).is_some_and(|e| e.value.as_deref() == Some(size))).is_some(), "select {size}");
        let s = search();
        lab.on(&s, &format!("scroll to {}", find(&s, Role::Button, "Search").id)).unwrap();
        assert!(lab.until(|| has(size)).is_some(), "scroll back to {size}");
    }
    println!("Offscreen pointer click: {}; set: {}; select: {}", Times(clicks), Times(sets), Times(selects));
}

struct Times(Vec<Duration>);
impl std::fmt::Display for Times {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        let mut t = self.0.clone();
        t.sort();
        let ms = |d: Duration| d.as_secs_f64() * 1000.0;
        write!(f, "median {:.1} ms, worst {:.1} ms, {} runs", ms(t[t.len() / 2]), ms(t[t.len() - 1]), t.len())
    }
}

fn sample(n: usize) -> String {
    let base = "The quick Brown fox: (café, naïve, Ñandú) {\"a\": [1, 2]} ~!@#$%^&*_+|\\ 😀👍🏽 আমার সোনার বাংলা, ভালোবাসি। x=<y>? 'z' Привет ``-- AaBbCc 10€ ";
    // Not the same emoji twice, or a mix-up would not show.
    let other = base.replace("😀👍🏽", "🎉🦊");
    let mut text: String = format!("{n} {base}{other}{base}").chars().take(299).collect();
    text.push('.');
    text
}
/// type.html shows its text's length and sum in its title.
fn sum(text: &str) -> String {
    let units: Vec<u16> = text.encode_utf16().collect();
    let sum = units.iter().fold(7u32, |h, u| h.wrapping_mul(31).wrapping_add(*u as u32));
    format!("T:{}:{sum}:E", units.len())
}
fn quoted(text: &str) -> String {
    format!("\"{}\"", text.replace('\\', "\\\\").replace('"', "\\\""))
}

/// Types a mixed text of 300 characters 20 times into each class in
/// PILOT_CLASSES: browsers showing type.html, Nautilus's search field, or a
/// terminal that appends each line to files/out.
#[test]
#[ignore = "needs a lab"]
fn exact() {
    let lab = Lab::new();
    let dir = std::env::var("PILOT_LAB").unwrap();
    let mut bad = vec![];
    for class in std::env::var("PILOT_CLASSES").unwrap().split(',') {
        let s = lab.go(class);
        let terminal = class.contains("ghostty");
        let files = class.contains("Nautilus");
        if files {
            lab.on(&s, "press ctrl+f").unwrap();
            std::thread::sleep(Duration::from_millis(500));
        }
        let (mut good, mut sent, mut seen) = (0, vec![], vec![]);
        for n in 0..20 {
            let text = sample(n);
            if !terminal {
                lab.on(&s, "press ctrl+a").unwrap();
            }
            let start = Instant::now();
            lab.on(&s, &format!("type {}", quoted(&text))).unwrap();
            sent.push(start.elapsed());
            if terminal {
                lab.on(&s, "press enter").unwrap();
            }
            let holds = || {
                if terminal {
                    std::fs::read_to_string(format!("{dir}/files/out")).is_ok_and(|t| t.lines().last() == Some(&text))
                } else if files {
                    lab.window(class).is_some_and(|w| w.title.contains(&format!("“{text}”")))
                } else {
                    lab.window(class).is_some_and(|w| w.title.contains(&sum(&text)))
                }
            };
            if lab.until(holds).is_some() {
                good += 1;
                seen.push(start.elapsed());
            } else {
                let got = lab.window(class).map(|w| w.title);
                println!("{class} {n}: got {got:?}");
            }
        }
        println!("{class}: {good}/20 exact; sent {}", Times(sent));
        if !seen.is_empty() {
            println!("   there: {}", Times(seen));
        }
        if good < 20 {
            bad.push(class.to_string());
        }
    }
    assert!(bad.is_empty(), "{bad:?}");
}

/// Runs the lines in PILOT_LINES and prints what they did; "read" prints the screen.
#[test]
#[ignore = "needs a lab"]
fn lines() {
    let lab = Lab::new();
    let mut s = lab.d.read(&ReadOptions::default()).unwrap();
    for line in std::env::var("PILOT_LINES").unwrap().lines() {
        if line == "read" {
            s = lab.d.read(&ReadOptions::default()).unwrap();
            println!("{}", s.render());
            continue;
        }
        let start = Instant::now();
        let cmd = parse_line(line).unwrap().unwrap();
        let gate = pilot_act::check(&lab.d, &cmd, &s, pilot_config::Confirm::Risky, &mut pilot_act::Allowed::default());
        let gated = start.elapsed();
        let done = lab.hands.run(&lab.d, &cmd, &s, &lab.cancel);
        println!("{line}\n   {gate:?} in {gated:?}\n   {done:?} in {:?}", start.elapsed() - gated);
    }
}

/// Every way to act, on act.html, in each browser of PILOT_CLASSES.
#[test]
#[ignore = "needs a lab"]
fn acts() {
    let lab = Lab::new();
    let mut bad = vec![];
    for class in std::env::var("PILOT_CLASSES").unwrap().split(',') {
        lab.go(class);
        let title = || lab.window(class).map_or(String::new(), |w| w.title);
        let mut check = |line: &str, role: Role, name: &str, want: Result<&str, &str>| {
            let s = lab.read(class);
            let id = s.elements.iter().find(|e| e.role == role && e.name.contains(name)).map_or(0, |e| e.id);
            let was = title();
            let start = Instant::now();
            let got = lab.on(&s, &line.replace('@', &id.to_string()));
            let took = start.elapsed();
            let good = match (&got, want) {
                (Ok(_), Ok("")) => true,
                (Ok(_), Ok(w)) => lab.until(|| title() != was && title().contains(w)).is_some(),
                (Err(e), Err(w)) => e.contains(w),
                _ => false,
            };
            if !good {
                bad.push(format!("{class}: {line} on {name}: {got:?}, title {:?}, not {want:?}", title()));
            }
            println!("{} {class}: {line} {name}: {got:?} in {took:?}", if good { "ok " } else { "BAD" });
        };
        use Role::*;
        check("click @", Button, "One", Ok("one"));
        check("click @ mouse", Button, "One", Ok("one"));
        check("double @", Button, "Two", Ok("twice"));
        check("click @ right", Button, "Three", Ok("menu"));
        check("click @", Button, "Off", Err("cannot be used"));
        check("click @", Link, "A link", Ok("link"));
        check("click @", Checkbox, "Newsletter", Ok("box true"));
        check("set @ \"new words é😀\"", Field, "Name", Ok("name new words é😀:"));
        check("set @ \"\"", Field, "Name", Ok("name :"));
        check("set @ \"0123456\"", Field, "Phone", Ok(""));
        check("set @ \"secret\"", Password, "Secret", Err("never types passwords"));
        check("click @", Password, "Secret", Ok(""));
        check("type \"secret\"", Password, "Secret", Err("never types passwords"));
        check("press a", Password, "Secret", Err("never types passwords"));
        check("click @", Field, "Phone", Ok(""));
        check("type \"9\\tsecret\"", Field, "Phone", Err("never types passwords"));
        check("set @ \"two\\nlines\"", Field, "Notes", Ok(""));
        check("select @ \"Medium\"", Menu, "Size", Ok("size Medium"));
        check("select @ \"Extra large\"", Menu, "Size", Ok("size Extra large"));
        check("select @ \"Huge\"", Menu, "Size", Err("there is no"));
        let s = lab.read(class);
        let knob = find(&s, Image, "Knob").rect;
        let (x, y) = (knob.x + knob.w / 2, knob.y + knob.h / 2);
        check(&format!("drag {x},{y} {},{y}", x + 100), Image, "Knob", Ok("dragged 10"));
        check(&format!("scroll down 2 {x},{}", y + 60), Image, "Knob", Ok("list true"));
        check("scroll down 5 @", Checkbox, "Newsletter", Ok("page true"));
        check("scroll up 20 @", Button, "Far", Ok("page false"));
        for (n, how) in [(25, "click @"), (28, "click @ mouse")] {
            let s = lab.d.read(&ReadOptions { window: Some(class.into()), find: Some(format!("Inner {n}")), ..ReadOptions::default() }).unwrap();
            let e = find(&s, Button, &format!("Inner {n}"));
            let got = lab.on(&s, &how.replace('@', &e.id.to_string()));
            let good = lab.until(|| title().contains(&format!("inner {n}:"))).is_some();
            println!("{} {class}: {how} Inner {n}: {got:?} {}", if good { "ok " } else { "BAD" }, title());
        }
        let s = lab.d.read(&ReadOptions { window: Some(class.into()), find: Some("Far 55".into()), ..ReadOptions::default() }).unwrap();
        let got = lab.on(&s, &format!("click {} mouse", find(&s, Button, "Far 55").id));
        println!("{} {class}: Far 55: {got:?}", if lab.until(|| title().contains("far 55:")).is_some() { "ok " } else { "BAD" });
        // Waiting, and stopping it.
        let s = lab.read(class);
        lab.on(&s, "press ctrl+home").unwrap();
        println!("wait: {:?}", lab.on(&s, "wait \"No such words\" 1"));
        let stop = lab.cancel.clone();
        let asked = std::thread::spawn(move || {
            std::thread::sleep(Duration::from_millis(100));
            stop.stop();
            Instant::now()
        });
        let stopped = lab.on(&s, "wait \"No such words\" 5");
        println!("stopped: {stopped:?} after {:?}", asked.join().unwrap().elapsed());
        lab.cancel.0.store(false, std::sync::atomic::Ordering::SeqCst);
    }
    assert!(bad.is_empty(), "\n{}", bad.join("\n"));
}

/// How long things take, on act.html and type.html (class PILOT_TYPE) in the
/// browser PILOT_CLASSES: until `run` returns, and until the page shows it.
#[test]
#[ignore = "needs a lab"]
fn times() {
    let lab = Lab::new();
    let class = std::env::var("PILOT_CLASSES").unwrap();
    let title = || lab.window(&class).map_or(String::new(), |w| w.title);
    let runs = |what: &str, n: usize, line: &dyn Fn(usize) -> String, s: &Screen, want: &dyn Fn(usize, &str) -> bool| {
        let (mut ran, mut seen) = (vec![], vec![]);
        for i in 0..n {
            let was = title();
            let start = Instant::now();
            lab.on(s, &line(i)).unwrap();
            ran.push(start.elapsed());
            if lab.until(|| title() != was && want(i, &title())).is_some() {
                seen.push(start.elapsed());
            }
            std::thread::sleep(Duration::from_millis(150));
        }
        println!("{class} {what}: {}", Times(ran));
        if seen.is_empty() { println!("    never seen") } else { println!("    seen {}", Times(seen)) }
    };
    let s = lab.go(&class);
    if title().starts_with("S:") {
        let one = find(&s, Role::Button, "One").id;
        runs("click", 40, &|_| format!("click {one}"), &s, &|_, t| t.contains("one:"));
        runs("click with the pointer", 40, &|_| format!("click {one} mouse"), &s, &|_, t| t.contains("one:"));
        let name = find(&s, Role::Field, "Name").id;
        lab.on(&s, &format!("click {name}")).unwrap();
        runs("key", 40, &|_| "press a".into(), &s, &|_, t| t.contains("name"));
        // The page says so 80 ms after it stood still.
        runs("scroll", 40, &|i| format!("scroll {} 3", if i % 2 == 0 { "down" } else { "up" }), &s, &|_, t| t.contains("page") || t.contains("list"));
    } else {
        lab.on(&s, "press ctrl+a").unwrap();
        lab.on(&s, "press backspace").unwrap();
        let text = "The quick brown fox jumps over the lazy dog, then it naps. ".repeat(2)[..100].to_string();
        let long = |i: usize| sum(&text.repeat(i + 1));
        runs("100 characters", 40, &|_| format!("type {}", quoted(&text)), &s, &|i, t| t.contains(&long(i)));
    }
}

/// Focus and `open` of an app that runs, between PILOT_CLASSES.
#[test]
#[ignore = "needs a lab"]
fn switching() {
    let lab = Lab::new();
    let s = lab.d.read(&ReadOptions::default()).unwrap();
    let names = std::env::var("PILOT_CLASSES").unwrap();
    let names: Vec<&str> = names.split(',').collect();
    for verb in ["focus", "open"] {
        let (mut ran, mut seen) = (vec![], vec![]);
        for i in 0..40 {
            let name = names[i % names.len()];
            let start = Instant::now();
            lab.on(&s, &format!("{verb} {name}")).unwrap();
            ran.push(start.elapsed());
            let right = || lab.d.windows().unwrap().iter().any(|w| w.active && w.class.to_lowercase().contains(name));
            assert!(lab.until(right).is_some(), "{verb} {name}");
            seen.push(start.elapsed());
            std::thread::sleep(Duration::from_millis(60));
        }
        println!("{verb}: {}\n    active {}", Times(ran), Times(seen));
    }
}

/// Keeps pressing a key while someone restarts the compositor.
#[test]
#[ignore = "needs a lab"]
fn restart() {
    let lab = Lab::new();
    let s = Screen::default();
    let (start, mut was) = (Instant::now(), None);
    while start.elapsed() < Duration::from_secs(25) {
        let now = lab.on(&s, "press esc");
        if was.as_ref() != Some(&now) {
            println!("{:?} {now:?}", start.elapsed());
            was = Some(now);
        }
        std::thread::sleep(Duration::from_millis(50));
    }
}

/// Things below the fold, known without a place, as `Screen.beyond` has them.
/// Also how long the first `set` on a page takes.
#[test]
#[ignore = "needs a lab"]
fn beyond() {
    let lab = Lab::new();
    for class in std::env::var("PILOT_CLASSES").unwrap().split(',') {
        let title = || lab.window(class).map_or(String::new(), |w| w.title);
        let s = lab.read(class);
        // From another window, as Pilot starts.
        lab.on(&s, "focus lab.ghostty").unwrap();
        std::thread::sleep(Duration::from_millis(300));
        for (n, text) in ["first", "second", "third"].iter().enumerate() {
            let start = Instant::now();
            let got = lab.on(&s, &format!("set {} \"{text}\"", find(&s, Role::Field, "Name").id));
            println!("{class} set {n}: {got:?} in {:?}", start.elapsed());
        }
        for (name, line) in [("Far 40", "click @"), ("Far 20", "click @ mouse"), ("Far 58", "click @"), ("Name", "set @ \"here\""), ("Size", "select @ \"Large\"")] {
            let options = ReadOptions { window: Some(class.into()), find: Some(name.into()), ..ReadOptions::default() };
            let mut s = lab.d.read(&options).unwrap();
            for e in &mut s.elements {
                e.rect = pilot_desktop::Rect { x: 0, y: 0, w: 0, h: 0 };
            }
            let e = s.elements.iter().find(|e| e.name.contains(name)).unwrap_or_else(|| panic!("no {name}"));
            let line = line.replace('@', &e.id.to_string());
            assert!(pilot_act::target(&parse_line(&line).unwrap().unwrap(), &s).is_none());
            let start = Instant::now();
            let got = lab.on(&s, &line);
            let took = start.elapsed();
            let want = match name { "Name" => "here", "Size" => "size Large", n => &n.to_lowercase() };
            assert!(got.is_ok() && lab.until(|| title().contains(want)).is_some(), "{class} {line} {name}: {got:?} {}", title());
            std::thread::sleep(Duration::from_millis(300));
            println!("ok {class} {name} {line}: {got:?} in {took:?}, now at {:?}", lab.d.live(e).map(|e| e.rect));
        }
    }
}

/// Pointer clicks on things that must be scrolled to first, on act.html.
#[test]
#[ignore = "needs a lab"]
fn far() {
    let lab = Lab::new();
    for class in std::env::var("PILOT_CLASSES").unwrap().split(',') {
        lab.go(class);
        std::thread::sleep(Duration::from_millis(500));
        let title = || lab.window(class).map_or(String::new(), |w| w.title);
        let (mut good, mut ran) = (0, vec![]);
        for i in 0..30 {
            let name = format!("Far {}", 10 + i * 17 % 50);
            let s = lab.d.read(&ReadOptions { window: Some(class.into()), find: Some(name.clone()), ..ReadOptions::default() }).unwrap();
            let id = s.elements.iter().find(|e| e.name == name).unwrap().id;
            let start = Instant::now();
            let got = lab.on(&s, &format!("click {id} mouse"));
            ran.push(start.elapsed());
            let start = Instant::now();
            while start.elapsed() < Duration::from_millis(800) && !title().contains(&format!("{}:", name.to_lowercase())) {
                std::thread::sleep(Duration::from_millis(5));
            }
            if title().contains(&format!("{}:", name.to_lowercase())) { good += 1 } else { println!("{name}: {got:?} {}", title()) }
        }
        println!("{class}: {good}/30, {}", Times(ran));
    }
}

/// The wheel over a list inside a page that was just loaded: the list has to
/// scroll, not the page.
#[test]
#[ignore = "needs a lab"]
fn inner() {
    let lab = Lab::new();
    for class in std::env::var("PILOT_CLASSES").unwrap().split(',') {
        let title = || lab.window(class).map_or(String::new(), |w| w.title);
        let mut good = 0;
        for _ in 0..12 {
            let s = lab.go(class);
            lab.on(&s, "press ctrl+home").unwrap();
            std::thread::sleep(Duration::from_millis(600));
            lab.on(&s, "press f5").unwrap();
            std::thread::sleep(Duration::from_millis(1000));
            let s = lab.read(class);
            let r = find(&s, Role::Button, "Inner 2").rect;
            // Straight after a drag, when the browser is busiest.
            let k = find(&s, Role::Image, "Knob").rect;
            let (x, y) = (k.x + k.w / 2, k.y + k.h / 2);
            lab.on(&s, &format!("drag {x},{y} {},{y}", x + 100)).unwrap();
            lab.until(|| title().contains("dragged"));
            lab.on(&s, &format!("scroll down 1 {},{}", r.x + 100, r.y + 5)).unwrap();
            lab.until(|| title().contains("list true") || title().contains("page true"));
            good += title().contains("list true") as u32;
        }
        println!("{class}: {good}/12 in the list");
    }
}

/// far.html: what is out of view, and typing with a button focused.
#[test]
#[ignore = "needs a lab"]
fn unseen() {
    let lab = Lab::new();
    let mut bad = 0;
    for class in std::env::var("PILOT_CLASSES").unwrap().split(',') {
        lab.go(class);
        let title = || lab.window(class).map_or(String::new(), |w| w.title);
        let gate = |s: &Screen, line: &str| {
            let start = Instant::now();
            let v = pilot_act::check(&lab.d, &parse_line(line).unwrap().unwrap(), s, pilot_config::Confirm::Risky, &mut pilot_act::Allowed::default());
            (v, start.elapsed())
        };
        let mut say = |good: bool, what: String| {
            bad += !good as u32;
            println!("{} {class}: {what}", if good { "ok " } else { "BAD" });
        };
        let named = |s: &Screen, name: &str| s.elements.iter().chain(&s.beyond).find(|e| e.name.contains(name)).map_or(0, |e| e.id);
        for (name, line, want) in [("City", "set @ \"Dhaka city\"", "city Dhaka city:"), ("Colour", "select @ \"Green\"", "colour Green:"), ("Bottom", "click @", "bottom:"), ("Bottom", "click @ mouse", "bottom:")] {
            let s = lab.read(class);
            lab.on(&s, "press esc").unwrap();
            let s = lab.read(class);
            lab.on(&s, &format!("scroll to {}", named(&s, "Delete order"))).ok();
            std::thread::sleep(Duration::from_millis(500));
            let s = lab.read(class);
            let id = named(&s, name);
            let unseen = s.beyond.iter().any(|e| e.id == id);
            let line = line.replace('@', &id.to_string());
            let v = gate(&s, &line);
            let start = Instant::now();
            let got = lab.on(&s, &line);
            let took = start.elapsed();
            let there = lab.until(|| title().contains(want)).is_some();
            say(unseen && got.is_ok() && there, format!("{line} {name}, out of view {unseen}: {v:?}; {got:?} in {took:?}"));
        }
        let s = lab.read(class);
        lab.on(&s, &format!("scroll to {}", named(&s, "Delete order"))).ok();
        std::thread::sleep(Duration::from_millis(500));
        let s = lab.read(class);
        let id = named(&s, "Continue");
        let v = gate(&s, &format!("click {id}"));
        say(matches!(v.0, pilot_act::Verdict::Ask { .. }) && s.beyond.iter().any(|e| e.id == id), format!("Continue out of view: {v:?}"));
        for (name, role) in [("Search", Role::Button), ("Delete order", Role::Button), ("Orders", Role::Link)] {
            let s = lab.read(class);
            let e = s.elements.iter().chain(&s.beyond).find(|e| e.role == role && e.name == name).unwrap();
            lab.d.scroll_into_view(e).ok();
            lab.d.grab_focus(e).unwrap();
            std::thread::sleep(Duration::from_millis(150));
            let was = title();
            let (typed, space, enter) = (gate(&s, "type \"red lamp\""), gate(&s, "press space"), gate(&s, "press enter"));
            let got = lab.on(&s, "type \"red lamp\"");
            std::thread::sleep(Duration::from_millis(400));
            let denied = matches!(typed.0, pilot_act::Verdict::Deny(_)) && got.is_err() && title() == was;
            let asks = |v: &pilot_act::Verdict| matches!(v, pilot_act::Verdict::Ask { .. });
            let same = asks(&space.0) == (name == "Delete order") && asks(&enter.0) == (name == "Delete order");
            say(denied && same, format!("{name} has the keyboard: {typed:?}; space {space:?}; enter {enter:?}; {got:?}"));
        }
        let s = lab.read(class);
        lab.d.grab_focus(find(&s, Role::Button, "Delete order")).ok();
        std::thread::sleep(Duration::from_millis(150));
        lab.on(&s, "press ctrl+l").unwrap();
        std::thread::sleep(Duration::from_millis(250));
        let v = gate(&s, "type \"red lamp\"");
        let got = lab.on(&s, "type \"red lamp\"");
        say(v.0 == pilot_act::Verdict::Allow && got.is_ok(), format!("the address bar after a button: {v:?} {got:?}"));
        lab.on(&s, "press esc 2").unwrap();
        // Tab goes from the field to a button, or anything else but a field.
        let s = lab.read(class);
        let e = find(&s, Role::Slider, "Amount").clone();
        lab.d.grab_focus(&e).ok();
        std::thread::sleep(Duration::from_millis(150));
        let was = title();
        let got = lab.on(&s, "type \"4\\t \"");
        std::thread::sleep(Duration::from_millis(400));
        say(got.is_err() && title() == was, format!("a space after Tab: {got:?}, {}", title()));
        let v = { lab.d.grab_focus(&e).ok(); std::thread::sleep(Duration::from_millis(150)); gate(&s, "press enter") };
        say(matches!(v.0, pilot_act::Verdict::Ask { .. }), format!("Enter in the amount: {v:?}"));
    }
    assert_eq!(bad, 0);
}
