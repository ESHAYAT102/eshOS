//! Guard automatic capture against audio played through PipeWire, including
//! PulseAudio clients connected through pipewire-pulse.
use serde_json::Value;
use std::io::Read;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

pub fn quiet() -> bool {
    let Ok(mut child) = Command::new("pw-dump")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    else {
        return false;
    };
    let mut stdout = child.stdout.take().unwrap();
    let reader = std::thread::spawn(move || {
        let mut json = Vec::new();
        stdout.read_to_end(&mut json).ok()?;
        Some(json)
    });
    let until = Instant::now() + Duration::from_millis(350);
    loop {
        match child.try_wait() {
            Ok(Some(status)) if status.success() => {
                // Don't wait on a pipe still held open by another process.
                while !reader.is_finished() && Instant::now() < until {
                    std::thread::sleep(Duration::from_millis(5));
                }
                return reader.is_finished()
                    && reader.join().ok().flatten().is_some_and(|json| quiet_snapshot(&json));
            }
            Ok(None) if Instant::now() < until => std::thread::sleep(Duration::from_millis(5)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return false;
            }
        }
    }
}

fn quiet_snapshot(json: &[u8]) -> bool {
    let Ok(objects) = serde_json::from_slice::<Vec<Value>>(json) else {
        return false;
    };
    let mut core = false;
    for object in objects {
        match object["type"].as_str() {
            Some("PipeWire:Interface:Core") => core = true,
            Some("PipeWire:Interface:Node") => {
                let info = &object["info"];
                let props = &info["props"];
                if props["node.driver"].as_bool() == Some(true)
                    && matches!(props["node.name"].as_str(), Some("Dummy-Driver" | "Freewheel-Driver"))
                {
                    continue;
                }
                let Some(class) = props["media.class"].as_str() else {
                    return false;
                };
                if class == "Stream/Output/Audio"
                    && !matches!(info["state"].as_str(), Some("idle" | "suspended" | "creating"))
                {
                    return false;
                }
            }
            Some(_) => {}
            None => return false,
        }
    }
    core
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_known_quiet_graphs_pass() {
        let graph = |class, state| format!(
            r#"[{{"type":"PipeWire:Interface:Core"}},{{"type":"PipeWire:Interface:Node","info":{{"state":"{state}","props":{{"media.class":"{class}"}}}}}}]"#
        );
        assert!(quiet_snapshot(graph("Stream/Input/Audio", "running").as_bytes()));
        assert!(quiet_snapshot(graph("Stream/Output/Audio", "idle").as_bytes()));
        assert!(!quiet_snapshot(graph("Stream/Output/Audio", "running").as_bytes()));
        assert!(!quiet_snapshot(graph("Stream/Output/Audio", "").as_bytes()));
        assert!(!quiet_snapshot(b"[]"));
        assert!(!quiet_snapshot(b"["));
        assert!(quiet_snapshot(br#"[{"type":"PipeWire:Interface:Core"},{"type":"PipeWire:Interface:Node","info":{"props":{"node.driver":true,"node.name":"Dummy-Driver"}}}]"#));
    }
}
