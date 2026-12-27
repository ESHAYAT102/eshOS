//! Just enough JSON with comments to read a config and take one member out of
//! it, leaving every other byte as the person wrote it.

use serde_json::Value;
use std::ops::Range;

/// The text with comments turned to spaces, so positions stay put.
fn blank_comments(text: &str) -> Vec<u8> {
    let mut out = text.as_bytes().to_vec();
    let (mut i, mut in_string) = (0, false);
    while i < out.len() {
        let next = out.get(i + 1).copied();
        if in_string {
            match out[i] {
                b'\\' => i += 1,
                b'"' => in_string = false,
                _ => {}
            }
        } else if out[i] == b'"' {
            in_string = true;
        } else if out[i] == b'/' && next == Some(b'/') {
            while i < out.len() && out[i] != b'\n' {
                out[i] = b' ';
                i += 1;
            }
            continue;
        } else if out[i] == b'/' && next == Some(b'*') {
            let end = text[i + 2..].find("*/").map_or(out.len(), |n| i + 2 + n + 2);
            for byte in &mut out[i..end] {
                if *byte != b'\n' {
                    *byte = b' ';
                }
            }
            i = end;
            continue;
        }
        i += 1;
    }
    out
}

fn skip_space(text: &[u8], mut i: usize) -> usize {
    while text.get(i).is_some_and(u8::is_ascii_whitespace) {
        i += 1;
    }
    i
}

/// Where the value starting at `i` ends.
fn value_end(text: &[u8], mut i: usize) -> Option<usize> {
    let mut depth = 0u32;
    let mut in_string = false;
    while i < text.len() {
        let c = text[i];
        if in_string {
            match c {
                b'\\' => i += 1,
                b'"' => {
                    in_string = false;
                    if depth == 0 {
                        return Some(i + 1);
                    }
                }
                _ => {}
            }
        } else {
            match c {
                b'"' => in_string = true,
                b'{' | b'[' => depth += 1,
                b'}' | b']' => {
                    // A bare number or word ends where its object does.
                    if depth == 0 {
                        return Some(i);
                    }
                    depth -= 1;
                    if depth == 0 {
                        return Some(i + 1);
                    }
                }
                b',' if depth == 0 => return Some(i),
                c if c.is_ascii_whitespace() && depth == 0 => return Some(i),
                _ => {}
            }
        }
        i += 1;
    }
    None
}

/// The members of the object at `at`: name, where the key starts, the value.
fn members(text: &[u8], at: usize) -> Option<Vec<(String, usize, Range<usize>)>> {
    if text.get(at) != Some(&b'{') {
        return None;
    }
    let mut found = Vec::new();
    let mut i = skip_space(text, at + 1);
    while text.get(i) != Some(&b'}') {
        if text.get(i) != Some(&b'"') {
            return None;
        }
        let key_end = value_end(text, i)?;
        let name = serde_json::from_slice::<String>(&text[i..key_end]).ok()?;
        let colon = skip_space(text, key_end);
        if text.get(colon) != Some(&b':') {
            return None;
        }
        let start = skip_space(text, colon + 1);
        let end = value_end(text, start)?;
        found.push((name, i, start..end));
        i = skip_space(text, end);
        if text.get(i) == Some(&b',') {
            i = skip_space(text, i + 1);
        }
    }
    Some(found)
}

/// The whole file as a value; trailing commas and comments are allowed.
pub fn parse(text: &str) -> Option<Value> {
    let blank = blank_comments(text);
    let mut plain = Vec::with_capacity(blank.len());
    let mut in_string = false;
    let mut i = 0;
    while i < blank.len() {
        let c = blank[i];
        if in_string {
            if c == b'\\' {
                plain.push(c);
                i += 1;
                if let Some(&next) = blank.get(i) {
                    plain.push(next);
                }
                i += 1;
                continue;
            }
            in_string = c != b'"';
        } else if c == b'"' {
            in_string = true;
        } else if c == b',' && matches!(blank.get(skip_space(&blank, i + 1)), Some(b'}' | b']')) {
            i += 1;
            continue;
        }
        plain.push(c);
        i += 1;
    }
    serde_json::from_slice(&plain).ok()
}

/// The text without the member at `path`, or None when there is none.
pub fn remove(text: &str, path: &[&str]) -> Option<String> {
    let blank = blank_comments(text);
    let mut at = skip_space(&blank, 0);
    let (last, parents) = path.split_last()?;
    for name in parents {
        at = members(&blank, at)?.into_iter().rev().find(|m| m.0 == *name)?.2.start;
    }
    let all = members(&blank, at)?;
    let index = all.iter().rposition(|m| m.0 == *last)?;
    let (mut start, value) = (all[index].1, all[index].2.clone());
    let mut end = value.end;
    let after = skip_space(&blank, end);
    let comma_after = blank.get(after) == Some(&b',');
    if comma_after {
        end = after + 1;
    }
    // Take the whole line when the member has its own.
    let line = text[..start].rfind('\n').map_or(0, |n| n + 1);
    if text[line..start].trim().is_empty() {
        let rest = text[end..].find('\n').map_or(text.len(), |n| end + n + 1);
        if text[end..rest].trim().is_empty() {
            (start, end) = (line, rest);
        }
    }
    let mut out = format!("{}{}", &text[..start], &text[end..]);
    // The last member leaves the comma before it dangling.
    if !comma_after && index > 0 {
        let before = all[index - 1].2.end;
        let comma = skip_space(&blank, before);
        if blank.get(comma) == Some(&b',') && comma < start {
            out.remove(comma);
        }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    const TEXT: &str = r#"// mine
{
  "theme": "x", // keep
  "url": "https://a/*b*/",
  "mcp": {
    "servers": {
      "other": { "command": ["a, }"] },
      /* ours */
      "pilot": {
        "type": "local",
        "command": ["eshos-pilot", "mcp"]
      }
    }
  },
}
"#;

    #[test]
    fn reads_comments_and_trailing_commas() {
        let value = parse(TEXT).unwrap();
        assert_eq!(value["url"], "https://a/*b*/");
        assert_eq!(value["mcp"]["servers"]["pilot"]["command"][1], "mcp");
    }

    #[test]
    fn takes_out_one_member_and_nothing_else() {
        let out = remove(TEXT, &["mcp", "servers", "pilot"]).unwrap();
        assert_eq!(out, TEXT.replace(",\n      /* ours */\n      \"pilot\": {\n        \"type\": \"local\",\n        \"command\": [\"eshos-pilot\", \"mcp\"]\n      }", "\n      /* ours */"));
        assert!(parse(&out).unwrap()["mcp"]["servers"].get("pilot").is_none());
        assert_eq!(remove(&out, &["mcp", "servers", "pilot"]), None);
    }

    #[test]
    fn handles_first_middle_only_and_one_line() {
        for (from, to) in [
            (r#"{"a":1,"p":2,"b":3}"#, r#"{"a":1,"b":3}"#),
            (r#"{"p":2,"b":3}"#, r#"{"b":3}"#),
            (r#"{"a":1,"p":2}"#, r#"{"a":1}"#),
            (r#"{"p":{"x":[1,2]}}"#, "{}"),
            ("{\n  \"p\": 1,\n  \"b\": 2\n}\n", "{\n  \"b\": 2\n}\n"),
        ] {
            assert_eq!(remove(from, &["p"]).unwrap(), to, "{from}");
        }
    }

    #[test]
    fn leaves_broken_files_alone() {
        for text in ["", "{", "[1]", "{\"mcp\": ", "{mcp: 1}", "{\"a\" 1}"] {
            assert_eq!(remove(text, &["mcp"]), None, "{text}");
        }
    }
}
