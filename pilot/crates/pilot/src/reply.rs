//! What Pilot says, made to fit a glance whatever the model wrote: a headline,
//! then one row for each thing in a list, with names people know. Nothing is
//! cut off for length; only narration after an action is dropped.

/// The lines of a reply: the first is the headline, the others are rows.
/// `acted`: something was done, and the person did not ask a question.
/// `apps`: each open window's internal class and the name people know.
/// `elements`: the screen's numbers and names, so no number reaches the person.
pub fn tidy(text: &str, acted: bool, apps: &[(String, String)], elements: &[(u32, String)]) -> String {
    let mut lines: Vec<String> = text.lines().map(plain).filter(|l| !l.is_empty()).collect();
    if lines.len() == 1 {
        lines = listed(&lines[0]).unwrap_or(lines);
    }
    let list = lines.len() > 1;
    if acted && !list {
        lines = lines.iter().map(|l| brief(l)).collect();
    }
    let mut out = Vec::new();
    for (n, line) in lines.iter().enumerate() {
        let mut line = places(&named(&unnumbered(line, elements), apps), list && n > 0);
        if list && n == 0 {
            line = headline(&line);
        }
        let line = line.trim().trim_end_matches([';', ',', ':']);
        let line = if line.ends_with("..") { line } else { line.trim_end_matches('.') };
        if !line.is_empty() {
            out.push(line.to_string());
        }
    }
    recount(&mut out);
    out.join("\n")
}

/// "1 window" over two windows is put right from the rows.
fn recount(lines: &mut [String]) {
    let rows = lines.len().saturating_sub(1);
    let Some(head) = lines.first_mut().filter(|_| rows > 0) else { return };
    let words: Vec<&str> = head.split(' ').collect();
    if let [n, "window" | "windows"] = words[..]
        && n.parse::<usize>().is_ok()
    {
        *head = format!("{rows} window{}", if rows == 1 { "" } else { "s" });
    }
}

/// Whether the request asks for something to be told, not done.
pub fn question(request: &str) -> bool {
    let first = request.split_whitespace().next().unwrap_or("").to_lowercase();
    let first = first.split('\'').next().unwrap_or("");
    request.trim_end().ends_with('?')
        || ["what", "which", "who", "where", "when", "why", "how", "is", "are", "does", "did", "tell", "list", "read"]
            .contains(&first)
}

/// Without Markdown.
fn plain(line: &str) -> String {
    let mut line = line.trim().trim_start_matches('#').trim_start();
    for mark in ["- ", "* ", "• "] {
        line = line.strip_prefix(mark).unwrap_or(line);
    }
    line.replace("**", "").replace("__", "").replace('`', "").trim().to_string()
}

/// "Three windows: a; b; and c" as a headline and rows.
fn listed(line: &str) -> Option<Vec<String>> {
    let (head, tail) = match line.split_once(": ") {
        Some((head, tail)) => (Some(head), tail),
        None => (None, line),
    };
    let mut items: Vec<&str> = tail.split("; ").collect();
    if items.len() < 2 {
        // Commas only part a list that a count announces.
        let counted = head.is_some_and(|h| h.split_whitespace().any(|w| count(w).is_some()));
        items = tail.split(", ").collect();
        if !counted || items.len() < 2 {
            return None;
        }
    } else if head.is_none() && items.len() < 3 {
        return None;
    }
    let rows = items.iter().map(|i| i.trim().strip_prefix("and ").unwrap_or(i.trim()).to_string());
    Some(head.map(str::to_string).into_iter().chain(rows).collect())
}

fn count(word: &str) -> Option<u32> {
    let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"];
    let low = word.to_lowercase();
    words.iter().position(|w| *w == low).map(|i| i as u32 + 1).or_else(|| word.parse().ok())
}

/// "There are three windows open" as "3 windows".
fn headline(line: &str) -> String {
    let mut line = line.trim();
    for lead in ["There are ", "There is ", "You have ", "I can see "] {
        line = line.strip_prefix(lead).unwrap_or(line);
    }
    for tail in [" are currently open", " are open", " is open", " are running", " open"] {
        line = line.strip_suffix(tail).unwrap_or(line);
    }
    let (first, rest) = line.split_once(' ').unwrap_or((line, ""));
    match count(first) {
        Some(n) if !rest.is_empty() => format!("{n} {rest}"),
        _ => capital(line),
    }
}

fn capital(line: &str) -> String {
    let mut letters = line.chars();
    letters.next().map(|c| c.to_uppercase().chain(letters).collect()).unwrap_or_default()
}

/// The result of an action in its first few words. A failure keeps its reason.
fn brief(line: &str) -> String {
    let mut line = line;
    for lead in ["Done. ", "Done! ", "Done, ", "I've ", "I have ", "I "] {
        line = line.strip_prefix(lead).unwrap_or(line);
    }
    let low = format!(" {} ", line.to_lowercase());
    let failed = [" not ", "n't ", "n’t ", " no ", " unable ", " failed", " but "].iter().any(|w| low.contains(w));
    if !failed {
        let end = [". ", "! ", ", which ", ", and the ", " and the page ", " — ", "; "]
            .iter()
            .filter_map(|mark| line.find(mark))
            .min();
        line = &line[..end.unwrap_or(line.len())];
    }
    capital(line)
}

/// "Open 1 · 18" and "the Search button (11)" without the element's number.
fn unnumbered(line: &str, elements: &[(u32, String)]) -> String {
    let mut line = line.to_string();
    for (id, name) in elements {
        if name.is_empty() || !line.contains(name.as_str()) {
            continue;
        }
        for mark in [format!(" ({id})"), format!(" [{id}]"), format!(" · {id}")] {
            if let Some(head) = line.strip_suffix(&mark) {
                line = head.to_string();
            } else if !mark.starts_with(" ·") {
                line = line.replace(&mark, "");
            }
        }
    }
    line
}

/// Internal ids such as "wispr-flow" become the names people know.
fn named(line: &str, apps: &[(String, String)]) -> String {
    line.split(' ')
        .map(|word| {
            let bare = word.trim_matches(|c: char| !c.is_alphanumeric());
            let id = apps.iter().find(|(class, _)| {
                class.contains(['-', '_', '.']) && class.eq_ignore_ascii_case(bare)
            });
            match id {
                Some((_, name)) => word.replace(bare, name),
                None => word.to_string(),
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// Hyprland's words for places, and in a row, " · " between the parts.
fn places(line: &str, row: bool) -> String {
    let mut line = line.to_string();
    for from in [
        "the hidden special workspace", "a hidden special workspace", "the special workspace", "a special workspace",
        "special workspace", "special:special",
    ] {
        line = line.replace(&format!("(workspace {from})"), "(hidden)").replace(from, "hidden");
    }
    line = line.replace("on hidden", "hidden").replace("in hidden", "hidden");
    if !row {
        return line.replace("is hidden", "is hidden");
    }
    for (from, to) in [
        (" (hidden)", " · hidden"), (", hidden", " · hidden"), (" hidden", " · hidden"),
        (" on workspace ", " · "), (", workspace ", " · "), (" (workspace ", " · "),
        (", showing ", " · "), (" showing ", " · "), (" - ", " · "), (" — ", " · "),
        (" · a ", " · "), (" · an ", " · "),
    ] {
        line = line.replace(from, to);
    }
    line = line.replace(" · ·", " ·");
    if line.contains(" · ") {
        line = line.replace(')', "");
    }
    line
}

#[cfg(test)]
mod tests {
    use super::*;

    fn apps() -> Vec<(String, String)> {
        vec![("wispr-flow".into(), "Wispr Flow".into()), ("zen".into(), "Zen Browser".into())]
    }

    #[test]
    fn a_wordy_list_becomes_rows() {
        let said = "Three windows are open: Zen Browser on workspace 1, showing a YouTube video; OpenCode on the hidden \
                    special workspace; and wispr-flow.";
        assert_eq!(tidy(said, false, &apps(), &[]), "3 windows\nZen Browser · 1 · YouTube video\nOpenCode · hidden\nWispr Flow");
    }

    #[test]
    fn rows_the_model_wrote_are_kept() {
        assert_eq!(tidy("2 windows\n- **Zen** · YouTube · 1\n- OpenCode · hidden", false, &[], &[]), "2 windows\nZen · YouTube · 1\nOpenCode · hidden");
    }

    #[test]
    fn an_action_is_a_few_words() {
        assert_eq!(tidy("Opened 5. The page now shows 'Opened 5'.", true, &[], &[]), "Opened 5");
        assert_eq!(tidy("I've opened Spotify, which is now in front.", true, &[], &[]), "Opened Spotify");
        assert_eq!(tidy("Couldn't find Spotify. It is not installed.", true, &[], &[]), "Couldn't find Spotify. It is not installed");
    }

    #[test]
    fn a_wrong_window_count_is_put_right() {
        assert_eq!(tidy("1 window\nChromium\nGhostty · hidden", false, &[], &[]), "2 windows\nChromium\nGhostty · hidden");
    }

    #[test]
    fn element_numbers_are_not_shown() {
        let on = [(18, "Open 1".to_string()), (11, "Search".to_string())];
        assert_eq!(tidy("2 buttons\nOpen 1 · 18\nthe Search button (11)", false, &[], &on), "2 buttons\nOpen 1\nthe Search button");
        assert_eq!(tidy("Open 1 costs (7)", false, &[], &on), "Open 1 costs (7)");
    }

    #[test]
    fn answers_lose_nothing() {
        let long = "It rains today. Tomorrow is dry. Take the 9:15 train, not the 9:45.";
        assert_eq!(tidy(long, false, &[], &[]), long.trim_end_matches('.'));
        assert_eq!(tidy("Note: the file is empty.", false, &[], &[]), "Note: the file is empty");
        assert!(question("what's open?") && question("Which workspace") && !question("open Spotify"));
    }
}
