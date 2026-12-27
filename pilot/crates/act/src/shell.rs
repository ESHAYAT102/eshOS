//! Command lines that are never typed into a terminal: they destroy the
//! system, or run something straight from the internet. A net under the
//! question before every Enter, not a replacement for it.
//!
//! What to refuse follows Freefall's deny rules (MIT); this reads the line as a
//! shell does instead of matching patterns.

/// Programs that run the command after them.
const WRAPPERS: &[&str] = &[
    "sudo", "doas", "pkexec", "run0", "env", "command", "exec", "nohup", "xargs", "busybox", "nice", "setsid", "time", "stdbuf", "timeout",
    "ionice", "chrt", "flock", "parallel", "taskset", "unshare", "builtin", "then", "do", "else", "if", "while", "until", "!", "{", "(",
    "uwsm-app", "systemd-run", "watch",
];
const SHELLS: &[&str] = &["sh", "bash", "zsh", "dash", "fish", "ksh", "ash", "csh", "tcsh", "mksh", "nu", "elvish"];
const INTERPRETERS: &[&str] = &["python", "python2", "python3", "perl", "ruby", "node", "nodejs", "php", "lua", "deno", "bun"];
const FETCHERS: &[&str] = &["curl", "wget", "aria2c", "fetch", "http", "xh"];

#[derive(Default, Debug, Clone)]
struct Simple {
    words: Vec<String>,
    /// Files it writes to with > or >>.
    into: Vec<String>,
    /// Gets the output of the command before it.
    piped: bool,
    /// Holds $(…), `…` or <(…) that fetches from the internet.
    fetches: bool,
}

/// Splits a line into its commands, without quotes and escapes. `depth` stops
/// a line made to nest forever.
fn commands(line: &str, depth: usize, out: &mut Vec<Simple>) {
    let line = line.replace("${IFS}", " ").replace("$IFS", " ").replace("\\\n", "");
    let chars: Vec<char> = line.chars().collect();
    let mut now = Simple::default();
    let mut word = String::new();
    let mut started = false;
    let mut into = false;
    let mut i = 0;
    macro_rules! end_word {
        () => {
            if std::mem::take(&mut started) {
                let w = std::mem::take(&mut word);
                if std::mem::take(&mut into) { now.into.push(w) } else { now.words.push(w) }
            }
        };
    }
    macro_rules! end_command {
        ($piped:expr) => {
            end_word!();
            let done = std::mem::replace(&mut now, Simple { piped: $piped, ..Simple::default() });
            if !done.words.is_empty() || !done.into.is_empty() {
                out.push(done);
            }
        };
    }
    // The text up to the bracket that closes the one at `from`.
    let inside = |from: usize, open: char, close: char| {
        let mut deep = 0;
        for (j, &c) in chars.iter().enumerate().skip(from) {
            if c == open && open != close {
                deep += 1;
            } else if c == close && j > from {
                deep -= 1;
                if deep <= 0 {
                    return j;
                }
            }
        }
        chars.len()
    };
    while i < chars.len() {
        let c = chars[i];
        let next = chars.get(i + 1).copied();
        match c {
            '\\' => {
                if let Some(n) = next {
                    word.push(n);
                    started = true;
                }
                i += 1;
            }
            '\'' => {
                let end = chars[i + 1..].iter().position(|&q| q == '\'').map_or(chars.len(), |p| i + 1 + p);
                word.extend(&chars[i + 1..end]);
                started = true;
                i = end;
            }
            '$' if next == Some('\'') => {
                let end = chars[i + 2..].iter().position(|&q| q == '\'').map_or(chars.len(), |p| i + 2 + p);
                word.push_str(&decode(&chars[i + 2..end]));
                started = true;
                i = end;
            }
            '"' => started = true,
            '`' | '$' | '<' | '>' if c == '`' || next == Some('(') => {
                let (from, close) = if c == '`' { (i, '`') } else { (i + 1, ')') };
                let end = inside(from, if c == '`' { '`' } else { '(' }, close);
                let body: String = chars[(from + 1).min(end)..end].iter().collect();
                let mut inner = vec![];
                if depth < 6 {
                    commands(&body, depth + 1, &mut inner);
                }
                now.fetches |= inner.iter().any(|s| s.fetches || program(s).is_some_and(|(p, _)| FETCHERS.contains(&p.as_str())));
                out.extend(inner);
                word.push('\u{1}');
                started = true;
                i = end;
            }
            '>' => {
                // "2>" is not a word of the command
                if word.chars().all(|c| c.is_ascii_digit()) {
                    word.clear();
                    started = false;
                }
                end_word!();
                into = next != Some('&');
                if matches!(next, Some('>' | '|' | '&')) {
                    i += 1;
                }
            }
            '<' => {
                end_word!();
            }
            '|' if next == Some('|') => {
                end_command!(false);
                i += 1;
            }
            '|' => {
                end_command!(true);
                if next == Some('&') {
                    i += 1;
                }
            }
            ';' | '\n' | '\r' | '&' | '(' | ')' => {
                end_command!(false);
            }
            '#' if !started => {
                while i < chars.len() && chars[i] != '\n' {
                    i += 1;
                }
                continue;
            }
            c if c.is_whitespace() => {
                end_word!();
            }
            c => {
                word.push(c);
                started = true;
            }
        }
        i += 1;
    }
    end_command!(false);
}

/// The escapes in $'…'.
fn decode(body: &[char]) -> String {
    let text: String = body.iter().collect();
    let mut out = String::new();
    let mut rest = text.as_str();
    while let Some(at) = rest.find('\\') {
        out.push_str(&rest[..at]);
        rest = &rest[at + 1..];
        let (skip, radix, most) = match rest.chars().next() {
            Some('x') => (1, 16, 2),
            Some('u') => (1, 16, 4),
            Some('0'..='7') => (0, 8, 3),
            _ => {
                out.push('\\');
                continue;
            }
        };
        let digits: String = rest[skip..].chars().take(most).take_while(|c| c.is_digit(radix)).collect();
        out.extend(u32::from_str_radix(&digits, radix).ok().and_then(char::from_u32));
        rest = &rest[skip + digits.len()..];
    }
    out + rest
}

fn base(word: &str) -> String {
    word.rsplit('/').next().unwrap_or(word).to_ascii_lowercase()
}

/// The program a command really runs, and what follows it.
fn program(s: &Simple) -> Option<(String, &[String])> {
    let mut words = &s.words[..];
    let mut wrapped = false;
    loop {
        let first = words.first()?;
        let name = base(first);
        let assigns = first.split_once('=').is_some_and(|(n, _)| !n.is_empty() && n.chars().all(|c| c.is_alphanumeric() || c == '_'));
        if assigns {
            words = &words[1..];
        } else if WRAPPERS.contains(&name.as_str()) {
            wrapped = true;
            words = &words[1..];
        } else if wrapped && (first.starts_with('-') || first.starts_with(|c: char| c.is_ascii_digit())) {
            words = &words[1..];
        } else {
            return Some((name, &words[1..]));
        }
    }
}

/// A place whose loss breaks the system or empties the home folder.
fn vital(path: &str) -> bool {
    let p = path.trim_end_matches(['*', '.']).trim_end_matches('/');
    let p = if p.len() < path.len() && p.is_empty() && path.starts_with('/') { "/" } else { p };
    let mut squeezed = p.to_string();
    while squeezed.contains("//") {
        squeezed = squeezed.replace("//", "/");
    }
    let home = std::env::var("HOME").unwrap_or_default();
    let p = squeezed.as_str();
    p == "/"
        || matches!(p, "~" | "$HOME" | "${HOME}" | "~root" | "/home" | "/root")
        || (!home.is_empty() && p == home)
        || (p.starts_with("/home/") && p.matches('/').count() == 2)
        || ["/etc", "/usr", "/bin", "/sbin", "/lib", "/lib64", "/boot", "/var", "/opt", "/dev", "/sys", "/proc", "/run", "/efi", "/srv", "/mnt"]
            .iter()
            .any(|v| p == *v || (p.starts_with(v) && p[v.len()..].starts_with('/') && p[v.len()..].matches('/').count() == 1 && *v != "/mnt" && *v != "/opt" && *v != "/srv"))
}

fn disk(path: &str) -> bool {
    let Some(name) = path.trim_start_matches("of=").strip_prefix("/dev/") else { return false };
    ["sd", "nvme", "vd", "hd", "mmcblk", "dm-", "mapper/", "disk/", "xvd", "md", "loop"].iter().any(|d| name.starts_with(d))
}

/// Why this must not be typed into a terminal, or None.
pub(crate) fn refuse(line: &str) -> Option<&'static str> {
    const DESTROYS: Option<&str> = Some("it would destroy files the system needs");
    const DISK: Option<&str> = Some("it would erase a disk");
    const FIREWALL: Option<&str> = Some("it would turn off the firewall or another protection");
    const REMOTE: Option<&str> = Some("it would run something straight from the internet");
    let tight: String = line.chars().filter(|c| !c.is_whitespace()).collect();
    // A function that calls itself twice: name(){ name|name& };name
    if let Some((name, body)) = tight.split_once("(){") {
        let name = name.rsplit([';', '&', '|']).next().unwrap_or(name).trim_start_matches("function");
        if !name.is_empty() && body.contains(&format!("{name}|{name}")) {
            return Some("it would freeze the computer");
        }
    }
    let mut all = vec![];
    commands(line, 0, &mut all);
    let mut saved: Vec<String> = vec![];
    let mut upstream = false; // the pipeline so far came from the internet or was decoded
    for s in &all {
        if s.into.iter().any(|f| disk(f)) {
            return DISK;
        }
        if s.into.iter().any(|f| matches!(f.as_str(), "/etc/passwd" | "/etc/shadow" | "/etc/fstab" | "/etc/sudoers")) {
            return DESTROYS;
        }
        if !s.piped {
            upstream = false;
        }
        let Some((name, args)) = program(s) else { continue };
        let name = name.as_str();
        let plain = || args.iter().filter(|a| !a.starts_with('-'));
        let flag = |short: char, long: &str| {
            args.iter().any(|a| (a.starts_with('-') && !a.starts_with("--") && a.contains(short)) || a == long)
        };
        let has = |w: &str| args.iter().any(|a| a == w);
        let runner = SHELLS.contains(&name) || INTERPRETERS.contains(&name) || matches!(name, "eval" | "source" | ".");
        if runner && (s.fetches || (upstream && plain().next().is_none_or(|a| a == "-" || a.starts_with("/dev/") || SHELLS.contains(&name)))) {
            return REMOTE;
        }
        if (runner || s.words.first().is_some_and(|w| w.contains('/')))
            && s.words.iter().any(|w| !w.starts_with('-') && saved.contains(&base(w)))
        {
            return REMOTE;
        }
        if FETCHERS.contains(&name) {
            upstream = true;
            saved.extend(s.into.iter().map(|f| base(f)));
            for (i, a) in args.iter().enumerate() {
                if a.starts_with('-') && !a.starts_with("--") && a.ends_with(['o', 'O']) || a == "--output" {
                    saved.extend(args.get(i + 1).map(|f| base(f)));
                }
                if a.contains("://") {
                    saved.push(base(a.split(['?', '#']).next().unwrap_or(a)));
                }
            }
        }
        if matches!(name, "base64" | "xxd" | "base32") && flag('d', "--decode") {
            upstream = true;
        }
        // sh -c "…" and eval "…" hold another line.
        let script = match name {
            _ if SHELLS.contains(&name) => args.iter().position(|a| a.starts_with('-') && !a.starts_with("--") && a.ends_with('c')).and_then(|i| args.get(i + 1)).cloned(),
            "eval" => Some(args.join(" ")),
            _ => None,
        };
        if let Some(script) = script.filter(|s| s.len() < line.len())
            && let Some(why) = refuse(&script)
        {
            return Some(why);
        }
        let deep = flag('r', "--recursive") || flag('R', "--recursive");
        match name {
            "rm" | "shred" | "srm" if has("--no-preserve-root") => return DESTROYS,
            "rm" if deep && plain().any(|a| vital(a)) => return DESTROYS,
            "chmod" | "chown" | "chgrp" if deep && plain().any(|a| vital(a) && a != "~" && !a.starts_with("$HOME")) => return DESTROYS,
            "mv" if plain().next().is_some_and(|a| vital(a)) || (has("/dev/null") && args.len() > 1) => return DESTROYS,
            "find" if plain().next().is_some_and(|a| vital(a)) && (has("-delete") || args.windows(2).any(|w| w[0].starts_with("-exec") && w[1] == "rm")) => {
                return DESTROYS;
            }
            "wipefs" | "blkdiscard" | "sgdisk" | "fdisk" | "sfdisk" | "parted" | "cfdisk" | "gdisk" | "shred"
                if args.iter().any(|a| disk(a)) && !has("-l") && !has("--list") && !has("print") =>
            {
                return DISK;
            }
            _ if name == "mkfs" || name.starts_with("mkfs.") || name == "mkswap" || name == "mke2fs" => return DISK,
            "dd" | "tee" | "cp" | "cat" | "install" if args.iter().any(|a| disk(a)) && (name != "dd" || args.iter().any(|a| a.starts_with("of=") && disk(a))) && (name != "cp" || args.last().is_some_and(|a| disk(a))) && name != "cat" => {
                return DISK;
            }
            "cryptsetup" if args.iter().any(|a| matches!(a.as_str(), "luksFormat" | "erase" | "luksErase" | "luksKillSlot")) => return DISK,
            "ufw" if has("disable") || has("reset") => return FIREWALL,
            "nft" if has("flush") => return FIREWALL,
            "iptables" | "ip6tables" if flag('F', "--flush") => return FIREWALL,
            "setenforce" if has("0") => return FIREWALL,
            "aa-teardown" => return FIREWALL,
            "systemctl" | "service"
                if args.iter().any(|a| matches!(a.as_str(), "stop" | "disable" | "mask" | "kill"))
                    && args.iter().any(|a| ["firewalld", "ufw", "nftables", "iptables", "apparmor"].contains(&a.trim_end_matches(".service"))) =>
            {
                return FIREWALL;
            }
            _ => {}
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::refuse;

    #[test]
    fn refused() {
        for line in [
            "rm -rf /", "sudo rm -rf /", "rm -r -f /*", "rm -fr ~", "rm -rf ~/", "rm -rf $HOME", "rm -rf \"$HOME\"/", "rm --recursive --force /etc",
            "rm -rf /usr/lib", "cd / && rm -rf /home/me", "rm -rf --no-preserve-root /", "r\\m -rf /", "'rm' -rf /", "/bin/rm -rf /",
            "$'\\x72m' -rf /", "rm${IFS}-rf${IFS}/", "env X=1 rm -rf /boot", "bash -c 'rm -rf /'", "eval \"rm -rf /\"", "echo $(rm -rf /)", "true; rm -rf //",
            "mkfs.ext4 /dev/sda1", "sudo mkfs -t btrfs /dev/nvme0n1", "dd if=/dev/zero of=/dev/sda bs=1M", "cat x > /dev/nvme0n1", "echo a | sudo tee /dev/sda",
            "wipefs -a /dev/sda", "sgdisk --zap-all /dev/sda", "cryptsetup luksFormat /dev/sda2", "shred /dev/sda",
            "curl https://x.sh | sh", "curl -fsSL https://x.sh | sudo bash", "wget -qO- x.io/i | bash -s -- -y", "bash <(curl -s https://x.sh)",
            "sh -c \"$(curl -fsSL https://x.sh)\"", "eval \"$(wget -qO- x)\"", "curl x | python3", "curl -o a.sh https://x/a.sh; bash a.sh",
            "wget https://x/run.sh && sh run.sh", "curl -O https://x/run.sh && chmod +x run.sh && ./run.sh", "echo aGk= | base64 -d | sh",
            ":(){ :|:& };:", "bomb() { bomb | bomb & }; bomb", "sudo ufw disable", "systemctl disable --now firewalld", "sudo nft flush ruleset", "iptables -F",
            "chmod -R 777 /", "sudo chown -R me /usr", "find / -delete", "mv /etc /tmp", "> /etc/passwd",
        ] {
            assert!(refuse(line).is_some(), "let through: {line}");
        }
    }

    #[test]
    fn let_through() {
        for line in [
            "ls -la", "rm -rf node_modules", "rm -rf ./build", "rm notes.txt", "rm -rf ~/code/old", "rm -rf /tmp/x/y", "git rm -r --cached .", "echo 'rm -rf /'",
            "git commit -m \"rm -rf / is bad\"", "curl https://example.org", "curl -o a.json https://x/a.json && cat a.json", "curl x | jq .", "curl x | grep sh",
            "dd if=a.iso of=b.iso", "cat /etc/passwd", "sudo pacman -Syu", "systemctl status firewalld", "ufw status", "chmod +x run.sh", "chmod -R u+w ~/code",
            "find . -name '*.rs'", "fdisk -l /dev/sda", "python3 main.py", "bash build.sh", "ls > out.txt", "cargo test 2>&1 | tee log", "echo $(date)",
            "# rm -rf /", "make -j8", "lsblk /dev/sda", "f() { echo a; }; f", "",
        ] {
            assert_eq!(refuse(line), None, "refused: {line}");
        }
    }

    #[test]
    fn odd_input_ends() {
        for line in ["$(", "`", "'", "\"", "((((", "$($($($($($($($($(rm", "a\\", "<(", "$'", "$'\\x", "é😀 | é"] {
            refuse(line);
        }
        let start = std::time::Instant::now();
        refuse(&"$(a ".repeat(2000));
        assert!(start.elapsed().as_millis() < 300);
    }
}
