//! Checks in a lab session: `more window COMMAND…` starts something and waits for its window;
//! `more threads` reads from several threads at once; `more stress` reads 2000 times;
//! `more bus` keeps reading, to survive a new bus.
use pilot_desktop::*;
use std::time::{Duration, Instant};
fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let d = Desktop::connect().expect("connect");
    match args[0].as_str() {
        "window" => {
            let known = d.windows().expect("windows");
            let t = Instant::now();
            std::process::Command::new(&args[1]).args(&args[2..]).spawn().expect("start");
            let w = d.wait_window(&known, Duration::from_secs(15), &Cancel::default());
            println!("{:?} after {:?}", w.map(|w| (w.id, w.class, w.title, w.rect)), t.elapsed());
        }
        "threads" => std::thread::scope(|s| {
            for _ in 0..6 {
                s.spawn(|| {
                    let first = d.read(&ReadOptions::default()).expect("read");
                    for _ in 0..50 {
                        let again = d.read(&ReadOptions::default()).expect("read");
                        assert_eq!(first.diff(&again), "");
                    }
                    println!("the same 50 times");
                });
            }
        }),
        "stress" => {
            let (mut worst, mut blind) = (Duration::ZERO, 0);
            for _ in 0..2000 {
                let t = Instant::now();
                blind += d.read(&ReadOptions::default()).expect("read").blind as u32;
                worst = worst.max(t.elapsed());
            }
            println!("2000 reads, the slowest {worst:?}, {blind} without an answer");
        }
        _ => {
            for _ in 0..20 {
                let t = Instant::now();
                let s = d.read(&ReadOptions::default());
                println!("{:?} in {:?}", s.map(|s| s.elements.len()), t.elapsed());
                std::thread::sleep(Duration::from_millis(500));
            }
        }
    }
}
