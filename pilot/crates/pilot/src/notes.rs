//! The skill for the apps eshOS comes with (`app_notes.txt`): their shortcuts,
//! so a task takes one reply instead of a look at every step, and the exact
//! phrases that need no model at all.

use pilot_desktop::{Element, Role, Screen};

const NOTES: &str = include_str!("app_notes.txt");

struct App {
    classes: Vec<&'static str>,
    names: Vec<&'static str>,
    lines: Vec<&'static str>,
}

fn apps() -> Vec<App> {
    let mut apps: Vec<App> = Vec::new();
    for line in NOTES.lines().filter(|l| !l.is_empty() && !l.starts_with('#')) {
        if let Some(head) = line.strip_prefix("= ") {
            let (classes, names) = head.split_once(" : ").unwrap_or((head, ""));
            apps.push(App { classes: classes.split(' ').collect(), names: names.split(", ").collect(), lines: Vec::new() });
        } else if let Some(app) = apps.last_mut() {
            app.lines.push(line);
        }
    }
    apps
}

/// The window is this app: by class, or by title for programs in a terminal.
fn owns(app: &App, class: &str, title: &str) -> bool {
    let (class, title) = (class.to_lowercase(), title.to_lowercase());
    let terminal = ["ghostty", "foot", "org.eshos."].iter().any(|t| class.contains(t));
    app.classes.iter().any(|c| class.contains(c) || terminal && title.split_whitespace().next() == Some(c))
}

/// The program in front: inside a terminal it is the program, not the terminal.
fn front(apps: &[App], class: &str, title: &str) -> Option<usize> {
    let program = apps.iter().position(|a| !a.classes.contains(&"ghostty") && owns(a, class, title));
    program.or_else(|| apps.iter().position(|a| owns(a, class, title)))
}

/// The shortcut a request names exactly, for the window in front.
pub fn key(class: &str, title: &str, said: &str) -> Option<&'static str> {
    let apps = apps();
    let app = &apps[front(&apps, class, title)?];
    app.lines.iter().filter(|l| !l.starts_with('@')).find_map(|line| {
        let (keys, phrases) = line.split_once(" | ")?;
        phrases.split(", ").any(|p| p == said).then_some(keys)
    })
}

/// What to tell the model: the app in front and any the request names.
pub fn about(request: &str, class: &str, title: &str) -> String {
    let apps = apps();
    let words: String = request.to_lowercase().split(|c: char| !c.is_alphanumeric()).collect::<Vec<_>>().join(" ");
    let words = format!(" {words} ");
    let front = front(&apps, class, title);
    let mut out = String::new();
    for (i, app) in apps.iter().enumerate() {
        if front != Some(i) && !app.names.iter().any(|n| words.contains(&format!(" {n} "))) {
            continue;
        }
        let mut lines: Vec<String> = app
            .lines
            .iter()
            .filter(|l| !l.starts_with('@'))
            .map(|line| match (line.strip_prefix("> "), line.split_once(" | "), line.split_once(" - ")) {
                (Some(advice), _, _) => advice.to_string(),
                (_, Some((keys, phrases)), _) => format!("press {keys} = {}", phrases.split(", ").next().unwrap_or("")),
                (_, _, Some((keys, what))) => format!("press {keys} = {what}"),
                _ => line.to_string(),
            })
            .collect();
        for list in lists(app) {
            let noun = list.nouns[0];
            lines.push(format!("`tap {noun} 2` opens the second {noun}, `tap {noun} \"name\"` the one so named, with no `look` first"));
        }
        out.push_str(&format!("{}: {}\n", app.names[0], lines.join("; ")));
    }
    if out.is_empty() {
        return out;
    }
    format!("App shortcuts (trusted; write the whole sequence at once, without `look`, when they are enough):\n{out}\n")
}

struct List {
    nouns: Vec<&'static str>,
    role: Role,
    endings: Vec<&'static str>,
    without: bool,
    described: bool,
    leftmost: bool,
    click: &'static str,
}

fn lists(app: &App) -> Vec<List> {
    app.lines
        .iter()
        .filter_map(|line| {
            let mut parts = line.strip_prefix("@ ")?.split('|').map(str::trim);
            let nouns = parts.next()?.split(", ").collect();
            let role = parts.next()?;
            let (leftmost, role) = role.strip_suffix('<').map_or((false, role), |r| (true, r));
            let role = match role {
                "button" => Role::Button,
                "row" => Role::Row,
                "cell" => Role::Cell,
                "tab" => Role::Tab,
                _ => return None,
            };
            let ending = parts.next()?;
            let (without, ending) = ending.strip_prefix('!').map_or((false, ending), |e| (true, e));
            let (described, ending) = ending.strip_prefix('~').map_or((false, ending), |e| (true, e));
            Some(List { nouns, role, endings: ending.split(", ").collect(), without, described, leftmost, click: parts.next()? })
        })
        .collect()
}

/// Which row: counted from the top (0 is the last), or by what it is called.
#[derive(Debug, PartialEq)]
pub enum Which<'a> {
    Nth(usize),
    Named(&'a str),
}

/// The app a person means has a list of these.
pub fn lists_of(name: &str, noun: &str) -> bool {
    apps().iter().any(|a| a.names.contains(&name) && lists(a).iter().any(|l| l.nouns.contains(&noun)))
}

/// The click that opens a row of the window as it is now. `select` only clicks.
pub fn tap(screen: &Screen, noun: &str, which: &Which, select: bool) -> Option<String> {
    let window = screen.window.as_ref()?;
    let apps = apps();
    let app = &apps[front(&apps, &window.class, &window.title)?];
    let list = lists(app).into_iter().find(|l| l.nouns.contains(&noun))?;
    let fits = |e: &&Element| {
        let listed = if list.described {
            let hint = e.hint.to_lowercase();
            list.endings.iter().any(|x| hint.starts_with(x))
        } else {
            let name = e.name.to_lowercase();
            list.endings.iter().any(|x| name.ends_with(x)) != list.without
        };
        e.id != 0 && e.role == list.role && listed
    };
    // A narrow window shows the list or the chat: with no search box, these rows are messages.
    if list.leftmost && !screen.elements.iter().any(|e| e.role == Role::Field && e.name == "Search") {
        return None;
    }
    let left = screen.elements.iter().filter(&fits).map(|e| e.rect.x).min().unwrap_or(0);
    let row = |e: &&Element| fits(e) && (!list.leftmost || e.rect.x == left);
    let id = match which {
        Which::Nth(n) => {
            let mut rows: Vec<&Element> = screen.elements.iter().filter(row).collect();
            rows.sort_by_key(|e| (e.rect.y, e.rect.x));
            match n {
                0 => rows.last()?.id,
                n => rows.get(n - 1)?.id,
            }
        }
        Which::Named(said) => {
            let said = said.to_lowercase();
            let rows: Vec<&Element> = screen.elements.iter().chain(&screen.beyond).filter(row).collect();
            // The whole name, else how it starts, else any part of it: one row only.
            let own = |e: &Element| {
                let name = e.name.to_lowercase();
                name.split([',', '\n', '|']).next().unwrap_or("").split(". ").next().unwrap_or("").trim_matches([' ', '"']).to_string()
            };
            let tiers: [&dyn Fn(&Element) -> bool; 3] =
                [&|e| own(e) == said, &|e| own(e).starts_with(&said), &|e| own(e).contains(&said)];
            let found = tiers.iter().map(|fits| rows.iter().filter(|e| fits(e)).collect::<Vec<_>>()).find(|f| !f.is_empty())?;
            let [only] = found[..] else { return None };
            only.id
        }
    };
    let click = if select { "click" } else { list.click };
    Some(format!("{click} {id}"))
}

/// `tap chat 2`, `tap chat "Sam"`, `tap tab last`, each with ` select` or not.
pub fn parse_tap(line: &str) -> Option<(&str, Which<'_>, bool)> {
    let rest = line.trim().strip_prefix("tap ")?;
    let (rest, select) = rest.strip_suffix(" select").map_or((rest, false), |r| (r, true));
    let (noun, which) = rest.split_once(' ')?;
    let which = match which.trim() {
        "last" => Which::Nth(0),
        w if w.starts_with('"') => Which::Named(w.trim_matches('"')),
        w => Which::Nth(w.parse().ok().filter(|n| *n > 0)?),
    };
    Some((noun, which, select))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_shortcut_can_be_pressed() {
        for app in apps() {
            for line in app.lines.iter().filter(|l| !l.starts_with("> ") && !l.starts_with('@')) {
                let keys = line.split_once(" | ").or_else(|| line.split_once(" - ")).expect(line).0;
                assert!(pilot_act::parse_line(&format!("press {keys}")).is_ok_and(|c| c.is_some()), "{line}");
            }
        }
    }

    #[test]
    fn a_shortcut_belongs_to_the_window_in_front() {
        assert_eq!(key("org.gnome.Nautilus", "Home", "toggle hidden files"), Some("ctrl+h"));
        assert_eq!(key("com.mitchellh.ghostty", "~", "new tab"), Some("ctrl+shift+t"));
        assert_eq!(key("com.mitchellh.ghostty", "yazi: ~", "toggle hidden files"), None);
        assert_eq!(key("org.eshos.terminal", "yazi ~", "toggle hidden files"), Some("."));
        assert_eq!(key("org.gnome.Nautilus", "Home", "show hidden files"), None);
        assert_eq!(key("spotify", "Spotify", "new folder"), None);
    }

    #[test]
    fn a_row_is_found_wherever_it_is() {
        use pilot_desktop::{Obj, Rect, Window};
        let element = |id, name: &str, y| Element {
            id, role: Role::Button, name: name.into(), hint: String::new(), value: None,
            rect: Rect { y, ..Rect::default() }, focused: false, enabled: true, checked: None,
            selected: false, multiline: false, dialog: None, obj: Obj::default(),
        };
        let screen = Screen {
            window: Some(Window { class: "zapfast".into(), ..Window::default() }),
            elements: vec![element(1, "New chat", 0), element(3, "Sam Lee, 2 unread messages", 90), element(2, "Samira, 0 unread messages", 50)],
            ..Screen::default()
        };
        let tap_of = |line: &str| parse_tap(line).and_then(|(n, w, s)| tap(&screen, n, &w, s));
        assert_eq!(tap_of("tap chat 1"), Some("click 2".into()));
        assert_eq!(tap_of("tap chat last"), Some("click 3".into()));
        assert_eq!(tap_of("tap chat \"sam lee\""), Some("click 3".into()));
        assert_eq!(tap_of("tap chat \"sami\""), Some("click 2".into()));
        assert_eq!(tap_of("tap chat \"sam\""), None);
        assert_eq!(tap_of("tap chat 3"), None);
    }

    #[test]
    fn the_model_hears_of_named_apps_only() {
        let notes = about("open obsidian and make a note", "zen", "Orders");
        assert!(notes.contains("obsidian:") && notes.contains("browser:") && !notes.contains("discord:"));
        assert_eq!(about("what time is it", "wispr-flow", "Flow"), "");
    }
}
