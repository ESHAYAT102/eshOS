//! Shortcut strings: checking them, showing them, and finding what else uses
//! them. Hyprland consumes the checked names from `eshos-pilot bindings`.

use serde_json::Value;
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::time::Duration;

/// The descriptions pilot.lua gives its own binds.
const OURS: [&str; 2] = ["Pilot", "Stop Pilot"];

/// Modifiers in the order they are written, with the names people also use.
const MODS: [(&str, &str, u32, &[&str]); 4] = [
    ("SUPER", "Super", 64, &["SUPER", "WIN", "META", "LOGO", "MOD4"]),
    ("SHIFT", "Shift", 1, &["SHIFT"]),
    ("CTRL", "Ctrl", 4, &["CTRL", "CONTROL"]),
    ("ALT", "Alt", 8, &["ALT", "MOD1"]),
];

/// Named keys: as Hyprland takes them, and as a person reads them. A name
/// Hyprland does not know is a config error, so only these are accepted.
const NAMED: [(&str, &str); 28] = [
    ("period", "."),
    ("comma", ","),
    ("slash", "/"),
    ("minus", "-"),
    ("equal", "="),
    ("grave", "`"),
    ("semicolon", ";"),
    ("apostrophe", "'"),
    ("bracketleft", "["),
    ("bracketright", "]"),
    ("backslash", "\\"),
    ("SPACE", "Space"),
    ("RETURN", "Enter"),
    ("ESCAPE", "Esc"),
    ("TAB", "Tab"),
    ("BACKSPACE", "Backspace"),
    ("DELETE", "Delete"),
    ("INSERT", "Insert"),
    ("HOME", "Home"),
    ("END", "End"),
    ("PRIOR", "Page Up"),
    ("NEXT", "Page Down"),
    ("LEFT", "Left"),
    ("RIGHT", "Right"),
    ("UP", "Up"),
    ("DOWN", "Down"),
    ("PRINT", "Print Screen"),
    ("MENU", "Menu"),
];

const XF86: [&str; 24] = [
    "XF86Assistant",
    "XF86Tools",
    "XF86Launch1",
    "XF86Launch2",
    "XF86Launch3",
    "XF86Launch4",
    "XF86Launch5",
    "XF86Launch6",
    "XF86Launch7",
    "XF86Launch8",
    "XF86Launch9",
    "XF86LaunchA",
    "XF86LaunchB",
    "XF86Calculator",
    "XF86Search",
    "XF86HomePage",
    "XF86Mail",
    "XF86Explorer",
    "XF86Favorites",
    "XF86AudioPlay",
    "XF86AudioMicMute",
    "XF86AudioRecord",
    "XF86TouchpadToggle",
    "XF86PowerOff",
];

/// A checked shortcut.
#[derive(Debug, PartialEq)]
struct Chord {
    /// Indexes into `MODS`, in order.
    mods: Vec<usize>,
    key: String,
}

fn key_name(part: &str) -> Option<String> {
    let upper = part.to_ascii_uppercase();
    if let Some(n) = part.to_ascii_lowercase().strip_prefix("code:") {
        if n.is_empty() || n.len() > 3 || !n.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        let n: u32 = n.parse().ok()?;
        return (9..=767).contains(&n).then(|| format!("code:{n}"));
    }
    if part.len() == 1 && part.as_bytes()[0].is_ascii_alphanumeric() {
        return Some(upper);
    }
    if let Some(n) = upper.strip_prefix('F').and_then(|n| n.parse::<u32>().ok()) {
        return (1..=24).contains(&n).then(|| format!("F{n}"));
    }
    let named = match upper.as_str() {
        "ENTER" => "RETURN",
        "ESC" => "ESCAPE",
        "PAGE_UP" => "PRIOR",
        "PAGE_DOWN" => "NEXT",
        "." => "PERIOD",
        "," => "COMMA",
        "/" => "SLASH",
        other => other,
    };
    NAMED
        .iter()
        .map(|(name, _)| *name)
        .chain(XF86)
        .find(|name| name.eq_ignore_ascii_case(named))
        .map(str::to_string)
}

/// Keys that type nothing, so they may stand alone: F13 and up, XF86 keys and
/// the high key codes such as the AI key.
fn special(key: &str) -> bool {
    key.starts_with("XF86")
        || key.strip_prefix('F').and_then(|n| n.parse::<u32>().ok()).is_some_and(|n| n >= 13)
        || key.strip_prefix("code:").and_then(|n| n.parse::<u32>().ok()).is_some_and(|n| (191..=255).contains(&n))
}

fn parse(keys: &str) -> Result<Chord, String> {
    let bad = || format!("{} is not a shortcut", keys.chars().take(60).collect::<String>().escape_default());
    if keys.len() > 80 || !keys.bytes().all(|b| b == b' ' || b.is_ascii_graphic()) {
        return Err(bad());
    }
    let parts: Vec<&str> = keys.split('+').map(str::trim).collect();
    let (last, held) = parts.split_last().ok_or_else(bad)?;
    let mut mods = Vec::new();
    for part in held {
        let upper = part.to_ascii_uppercase();
        let at = MODS.iter().position(|m| m.3.contains(&upper.as_str())).ok_or_else(bad)?;
        if mods.contains(&at) {
            return Err(bad());
        }
        mods.push(at);
    }
    mods.sort_unstable();
    let key = key_name(last).ok_or_else(bad)?;
    // Shift alone would take capitals away from typing.
    if !special(&key) && !mods.iter().any(|&m| MODS[m].0 != "SHIFT") {
        return Err("Add Super, Ctrl or Alt, or use a special key".into());
    }
    Ok(Chord { mods, key })
}

/// The shortcut written the one way Hyprland and Pilot want it.
pub fn valid_keys(keys: &str) -> Result<String, String> {
    let chord = parse(keys)?;
    let mut parts: Vec<&str> = chord.mods.iter().map(|&m| MODS[m].0).collect();
    parts.push(&chord.key);
    Ok(parts.join(" + "))
}

/// The shortcut as a person reads it: "Super + .", "AI key".
pub fn pretty_keys(keys: &str) -> String {
    let Ok(chord) = parse(keys) else {
        return keys.chars().filter(|c| !c.is_control()).collect();
    };
    let key = match chord.key.as_str() {
        "code:248" => "AI key".into(),
        "code:201" => "Copilot key".into(),
        k => match NAMED.iter().find(|(name, _)| *name == k) {
            Some((_, shown)) => shown.to_string(),
            None => match k.strip_prefix("code:") {
                Some(n) => format!("Key {n}"),
                None => k.strip_prefix("XF86").unwrap_or(k).to_string(),
            },
        },
    };
    let mut parts: Vec<String> = chord.mods.iter().map(|&m| MODS[m].1.to_string()).collect();
    parts.push(key);
    parts.join(" + ")
}

/// What else uses these keys in a `j/binds` answer, not counting Pilot.
fn conflict_in(keys: &str, binds: &str) -> Option<String> {
    let chord = parse(keys).ok()?;
    let mask: u64 = chord.mods.iter().map(|&m| u64::from(MODS[m].2)).sum();
    let code = chord.key.strip_prefix("code:").and_then(|n| n.parse::<u64>().ok());
    let mut found: Vec<String> = Vec::new();
    for bind in serde_json::from_str::<Value>(binds).ok()?.as_array()? {
        let text = |name: &str| bind.get(name).and_then(Value::as_str).unwrap_or("");
        let number = |name: &str| bind.get(name).and_then(Value::as_u64).unwrap_or(0);
        if number("modmask") != mask || !text("submap").is_empty() {
            continue;
        }
        // Lua binds may give the whole chord as the key.
        let key = text("key").rsplit('+').next().unwrap_or("").trim();
        let same = key.eq_ignore_ascii_case(&chord.key) || code.is_some_and(|c| number("keycode") == c);
        let what = text("description");
        if !same || OURS.contains(&what) {
            continue;
        }
        let what = if what.is_empty() { "another shortcut" } else { what };
        if !found.iter().any(|f| f == what) {
            found.push(what.to_string());
        }
    }
    (!found.is_empty()).then(|| found.join(", "))
}

fn hyprland(request: &str) -> Option<String> {
    let path = PathBuf::from(std::env::var_os("XDG_RUNTIME_DIR")?)
        .join("hypr")
        .join(std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE")?)
        .join(".socket.sock");
    let mut socket = UnixStream::connect(path).ok()?;
    socket.set_read_timeout(Some(Duration::from_secs(1))).ok()?;
    socket.set_write_timeout(Some(Duration::from_secs(1))).ok()?;
    socket.write_all(request.as_bytes()).ok()?;
    let mut answer = String::new();
    socket.read_to_string(&mut answer).ok()?;
    Some(answer)
}

/// What else uses these keys now; None when nothing does or Hyprland is not up.
pub fn key_conflict(keys: &str) -> Option<String> {
    conflict_in(keys, &hyprland("j/binds")?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writes_keys_one_way() {
        for (from, to) in [
            ("super+j", "SUPER + J"),
            ("SUPER + period", "SUPER + period"),
            ("Super + .", "SUPER + period"),
            ("alt + control + shift + WIN + PERIOD", "SUPER + SHIFT + CTRL + ALT + period"),
            ("code:248", "code:248"),
            ("CODE:248", "code:248"),
            ("f13", "F13"),
            ("xf86assistant", "XF86Assistant"),
            ("ctrl + esc", "CTRL + ESCAPE"),
            ("SUPER + page_up", "SUPER + PRIOR"),
        ] {
            assert_eq!(valid_keys(from).as_deref(), Ok(to), "{from}");
        }
    }

    #[test]
    fn refuses_what_could_break_or_steal() {
        for keys in [
            "",
            "+",
            "j",
            "SHIFT + J",
            "F5",
            "code:38",
            "SUPER",
            "SUPER + ",
            "SUPER + SUPER + J",
            "HYPER + J",
            "SUPER + nosuchkey",
            "SUPER + F25",
            "code:0",
            "code:99999999999",
            "SUPER + code:1e2",
            "SUPER + J\" })",
            "SUPER + J'; os.execute('x') --",
            "SUPER + J\n",
            "SUPER\t+ J",
            "SUPER + é",
            &"A".repeat(500),
        ] {
            assert!(valid_keys(keys).is_err(), "{keys:?}");
        }
    }

    #[test]
    fn reads_like_a_person_writes() {
        for (keys, shown) in [
            ("SUPER + period", "Super + ."),
            ("code:248", "AI key"),
            ("SUPER + SHIFT + period", "Super + Shift + ."),
            ("SUPER + J", "Super + J"),
            ("CTRL + ALT + PRIOR", "Ctrl + Alt + Page Up"),
            ("SUPER + code:201", "Super + Copilot key"),
            ("F13", "F13"),
        ] {
            assert_eq!(pretty_keys(keys), shown);
        }
        assert_eq!(pretty_keys("odd\u{1b}thing"), "oddthing");
    }

    #[test]
    fn names_what_else_uses_the_keys() {
        let binds = r#"[
            {"modmask":64,"submap":"","key":"PERIOD","keycode":0,"description":"Clear notifications"},
            {"modmask":64,"submap":"","key":"period","keycode":0,"description":"Pilot"},
            {"modmask":65,"submap":"","key":"period","keycode":0,"description":"Stop Pilot"},
            {"modmask":0,"submap":"","key":"","keycode":248,"description":"AI"},
            {"modmask":64,"submap":"resize","key":"J","keycode":0,"description":"Resize"},
            {"modmask":64,"submap":"","key":"SUPER + K","keycode":0,"description":""}
        ]"#;
        assert_eq!(conflict_in("SUPER + period", binds).as_deref(), Some("Clear notifications"));
        assert_eq!(conflict_in("code:248", binds).as_deref(), Some("AI"));
        assert_eq!(conflict_in("SUPER + SHIFT + period", binds), None);
        assert_eq!(conflict_in("SUPER + J", binds), None);
        assert_eq!(conflict_in("SUPER + K", binds).as_deref(), Some("another shortcut"));
        assert_eq!(conflict_in("SUPER + L", "not json"), None);
    }
}
