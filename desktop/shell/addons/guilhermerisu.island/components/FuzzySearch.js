// Typo-tolerant matching for the island's menu and app launcher. Used for what
// the exact search misses: swapped, wrong, missing or extra letters ("zapfsat"
// for ZapFast), abbreviations ("frfx" for Firefox), and a name holding the typed
// letters in any order ("pza" for ZapFast).
// A score of -1 is no match; otherwise lower is better.

var MIN_TERM = 3

// "ZapFast Web-App" -> ["zap", "fast", "web", "app", "zapfast"]: the parts of
// a name and each part as it was written, so either can be typed.
function words(text) {
  var chunks = String(text || "").split(/[^A-Za-z0-9]+/)
  var parts = []
  var whole = []
  for (var i = 0; i < chunks.length; i++) {
    if (!chunks[i]) continue
    var split = chunks[i].replace(/([a-z0-9])([A-Z])/g, "$1 $2").toLowerCase().split(" ")
    parts = parts.concat(split)
    if (split.length > 1) whole.push(chunks[i].toLowerCase())
  }
  return parts.concat(whole)
}

// How many mistakes a term of this length may hold.
function allowedEdits(length) {
  if (length < MIN_TERM) return 0
  return length < 7 ? 1 : 2
}

// Whether the term's letters appear in this order in the word.
function inOrder(term, word) {
  var at = -1
  for (var i = 0; i < term.length; i++) if ((at = word.indexOf(term.charAt(i), at + 1)) < 0) return false
  return true
}

// Edits (a swap of neighbours counts as one) turning the term into each start of
// the word, up to the whole of it. Returns [{ edits, swapped, whole }].
function prefixDistances(term, word) {
  var rows = []
  var width = Math.min(word.length, term.length + 2)
  for (var i = 0; i <= term.length; i++) {
    rows.push([{ edits: i, swapped: false }])
    for (var j = 1; j <= width; j++) {
      if (i === 0) { rows[0].push({ edits: j, swapped: false }); continue }
      var same = term.charAt(i - 1) === word.charAt(j - 1)
      var best = { edits: rows[i - 1][j - 1].edits + (same ? 0 : 1), swapped: rows[i - 1][j - 1].swapped }
      if (rows[i - 1][j].edits + 1 < best.edits) best = { edits: rows[i - 1][j].edits + 1, swapped: rows[i - 1][j].swapped }
      if (rows[i][j - 1].edits + 1 < best.edits) best = { edits: rows[i][j - 1].edits + 1, swapped: rows[i][j - 1].swapped }
      if (i > 1 && j > 1 && term.charAt(i - 1) === word.charAt(j - 2) && term.charAt(i - 2) === word.charAt(j - 1)
          && rows[i - 2][j - 2].edits + 1 <= best.edits)
        best = { edits: rows[i - 2][j - 2].edits + 1, swapped: true }
      rows[i].push(best)
    }
  }
  return rows[term.length].slice(1).map(function(cell, at) {
    return { edits: cell.edits, swapped: cell.swapped, whole: at + 1 === word.length }
  })
}

function typoScore(term, list) {
  var allowed = allowedEdits(term.length)
  if (!allowed) return -1
  var best = -1
  for (var i = 0; i < list.length; i++) {
    var word = list[i]
    // A wrong first letter is rarely a typo, unless the first two are swapped.
    if (term.charAt(0) !== word.charAt(0) && !(term.charAt(0) === word.charAt(1) && term.charAt(1) === word.charAt(0))) continue
    // A left-out letter ("thme") is likelier than a wrong one ("time").
    var omitted = inOrder(term, word) ? 5 : 0
    var found = prefixDistances(term, word)
    for (var k = 0; k < found.length; k++) {
      var match = found[k]
      if (match.edits < 1 || match.edits > allowed) continue
      // Three letters are too few to forgive anything but a swap.
      if (term.length === 3 && !match.swapped) continue
      var score = match.edits * 100 + (match.swapped ? 0 : 20) + (match.whole ? 0 : 10) - omitted + Math.min(i, 9)
      if (best < 0 || score < best) best = score
    }
  }
  return best
}

// The term's letters in order, starting a word of the name and not scattered
// across it. Fewer and smaller gaps score better.
function abbreviationScore(term, name) {
  if (term.length < MIN_TERM) return -1
  var list = words(name)
  var text = list.join(" ")
  var best = -1
  for (var start = 0; start < text.length; start++) {
    if (text.charAt(start) !== term.charAt(0) || (start > 0 && text.charAt(start - 1) !== " ")) continue
    var at = start
    var skipped = 0
    var i = 1
    for (; i < term.length; i++) {
      var next = text.indexOf(term.charAt(i), at + 1)
      if (next < 0) break
      // Jumping to the start of a later word costs little: those are initials.
      var gap = next - at - 1
      if (gap > 0) skipped += text.charAt(next - 1) === " " ? 1 : gap
      at = next
    }
    if (i < term.length || skipped > term.length) continue
    var score = 150 + skipped * 10 + start
    if (best < 0 || score < best) best = score
  }
  return best
}

// Whether a word of the name begins at this position: after a space or other
// separator, or at a capital inside it ("ZapFast").
function startsWord(name, at) {
  var text = String(name || "")
  if (at === 0) return true
  if (!/[A-Za-z0-9]/.test(text.charAt(at - 1))) return true
  return /[a-z0-9]/.test(text.charAt(at - 1)) && /[A-Z]/.test(text.charAt(at))
}

// All the term's letters somewhere in the name, in any order, each as often as
// typed. The loosest match, so it ranks last; letters close together and from
// the start of a word score better.
function anyOrderScore(term, name) {
  if (term.length < 2) return -1
  var label = String(name || "").toLowerCase()
  var need = ({})
  for (var i = 0; i < term.length; i++) need[term.charAt(i)] = (need[term.charAt(i)] || 0) + 1
  var best = -1
  for (var start = 0; start < label.length; start++) {
    if (!need[label.charAt(start)]) continue
    var left = ({})
    for (var letter in need) left[letter] = need[letter]
    var missing = term.length
    for (var end = start; end < label.length; end++) {
      if (left[label.charAt(end)] > 0) { left[label.charAt(end)]--; missing-- }
      if (missing) continue
      var score = 800 + Math.min((end - start + 1 - term.length) * 10, 190) + (startsWord(name, start) ? 0 : 5)
      if (best < 0 || score < best) best = score
      break
    }
  }
  return best
}

function termScore(term, name, extras) {
  var nameWords = words(name)
  if (String(name || "").toLowerCase().indexOf(term) >= 0) return 0
  var typo = typoScore(term, nameWords)
  var short = abbreviationScore(term, name)
  var best = typo < 0 ? short : (short < 0 ? typo : Math.min(typo, short))
  if (best >= 0) return best

  // Keywords and aliases rank below any match on the name.
  var extraWords = []
  for (var i = 0; i < (extras || []).length; i++) extraWords = extraWords.concat(words(extras[i]))
  if (extraWords.indexOf(term) >= 0) return 500
  var other = typoScore(term, extraWords)
  return other < 0 ? anyOrderScore(term, name) : 500 + other
}

// Every term of the query has to match the name or one of the extras.
function score(query, name, extras) {
  var terms = String(query || "").toLowerCase().trim().split(/\s+/)
  var total = 0
  var long = false  // one letter on its own says too little
  for (var i = 0; i < terms.length; i++) {
    if (!terms[i]) continue
    if (terms[i].length >= 2) long = true
    var one = termScore(terms[i], name, extras)
    if (one < 0) return -1
    total += one
  }
  return long ? total : -1
}

// Whether this is a match worth stopping at: every term of the query is in the
// name, or starts a word of a keyword. Not buried inside one, as "thme" is in
// "arithmetic".
function strong(query, name, extras) {
  var terms = String(query || "").toLowerCase().trim().split(/\s+/)
  var label = String(name || "").toLowerCase()
  var list = words(name)
  for (var i = 0; i < (extras || []).length; i++) list = list.concat(words(extras[i]))
  return terms.every(function(term) {
    return label.indexOf(term) >= 0 || list.some(function(word) { return word.indexOf(term) === 0 })
  })
}

// The best `limit` items for the query, closest first.
function rank(items, query, name, extras, limit) {
  var found = []
  for (var i = 0; i < items.length; i++) {
    var label = name(items[i])
    var value = score(query, label, extras(items[i]))
    if (value >= 0) found.push({ item: items[i], score: value, length: String(label).length, order: i })
  }
  found.sort(function(a, b) { return a.score - b.score || a.length - b.length || a.order - b.order })
  return found.slice(0, limit)
}

// The exact search's results, with close matches among the rest (`misses`)
// when none of them is a strong one. Close matches on a name go above the weak
// exact results (found in a description); keyword and any-order ones below.
//   strong(result)   whether it matched on its name or keywords
//   name(miss), extras(miss), result(miss)
function fill(exact, misses, query, how) {
  for (var i = 0; i < exact.length; i++) if (how.strong(exact[i])) return exact
  var above = []
  var below = []
  rank(misses, query, how.name, how.extras, 20).forEach(function(f) {
    (f.score < 500 ? above : below).push(how.result(f.item))
  })
  return above.concat(exact, below)
}
