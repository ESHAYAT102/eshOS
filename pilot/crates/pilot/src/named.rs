//! `click 12 "Open 7"`: models are asked to name what they click, because small
//! ones sometimes take the number from the line above. The name is checked
//! against the element, and decides when only one element has it.
use pilot_desktop::Screen;

/// The line for the command parser, without the name; an error when number and
/// name do not belong together.
pub fn check(line: &str, screen: &Screen) -> Result<String, String> {
    let Some((verb, id, label, rest)) = split(line) else { return Ok(line.to_string()) };
    let out = |id: u32| format!("{verb} {id}{}{rest}", if rest.is_empty() { "" } else { " " });
    let Some(element) = screen.element(id) else { return Ok(out(id)) };
    let (wanted, real) = (plain(&label), plain(&element.name));
    // An element without a name of its own may be called anything.
    if wanted.is_empty() || real.is_empty() || wanted == real {
        return Ok(out(id));
    }
    let all = || screen.elements.iter().chain(&screen.beyond).filter(|e| e.id != 0);
    let mut same = all().filter(|e| plain(&e.name) == wanted);
    match (same.next(), same.next()) {
        (Some(only), None) => Ok(out(only.id)),
        // Shortened or with its state added, but the same thing.
        (None, _) if real.contains(&wanted) || wanted.contains(&real) => Ok(out(id)),
        _ => Err(format!("{id} is “{}”, not “{label}”: check the number", element.name)),
    }
}

/// Verb, number, name and what follows, when a click carries a name.
fn split(line: &str) -> Option<(&str, u32, String, &str)> {
    let line = line.trim();
    let (verb, after) = line.split_once(' ')?;
    if !["click", "double", "hover"].contains(&verb.to_lowercase().as_str()) {
        return None;
    }
    let (id, after) = after.trim_start().split_once(' ')?;
    let id = id.parse().ok()?;
    let mut read = serde_json::Deserializer::from_str(after.trim_start()).into_iter::<String>();
    let label = read.next()?.ok()?;
    Some((verb, id, label, after.trim_start()[read.byte_offset()..].trim()))
}

fn plain(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase()
}

#[cfg(test)]
mod tests {
    use super::*;
    use pilot_desktop::{Element, Obj, Rect, Role};

    fn screen() -> Screen {
        let element = |(id, name): (u32, &str)| Element {
            id,
            role: Role::Button,
            name: name.into(),
            hint: String::new(),
            value: None,
            rect: Rect::default(),
            focused: false,
            enabled: true,
            checked: None,
            selected: false,
            multiline: false,
            dialog: None,
            obj: Obj::default(),
        };
        let all = [(1, "Open 6"), (2, "Open 7"), (3, "Download"), (4, "Download"), (5, ""), (6, "Inbox (3 new)")];
        Screen { elements: all.map(element).into(), beyond: vec![element((9, "Search"))], ..Screen::default() }
    }

    #[test]
    fn the_name_decides() {
        for (line, want) in [
            ("click 2 \"Open 7\"", "click 2"),
            ("click 1 \"Open 7\"", "click 2"),
            ("click 1 \"open  7\" right", "click 2 right"),
            ("click 4 \"Download\"", "click 4"),
            ("click 5 \"Menu\"", "click 5"),
            ("click 6 \"Inbox\"", "click 6"),
            ("click 1 \"Search\"", "click 9"),
            ("click 2", "click 2"),
            ("click 340,220", "click 340,220"),
            ("set 9 \"Open 7\"", "set 9 \"Open 7\""),
        ] {
            assert_eq!(check(line, &screen()).as_deref(), Ok(want), "{line}");
        }
    }

    #[test]
    fn a_name_that_fits_nothing_or_several_is_refused() {
        assert!(check("click 1 \"Delete\"", &screen()).is_err());
        assert!(check("click 1 \"Download\"", &screen()).is_err());
    }
}
