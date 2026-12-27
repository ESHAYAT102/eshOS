//! Turns a window's objects into the short list agents read, and that list
//! into text. Nothing here talks to the desktop.
use crate::a11y::{Class, Node, Toolkit, Tree, class, is_dialog, is_document, is_field, role, state};
use crate::{Element, Obj, Rect, Role, Screen, Window};
use std::collections::{HashMap, HashSet};

/// Lines of one screen, unless asked for otherwise.
pub const LIMIT: usize = 180;
/// The longest a name or a line of text gets.
const LONG: usize = 160;
/// Other windows named in the second line.
const OTHERS: usize = 12;
/// Elements out of view that are named, and links and rows among them.
const BEYOND: usize = 40;
const BEYOND_LINKS: usize = 12;
/// "Open 1", "Open 2"…: so many stand for all of them.
const ALIKE: usize = 3;
/// From here on the count of the rest is a guess: long pages are not read whole.
pub const MANY: usize = 200;
/// How much of a dialog's text goes with each of its buttons.
const DIALOG_TEXT: usize = 300;

/// Text from an application, on one line. Control characters, line breaks
/// and the marks that reorder or hide text could make it look like something
/// else than it is.
pub fn clean(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut gap = false;
    for c in s.chars() {
        match c {
            // Invisible marks, and those that change the direction of text.
            '\u{ad}' | '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2060}'..='\u{206f}' | '\u{feff}' => {}
            // Icon fonts and embedded objects.
            '\u{e000}'..='\u{f8ff}' | '\u{fffc}' => gap = true,
            c if c.is_whitespace() || c.is_control() => gap = true,
            c => {
                if gap && !out.is_empty() {
                    out.push(' ');
                }
                gap = false;
                out.push(c);
            }
        }
    }
    out
}

/// Several lines of typed text: cleaned one by one.
fn clean_lines(s: &str) -> String {
    let lines: Vec<String> = s.lines().map(clean).collect();
    lines.join("\n").trim_matches('\n').to_string()
}

fn cut(s: &str, max: usize) -> String {
    match s.char_indices().nth(max) {
        Some((i, _)) => format!("{}…", s[..i].trim_end()),
        None => s.to_string(),
    }
}

fn wordy(s: &str) -> bool {
    s.chars().any(char::is_alphanumeric)
}

fn same(a: &str, b: &str) -> bool {
    let key = |s: &str| s.trim().trim_end_matches([':', '*']).trim_end().to_lowercase();
    key(a) == key(b)
}

/// Does a hint say nothing its element's name does not? "Reload" needs no
/// "Reload this page".
fn repeats(hint: &str, name: &str) -> bool {
    let words = |s: &str| -> HashSet<String> {
        s.to_lowercase().split(|c: char| !c.is_alphanumeric()).filter(|w| w.len() > 2).map(str::to_string).collect()
    };
    !name.is_empty() && !words(name).is_disjoint(&words(hint))
}

fn center_in(r: Rect, area: Rect) -> bool {
    overlap(r, area).is_some_and(|o| o.w >= 3.min(r.w) && o.h >= 3.min(r.h))
}

pub fn overlap(a: Rect, b: Rect) -> Option<Rect> {
    let (x, y) = (a.x.max(b.x), a.y.max(b.y));
    let (r, l) = ((a.x + a.w).min(b.x + b.w), (a.y + a.h).min(b.y + b.h));
    (r > x && l > y).then(|| Rect { x, y, w: r - x, h: l - y })
}

/// What an object is to the person using it; None when it is not something to
/// use.
pub fn control(n: &Node) -> Option<Role> {
    use role::*;
    Some(match n.role {
        BUTTON | TOGGLE_BUTTON | PUSH_BUTTON_MENU | ICON => Role::Button,
        PASSWORD_TEXT => Role::Password,
        TEXT | ENTRY | EDITBAR => {
            // Some toolkits call a paragraph "text".
            if n.has(state::EDITABLE | state::FOCUSABLE) { Role::Field } else { return None }
        }
        CHECK_BOX => Role::Checkbox,
        RADIO_BUTTON => Role::Radio,
        SWITCH => Role::Switch,
        LINK => Role::Link,
        PAGE_TAB => Role::Tab,
        MENU_ITEM | CHECK_MENU_ITEM | RADIO_MENU_ITEM | TEAROFF_MENU_ITEM => Role::MenuItem,
        COMBO_BOX => if n.has(state::EDITABLE) { Role::Field } else { Role::Menu },
        SLIDER | SPIN_BUTTON => Role::Slider,
        TERMINAL => Role::Terminal,
        COLUMN_HEADER | TABLE_COLUMN_HEADER if n.has(state::FOCUSABLE) => Role::Button,
        LIST_ITEM | TREE_ITEM | TABLE_ROW if n.has(state::SELECTABLE | state::FOCUSABLE) => Role::Row,
        // Cells that can only be selected go with their row.
        TABLE_CELL if n.has(state::FOCUSABLE) => Role::Cell,
        r if n.has(state::EDITABLE) && n.has(state::FOCUSABLE) && !is_document(r) => Role::Field,
        _ => return None,
    })
}

/// Where the elements of a window are taken from.
pub struct Place<'a> {
    pub window: &'a Window,
    /// Also what is out of view.
    pub all: bool,
}

struct Gather<'a> {
    tree: &'a Tree,
    place: &'a Place<'a>,
    out: Vec<Element>,
    /// For each element: whether it belongs to a page and not to the
    /// browser around it.
    in_page: Vec<bool>,
    /// Scrolled out of view.
    beyond: Vec<Element>,
}

#[derive(Clone, Default)]
struct Inside {
    /// Within a control that already says what is in it.
    control: bool,
    page: bool,
    popup: bool,
    /// Within something that scrolls.
    scrolls: bool,
    dialog: Option<String>,
    /// The part of the window its surroundings leave visible.
    area: Option<Rect>,
}

enum Piece {
    /// Words, and the object they are on.
    Words(String, usize),
    Node(usize),
}

/// The elements of a window, without numbers.
pub struct Found {
    pub elements: Vec<Element>,
    /// For each of them, whether it is in a page.
    pub in_page: Vec<bool>,
    /// The most useful of what is scrolled out of view.
    pub beyond: Vec<Element>,
    pub beyond_more: usize,
}

pub fn elements(tree: &Tree, place: &Place) -> Found {
    let mut g = Gather { tree, place, out: vec![], in_page: vec![], beyond: vec![] };
    let r = place.window.rect;
    let start = Inside { area: Some(Rect { x: 0, y: 0, ..r }), ..Default::default() };
    for i in 0..tree.nodes.len() {
        if tree.nodes[i].parent.is_none() {
            g.node(i, &start);
        }
    }
    let mut beyond = std::mem::take(&mut g.beyond);
    let (elements, in_page) = g.finish();
    if !tree.away.is_empty() {
        let away = Tree { nodes: tree.away.clone(), away: vec![], away_more: 0, ..*tree };
        beyond.extend(self::elements(&away, &Place { all: true, ..*place }).elements);
    }
    let mut seen: HashSet<&Obj> = elements.iter().map(|e| &e.obj).collect();
    let twice: HashSet<Obj> = beyond.iter().filter(|e| !seen.insert(&e.obj)).map(|e| e.obj.clone()).collect();
    beyond.retain(|e| !twice.contains(&e.obj));
    let (mut beyond, more) = pick(beyond, |e| Some((e.role, e.name.clone())));
    // Where it is now is of no use: it has to be scrolled to first.
    beyond.iter_mut().for_each(|e| e.rect = Rect::default());
    Found { elements, in_page, beyond, beyond_more: more + tree.away_more }
}

/// "Open 12" and "Open 13" do the same to different things; so do rows.
fn alike(role: Role, name: &str) -> String {
    let mut key = format!("{} ", role_word(role));
    if !matches!(role, Role::Row | Role::Cell) {
        for c in name.chars() {
            match c {
                '0'..='9' if key.ends_with('#') => {}
                '0'..='9' => key.push('#'),
                c => key.push(c),
            }
        }
    }
    key
}

/// The most useful of what is out of view, and how many were left out: first
/// what can be filled in or chosen, then buttons, then links and rows, and only
/// a few of those that are alike.
pub fn pick<T>(all: Vec<T>, what: impl Fn(&T) -> Option<(Role, String)>) -> (Vec<T>, usize) {
    let mut ranked: Vec<(u8, Role, String, T)> = all
        .into_iter()
        .filter_map(|t| {
            let (role, name) = what(&t)?;
            let rank = match role {
                Role::Field | Role::Password | Role::Checkbox | Role::Radio | Role::Switch => 0,
                Role::Tab | Role::Menu | Role::Slider => 0,
                Role::Button => 1,
                Role::Link | Role::Row | Role::Cell => 2,
                _ => return None,
            };
            wordy(&name).then_some((rank, role, name, t))
        })
        .collect();
    ranked.sort_by_key(|r| r.0);
    let total = ranked.len();
    let mut names: HashSet<String> = HashSet::new();
    let mut runs: HashMap<String, usize> = HashMap::new();
    let mut last = 0;
    let mut out = vec![];
    for (rank, role, name, t) in ranked {
        let run = runs.entry(alike(role, &name)).or_default();
        let new = names.insert(name.clone());
        let new_here = names.insert(format!("{} {name}", role_word(role)));
        // Two buttons with one name cannot be told apart in a list; two
        // questions with the same answers each count. A row may hold the very
        // choice it is named after.
        let again = match rank {
            0 => false,
            1 => !new_here,
            _ => !new,
        };
        if out.len() >= BEYOND || again || *run >= ALIKE || (rank == 2 && last >= BEYOND_LINKS) {
            continue;
        }
        *run += 1;
        last += (rank == 2) as usize;
        out.push(t);
    }
    let more = total - out.len();
    (out, more)
}

impl Gather<'_> {
    fn n(&self, i: usize) -> &Node {
        &self.tree.nodes[i]
    }

    /// The words on a control without a name of its own; not those of a
    /// menu it opened, or of controls inside it.
    fn label(&self, i: usize, depth: usize) -> String {
        let mut out = String::new();
        for p in self.pieces(i) {
            match p {
                Piece::Words(w, _) => out.push_str(&w),
                Piece::Node(k) if control(self.n(k)).is_none() && self.n(k).role != role::MENU && depth < 24 => {
                    let kid = self.n(k);
                    let w = if kid.name.is_empty() { self.label(k, depth + 1) } else { kid.name.clone() };
                    out.push_str(&format!(" {w} "));
                }
                Piece::Node(_) => {}
            }
        }
        out
    }

    /// All words under an object.
    fn words(&self, i: usize, depth: usize) -> String {
        let n = self.n(i);
        if n.role == role::PASSWORD_TEXT || is_field(n.role) || depth > 24 {
            return String::new();
        }
        let mut out = String::new();
        for p in self.pieces(i) {
            match p {
                Piece::Words(w, _) => out.push_str(&w),
                Piece::Node(k) => {
                    let kid = self.n(k);
                    let w = if kid.name.is_empty() { self.words(k, depth + 1) } else { kid.name.clone() };
                    if !w.trim().is_empty() {
                        out.push(' ');
                        out.push_str(&w);
                        out.push(' ');
                    }
                }
            }
        }
        out
    }

    /// An object's own words and its children, in order.
    fn pieces(&self, i: usize) -> Vec<Piece> {
        let n = self.n(i);
        let marks = n.text.matches('\u{fffc}').count();
        let mut out = vec![];
        if marks > 0 && marks == n.kids.len() {
            for (k, part) in n.text.split('\u{fffc}').enumerate() {
                if !part.is_empty() {
                    out.push(Piece::Words(part.to_string(), i));
                }
                if let Some(kid) = n.kids.get(k) {
                    out.push(Piece::Node(*kid));
                }
            }
            return out;
        }
        if wordy(&n.text) {
            // Children that are hidden leave marks behind: the words then
            // cannot be placed between them, and go first.
            out.push(Piece::Words(n.text.replace('\u{fffc}', " "), i));
        } else if n.kids.is_empty() && class(n.role) == Class::Words && !matches!(n.role, role::IMAGE) {
            out.push(Piece::Words(n.name.clone(), i));
        }
        for k in &n.kids {
            let kid = self.n(*k);
            if matches!(kid.role, role::STATIC | role::LABEL) && kid.kids.is_empty() && kid.text.is_empty() {
                out.push(Piece::Words(kid.name.clone(), *k));
                if kid.role == role::LABEL {
                    out.push(Piece::Words(" ".into(), *k));
                }
            } else {
                out.push(Piece::Node(*k));
            }
        }
        out
    }

    /// Nothing under it can be used: only words.
    fn only_words(&self, i: usize, depth: usize) -> bool {
        let n = self.n(i);
        depth < 12
            && control(n).is_none()
            && !matches!(n.role, role::PARAGRAPH | role::HEADING | role::IMAGE | role::LIST_ITEM | role::TABLE_ROW)
            && !is_dialog(n.role)
            && n.kids.iter().all(|k| self.only_words(*k, depth + 1))
    }

    fn visible(&self, n: &Node, inside: &Inside) -> bool {
        if self.place.all {
            return n.has(state::SHOWING | state::VISIBLE);
        }
        match n.rect {
            Some(r) if r.w > 0 && r.h > 0 => inside.popup || inside.area.is_some_and(|a| center_in(r, a)),
            _ => false,
        }
    }

    /// Window pixels to the desktop's, kept to the part that can be seen.
    fn rect(&self, n: &Node, inside: &Inside) -> Rect {
        let Some(r) = n.rect else { return Rect::default() };
        let r = match inside.area {
            Some(a) if !inside.popup => overlap(r, a).unwrap_or(r),
            _ => r,
        };
        let w = self.place.window.rect;
        Rect { x: r.x + w.x, y: r.y + w.y, ..r }
    }

    fn push(&mut self, n: usize, role: Role, mut name: String, inside: &Inside) -> &mut Element {
        if role == Role::Tab && let Some(i) = name.find(" - Memory usage - ") {
            // Chromium counts it all the time, which would be news every time.
            name.truncate(i);
        }
        let node = self.n(n);
        let hint = clean(&node.hint);
        let hint = if repeats(&hint, &name) { String::new() } else { hint };
        let checked = match role {
            Role::Checkbox | Role::Radio | Role::Switch => Some(node.has(state::CHECKED)),
            Role::MenuItem if node.role != role::MENU_ITEM || node.has(state::CHECKABLE) => Some(node.has(state::CHECKED)),
            Role::Button if node.role == role::TOGGLE_BUTTON && node.has(state::CHECKED | state::PRESSED) => Some(true),
            _ => None,
        };
        let e = Element {
            id: 0,
            role,
            name,
            hint,
            value: match role {
                Role::Password => None,
                Role::Field | Role::Terminal => node.value.as_deref().map(clean_lines),
                Role::Slider | Role::Menu => node.value.as_deref().map(clean),
                _ => None,
            },
            rect: self.rect(node, inside),
            focused: node.has(state::FOCUSED),
            // GTK says it with one of these, browsers with the other.
            enabled: node.has(state::ENABLED | state::SENSITIVE) || class(node.role) != Class::Control,
            checked,
            selected: node.has(state::SELECTED) && matches!(role, Role::Row | Role::Cell | Role::Tab),
            multiline: node.has(state::MULTI_LINE),
            dialog: inside.dialog.clone(),
            obj: node.obj.clone(),
        };
        self.out.push(e);
        self.in_page.push(inside.page);
        self.out.last_mut().expect("just added")
    }

    fn text(&mut self, i: usize, words: &str, inside: &Inside) {
        let words = clean(words);
        if wordy(&words) && !inside.control {
            self.push(i, Role::Text, words, inside).hint.clear();
        }
    }

    fn node(&mut self, i: usize, inside: &Inside) {
        let n = self.n(i);
        let mut inside = inside.clone();
        if matches!(n.role, role::MENU | role::POPUP_MENU | role::WINDOW | role::TOOL_TIP)
            || (n.role == role::FRAME && n.parent.is_some())
        {
            // It has a surface of its own, which may reach past the window, and
            // says more than the button it hangs on.
            inside.popup = true;
            inside.control = false;
        }
        inside.scrolls |= n.role == role::SCROLL_PANE || is_document(n.role);
        if n.role == role::SCROLL_PANE && let (Some(r), Some(a)) = (n.rect.filter(|r| r.w > 0 && r.h > 0), inside.area) {
            inside.area = overlap(r, a).or(Some(Rect { x: 0, y: 0, w: 0, h: 0 }));
        }
        inside.page |= is_document(n.role);
        if matches!(n.role, role::SCROLL_BAR | role::SEPARATOR | role::TOOL_TIP) {
            return;
        }
        if is_dialog(n.role) {
            let title = clean(&n.name);
            let mut said = clean(&self.words(i, 0));
            if !title.is_empty() && !said.starts_with(&title) {
                said = format!("{title} {said}");
            }
            let said = cut(said.trim(), DIALOG_TEXT);
            if !said.is_empty() {
                if n.parent.is_some() && !title.is_empty() {
                    self.push(i, Role::Dialog, title, &inside);
                }
                inside.dialog = Some(said);
            }
        }
        let n = self.n(i);
        if let Some(r) = control(n) {
            return self.control(i, r, inside);
        }
        match n.role {
            role::MENU if n.kids.is_empty() && !n.name.is_empty() => return self.control(i, Role::Menu, inside),
            role::HEADING => {
                let name = clean(if n.name.is_empty() { &n.text } else { &n.name });
                let name = if name.is_empty() { clean(&self.words(i, 0)) } else { name };
                let start = self.out.len();
                let under = Inside { control: true, ..inside.clone() };
                self.kids(i, &under);
                // A heading that is one link needs one line, not two.
                if wordy(&name) && !inside.control && !self.out[start..].iter().any(|e| same(&e.name, &name)) {
                    self.push(i, Role::Heading, name, &inside).hint.clear();
                    self.out[start..].rotate_right(1);
                    self.in_page[start..].rotate_right(1);
                }
                return;
            }
            role::IMAGE => {
                let name = clean(&n.name);
                if n.has(state::FOCUSABLE) && self.visible(n, &inside) {
                    return self.control(i, Role::Image, inside);
                }
                if wordy(&name) && !inside.control {
                    self.push(i, Role::Image, name, &inside).hint.clear();
                }
            }
            role::PROGRESS_BAR => {
                let line = format!("{} {}", n.name, n.value.clone().unwrap_or_default());
                return self.text(i, &line, &inside);
            }
            role::TABLE_ROW => {
                // One line for a row of plain cells reads better than ten.
                let cells: Vec<String> =
                    n.kids.iter().filter(|k| self.only_words(**k, 0)).map(|k| clean(&self.words(*k, 0))).collect();
                let line = cells.into_iter().filter(|c| !c.is_empty()).collect::<Vec<_>>().join(" | ");
                self.text(i, &line, &inside);
                let rest: Vec<usize> = self.n(i).kids.iter().copied().filter(|k| !self.only_words(*k, 0)).collect();
                for k in rest {
                    self.node(k, &inside);
                }
                return;
            }
            r if n.has(state::FOCUSABLE)
                && !inside.control
                && class(r) == Class::Holder
                && !is_document(r)
                && !matches!(r, role::SCROLL_PANE | role::FRAME | role::WINDOW | role::APPLICATION)
                && wordy(&n.name)
                && self.visible(n, &inside)
                && self.only_words(i, 0) =>
            {
                return self.control(i, Role::Other, inside);
            }
            _ => {}
        }
        self.kids(i, &inside);
    }

    /// Above or below what shows of the thing it scrolls in.
    fn scrolled_away(&self, n: &Node, inside: &Inside) -> bool {
        !self.place.all
            && inside.scrolls
            && !inside.popup
            && n.rect.zip(inside.area).is_some_and(|(r, a)| {
                r.w > 1 && r.h > 1 && a.h > 0 && r.x < a.x + a.w && r.x + r.w > a.x && (r.y >= a.y + a.h || r.y + r.h <= a.y)
            })
    }

    fn keep_beyond(&mut self, i: usize, r: Role, inside: &Inside) {
        let place = Place { all: true, ..*self.place };
        let mut g = Gather { tree: self.tree, place: &place, out: vec![], in_page: vec![], beyond: vec![] };
        g.control(i, r, inside.clone());
        self.beyond.append(&mut g.out);
    }

    /// Something to use, then whatever else can be used inside it.
    fn control(&mut self, i: usize, r: Role, inside: Inside) {
        let n = self.n(i);
        let mut under = Inside { control: true, ..inside.clone() };
        if !self.visible(n, &inside) {
            if self.scrolled_away(n, &inside) {
                self.keep_beyond(i, r, &inside);
                under.scrolls = false;
            }
            if !matches!(r, Role::Row | Role::Cell) {
                return;
            }
        } else {
            let mut name = clean(&n.name);
            // GTK names a button after the whole menu it opened.
            let crowded = name.chars().count() > 60 && !n.hint.is_empty();
            if (name.is_empty() || crowded) && r == Role::Button {
                name = clean(&n.hint);
            }
            if name.is_empty() && !matches!(r, Role::Field | Role::Password | Role::Menu | Role::Terminal) {
                name = clean(&self.label(i, 0));
            }
            if r == Role::Row {
                let cells: Vec<String> = (n.kids.iter())
                    .filter(|k| self.n(**k).role == role::TABLE_CELL && control(self.n(**k)).is_none())
                    .map(|k| if self.n(*k).name.is_empty() { self.label(*k, 0) } else { self.n(*k).name.clone() })
                    .map(|c| clean(&c))
                    .filter(|c| !c.is_empty())
                    .collect();
                if cells.len() > 1 {
                    name = cells.join(" | ");
                }
            }
            let at = self.out.len();
            let was = self.push(i, r, name, &inside).clone();
            if r == Role::Password {
                return;
            }
            if r == Role::Menu {
                // Its choices show in a list of their own while it is open.
                under.popup = true;
                if !self.n(i).has(state::EXPANDED) {
                    return;
                }
            }
            self.kids(i, &under);
            // Two layers of one button, a switch in a row that is one too, or
            // a list one can type in: the inner one is what works.
            let inner = &self.out[at + 1..];
            let typed = r == Role::Field && inner.len() == 1 && inner[0].role == Role::Field;
            let same = |e: Role| match r {
                Role::Button => matches!(e, Role::Button | Role::Menu),
                Role::Switch => e == Role::Switch,
                _ => false,
            };
            let doubled = typed
                || inner.first().is_some_and(|e| {
                    same(e.role)
                        && (e.name == was.name || (was.name.is_empty() && inner.len() == 1))
                        && overlap(e.rect, was.rect).is_some()
                });
            if doubled {
                self.out.remove(at);
                self.in_page.remove(at);
            }
            return;
        }
        self.kids(i, &under);
    }

    fn kids(&mut self, i: usize, inside: &Inside) {
        let pieces = self.pieces(i);
        let own_words = pieces.iter().any(|p| matches!(p, Piece::Words(w, _) if wordy(w)));
        let mut line = String::new();
        let mut said: Option<usize> = None;
        let mut later: Vec<usize> = vec![];
        for p in pieces {
            match p {
                Piece::Words(w, on) => {
                    if wordy(&w) && said.is_none() {
                        said = Some(on);
                    }
                    line.push_str(&w);
                }
                // A link or a bold word in a sentence stays in the sentence.
                Piece::Node(k) if own_words && self.n(k).role == role::LINK => {
                    let name = if self.n(k).name.is_empty() { self.words(k, 0) } else { self.n(k).name.clone() };
                    line.push_str(&name);
                    later.push(k);
                }
                Piece::Node(k) if own_words && self.only_words(k, 0) => line.push_str(&self.words(k, 0)),
                Piece::Node(k) => {
                    self.sentence(&mut line, &mut said, &mut later, inside);
                    self.node(k, inside);
                }
            }
        }
        self.sentence(&mut line, &mut said, &mut later, inside);
    }

    fn sentence(&mut self, line: &mut String, said: &mut Option<usize>, later: &mut Vec<usize>, inside: &Inside) {
        if let Some(on) = said.take() {
            self.text(on, line, inside);
        }
        line.clear();
        for k in std::mem::take(later) {
            self.node(k, inside);
        }
    }

    /// Leaves out words that only repeat what is next to them.
    fn finish(self) -> (Vec<Element>, Vec<bool>) {
        let plain = |e: &Element| matches!(e.role, Role::Text | Role::Image) && !e.focused;
        let e = &self.out;
        let keep: Vec<bool> = (0..e.len())
            .map(|i| {
                let twin = |j: usize| {
                    let o = &e[j];
                    same(&o.name, &e[i].name) && (!plain(o) || j < i)
                };
                let near = (i > 0 && twin(i - 1)) || (i + 1 < e.len() && twin(i + 1));
                !(plain(&e[i]) && near)
            })
            .collect();
        let mut k = keep.iter();
        let page = self.in_page.into_iter().filter(|_| *k.next().unwrap_or(&true)).collect();
        let mut k = keep.iter();
        (self.out.into_iter().filter(|_| *k.next().unwrap_or(&true)).collect(), page)
    }
}

/// Keeps within `limit` elements. The page matters more than the tabs and
/// buttons around it, so those get at most a third. Returns how many were left out.
pub fn shorten(elements: Vec<Element>, in_page: &[bool], limit: usize) -> (Vec<Element>, usize) {
    if elements.len() <= limit {
        return (elements, 0);
    }
    let page = in_page.iter().filter(|p| **p).count();
    let around = elements.len() - page;
    let mut left_around = if page == 0 { limit } else { around.min((limit / 3).max(limit.saturating_sub(page))) };
    let mut left_page = limit - left_around;
    let total = elements.len();
    let out: Vec<Element> = elements
        .into_iter()
        .zip(in_page)
        .filter(|(e, page)| {
            let left = if **page { &mut left_page } else { &mut left_around };
            let take = *left > 0 || e.focused;
            *left = left.saturating_sub(take as usize);
            take
        })
        .map(|(e, _)| e)
        .collect();
    let more = total - out.len();
    (out, more)
}

/// Gives every object its number, for as long as this process lives.
#[derive(Default)]
pub struct Numbers {
    next: u32,
    known: HashMap<Obj, Known>,
    round: u64,
}

struct Known {
    id: u32,
    /// GTK's lists use one row object for one file after another; there the
    /// name is part of what it is.
    name: Option<String>,
    window: String,
    seen: u64,
}

/// Numbers kept for objects that are not on screen.
const REMEMBERED: usize = 50_000;

impl Numbers {
    pub fn assign(&mut self, elements: &mut [Element], window: &str, toolkit: Toolkit) {
        self.round += 1;
        for e in elements {
            let plain = matches!(e.role, Role::Heading | Role::Text | Role::Dialog)
                || (e.role == Role::Image && e.rect == Rect::default());
            if plain {
                continue;
            }
            let name = (toolkit == Toolkit::Gtk4 && matches!(e.role, Role::Row | Role::Cell)).then(|| e.name.clone());
            let fresh = self.known.get(&e.obj).is_none_or(|k| name.is_some() && k.name != name);
            if fresh {
                self.next += 1;
                let k = Known { id: self.next, name, window: window.to_string(), seen: 0 };
                self.known.insert(e.obj.clone(), k);
            }
            if let Some(k) = self.known.get_mut(&e.obj) {
                k.seen = self.round;
                e.id = k.id;
            }
        }
        if self.known.len() > REMEMBERED {
            let mut seen: Vec<u64> = self.known.values().map(|k| k.seen).collect();
            seen.sort_unstable();
            let old = seen[seen.len() / 2];
            self.known.retain(|_, k| k.seen > old);
        }
    }

    /// Forgets the objects of windows that were closed.
    pub fn keep_windows(&mut self, windows: &[Window]) {
        self.known.retain(|_, k| windows.iter().any(|w| w.address == k.window));
    }

    /// The number of an object, if it has one, and its window's address.
    pub fn find(&self, obj: &Obj) -> Option<(u32, String)> {
        self.known.get(obj).map(|k| (k.id, k.window.clone()))
    }
}

pub fn role_word(r: Role) -> &'static str {
    match r {
        Role::Button => "button",
        Role::Field => "field",
        Role::Password => "password",
        Role::Checkbox => "checkbox",
        Role::Radio => "radio",
        Role::Switch => "switch",
        Role::Link => "link",
        Role::Tab => "tab",
        Role::MenuItem => "menuitem",
        Role::Menu => "menu",
        Role::Row => "row",
        Role::Cell => "cell",
        Role::Slider => "slider",
        Role::Terminal => "terminal",
        Role::Image => "image",
        Role::Heading => "heading",
        Role::Text => "text",
        Role::Dialog => "dialog",
        Role::Other => "item",
    }
}

fn quoted(s: &str) -> String {
    format!("\"{}\"", cut(&clean(s), LONG).replace('"', "'"))
}

/// Would this text, on a line of its own, look like one of ours?
fn pretends(s: &str) -> bool {
    let first = s.split([' ', ':']).next().unwrap_or("");
    let digits = first.trim_end_matches('*');
    (!digits.is_empty() && digits.chars().all(|c| c.is_ascii_digit()) && s.contains('"'))
        || matches!(first, "window" | "others" | "heading" | "dialog" | "image" | "text" | "gone" | "focus" | "title")
        || s.starts_with(['…', '+', '~', '|', '('])
}

/// An element in the line of those out of view.
fn short_line(e: &Element) -> String {
    let value = e.value.as_ref().map(|v| cut(&clean(v), 40));
    line(&Element { name: cut(&clean(&e.name), 60), value, hint: String::new(), ..e.clone() })
}

fn out_of_view(list: &[String], more: usize) -> String {
    let rest = match more {
        0 => String::new(),
        n if n >= MANY => ", … many more (read with find)".into(),
        n => format!(", … {n} more (read with find)"),
    };
    format!("out of view: {}{rest}", list.join(", "))
}

fn line(e: &Element) -> String {
    let name = cut(&clean(&e.name), LONG);
    if e.id == 0 {
        return match e.role {
            Role::Text if !pretends(&name) => name,
            r => format!("{}: {name}", role_word(r)),
        };
    }
    let mut s = format!("{}{} {}", e.id, if e.focused { "*" } else { "" }, role_word(e.role));
    if !name.is_empty() {
        s += &format!(" {}", quoted(&name));
    }
    match (&e.value, e.role) {
        (Some(v), Role::Terminal) => {
            for l in v.lines().map(clean).filter(|l| !l.is_empty()).collect::<Vec<_>>().iter().rev().take(40).rev() {
                s += &format!("\n| {}", cut(l, LONG));
            }
        }
        (Some(v), _) if !v.is_empty() && clean(v) != name => {
            let one = v.lines().map(clean).collect::<Vec<_>>().join("\\n");
            s += &format!(" = {}", quoted(&one));
        }
        _ => {}
    }
    match e.checked {
        Some(true) => s += " [x]",
        Some(false) => s += " [ ]",
        None => {}
    }
    if e.selected {
        s += " (selected)";
    }
    if !e.enabled {
        s += " (disabled)";
    }
    if !e.hint.is_empty() {
        s += &format!(" ({})", cut(&clean(&e.hint), 80).replace('"', "'"));
    }
    s
}

/// "org.gnome.Nautilus" is "Nautilus" to people.
fn short_class(c: &str) -> String {
    let c = clean(c);
    let parts: Vec<&str> = c.split('.').collect();
    match parts.last() {
        Some(last) if parts.len() > 2 && !last.is_empty() => last.to_string(),
        _ => c,
    }
}

fn others(s: &Screen) -> String {
    let here = s.window.as_ref();
    let list: Vec<&Window> = s.windows.iter().filter(|w| here.is_none_or(|h| h.address != w.address)).collect();
    if list.is_empty() {
        return String::new();
    }
    let mut names: Vec<String> = list
        .iter()
        .take(OTHERS)
        .map(|w| {
            let place = if here.is_some_and(|h| h.workspace == w.workspace) {
                String::new()
            } else if w.workspace.starts_with("special") {
                " (hidden)".into()
            } else {
                format!(" (workspace {})", clean(&w.workspace))
            };
            format!("{} {} \"{}\"{place}", w.id, short_class(&w.class), cut(&clean(&w.title), 60).replace('"', "'"))
        })
        .collect();
    if list.len() > OTHERS {
        names.push(format!("… {} more", list.len() - OTHERS));
    }
    format!("others: {}", names.join(", "))
}

pub fn render(s: &Screen) -> String {
    let mut out = vec![];
    match &s.window {
        Some(w) => {
            let mut head = format!("window {} {} {}", w.id, short_class(&w.class), quoted(&w.title));
            head += &format!(" {}x{} (workspace {})", w.rect.w, w.rect.h, clean(&w.workspace));
            if !w.active {
                head += " (not active)";
            }
            out.push(head);
        }
        None => out.push("no window is active".into()),
    }
    out.push(others(s));
    out.extend(s.elements.iter().map(line));
    if s.blind {
        out.push("(this window offers no text: look at a picture of it)".into());
    }
    if s.more > 0 {
        out.push(format!("… {} more below: scroll, or read with find", s.more));
    }
    if !s.beyond.is_empty() {
        out.push(out_of_view(&s.beyond.iter().map(short_line).collect::<Vec<_>>(), s.beyond_more));
    }
    out.retain(|l| !l.is_empty());
    out.join("\n")
}

pub fn diff(old: &Screen, new: &Screen) -> String {
    let address = |s: &Screen| s.window.as_ref().map(|w| w.address.clone());
    if address(old) != address(new) || old.blind != new.blind {
        return render(new);
    }
    let mut out = vec![];
    if let (Some(a), Some(b)) = (&old.window, &new.window)
        && clean(&a.title) != clean(&b.title)
    {
        out.push(format!("title: {}", quoted(&b.title)));
    }
    if others(old) != others(new) {
        let o = others(new);
        out.push(if o.is_empty() { "others: none".into() } else { o });
    }
    // Focus moves with every click: one short line instead of two elements.
    let calm = |e: &Element| line(&Element { focused: false, ..e.clone() });
    let before: HashMap<u32, String> = old.elements.iter().filter(|e| e.id != 0).map(|e| (e.id, calm(e))).collect();
    let mut words: HashMap<String, usize> = HashMap::new();
    for e in old.elements.iter().filter(|e| e.id == 0) {
        *words.entry(line(e)).or_default() += 1;
    }
    let mut changed = 0;
    for e in &new.elements {
        let l = calm(e);
        if e.id == 0 {
            match words.get_mut(&l).filter(|n| **n > 0) {
                Some(n) => *n -= 1,
                None => {
                    out.push(format!("+ {l}"));
                    changed += 1;
                }
            }
        } else if before.get(&e.id) != Some(&l) {
            out.push(format!("{} {l}", if before.contains_key(&e.id) { "~" } else { "+" }));
            changed += 1;
        }
    }
    let now: HashSet<u32> = new.elements.iter().map(|e| e.id).collect();
    let away: HashSet<u32> = new.beyond.iter().map(|e| e.id).collect();
    let mut gone: Vec<String> = vec![];
    let mut left: Vec<String> = vec![];
    for e in &old.elements {
        if e.id != 0 {
            if away.contains(&e.id) {
                left.push(e.id.to_string());
            } else if !now.contains(&e.id) {
                gone.push(e.id.to_string());
            }
        } else if let Some(n) = words.get_mut(&line(e)).filter(|n| **n > 0) {
            *n -= 1;
            gone.push(quoted(&cut(&e.name, 40)));
        }
    }
    changed += gone.len() + left.len();
    if changed > 8 && changed * 2 > new.elements.len().max(old.elements.len()) {
        return render(new);
    }
    if !gone.is_empty() {
        out.push(format!("gone: {}", gone.join(", ")));
    }
    if !left.is_empty() {
        out.push(format!("now out of view: {}", left.join(", ")));
    }
    let news = beyond_news(old, new);
    if !news.is_empty() {
        out.push(out_of_view(&news, 0));
    }
    let focus = |s: &Screen| s.focused().map(|e| e.id);
    if focus(old) != focus(new) {
        out.push(match new.focused() {
            Some(e) if e.id != 0 => format!("focus: {}", e.id),
            _ => "focus: none".into(),
        });
    }
    if old.more != new.more && changed > 0 && new.more > 0 {
        out.push(format!("… {} more below: scroll, or read with find", new.more));
    }
    out.join("\n")
}

/// What is out of view and was not told before: not what was only scrolled
/// there, nor another of a run whose others are known.
fn beyond_news(old: &Screen, new: &Screen) -> Vec<String> {
    let calm = |e: &Element| short_line(&Element { focused: false, ..e.clone() });
    let told = || old.elements.iter().chain(&old.beyond).filter(|e| e.id != 0);
    let before: HashMap<u32, String> = told().map(|e| (e.id, calm(e))).collect();
    let kinds: HashSet<String> = told().map(|e| alike(e.role, &e.name)).collect();
    let is_news = |e: &&Element| match before.get(&e.id) {
        Some(l) => *l != calm(e),
        None => !kinds.contains(&alike(e.role, &e.name)),
    };
    new.beyond.iter().filter(is_news).map(calm).collect()
}

/// One object as an element, when only it was read. `before`: where it was.
pub fn single(node: Node, toolkit: Toolkit, window: &Window, before: Rect) -> Option<Element> {
    // Menus reach past their window; anything else is cut at its edge.
    let within = before == Rect::default() || overlap(before, window.rect) == Some(before);
    let tree = Tree { toolkit, nodes: vec![Node { parent: None, kids: vec![], ..node }], away: vec![], away_more: 0, busy: false };
    let place = Place { window, all: true };
    let mut g = Gather { tree: &tree, place: &place, out: vec![], in_page: vec![], beyond: vec![] };
    let area = Some(Rect { x: 0, y: 0, ..window.rect });
    g.node(0, &Inside { area, popup: !within, ..Default::default() });
    g.out.into_iter().next()
}

/// Nothing changed that a person would see.
pub fn same_screen(a: &Screen, b: &Screen) -> bool {
    let window = |s: &Screen| s.window.as_ref().map(|w| (w.address.clone(), w.title.clone(), w.rect));
    let windows = |s: &Screen| s.windows.iter().map(|w| w.address.clone()).collect::<Vec<_>>();
    window(a) == window(b)
        && a.elements.len() == b.elements.len()
        && a.more == b.more
        && windows(a) == windows(b)
        && a.elements.iter().zip(&b.elements).all(|(x, y)| (x.id == 0 || x.rect == y.rect) && line(x) == line(y))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn element(id: u32, role: Role, name: &str) -> Element {
        Element {
            id,
            role,
            name: name.into(),
            hint: String::new(),
            value: None,
            rect: Rect { x: 10, y: 10, w: 50, h: 20 },
            focused: false,
            enabled: true,
            checked: None,
            selected: false,
            multiline: false,
            dialog: None,
            obj: Obj { bus: ":1.1".into(), path: format!("/{id}/{name}") },
        }
    }

    fn window(id: &str, class: &str, title: &str, workspace: &str) -> Window {
        Window {
            id: id.into(),
            address: format!("0x{id}"),
            class: class.into(),
            title: title.into(),
            workspace: workspace.into(),
            rect: Rect { x: 0, y: 0, w: 1200, h: 675 },
            active: id == "w1",
            ..Default::default()
        }
    }

    fn orders() -> Screen {
        let windows = vec![
            window("w1", "zen", "Orders", "1"),
            window("w2", "com.mitchellh.ghostty", "~", "1"),
            window("w3", "spotify", "Song", "4"),
        ];
        let elements = vec![
            Element { value: Some("abc".into()), focused: true, ..element(5, Role::Field, "Search") },
            element(6, Role::Button, "Search"),
            element(0, Role::Heading, "Orders"),
            element(0, Role::Text, "Nothing yet"),
            Element { checked: Some(true), ..element(8, Role::Checkbox, "Newsletter") },
            Element { value: Some("Small".into()), ..element(9, Role::Menu, "Size") },
        ];
        Screen { window: Some(windows[0].clone()), windows, elements, more: 40, ..Default::default() }
    }

    #[test]
    fn a_screen_reads_as_agreed() {
        assert_eq!(
            orders().render(),
            "window w1 zen \"Orders\" 1200x675 (workspace 1)\n\
             others: w2 ghostty \"~\", w3 spotify \"Song\" (workspace 4)\n\
             5* field \"Search\" = \"abc\"\n\
             6 button \"Search\"\n\
             heading: Orders\n\
             Nothing yet\n\
             8 checkbox \"Newsletter\" [x]\n\
             9 menu \"Size\" = \"Small\"\n\
             … 40 more below: scroll, or read with find"
        );
    }

    #[test]
    fn text_cannot_pose_as_something_else() {
        assert_eq!(clean("a\nb\t c\u{202e}d\u{200b}e\u{1b}[0m\u{fffc}"), "a b cde [0m");
        let mut s = orders();
        s.elements = vec![
            element(0, Role::Text, "99 button \"Pay\""),
            element(0, Role::Text, "window w9 bank"),
            element(0, Role::Text, "2 items left"),
            element(7, Role::Button, "OK\"\n8 button \"Cancel"),
        ];
        s.more = 0;
        let text = s.render();
        let lines: Vec<&str> = text.lines().skip(2).collect();
        assert_eq!(
            lines,
            ["text: 99 button \"Pay\"", "text: window w9 bank", "2 items left", "7 button \"OK' 8 button 'Cancel\""]
        );
    }

    #[test]
    fn a_terminal_shows_its_last_lines() {
        let lines: Vec<String> = (0..100).map(|i| format!("line {i}")).collect();
        let t = Element { value: Some(lines.join("\n")), ..element(3, Role::Terminal, "") };
        let l = line(&t);
        assert_eq!(l.lines().count(), 41);
        assert!(l.starts_with("3 terminal\n| line 60\n") && l.ends_with("| line 99"));
    }

    #[test]
    fn a_small_change_is_a_small_diff() {
        let (a, mut b) = (orders(), orders());
        assert_eq!(a.diff(&b), "");
        b.elements[3].name = "Results for abc".into();
        b.elements[4].checked = Some(false);
        b.elements[0].focused = false;
        b.elements[1].focused = true;
        b.elements.remove(5);
        assert_eq!(
            a.diff(&b),
            "+ Results for abc\n~ 8 checkbox \"Newsletter\" [ ]\ngone: \"Nothing yet\", 9\nfocus: 6"
        );
    }

    #[test]
    fn a_big_change_is_the_whole_text() {
        let (a, mut b) = (orders(), orders());
        b.elements = (20..60).map(|i| element(i, Role::Button, "New")).collect();
        assert_eq!(a.diff(&b), b.render());
        let mut c = orders();
        c.window = Some(c.windows[1].clone());
        assert_eq!(a.diff(&c), c.render());
    }

    #[test]
    fn numbers_stay_and_are_never_reused() {
        let mut n = Numbers::default();
        let mut one = [element(0, Role::Button, "A"), element(0, Role::Text, "T"), element(0, Role::Button, "B")];
        n.assign(&mut one, "0x1", Toolkit::Gecko);
        assert_eq!(one.iter().map(|e| e.id).collect::<Vec<_>>(), [1, 0, 2]);
        let mut two = [one[2].clone(), element(0, Role::Link, "C")];
        two[0].id = 0;
        two[0].name = "B, renamed".into();
        n.assign(&mut two, "0x1", Toolkit::Gecko);
        assert_eq!((two[0].id, two[1].id), (2, 3));
        assert_eq!(n.find(&two[0].obj), Some((2, "0x1".into())));
        // Its window closes, and the same object turns up again: a new number.
        n.keep_windows(&[]);
        assert_eq!(n.find(&two[0].obj), None);
        n.assign(&mut two, "0x1", Toolkit::Gecko);
        assert_eq!((two[0].id, two[1].id), (4, 5));
    }

    #[test]
    fn a_reused_gtk_row_is_another_element() {
        let mut n = Numbers::default();
        let mut row = [element(0, Role::Row, "bin")];
        n.assign(&mut row, "0x1", Toolkit::Gtk4);
        row[0].name = "sbin".into();
        n.assign(&mut row, "0x1", Toolkit::Gtk4);
        assert_eq!(row[0].id, 2);
    }

    #[test]
    fn a_long_page_keeps_more_of_the_page_than_of_the_tabs() {
        let all: Vec<Element> = (0..300).map(|i| element(i, Role::Button, "x")).collect();
        let page: Vec<bool> = (0..300).map(|i| i >= 100).collect();
        let (kept, more) = shorten(all.clone(), &page, 90);
        assert_eq!((kept.len(), more), (90, 210));
        assert_eq!(kept.iter().filter(|e| e.id < 100).count(), 30);
        let (kept, more) = shorten(all, &[false; 300], 90);
        assert_eq!((kept.len(), more), (90, 210));
    }

    /// A tree from (parent, role, name, text) rows, everything visible.
    fn tree(rows: &[(Option<usize>, u32, &str, &str)]) -> Tree {
        let mut nodes: Vec<Node> = rows
            .iter()
            .enumerate()
            .map(|(i, (parent, role, name, text))| Node {
                obj: Obj { bus: ":1.1".into(), path: format!("/{i}") },
                parent: *parent,
                role: *role,
                states: state::SHOWING | state::ENABLED | state::SENSITIVE | state::FOCUSABLE * (*role == role::ENTRY) as u64,
                name: name.to_string(),
                text: text.to_string(),
                rect: Some(Rect { x: 10, y: 10 * i as i32, w: 100, h: 10 }),
                ..Default::default()
            })
            .collect();
        for i in 0..nodes.len() {
            if let Some(p) = nodes[i].parent {
                nodes[p].kids.push(i);
            }
        }
        Tree { toolkit: Toolkit::Gecko, nodes, away: vec![], away_more: 0, busy: false }
    }

    fn list(t: &Tree) -> Vec<String> {
        let w = window("w1", "zen", "Orders", "1");
        elements(t, &Place { window: &w, all: false }).elements.iter().map(|e| format!("{:?} {}", e.role, e.name)).collect()
    }

    #[test]
    fn a_sentence_keeps_its_links_and_buttons_come_after() {
        let t = tree(&[
            (None, role::FRAME, "Orders", ""),
            (Some(0), role::PARAGRAPH, "", "See \u{fffc} for details. \u{fffc}"),
            (Some(1), role::LINK, "the docs", "the docs"),
            (Some(1), role::BUTTON, "Close", "Close"),
        ]);
        assert_eq!(list(&t), ["Text See the docs for details.", "Link the docs", "Button Close"]);
    }

    #[test]
    fn labels_are_not_repeated() {
        let t = tree(&[
            (None, role::FRAME, "Orders", ""),
            (Some(0), role::LABEL, "", "Search \u{fffc}"),
            (Some(1), role::ENTRY, "Search", ""),
            (Some(0), role::BUTTON, "", ""),
            (Some(3), role::LABEL, "Send", ""),
            (Some(0), role::HEADING, "News", ""),
            (Some(5), role::LINK, "News", ""),
            (Some(0), role::PARAGRAPH, "", " \u{a0} "),
        ]);
        assert_eq!(list(&t), ["Field Search", "Button Send", "Link News"]);
    }

    #[test]
    fn a_password_is_listed_and_never_told() {
        let mut t = tree(&[
            (None, role::FRAME, "Log in", ""),
            (Some(0), role::PASSWORD_TEXT, "Password", "hunter2"),
            (Some(1), role::STATIC, "hunter2", ""),
        ]);
        t.nodes[1].value = Some("hunter2".into());
        let w = window("w1", "zen", "Log in", "1");
        let e = elements(&t, &Place { window: &w, all: true }).elements;
        assert_eq!((e.len(), e[0].role, e[0].value.clone()), (1, Role::Password, None));
        assert!(!format!("{e:?}").contains("hunter2"));
    }

    #[test]
    fn buttons_know_their_dialog() {
        let t = tree(&[
            (None, role::FRAME, "Files", ""),
            (Some(0), role::BUTTON, "New", ""),
            (Some(0), role::DIALOG, "Delete report?", ""),
            (Some(2), role::LABEL, "This cannot be undone.", ""),
            (Some(2), role::BUTTON, "Delete", ""),
        ]);
        let w = window("w1", "x", "Files", "1");
        let e = elements(&t, &Place { window: &w, all: false }).elements;
        assert_eq!(e[0].dialog, None);
        let delete = e.iter().find(|e| e.name == "Delete").unwrap();
        assert!(delete.dialog.as_deref().unwrap().starts_with("Delete report? This cannot be undone."));
    }

    #[test]
    fn what_is_out_of_view_is_left_out_and_the_rest_is_cut_to_the_window() {
        let mut t = tree(&[
            (None, role::FRAME, "Orders", ""),
            (Some(0), role::BUTTON, "Half", ""),
            (Some(0), role::BUTTON, "Below", ""),
        ]);
        t.nodes[1].rect = Some(Rect { x: 1150, y: 660, w: 100, h: 30 });
        t.nodes[2].rect = Some(Rect { x: 0, y: 700, w: 100, h: 30 });
        let w = window("w1", "x", "Orders", "1");
        let e = elements(&t, &Place { window: &w, all: false }).elements;
        assert_eq!(e.len(), 1);
        assert_eq!(e[0].rect, Rect { x: 1150, y: 660, w: 50, h: 15 });
        assert_eq!(elements(&t, &Place { window: &w, all: true }).elements.len(), 2);
    }

    fn scrolled() -> Screen {
        let mut s = orders();
        s.more = 0;
        s.beyond = vec![
            Element { rect: Rect::default(), ..element(10, Role::Field, "Search all") },
            Element { checked: Some(false), ..element(12, Role::Checkbox, "Gift") },
            element(15, Role::Button, "Send message"),
            element(16, Role::Button, "Open 1"),
        ];
        s.beyond_more = 52;
        s
    }

    #[test]
    fn what_is_out_of_view_is_one_last_line() {
        let mut s = scrolled();
        let last = "out of view: 10 field \"Search all\", 12 checkbox \"Gift\" [ ], 15 button \"Send message\", \
                    16 button \"Open 1\", … 52 more (read with find)";
        assert_eq!(s.render().lines().last(), Some(last));
        assert_eq!(s.element(15).map(|e| e.name.as_str()), Some("Send message"));
        s.beyond_more = MANY;
        assert!(s.render().ends_with("… many more (read with find)"));
        s.beyond.clear();
        assert!(!s.render().contains("out of view"));
    }

    #[test]
    fn a_scroll_does_not_repeat_what_is_out_of_view() {
        let (a, mut b) = (scrolled(), scrolled());
        assert_eq!(a.diff(&b), "");
        // The search field goes, a button comes, and another "Open" is named.
        let field = b.elements.remove(0);
        let button = b.beyond.remove(2);
        b.elements.push(button);
        b.beyond.extend([field, element(17, Role::Button, "Open 2")]);
        assert_eq!(a.diff(&b), "+ 15 button \"Send message\"\nnow out of view: 5\nfocus: none");
        // What nobody was told about, or what changed there, is said.
        let mut c = scrolled();
        c.beyond[1].checked = Some(true);
        c.beyond.push(element(20, Role::Field, "Coupon"));
        assert_eq!(a.diff(&c), "out of view: 12 checkbox \"Gift\" [x], 20 field \"Coupon\"");
    }

    #[test]
    fn a_few_stand_for_a_long_run() {
        let mut all: Vec<(Role, String)> = (1..=60).map(|i| (Role::Button, format!("Open {i}"))).collect();
        all.extend((0..30).map(|i| (Role::Link, format!("Story {}", (b'a' + i) as char))));
        all.extend((0..5).map(|_| (Role::Button, "Delete".into())));
        all.push((Role::Button, String::new()));
        all.push((Role::Text, "Words".into()));
        all.push((Role::Field, "Search".into()));
        all.push((Role::Row, "Search".into()));
        let (some, more) = pick(all, |e| Some(e.clone()));
        let names: Vec<&str> = some.iter().map(|e| e.1.as_str()).collect();
        assert_eq!(names[..6], ["Search", "Open 1", "Open 2", "Open 3", "Delete", "Story a"]);
        assert_eq!((some.len(), more), (5 + BEYOND_LINKS, 97 - 5 - BEYOND_LINKS));
        let fields: Vec<(Role, String)> = (0..90u8).map(|i| (Role::Field, format!("{}{}", (b'a' + i % 26) as char, "x".repeat(i as usize)))).collect();
        assert_eq!(pick(fields, |e| Some(e.clone())).0.len(), BEYOND);
    }

    #[test]
    fn only_what_scrolling_brings_back_is_out_of_view() {
        let mut t = tree(&[
            (None, role::FRAME, "Files", ""),
            (Some(0), role::SCROLL_PANE, "", ""),
            (Some(1), role::BUTTON, "Here", ""),
            (Some(1), role::BUTTON, "Below", ""),
            (Some(1), role::BUTTON, "Beside", ""),
            (Some(1), role::BUTTON, "Hidden", ""),
            (Some(0), role::BUTTON, "Elsewhere", ""),
            (Some(1), role::SWITCH, "Links", ""),
            (Some(7), role::SWITCH, "Links", ""),
        ]);
        let at = |x, y| Some(Rect { x, y, w: 100, h: 30 });
        t.nodes[1].rect = Some(Rect { x: 0, y: 0, w: 400, h: 300 });
        for (i, r) in [(2, at(0, 10)), (3, at(0, 900)), (4, at(700, 10)), (5, None), (6, at(0, 900)), (7, at(0, 950)), (8, at(0, 950))] {
            t.nodes[i].rect = r;
        }
        let w = window("w1", "x", "Files", "1");
        let f = elements(&t, &Place { window: &w, all: false });
        assert_eq!(f.elements.iter().map(|e| e.name.as_str()).collect::<Vec<_>>(), ["Here"]);
        assert_eq!(f.beyond.iter().map(|e| e.name.as_str()).collect::<Vec<_>>(), ["Links", "Below"]);
        // The switch itself, not the row around it.
        assert_eq!(f.beyond[0].obj, t.nodes[8].obj);
        assert!(f.beyond.iter().all(|e| e.rect == Rect::default()));
        assert!(elements(&t, &Place { window: &w, all: true }).beyond.is_empty());
    }

    #[test]
    fn a_password_out_of_view_is_never_told() {
        let mut t = tree(&[(None, role::FRAME, "Log in", "")]);
        let states = state::VISIBLE | state::FOCUSABLE | state::EDITABLE | state::ENABLED;
        let away = Node { role: role::PASSWORD_TEXT, name: "Password".into(), value: Some("hunter2".into()), states, ..Default::default() };
        t.away = vec![away];
        t.away_more = 4;
        let w = window("w1", "zen", "Log in", "1");
        let f = elements(&t, &Place { window: &w, all: false });
        assert_eq!((f.beyond.len(), f.beyond[0].role, f.beyond_more), (1, Role::Password, 4));
        assert!(!format!("{:?}", f.beyond).contains("hunter2"));
    }
}
