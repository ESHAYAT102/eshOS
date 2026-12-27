//! Installed apps, and what "open …" means.
use pilot_desktop::Window;
use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::SystemTime;

/// An installed app, from its .desktop file.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct App {
    /// The file's name without ".desktop".
    pub id: String,
    pub name: String,
    pub keywords: Vec<String>,
    /// The Exec line as it is written there.
    pub exec: String,
    /// The class its windows have, when it says so.
    pub class: String,
    /// Runs in a terminal.
    pub terminal: bool,
}

fn env_dirs(home: &str, home_default: &str, system: &str, system_default: &str) -> Vec<PathBuf> {
    let own = std::env::var_os(home).map_or_else(|| pilot_config::home().join(home_default), PathBuf::from);
    let rest = std::env::var(system).ok().filter(|s| !s.is_empty()).unwrap_or_else(|| system_default.into());
    std::iter::once(own).chain(rest.split(':').map(PathBuf::from)).collect()
}
fn data_dirs() -> Vec<PathBuf> {
    env_dirs("XDG_DATA_HOME", ".local/share", "XDG_DATA_DIRS", "/usr/local/share:/usr/share")
}

fn parse(id: &str, text: &str, lang: &str) -> Option<App> {
    let mut app = App { id: id.into(), ..App::default() };
    let mut inside = false;
    for line in text.lines().map(str::trim) {
        if line.starts_with('[') {
            if inside {
                break;
            }
            inside = line == "[Desktop Entry]";
            continue;
        }
        let Some((key, value)) = line.split_once('=').filter(|_| inside) else { continue };
        let value = value.trim();
        match key.trim() {
            "Name" => app.name = value.into(),
            "GenericName" => app.keywords.push(value.into()),
            "Keywords" => app.keywords.extend(value.split(';').map(str::trim).filter(|k| !k.is_empty()).map(String::from)),
            "Exec" => app.exec = value.into(),
            "StartupWMClass" => app.class = value.into(),
            "Terminal" => app.terminal = value == "true",
            "Hidden" | "NoDisplay" if value == "true" => return None,
            "Type" if value != "Application" => return None,
            // Its name in the person's own language.
            k if !lang.is_empty() && k == format!("Name[{lang}]") => app.keywords.push(value.into()),
            _ => {}
        }
    }
    (!app.name.is_empty() && !app.exec.is_empty()).then_some(app)
}

type Stamp = Vec<Option<SystemTime>>;

/// Installed apps, as the launcher would show them. Read again when an app
/// folder changes.
pub fn apps() -> Vec<App> {
    static KNOWN: Mutex<Option<(Stamp, Vec<App>)>> = Mutex::new(None);
    let dirs: Vec<PathBuf> = data_dirs().into_iter().map(|d| d.join("applications")).collect();
    let stamp: Stamp = dirs.iter().map(|d| d.metadata().and_then(|m| m.modified()).ok()).collect();
    let mut known = KNOWN.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((at, apps)) = &*known
        && *at == stamp
    {
        return apps.clone();
    }
    let lang = std::env::var("LANG").unwrap_or_default().chars().take_while(|c| c.is_alphabetic()).collect::<String>();
    let mut seen = HashSet::new();
    let mut apps = vec![];
    for dir in &dirs {
        for file in std::fs::read_dir(dir).into_iter().flatten().flatten() {
            let name = file.file_name();
            let Some(id) = name.to_str().and_then(|n| n.strip_suffix(".desktop")) else { continue };
            // The first folder that has it wins, also when it hides the app.
            if seen.insert(id.to_string())
                && let Ok(text) = std::fs::read_to_string(file.path())
            {
                apps.extend(parse(id, &text, &lang));
            }
        }
    }
    apps.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    *known = Some((stamp, apps.clone()));
    apps
}

impl App {
    /// The program it runs, without its folder.
    pub fn program(&self) -> String {
        let words = split(&self.exec);
        let first = words.iter().find(|w| *w != "env" && !w.contains('=')).cloned().unwrap_or_default();
        first.rsplit('/').next().unwrap_or("").to_string()
    }
    /// The command to run, without the places for files and addresses.
    pub fn command(&self) -> Vec<String> {
        let mut out = vec![];
        for word in split(&self.exec) {
            match word.as_str() {
                "%c" => out.push(self.name.clone()),
                // Flatpak's marks around a file.
                "@@" | "@@u" => {}
                w if w.len() == 2 && w.starts_with('%') && w != "%%" => {}
                w => out.push(w.replace("%%", "%")),
            }
        }
        out
    }
    pub fn browser(&self) -> bool {
        CHROMIUM.contains(&self.program().as_str())
    }
    pub(crate) fn owns(&self, w: &Window) -> bool {
        let class = w.class.to_lowercase();
        // A web app runs the browser, but the browser's windows are not its own.
        if self.exec.contains(" --app") {
            return !class.is_empty() && [self.class.to_lowercase(), self.id.to_lowercase()].contains(&class);
        }
        let program = self.program().to_lowercase();
        let mut names = vec![self.class.to_lowercase(), self.id.to_lowercase(), program.clone()];
        names.push(self.id.rsplit('.').next().unwrap_or("").to_lowercase());
        if self.terminal {
            names.push(format!("org.eshos.{program}"));
        }
        // "zen-browser" has the class "zen"
        names.push(program.trim_end_matches("-browser").trim_end_matches("-stable").trim_end_matches("-bin").into());
        !class.is_empty() && names.contains(&class)
    }
}

/// Browsers that only show their pages to us when started with a switch.
const CHROMIUM: &[&str] = &[
    "chromium", "chromium-browser", "google-chrome", "google-chrome-stable", "google-chrome-beta", "google-chrome-unstable", "chrome", "brave",
    "brave-browser", "brave-origin", "vivaldi", "vivaldi-stable", "opera", "microsoft-edge", "microsoft-edge-stable", "helium",
    "helium-browser", "thorium-browser", "ungoogled-chromium",
];

/// Words as a .desktop file or a shell quotes them.
pub(crate) fn split(line: &str) -> Vec<String> {
    let mut out = vec![];
    let mut word = String::new();
    let (mut open, mut started) = (None, false);
    let mut chars = line.chars();
    while let Some(c) = chars.next() {
        match (c, open) {
            ('\\', None | Some('"')) => {
                word.extend(chars.next());
                started = true;
            }
            (q, Some(o)) if q == o => open = None,
            ('"' | '\'', None) => (open, started) = (Some(c), true),
            (c, None) if c.is_whitespace() => {
                if started {
                    out.push(std::mem::take(&mut word));
                }
                started = false;
            }
            (c, _) => {
                word.push(c);
                started = true;
            }
        }
    }
    if started {
        out.push(word);
    }
    out
}

/// The first entry a list of defaults names that is installed.
fn first_installed(entries: &str, apps: &[App]) -> Option<App> {
    let ids = entries.split(';').map(|e| e.trim().trim_end_matches(".desktop"));
    ids.filter(|id| !id.is_empty() && *id != "eshos-browser").find_map(|id| apps.iter().find(|a| a.id == id)).cloned()
}

/// The browser web pages open in, as eshos-cmd-default-browser finds it.
pub(crate) fn default_browser(apps: &[App]) -> Option<App> {
    let desktops = std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default().to_lowercase();
    let config = env_dirs("XDG_CONFIG_HOME", ".config", "XDG_CONFIG_DIRS", "/etc/xdg");
    let dirs = config.into_iter().chain(data_dirs().into_iter().map(|d| d.join("applications")));
    for dir in dirs {
        for desktop in desktops.split(':').filter(|d| !d.is_empty()).map(|d| format!("{d}-")).chain([String::new()]) {
            let Ok(list) = std::fs::read_to_string(dir.join(format!("{desktop}mimeapps.list"))) else { continue };
            let section = list.split("[Default Applications]").nth(1).unwrap_or("").split("\n[").next().unwrap_or("");
            let entries = section.lines().find_map(|l| l.trim().strip_prefix("x-scheme-handler/http="));
            if let Some(app) = entries.and_then(|e| first_installed(e, apps)) {
                return Some(app);
            }
        }
    }
    apps.iter().find(|a| ["zen", "firefox"].contains(&a.id.as_str()) || a.browser()).cloned()
}

fn default_terminal(apps: &[App]) -> Option<App> {
    let config = env_dirs("XDG_CONFIG_HOME", ".config", "XDG_CONFIG_DIRS", "/etc/xdg");
    let lists = config.into_iter().chain(data_dirs().into_iter().map(|d| d.join("xdg-terminal-exec")));
    for list in lists.filter_map(|d| std::fs::read_to_string(d.join("xdg-terminals.list")).ok()) {
        let ids = list.lines().map(str::trim).filter(|l| !l.starts_with(['#', '-', '/'])).collect::<Vec<_>>().join(";");
        if let Some(app) = first_installed(&ids, apps) {
            return Some(app);
        }
    }
    let known = ["com.mitchellh.ghostty", "kitty", "Alacritty", "foot", "org.wezfurlong.wezterm"];
    known.iter().find_map(|id| apps.iter().find(|a| a.id == *id)).cloned()
}

fn default_editor(apps: &[App]) -> Option<App> {
    let saved = std::fs::read_to_string(pilot_config::home().join(".local/state/eshos/defaults/editor")).unwrap_or_default();
    let name = saved.lines().next().map(str::trim).filter(|n| !n.is_empty()).unwrap_or("plain");
    let by = |name: &str| apps.iter().find(|a| a.program() == name || a.id.to_lowercase() == name).cloned();
    by(name.rsplit('/').next().unwrap_or(name)).or_else(|| by("nvim"))
}

/// A name in lower case, without spaces and marks.
fn key(s: &str) -> String {
    crate::words::words(s).concat()
}

/// How many letters to change to get from one to the other, up to 3.
fn distance(a: &str, b: &str) -> usize {
    let (a, b): (Vec<char>, Vec<char>) = (a.chars().collect(), b.chars().collect());
    if a.len().abs_diff(b.len()) > 2 {
        return 3;
    }
    let mut row: Vec<usize> = (0..=b.len()).collect();
    for (i, x) in a.iter().enumerate() {
        let mut corner = row[0];
        row[0] = i + 1;
        for (j, y) in b.iter().enumerate() {
            let above = row[j + 1];
            row[j + 1] = (corner + (x != y) as usize).min(above + 1).min(row[j] + 1);
            corner = above;
        }
    }
    row[b.len()]
}

fn score(app: &App, wanted: &str, words: &[String]) -> u32 {
    let name = key(&app.name);
    let id = key(app.id.rsplit('.').next().unwrap_or(&app.id));
    let program = key(&app.program());
    if name == wanted {
        return 100;
    }
    if [&id, &program, &key(&app.id)].contains(&&wanted.to_string()) {
        return 95;
    }
    let parts = crate::words::words(&app.name);
    let starts = |w: &String| parts.iter().any(|p| p.starts_with(w.as_str()));
    if wanted.len() >= 2 && name.starts_with(wanted) {
        return 85;
    }
    // "vs code", "google chrome browser"
    if !words.is_empty() && words.iter().all(starts) {
        return 80;
    }
    if name.len() >= 4 && wanted.starts_with(&name) {
        return 70;
    }
    let said: Vec<String> = app.keywords.iter().map(|k| key(k)).collect();
    if said.iter().any(|k| k == wanted) {
        return 60;
    }
    if wanted.len() >= 4 && (name.contains(wanted) || id.contains(wanted)) {
        return 55;
    }
    let near = distance(&name, wanted).min(distance(&id, wanted));
    match (wanted.len(), near) {
        (4..=6, 1) | (7.., 1..=2) => 45,
        _ => 0,
    }
}

pub(crate) fn find_in(apps: &[App], name: &str) -> Option<App> {
    let mut words = crate::words::words(name);
    words.retain(|w| !matches!(w.as_str(), "the" | "app" | "application" | "my" | "a"));
    let wanted = words.concat();
    let fallback = |found: Option<App>| found.or_else(|| best(apps, &wanted, &words));
    match wanted.as_str() {
        "" => None,
        "browser" | "webbrowser" | "internet" | "web" => fallback(default_browser(apps)),
        "terminal" | "console" | "shell" | "commandline" => fallback(default_terminal(apps)),
        "files" | "filemanager" | "file" | "folders" | "explorer" | "fileexplorer" | "finder" => {
            fallback(apps.iter().find(|a| a.id == "org.gnome.Nautilus").cloned())
        }
        "editor" | "texteditor" | "notepad" => fallback(default_editor(apps)),
        "vscode" | "visualstudiocode" => fallback(apps.iter().find(|a| ["code", "code-oss", "vscodium"].contains(&a.program().as_str())).cloned()),
        _ => best(apps, &wanted, &words),
    }
}

fn best(apps: &[App], wanted: &str, words: &[String]) -> Option<App> {
    let scored = apps.iter().map(|a| (score(a, wanted, words), a)).filter(|s| s.0 > 0);
    scored.max_by_key(|(s, a)| (*s, std::cmp::Reverse(a.name.len()))).map(|s| s.1.clone())
}

/// How a name sounds, roughly: "spotty fie" and "Spotify" agree.
fn sound(name: &str) -> String {
    let flat = key(name).replace("ph", "f").replace("ck", "k").replace('c', "k").replace('z', "s").replace('y', "i");
    let mut out = String::new();
    for (n, c) in flat.chars().enumerate() {
        if (n == 0 || !"aeiou".contains(c)) && !out.ends_with(c) {
            out.push(c);
        }
    }
    out
}

/// The app meant, only when there is little doubt: acting on the wrong one is
/// worse than asking the model. Allows for what dictation mishears.
pub fn heard_in(apps: &[App], name: &str) -> Option<App> {
    let mut words = crate::words::words(name);
    words.retain(|w| !matches!(w.as_str(), "the" | "app" | "application" | "my" | "a"));
    let wanted = words.concat();
    if wanted.is_empty() {
        return None;
    }
    let generic = ["browser", "webbrowser", "terminal", "console", "files", "filemanager", "fileexplorer", "editor", "texteditor", "vscode", "visualstudiocode"];
    if generic.contains(&wanted.as_str()) {
        return find_in(apps, name);
    }
    // The whole name, or the start of it on a word boundary.
    let exact = apps.iter().map(|a| (score(a, &wanted, &words), a)).filter(|s| s.0 >= 80);
    let whole = |a: &App| crate::words::words(&a.name).concat() == wanted || key(&a.name) == wanted;
    let starts = |a: &App| crate::words::words(&a.name).starts_with(&words[..]);
    if let Some(found) = exact.filter(|(s, a)| *s >= 95 || whole(a) || starts(a)).max_by_key(|(s, a)| (*s, std::cmp::Reverse(a.name.len()))) {
        return Some(found.1.clone());
    }
    // Misheard: it sounds the same, or is a letter or two off. One app only.
    if wanted.len() < 4 {
        return None;
    }
    let near = |a: &&App| {
        [key(&a.name), key(a.id.rsplit('.').next().unwrap_or(&a.id))].iter().any(|own| {
            own.len() >= 4
                && (distance(own, &wanted) <= if wanted.len() >= 7 { 2 } else { 1 }
                    || sound(own).len() >= 3 && sound(own) == sound(&wanted) && distance(own, &wanted) <= own.len() / 2)
        })
    };
    let mut found = apps.iter().filter(near);
    let first = found.next()?;
    found.all(|other| other.name == first.name).then(|| first.clone())
}

/// `heard_in` over what is installed.
pub fn heard(name: &str) -> Option<App> {
    heard_in(&apps(), name)
}

/// The app someone means by "browser", "ghostty" or "vs code".
pub fn find_app(name: &str) -> Option<App> {
    find_in(&apps(), name)
}

/// What a person calls the app a window belongs to.
pub fn app_name(class: &str) -> String {
    let w = Window { class: class.into(), ..Window::default() };
    if let Some(app) = apps().iter().find(|a| a.owns(&w)) {
        return app.name.clone();
    }
    let last = class.rsplit('.').next().unwrap_or(class).replace(['-', '_'], " ");
    let mut letters = last.chars();
    letters.next().map(|c| c.to_uppercase().chain(letters).collect()).unwrap_or_else(|| "this window".into())
}

#[derive(Debug, Clone, PartialEq)]
pub(crate) enum Target {
    App(App),
    Url(String),
    Path(PathBuf),
}

/// What "open …" is about.
pub(crate) fn resolve(what: &str) -> Result<Target, String> {
    let what = what.trim();
    let home = pilot_config::home();
    let path = |p: PathBuf| if p.exists() { Ok(Target::Path(p)) } else { Err(format!("there is no {}", p.display())) };
    if let Some(rest) = what.strip_prefix("file://") {
        return path(PathBuf::from(rest.strip_prefix("localhost").unwrap_or(rest).replace("%20", " ")));
    }
    if let Some((scheme, rest)) = what.split_once(':')
        && scheme.len() > 1
        && scheme.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '-' | '.'))
        && !what.contains(' ')
    {
        if scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https") {
            return if rest.len() > 2 && rest.starts_with("//") { Ok(Target::Url(what.into())) } else { Err("that web address is not complete".into()) };
        }
        // localhost:3000 and example.org:8080/x
        let port = rest.split('/').next().unwrap_or("");
        if !port.is_empty() && port.chars().all(|c| c.is_ascii_digit()) {
            return Ok(Target::Url(format!("http://{what}")));
        }
        return Err(format!("Pilot opens web pages, files and apps, not {scheme}: links"));
    }
    if what == "~" || what.starts_with("~/") {
        return path(home.join(what.trim_start_matches('~').trim_start_matches('/')));
    }
    if what.starts_with('/') {
        return path(what.into());
    }
    let apps = apps();
    let exact = find_in(&apps, what);
    let folder = ["downloads", "documents", "pictures", "desktop", "music", "videos"].contains(&what.to_lowercase().trim_end_matches(" folder"));
    if folder {
        let name = what.trim_end_matches(" folder").trim_end_matches(" Folder").to_lowercase();
        let found = std::fs::read_dir(&home).into_iter().flatten().flatten().find(|f| f.file_name().to_string_lossy().to_lowercase() == name);
        if let Some(f) = found {
            return Ok(Target::Path(f.path()));
        }
    }
    let host = what.split(['/', '?', '#']).next().unwrap_or("");
    let domain = !what.contains(' ')
        && host.rsplit_once('.').is_some_and(|(name, end)| !name.is_empty() && end.len() >= 2 && end.chars().all(|c| c.is_ascii_alphabetic()));
    let known = exact.as_ref().is_some_and(|a| a.id.eq_ignore_ascii_case(what));
    if domain && !known {
        let here = home.join(what);
        return Ok(if here.exists() { Target::Path(here) } else { Target::Url(format!("https://{what}")) });
    }
    if let Some(app) = exact {
        return Ok(Target::App(app));
    }
    if home.join(what).exists() {
        return Ok(Target::Path(home.join(what)));
    }
    Err(format!("there is no app called \"{what}\""))
}

/// Opening this file would, or may, run it.
pub(crate) fn runs(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt;
    if name_runs(&path.to_string_lossy()) {
        return true;
    }
    let Ok(meta) = path.metadata() else { return false };
    if !meta.is_file() || meta.permissions().mode() & 0o111 == 0 {
        return false;
    }
    let mut start = [0u8; 4];
    let read = std::fs::File::open(path).and_then(|mut f| std::io::Read::read(&mut f, &mut start));
    read.is_ok() && (start.starts_with(b"#!") || start == *b"\x7fELF" || start.starts_with(b"MZ"))
}

pub(crate) fn name_runs(name: &str) -> bool {
    let name = name.trim().to_lowercase();
    let end = name.rsplit('/').next().unwrap_or("").rsplit_once('.').map_or("", |p| p.1);
    ["sh", "bash", "zsh", "fish", "run", "bin", "appimage", "desktop", "exe", "msi", "bat", "cmd", "com", "scr", "ps1", "jar", "deb", "rpm",
        "flatpak", "flatpakref", "snap", "command"]
        .contains(&end)
        || name.ends_with(".pkg.tar.zst")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn app(id: &str, name: &str, exec: &str, keywords: &str) -> App {
        let text = format!("[Desktop Entry]\nType=Application\nName={name}\nExec={exec}\nKeywords={keywords}\n[Desktop Action x]\nName=No\nExec=no");
        parse(id, &text, "").unwrap()
    }

    #[test]
    fn finding_apps() {
        let all = [
            app("zen", "Zen Browser", "/opt/zen/zen-bin %u", "web;browser"),
            app("chromium", "Chromium", "/usr/bin/chromium %U", ""),
            app("com.mitchellh.ghostty", "Ghostty", "/usr/bin/ghostty --gtk-single-instance=true", "terminal;tty"),
            app("org.gnome.Nautilus", "Files", "nautilus --new-window %U", "folder;manager"),
            app("discord", "Discord", "/usr/bin/discord", ""),
            app("spotify", "Spotify", "spotify --uri=%u", "Music"),
            app("code", "Visual Studio Code", "code %F", ""),
            app("org.telegram.desktop", "Telegram", "Telegram -- %U", ""),
            app("dev.zed.Zed", "Zed", "zeditor %U", ""),
        ];
        for (said, id) in [
            ("zen", "zen"), ("Zen Browser", "zen"), ("chromium", "chromium"), ("ghostty", "com.mitchellh.ghostty"), ("the files app", "org.gnome.Nautilus"),
            ("nautilus", "org.gnome.Nautilus"), ("Discord", "discord"), ("discrod", "discord"), ("spotfy", "spotify"), ("vs code", "code"), ("vscode", "code"),
            ("music", "spotify"), ("telegram", "org.telegram.desktop"), ("telegram desktop", "org.telegram.desktop"), ("zed", "dev.zed.Zed"), ("visual studio", "code"),
        ] {
            assert_eq!(find_in(&all, said).map(|a| a.id).as_deref(), Some(id), "{said}");
        }
        for none in ["photoshop", "", "xyz", "de"] {
            assert!(find_in(&all, none).is_none_or(|a| none == "de" && a.id.is_empty()), "{none}");
        }
    }

    #[test]
    fn commands_and_windows() {
        let a = app("spotify", "Spotify", "env A=1 \"/opt/my app/spotify\" --uri=%% %U @@u %u @@", "");
        assert_eq!(a.command(), ["env", "A=1", "/opt/my app/spotify", "--uri=%"]);
        assert_eq!(a.program(), "spotify");
        let w = |class: &str| Window { class: class.into(), ..Window::default() };
        assert!(a.owns(&w("Spotify")) && !a.owns(&w("spot")) && !a.owns(&w("")));
        assert!(app("zen", "Zen", "zen-browser", "").owns(&w("zen")));
        assert!(app("x", "Hidden", "x", "").terminal == false && parse("x", "[Desktop Entry]\nName=a\nExec=a\nNoDisplay=true", "").is_none());
    }

    #[test]
    fn what_open_means() {
        assert_eq!(resolve("https://example.org/a?b"), Ok(Target::Url("https://example.org/a?b".into())));
        assert_eq!(resolve("localhost:3000"), Ok(Target::Url("http://localhost:3000".into())));
        assert_eq!(resolve("news.ycombinator.com/newest"), Ok(Target::Url("https://news.ycombinator.com/newest".into())));
        assert_eq!(resolve("/usr"), Ok(Target::Path("/usr".into())));
        for bad in ["javascript:alert(1)", "vscode://x", "mailto:a@b.c", "data:text/html,x", "/no/such/file", "https:", "no such app at all"] {
            assert!(resolve(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn files_that_run() {
        assert!(name_runs("/a/setup.SH") && name_runs("x.AppImage") && name_runs("y.pkg.tar.zst"));
        assert!(!name_runs("notes.txt") && !name_runs("sh") && !name_runs("a.sh.md"));
        assert!(runs(Path::new("/bin/sh")) && !runs(Path::new("/etc/hostname")) && !runs(Path::new("/usr")));
    }
}
