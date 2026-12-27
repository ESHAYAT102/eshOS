//! Keys by name and by character, and the keymap that types any character.
//!
//! The keymap is the standard US one, with whatever other characters a text
//! needs (accents, emoji, Bangla) behind AltGr on the letter and number keys,
//! as European keyboards have them. (Chromium drops characters on spare keys it
//! has no name for.) They stay there after the text: an X11 app fetches the
//! keymap a little after it was told of a change, and taking them back too soon
//! would swap its last characters.
use std::collections::HashMap;
use std::fmt;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Default)]
pub struct Mods {
    pub ctrl: bool,
    pub shift: bool,
    pub alt: bool,
    pub logo: bool,
    /// AltGr: only for typing the extra characters.
    pub(crate) level3: bool,
}

impl Mods {
    pub fn none(self) -> bool {
        self == Mods::default()
    }
    /// Ctrl, Alt or Super: the key is a shortcut, not text.
    pub fn chord(self) -> bool {
        self.ctrl || self.alt || self.logo
    }
    /// The bits `zwp_virtual_keyboard_v1.modifiers` takes in our keymap.
    pub(crate) fn bits(self) -> u32 {
        self.shift as u32 | (self.ctrl as u32) << 2 | (self.alt as u32) << 3 | (self.logo as u32) << 6 | (self.level3 as u32) << 7
    }
    pub(crate) fn codes(self) -> impl Iterator<Item = u32> {
        [(self.ctrl, 29), (self.alt, 56), (self.logo, 125), (self.level3, 100), (self.shift, 42)].into_iter().filter(|m| m.0).map(|m| m.1)
    }
}

/// One key with its modifiers. `key` is the name used everywhere: "enter",
/// "esc", "f5", or the character itself in lower case.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub struct Chord {
    pub mods: Mods,
    pub key: String,
}

impl Chord {
    pub fn is(&self, text: &str) -> bool {
        parse_chord(text).is_ok_and(|c| c == *self)
    }
}

impl fmt::Display for Chord {
    /// As a person reads it: "Ctrl + Shift + T".
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        // Super on its own is both the key and the modifier.
        for (on, name) in [(self.mods.logo && self.key != "super", "Super"), (self.mods.ctrl, "Ctrl"), (self.mods.alt, "Alt"), (self.mods.shift, "Shift")] {
            if on {
                write!(f, "{name} + ")?;
            }
        }
        let mut letters = self.key.chars();
        let first = letters.next().unwrap_or(' ');
        write!(f, "{}{}", first.to_uppercase(), letters.as_str())
    }
}

const NAMED: &[(&str, u32)] = &[
    ("esc", 1), ("backspace", 14), ("tab", 15), ("enter", 28), ("space", 57), ("capslock", 58),
    ("f1", 59), ("f2", 60), ("f3", 61), ("f4", 62), ("f5", 63), ("f6", 64), ("f7", 65), ("f8", 66),
    ("f9", 67), ("f10", 68), ("f11", 87), ("f12", 88), ("print", 99), ("home", 102), ("up", 103),
    ("pageup", 104), ("left", 105), ("right", 106), ("end", 107), ("down", 108), ("pagedown", 109),
    ("insert", 110), ("delete", 111), ("pause", 119), ("menu", 127),
];

/// The US keys: code, plain, with Shift.
const US: &[(u32, char, char)] = &[
    (2, '1', '!'), (3, '2', '@'), (4, '3', '#'), (5, '4', '$'), (6, '5', '%'), (7, '6', '^'), (8, '7', '&'),
    (9, '8', '*'), (10, '9', '('), (11, '0', ')'), (12, '-', '_'), (13, '=', '+'), (16, 'q', 'Q'), (17, 'w', 'W'),
    (18, 'e', 'E'), (19, 'r', 'R'), (20, 't', 'T'), (21, 'y', 'Y'), (22, 'u', 'U'), (23, 'i', 'I'), (24, 'o', 'O'),
    (25, 'p', 'P'), (26, '[', '{'), (27, ']', '}'), (30, 'a', 'A'), (31, 's', 'S'), (32, 'd', 'D'), (33, 'f', 'F'),
    (34, 'g', 'G'), (35, 'h', 'H'), (36, 'j', 'J'), (37, 'k', 'K'), (38, 'l', 'L'), (39, ';', ':'), (40, '\'', '"'),
    (41, '`', '~'), (43, '\\', '|'), (44, 'z', 'Z'), (45, 'x', 'X'), (46, 'c', 'C'), (47, 'v', 'V'), (48, 'b', 'B'),
    (49, 'n', 'N'), (50, 'm', 'M'), (51, ',', '<'), (52, '.', '>'), (53, '/', '?'), (57, ' ', ' '),
];

/// The key code and whether it needs Shift.
pub(crate) fn ascii(c: char) -> Option<(u32, bool)> {
    match c {
        '\n' => Some((28, false)),
        '\t' => Some((15, false)),
        _ => US.iter().find_map(|&(code, low, up)| match c {
            _ if c == low => Some((code, false)),
            _ if c == up => Some((code, true)),
            _ => None,
        }),
    }
}

pub(crate) fn code(key: &str) -> Option<u32> {
    let mut letters = key.chars();
    match (letters.next(), letters.next()) {
        (Some(c), None) => ascii(c).map(|k| k.0),
        _ => NAMED.iter().find(|n| n.0 == key).map(|n| n.1),
    }
}

/// "ctrl+f", "Ctrl + Shift + T", "ctrl-f", "ctrl f", "⌘K", "Page Down".
pub fn parse_chord(text: &str) -> Result<Chord, String> {
    let text = text.trim().trim_matches(['"', '\'', '`']).trim();
    let mut mods = Mods::default();
    let mut key = None;
    // "+" separates and is a key: "ctrl++" and "ctrl + +" end with the key.
    let (body, plus) = match text.strip_suffix('+') {
        Some(rest) if rest.is_empty() || rest.trim_end().ends_with('+') => (rest.trim_end().trim_end_matches('+'), true),
        _ => (text, false),
    };
    let lower = body.to_lowercase().replace("page up", "pageup").replace("page down", "pagedown").replace("caps lock", "capslock");
    let split = |c: char| c == '+' || c.is_whitespace();
    let mut parts: Vec<&str> = lower.split(split).filter(|p| !p.is_empty()).collect();
    // "ctrl-shift-t", but "-" and "ctrl+-" are the minus key.
    if let [one] = parts[..]
        && one.len() > 1
        && one.contains('-')
    {
        parts = one.split('-').collect();
        if one.ends_with("--") {
            parts.truncate(parts.len() - 2);
            parts.push("-");
        }
    }
    if plus {
        parts.push("+");
    }
    for part in parts {
        match part {
            "ctrl" | "control" | "ctl" | "strg" => mods.ctrl = true,
            "shift" => mods.shift = true,
            "alt" | "option" | "opt" => mods.alt = true,
            "super" | "win" | "windows" | "meta" | "cmd" | "command" | "logo" | "mod4" => mods.logo = true,
            _ if key.is_some() => return Err(format!("press one key at a time, not \"{text}\"")),
            _ => {
                let name = match part {
                    "return" | "ret" | "kpenter" | "kp_enter" => "enter",
                    "escape" => "esc",
                    "del" => "delete",
                    "ins" => "insert",
                    "bksp" | "back" => "backspace",
                    "spacebar" => "space",
                    "pgup" | "prior" | "page_up" => "pageup",
                    "pgdn" | "pgdown" | "next" | "page_down" => "pagedown",
                    "arrowup" | "uparrow" | "↑" => "up",
                    "arrowdown" | "downarrow" | "↓" => "down",
                    "arrowleft" | "leftarrow" | "←" => "left",
                    "arrowright" | "rightarrow" | "→" => "right",
                    "plus" => "+",
                    "minus" => "-",
                    "comma" => ",",
                    "period" | "dot" => ".",
                    "slash" => "/",
                    "printscreen" | "prtsc" => "print",
                    "contextmenu" => "menu",
                    p => p,
                };
                if code(name).is_none() {
                    return Err(format!("no key called \"{part}\""));
                }
                key = Some(name.to_string());
            }
        }
    }
    let mut key = match key {
        Some(k) => k,
        None if mods == (Mods { logo: true, ..Mods::default() }) => "super".into(),
        None => return Err("press needs a key, like: press ctrl+f".into()),
    };
    // "?" is Shift + / on a US keyboard: one way of writing it.
    if let Some((c, true)) = key.chars().next().filter(|_| key.chars().count() == 1).and_then(ascii) {
        mods.shift = true;
        key = US.iter().find(|k| k.0 == c).unwrap().1.to_string();
    }
    Ok(Chord { mods, key })
}

/// The keys that take extra characters, as the keymap and the kernel name them.
fn places() -> impl Iterator<Item = (String, u32)> {
    let row = |name: &'static str, first: u32, keys: u32| (0..keys).map(move |i| (format!("{name}{:02}", i + 1), first + i));
    row("AD", 16, 12).chain(row("AC", 30, 11)).chain(row("AB", 44, 10)).chain(row("AE", 2, 12))
}
/// Two characters on each: with AltGr, and with AltGr and Shift.
pub(crate) const ROOM: usize = 45 * 2;

/// Which character sits on which key.
#[derive(Clone, Default)]
pub(crate) struct Extra {
    slots: Vec<char>,
    at: HashMap<char, usize>,
}

impl Extra {
    pub fn key(&self, c: char) -> Option<(u32, bool)> {
        self.at.get(&c).and_then(|&i| Some((places().nth(i / 2)?.1, i % 2 == 1)))
    }

    /// Makes room for these; true when the keymap changed. At most `ROOM` of them.
    pub fn add(&mut self, wanted: &[char]) -> Change {
        let new: Vec<char> = wanted.iter().copied().filter(|c| !self.at.contains_key(c)).collect();
        if new.is_empty() {
            return Change::None;
        }
        let full = self.slots.len() + new.len() > ROOM;
        if full {
            self.slots.clear();
        }
        self.slots.extend(if full { wanted } else { &new[..] });
        self.at = self.slots.iter().enumerate().map(|(i, &c)| (c, i)).collect();
        if full { Change::Moved } else { Change::Added }
    }

    pub fn keymap(&self) -> String {
        let mut keys = String::new();
        for (pair, (name, code)) in self.slots.chunks(2).zip(places()) {
            let sym = |c: Option<&char>| c.map_or("NoSymbol".into(), |&c| format!("U{:04X}", c as u32));
            let &(_, low, up) = US.iter().find(|k| k.0 == code).unwrap();
            keys += &format!(
                "    replace key <{name}> {{ type[Group1] = \"FOUR_LEVEL\", symbols[Group1] = [ U{:04X}, U{:04X}, {}, {} ] }};\n",
                low as u32,
                up as u32,
                sym(pair.first()),
                sym(pair.get(1))
            );
        }
        format!(
            "xkb_keymap {{\n  xkb_keycodes {{ include \"evdev+aliases(qwerty)\" }};\n  \
             xkb_types {{ include \"complete\" }};\n  xkb_compat {{ include \"complete\" }};\n  \
             xkb_symbols {{\n    include \"pc+us+inet(evdev)+level3(ralt_switch)\"\n{keys}  }};\n}};\n"
        )
    }
}

#[derive(PartialEq, Clone, Copy, Debug)]
pub(crate) enum Change {
    None,
    /// Every key that had a character still has it.
    Added,
    /// Keys changed their character: apps must have read the last text first.
    Moved,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chords() {
        for (text, shown) in [
            ("ctrl+f", "Ctrl + F"), ("Ctrl + Shift + T", "Ctrl + Shift + T"), ("ctrl-f", "Ctrl + F"), ("CTRL F", "Ctrl + F"),
            ("Return", "Enter"), ("ctrl++", "Ctrl + Shift + ="), ("ctrl+-", "Ctrl + -"), ("-", "-"), ("+", "Shift + ="),
            ("Page Down", "Pagedown"), ("super", "Super"), ("alt+F4", "Alt + F4"), ("?", "Shift + /"), ("escape", "Esc"),
        ] {
            assert_eq!(parse_chord(text).unwrap().to_string(), shown, "{text}");
        }
        for bad in ["", "ctrl", "ctrl+f+g", "ctrl+foo", "hello"] {
            assert!(parse_chord(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn every_ascii_character_has_a_key() {
        assert!((' '..='~').all(|c| ascii(c).is_some()));
    }

    #[test]
    fn extra_characters_keep_their_keys() {
        let mut e = Extra::default();
        assert_eq!(e.add(&['é', 'ñ']), Change::Added);
        let was = e.key('é');
        assert_eq!(e.add(&['😀', 'é']), Change::Added);
        assert_eq!(e.key('é'), was);
        assert_eq!(e.add(&['ñ']), Change::None);
        assert!(e.keymap().contains("U1F600"));
        let many: Vec<char> = ('\u{980}'..).take(ROOM).collect();
        assert_eq!(e.add(&many), Change::Moved);
        assert!(many.iter().all(|&c| e.key(c).is_some()));
    }
}
