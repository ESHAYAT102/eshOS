.pragma library

// Pure helpers for the island's activity views (see TerminalAddon), kept apart
// so tests/notch-ui.test.cjs can run them.

// The items matching `query`, best first, at most `limit` of them. `lower` is
// `items` lowercased once, so typing stays quick over a long package list.
// Every word of the query must appear: as the whole name, at its start, at the
// start of a part ("pdf" in "poppler-pdf"), inside it, or failing all of that
// as letters in order ("ffx" for "firefox").
function filterItems(items, lower, query, limit) {
  var words = String(query || "").toLowerCase().split(/\s+/).filter(function(w) { return w })
  var i
  if (!words.length) return { items: items.slice(0, limit), total: items.length }
  var found = []
  for (i = 0; i < lower.length; i++) {
    var score = 0
    for (var w = 0; w < words.length; w++) {
      var s = scoreWord(lower[i], words[w])
      if (s < 0) { score = -1; break }
      score += s
    }
    if (score >= 0) found.push({ i: i, score: score, length: lower[i].length })
  }
  found.sort(function(a, b) { return a.score - b.score || a.length - b.length || a.i - b.i })
  return { items: found.slice(0, limit).map(function(f) { return items[f.i] }), total: found.length }
}

function scoreWord(text, word) {
  var at = text.indexOf(word)
  if (at === 0) return text.length === word.length ? 0 : 1
  if (at > 0) {
    while (at >= 0) {
      if ("-_. /".indexOf(text.charAt(at - 1)) !== -1) return 2
      at = text.indexOf(word, at + 1)
    }
    return 3
  }
  if (word.length < 2) return -1
  var from = 0
  for (var c = 0; c < word.length; c++) {
    from = text.indexOf(word.charAt(c), from) + 1
    if (from === 0) return -1
  }
  return 8
}

// pacman's "Key   : value" listing (also yay's) as [{ key, value }], lines
// that continue a value joined to it. Null when the text isn't such a listing.
function parseInfo(text) {
  var lines = String(text || "").split("\n"), fields = []
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    var match = /^([A-Za-z][A-Za-z0-9 \-]*?)\s*:(?:\s(.*))?$/.exec(line)
    if (match) fields.push({ key: match[1], value: (match[2] || "").trim() })
    else if (/^\s+\S/.test(line) && fields.length) fields[fields.length - 1].value += "\n" + line.trim()
    else if (line.trim() === "" && fields.length) break
  }
  return fields.length >= 3 ? fields : null
}

function field(fields, key) {
  for (var i = 0; i < (fields || []).length; i++)
    if (fields[i].key === key) return fields[i].value === "None" ? "" : fields[i].value
  return ""
}

// Terminal output as plain lines: escape codes gone, and a line rewritten in
// place (a progress bar) showing only its last state.
function cleanLog(text) {
  var plain = String(text || "")
    .replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)/g, "")
    .replace(/\x1b\[[0-9;?]*[ -\/]*[@-~]/g, "")
    .replace(/\x1b[()][A-Za-z0-9]/g, "")
    .replace(/\x1b[=>78DEHM]/g, "")
    .replace(/\r\n/g, "\n")
  var out = [], lines = plain.split("\n")
  for (var i = 0; i < lines.length; i++) {
    var parts = lines[i].split("\r"), line = ""
    for (var p = parts.length - 1; p >= 0; p--) if (parts[p].trim() !== "") { line = parts[p]; break }
    line = line.replace(/[\x00-\x08\x0b-\x1f\x7f]/g, "").replace(/\s+$/, "")
    // script(1), which records the output, signs the file at both ends.
    if (line !== "" && !/^Script (started|done) on /.test(line)) out.push(line)
  }
  return out
}

// What the output says is happening, in plain words: { step, progress } with
// progress from 0 to 1, or -1 when nothing counts. The screen never shows a
// line of output as it stands: lines nothing here knows are passed over, and
// step is "" when none is known.
function progressOf(lines) {
  for (var i = lines.length - 1; i >= 0; i--) {
    var now = describe(lines[i].trim())
    if (!now) continue
    if (now.of !== undefined) now.step = now.of + " " + subject(lines, i)
    if (now.step === "Downloading updates") now.progress = totalOf(lines, i)
    return { step: now.step, progress: now.progress }
  }
  return { step: "", progress: -1 }
}

// One line as { step, progress }, or { of, progress } when the step is about
// the package being built, or null.
function describe(line) {
  var match
  // eshOS's and the update scripts' section headings.
  if ((match = /^=== (.+?) ===$/.exec(line))) return { step: heading(match[1]), progress: -1 }

  // pacman's numbered steps: packages, then the hooks around them.
  var counted = /^\(\s*(\d+)\/(\d+)\)\s+(.*)$/.exec(line)
  if (counted) {
    var percent = /(\d{1,3})%$/.exec(line)
    var part = percent ? Math.min(100, Number(percent[1])) / 100 : 1
    var progress = Number(counted[2]) > 0 ? Math.min(1, (Number(counted[1]) - 1 + part) / Number(counted[2])) : -1
    var action = /^(upgrading|installing|reinstalling|downgrading|removing) (\S+)/.exec(counted[3])
    if (action) {
      var verb = { upgrading: "Updating", installing: "Installing", reinstalling: "Reinstalling",
        downgrading: "Downgrading", removing: "Removing" }[action[1]]
      return { step: verb + " " + action[2].replace(/\.+$/, ""), progress: progress }
    }
    if (/^(checking|loading) /.test(counted[3])) return { step: "Preparing", progress: progress }
    return { step: "Finishing up", progress: progress }
  }

  var text = line.replace(/^(::|==>|->)\s*/, "")
  if (/^Running post-transaction hooks/.test(text)) return { step: "Finishing up", progress: -1 }
  if (/^(Synchronizing package databases|Looking for updates|Searching AUR|Searching databases)/.test(text)
      || /^(core|extra|multilib)( is up to date|\s+[\d.]+\s+[KMG]?i?B\s)/.test(text))
    return { step: "Checking for updates", progress: -1 }
  if (/^(Starting full system upgrade|resolving dependencies|looking for conflicting|checking (keyring|package|available|for file)|loading package files|Running pre-transaction hooks|Proceed with)/.test(text))
    return { step: "Preparing", progress: -1 }
  if (/^(Retrieving packages|Total \(\s*\d+\/\d+\))/.test(text) || /\s[KMG]?i?B\/s\s+(\d\d|--):(\d\d|--)\s/.test(line))
    return { step: "Downloading updates", progress: -1 }
  if (/^(there is nothing to do|Nothing to (update|do))/i.test(text)) return { step: "Everything is up to date", progress: -1 }

  // Building a package, and curl's table of numbers while it downloads.
  var curl = /^(\d{1,3})\s+[\d.]+[kKMGT]?\s+\d{1,3}\s+[\d.]+[kKMGT]?\s/.exec(line)
  if (curl) return { of: "Downloading", progress: Math.min(100, Number(curl[1])) / 100 }
  if (/^(Retrieving sources|Downloading \S+\.\.\.)/.test(text)) return { of: "Downloading", progress: -1 }
  if (/^(Validating|Verifying) /.test(text)) return { of: "Checking", progress: -1 }
  if (/^(Making package:|Extracting sources|Starting (prepare|build|pkgver|check|package)|Entering fakeroot|Tidying install|Creating package|Finished making)/.test(text))
    return { of: "Building", progress: -1 }
  return null
}

// The package being built at line `at`, by its everyday name.
function subject(lines, at) {
  for (var i = at; i >= 0; i--) {
    var match = /Making package: (\S+)/.exec(lines[i])
    if (match) return match[1].replace(/-(bin|git)$/, "")
  }
  return "files"
}

// How much of all the downloads has arrived, from pacman's "Total" line.
function totalOf(lines, at) {
  for (var i = at; i >= 0 && i > at - 40; i--) {
    var match = /^\s*Total \(\s*\d+\/\d+\).*?(\d{1,3})%$/.exec(lines[i])
    if (match) return Math.min(100, Number(match[1])) / 100
  }
  return -1
}

function heading(text) {
  if (/pacman|system/i.test(text)) return "Updating the system"
  if (/aur|yay/i.test(text)) return "Updating AUR packages"
  if (/flatpak/i.test(text)) return "Updating Flatpaks"
  if (/hook/i.test(text)) return "Finishing up"
  if (/snapshot/i.test(text)) return "Taking a snapshot"
  return "Updating " + text.replace(/\s*\(.*\)\s*$/, "")
}

// Whether a program seems to be waiting for something only the terminal can
// answer.
function looksLikeQuestion(lines) {
  var last = lines.length ? lines[lines.length - 1].trim() : ""
  return /\[[YyNn]\/[YyNn]\]\s*$|\?\s*$|(password|passphrase)[^:]*:\s*$|\(yes\/no[^)]*\)\??\s*$/i.test(last)
    || /^==>\s*$/.test(last)
}

// fzf's preview placeholders: {} the whole line, {1} its first field, {q} the
// query, each quoted for the shell.
function previewCommand(template, line, query, delimiter) {
  function quote(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'" }
  var fields = delimiter ? String(line).split(delimiter) : String(line).trim().split(/\s+/)
  return String(template).replace(/\{(\d*|q)\}/g, function(all, what) {
    if (what === "q") return quote(query)
    if (what === "") return quote(line)
    return quote(fields[Number(what) - 1] || "")
  })
}
