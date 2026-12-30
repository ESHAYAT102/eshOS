//! Hyprland over its sockets: one request per connection, no hyprctl process.
use crate::{Rect, Window};
use serde_json::Value;
use std::collections::HashMap;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::Duration;

const TIMEOUT: Duration = Duration::from_secs(1);

#[derive(Default)]
pub struct Hypr {
    /// The socket directory that last answered.
    dir: Mutex<Option<PathBuf>>,
    ids: Mutex<Ids>,
}

/// Gives each window its "w1", never the same one twice.
#[derive(Default)]
struct Ids {
    next: u32,
    known: HashMap<String, u32>,
}

impl Ids {
    fn name(&mut self, windows: &mut [Window]) {
        self.known.retain(|a, _| windows.iter().any(|w| w.address == *a));
        for w in windows {
            let id = *self.known.entry(w.address.clone()).or_insert_with(|| {
                self.next += 1;
                self.next
            });
            w.id = format!("w{id}");
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Monitor {
    pub name: String,
    /// Logical pixels.
    pub rect: Rect,
    pub scale: f64,
    pub focused: bool,
    /// The workspaces it shows: the normal one, and a special one over it.
    pub workspaces: Vec<String>,
}

impl Monitor {
    pub fn shows(&self, workspace: &str) -> bool {
        self.workspaces.iter().any(|w| w == workspace)
    }
}

/// Windows and monitors at one moment.
pub struct State {
    pub windows: Vec<Window>,
    pub monitors: Vec<Monitor>,
}

impl Hypr {
    fn connect(&self, socket: &str) -> Result<UnixStream, String> {
        let mut known = self.dir.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(s) = known.as_ref().and_then(|d| UnixStream::connect(d.join(socket)).ok()) {
            return Ok(s);
        }
        // Not connected yet, or Hyprland was restarted.
        for dir in candidates() {
            if let Ok(s) = UnixStream::connect(dir.join(socket)) {
                *known = Some(dir);
                return Ok(s);
            }
        }
        Err("Hyprland is not running".into())
    }

    pub fn request(&self, request: &str) -> Result<String, String> {
        let e = |e: std::io::Error| format!("Hyprland did not answer: {e}");
        let mut s = self.connect(".socket.sock")?;
        s.set_read_timeout(Some(TIMEOUT)).map_err(e)?;
        s.set_write_timeout(Some(TIMEOUT)).map_err(e)?;
        s.write_all(request.as_bytes()).map_err(e)?;
        let mut out = vec![];
        s.read_to_end(&mut out).map_err(e)?;
        Ok(String::from_utf8_lossy(&out).into_owned())
    }

    /// The stream of events, one "name>>data" line each.
    pub fn events(&self) -> Result<UnixStream, String> {
        self.connect(".socket2.sock")
    }

    pub fn state(&self) -> Result<State, String> {
        let text = self.request("[[BATCH]]j/clients;j/activewindow;j/monitors")?;
        let mut parts = serde_json::Deserializer::from_str(&text).into_iter::<Value>();
        let mut next = || parts.next().and_then(Result::ok).ok_or("Hyprland gave an unknown answer");
        let (clients, active, monitors) = (next()?, next()?, next()?);
        let mut windows = parse_windows(&clients, active["address"].as_str().unwrap_or(""));
        self.ids.lock().unwrap_or_else(|e| e.into_inner()).name(&mut windows);
        Ok(State { windows, monitors: parse_monitors(&monitors) })
    }
}

/// Waits up to `max` for an event about windows opening, closing or taking
/// focus. Without the events, it just waits.
pub fn window_event(events: Option<&UnixStream>, max: Duration) -> bool {
    let Some(mut s) = events else {
        std::thread::sleep(max);
        return true;
    };
    let _ = s.set_read_timeout(Some(max.max(Duration::from_millis(1))));
    let mut buf = [0; 4096];
    match s.read(&mut buf) {
        // Hyprland went away: look again a little later.
        Ok(0) => {
            std::thread::sleep(max);
            true
        }
        Ok(n) => String::from_utf8_lossy(&buf[..n]).contains("window"),
        Err(_) => false,
    }
}

/// Socket directories to try: the one the session names, then the newest.
fn candidates() -> Vec<PathBuf> {
    let Some(root) = std::env::var_os("XDG_RUNTIME_DIR").map(|d| PathBuf::from(d).join("hypr")) else {
        return vec![];
    };
    let mut found: Vec<_> = std::fs::read_dir(&root)
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| (e.metadata().and_then(|m| m.modified()).ok(), e.path()))
        .collect();
    found.sort_by(|a, b| b.0.cmp(&a.0));
    let named = std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").filter(|s| !s.is_empty()).map(|s| root.join(s));
    named.into_iter().chain(found.into_iter().map(|f| f.1)).collect()
}

fn int(v: &Value) -> i32 {
    v.as_f64().unwrap_or(0.0).round() as i32
}

/// A dictation bubble or the like: tiny, floating and pinned over everything.
/// Not a window to the person.
fn helper(c: &Value) -> bool {
    c["floating"] == true && c["pinned"] == true && int(&c["size"][0]) <= 240 && int(&c["size"][1]) <= 120
}

fn parse_windows(clients: &Value, active: &str) -> Vec<Window> {
    let mut list: Vec<&Value> = clients.as_array().into_iter().flatten().filter(|c| c["mapped"] != false && !helper(c)).collect();
    // Most recently used first, so the ones that matter are listed first.
    list.sort_by_key(|c| c["focusHistoryID"].as_i64().unwrap_or(i64::MAX));
    list.iter()
        .map(|c| {
            let text = |k: &str| c[k].as_str().unwrap_or("").to_string();
            Window {
                id: String::new(),
                address: text("address"),
                stable: text("stableId"),
                class: text("class"),
                title: text("title"),
                pid: int(&c["pid"]),
                workspace: c["workspace"]["name"].as_str().unwrap_or("").to_string(),
                rect: Rect { x: int(&c["at"][0]), y: int(&c["at"][1]), w: int(&c["size"][0]), h: int(&c["size"][1]) },
                active: !active.is_empty() && c["address"] == active,
                xwayland: c["xwayland"] == true,
            }
        })
        .collect()
}

fn parse_monitors(v: &Value) -> Vec<Monitor> {
    v.as_array()
        .into_iter()
        .flatten()
        .filter(|m| m["disabled"] != true)
        .map(|m| {
            let scale = m["scale"].as_f64().filter(|s| *s > 0.0).unwrap_or(1.0);
            let (mut w, mut h) = (m["width"].as_f64().unwrap_or(0.0), m["height"].as_f64().unwrap_or(0.0));
            // Odd transforms are the quarter turns.
            if m["transform"].as_i64().unwrap_or(0) % 2 == 1 {
                std::mem::swap(&mut w, &mut h);
            }
            Monitor {
                name: m["name"].as_str().unwrap_or("").to_string(),
                rect: Rect { x: int(&m["x"]), y: int(&m["y"]), w: (w / scale).round() as i32, h: (h / scale).round() as i32 },
                scale,
                focused: m["focused"] == true,
                workspaces: ["activeWorkspace", "specialWorkspace"]
                    .iter()
                    .filter_map(|k| m[k]["name"].as_str().filter(|n| !n.is_empty()).map(str::to_string))
                    .collect(),
            }
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn windows_and_monitors_are_understood() {
        let c = json!([
            {"address":"0xb","mapped":true,"at":[606,21],"size":[573,311],"workspace":{"id":1,"name":"1"},"class":"b","title":"B","pid":2,"xwayland":false,"focusHistoryID":1},
            {"address":"0xa","mapped":true,"at":[0,0],"size":[10,10],"workspace":{"id":4,"name":"4"},"class":"a","title":"A","pid":1,"xwayland":true,"focusHistoryID":0}]);
        let w = parse_windows(&c, "0xa");
        assert_eq!((w[0].class.as_str(), w[0].active, w[0].xwayland), ("a", true, true));
        assert_eq!((w[1].rect, w[1].active), (Rect { x: 606, y: 21, w: 573, h: 311 }, false));
        let m = parse_monitors(&json!([{"name":"M","width":1920,"height":1080,"x":100,"y":0,"scale":1.6,"transform":1,"focused":true}]));
        assert_eq!(m[0].rect, Rect { x: 100, y: 0, w: 675, h: 1200 });
    }

    #[test]
    fn window_names_last_and_are_not_reused() {
        let win = |a: &str| Window { address: a.into(), ..Default::default() };
        let mut ids = Ids::default();
        let mut one = vec![win("0xa"), win("0xb")];
        ids.name(&mut one);
        let mut two = vec![win("0xb")];
        ids.name(&mut two);
        assert_eq!(two[0].id, "w2");
        let mut three = vec![win("0xa"), win("0xb")];
        ids.name(&mut three);
        assert_eq!((three[0].id.as_str(), three[1].id.as_str()), ("w3", "w2"));
    }
}
