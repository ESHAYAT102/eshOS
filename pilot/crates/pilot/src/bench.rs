//! `eshos-pilot bench`: how fast this machine really is. `screen` only reads;
//! `agents` sends the same small request to each signed-in agent.
use crate::client::Client;
use crate::prompt;
use pilot_providers::{Event, Options, Warm};
use serde_json::json;
use std::time::{Duration, Instant};

const REQUEST: &str = "Search for tax 2026 and open the first result.";

pub fn run(args: &[String]) -> Result<String, String> {
    let runs = args.iter().find_map(|a| a.parse::<usize>().ok()).map(|n| n.clamp(1, 1000));
    let what = args.iter().find(|a| a.parse::<usize>().is_err()).map(String::as_str);
    if !matches!(what, None | Some("screen" | "agents")) {
        return Err("bench screen or bench agents.".into());
    }
    if what != Some("agents") {
        screen(runs.unwrap_or(50))?;
    }
    if what != Some("screen") {
        agents(runs.unwrap_or(5).min(20))?;
    }
    Ok(String::new())
}

/// Median and 95th percentile, in milliseconds.
fn spread(mut all: Vec<Duration>) -> String {
    if all.is_empty() {
        return "-".into();
    }
    all.sort();
    let at = |p: f64| all[((all.len() - 1) as f64 * p).round() as usize].as_secs_f64() * 1000.0;
    format!("{:8.1} {:8.1}", at(0.5), at(0.95))
}

fn screen(runs: usize) -> Result<(), String> {
    let mut client = Client::connect()?;
    println!("{:34}{:>8} {:>8}   ({runs} runs, ms)", "", "median", "p95");
    for (label, ask) in [
        ("Round trip to Pilot", json!({"op": "state"})),
        ("Read the active window", json!({"op": "screen", "key": "bench"})),
        ("Find text in it", json!({"op": "screen", "key": "bench", "find": "a"})),
        ("Picture of it (1000 px)", json!({"op": "shot"})),
    ] {
        let mut all = Vec::new();
        for _ in 0..runs {
            let begun = Instant::now();
            client.call(&ask).map_err(|e| format!("{label}: {e}"))?;
            all.push(begun.elapsed());
        }
        println!("{label:34}{}", spread(all));
    }
    Ok(())
}

fn agents(runs: usize) -> Result<(), String> {
    println!("\n{:34}{:>17} {:>17} {:>17}   ({runs} runs, ms: median, p95)", "", "first word", "first command", "all");
    let screen = sample();
    for provider in pilot_providers::detect().into_iter().filter(|p| p.installed && p.signed_in) {
        let models = match pilot_providers::models(&provider.id) {
            Ok(models) => models,
            Err(e) => { println!("{}: {e}",provider.name); continue }
        };
        let Some(model) = models.iter().find(|m| m.fastest) else {
            println!("{}: no small model available",provider.name);
            continue
        };
        let label = format!("{} {}", provider.name, model.name);
        let warm = match Warm::start(Options {
            provider: provider.id.clone(),
            model: model.id.clone(),
            effort: String::new(),
            system: prompt::system(),
        }) {
            Ok(warm) => warm,
            Err(why) => {
                println!("{label:34}{why}");
                continue;
            }
        };
        let (mut word, mut line, mut all) = (Vec::new(), Vec::new(), Vec::new());
        let (mut tokens, mut good, mut trouble) = (0, 0, String::new());
        for _ in 0..runs {
            // As between two real requests: the next conversation is ready.
            std::thread::sleep(Duration::from_secs(2));
            let mut task = match warm.task() {
                Ok(task) => task,
                Err(why) => {
                    trouble = why;
                    break;
                }
            };
            let begun = Instant::now();
            let replies = match task.send(&prompt::first(REQUEST, &screen, false)) {
                Ok(rx) => rx,
                Err(e) => { trouble = e; break }
            };
            let mut text = String::new();
            loop {
                match replies.recv_timeout(Duration::from_secs(60)) {
                    Ok(Event::Delta(more, at)) => {
                        if text.is_empty() {
                            word.push(at.duration_since(begun));
                        }
                        let had = text.contains('\n');
                        text += &more;
                        if !had && text.contains('\n') {
                            line.push(begun.elapsed());
                        }
                    }
                    Ok(Event::Done { input_tokens, .. }) => {
                        all.push(begun.elapsed());
                        tokens = input_tokens;
                        break;
                    }
                    Ok(Event::Error(why)) => {
                        trouble = why;
                        break;
                    }
                    Err(_) => {
                        trouble = "No answer.".into();
                        break;
                    }
                }
            }
            if !trouble.is_empty() { break; }
            good += sensible(&text) as usize;
        }
        println!(
            "{label:34}{} {} {}   {tokens} tokens in, {good} of {runs} valid search plans  {trouble}",
            spread(word),
            spread(line),
            spread(all)
        );
    }
    Ok(())
}

/// Every line parses, the search is typed into the right field (or the address
/// bar), and it looks before clicking a result it cannot see yet.
fn sensible(reply: &str) -> bool {
    let lines: Vec<&str> = reply.lines().map(str::trim).filter(|l| !l.is_empty()).collect();
    matches!(lines.as_slice(),
        ["set 4 \"tax 2026\"", "press enter" | "click 5" | "click 5 \"Search\"", "look"]
        | ["click 4" | "click 4 \"Search the library\"", "type \"tax 2026\"", "press enter" | "click 5" | "click 5 \"Search\"", "look"])
}

/// A made-up results page of ordinary size.
fn sample() -> String {
    let mut out = String::from(
        "window w1 zen \"Example Library\" 1200x675 (workspace 1)\nothers: w2 ghostty \"~\", w3 spotify \"Song\" (workspace 4)\n\
1 button \"Back\"\n2 button \"Reload\"\n3 field \"Search or enter address\" = \"example.org/library\"\nheading: Example Library\n\
4* field \"Search the library\"\n5 button \"Search\"\n6 link \"Sign in\"\nheading: New this week\n",
    );
    for n in 0..45 {
        out += &format!("{} link \"Article {}: notes on local history and records\"\nPublished in the general collection, {} pages\n", n + 7, n + 1, 12 + n * 3);
    }
    out
}
