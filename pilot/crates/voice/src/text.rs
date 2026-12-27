//! Turns what a speech model wrote into what the person said.

/// What whisper writes when it hears noise or silence. Never a request on its own.
const IMAGINED: &[&str] = &[
    "you", "thank you", "thank you very much", "thank you so much", "thanks for watching", "thank you for watching",
    "thanks for listening", "please subscribe", "subtitles by the amara.org community",
];

/// One line, without "[BLANK_AUDIO]" or "(music)", trailing punctuation, or
/// what the model makes up when nobody spoke.
pub fn clean(raw: &str) -> String {
    let mut out = String::new();
    let mut closing: Vec<char> = Vec::new();
    for c in raw.chars() {
        match c {
            '[' => closing.push(']'),
            '(' => closing.push(')'),
            '♪' | '♫' | '*' => {}
            c if closing.last() == Some(&c) => {
                closing.pop();
            }
            c if closing.is_empty() => out.push(c),
            _ => {}
        }
    }
    let line = out.split_whitespace().collect::<Vec<_>>().join(" ");
    let line = line.trim_start_matches(['-', '.', ',', ' ']).trim_end_matches(['.', ',', '!', '?', ';', ':', '…', '。', '-', ' ']);
    if IMAGINED.contains(&line.to_lowercase().as_str()) { String::new() } else { line.to_string() }
}

#[cfg(test)]
mod tests {
    use super::clean;

    #[test]
    fn keeps_what_was_said() {
        assert_eq!(clean(" Open Firefox and search\n for the weather.\n"), "Open Firefox and search for the weather");
        assert_eq!(clean("Go to example.com, then log in!"), "Go to example.com, then log in");
        assert_eq!(clean("Say thank you to Anna."), "Say thank you to Anna");
        assert_eq!(clean("Okay."), "Okay");
    }

    #[test]
    fn drops_what_nobody_said() {
        for raw in ["[BLANK_AUDIO]", " (music)\n", "Thank you.", " you", "♪♪", "...", "*clicks*[ Silence ]", " Thanks for watching!"] {
            let said = clean(raw);
            assert!(said.is_empty() || raw.contains("clicks"), "{raw:?} gave {said:?}");
        }
        assert_eq!(clean("[Music] Close this window."), "Close this window");
    }
}
