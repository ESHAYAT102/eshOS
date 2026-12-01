import QtQuick
import Quickshell.Io
import "file:///usr/share/eshos/shell/plugins/clipboard/ClipboardHistory.js" as ClipboardHistory

// Watches eshOS's clipboard history for something newly copied, for the
// clipboard pill. The entries already there when the island starts aren't
// news. The clipboard view sets `quietUntil` when it pastes, since pasting
// copies the entry again.
Item {
  id: watcher
  required property string home
  required property var settings
  property var last: null
  property double quietUntil: 0
  property string lastKey: ""
  property bool seeded: false
  signal copied()

  FileView {
    id: watchHistoryFile
    path: watcher.home + "/.local/state/eshos/clipboard-history.json"
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: watcher.historyChanged((typeof watchHistoryFile.text === "function" ? watchHistoryFile.text() : watchHistoryFile.__text))
  }
  function isHtml(text) {
    return /^\s*<(img|meta|html|!doctype|body|div|span|p|a|picture|figure|table)\b/i.test(String(text || ""))
  }
  // Keys the Island cleared or deleted, kept out of the history file.
  property var forgotten: ({})
  function forget(keys) {
    for (var i = 0; i < keys.length; i++) forgotten[keys[i]] = true
  }
  function historyChanged(raw) {
    var history = ClipboardHistory.parseHistory(raw)
    // The first entry is the newest copy, so it may stay even if once removed.
    if (history.length) delete forgotten[ClipboardHistory.entryKey(history[0])]
    var kept = history.filter(function(e) { return !forgotten[ClipboardHistory.entryKey(e)] })
    if (kept.length !== history.length) {
      history = kept
      watchHistoryFile.setText(JSON.stringify(kept, null, 2) + "\n")
    }
    var top = history.length ? history[0] : null
    if (top && top.type === "text" && isHtml(top.text) && history.length > 1 && history[1].type === "image")
      top = history[1]
    var key = top ? ClipboardHistory.entryKey(top) : ""
    var fresh = seeded && key !== "" && key !== lastKey
    lastKey = key
    seeded = true
    if (!fresh || !settings.clipboard || Date.now() < quietUntil) return
    last = top
    copied()
  }
}
