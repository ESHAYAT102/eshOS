import QtQuick
import Quickshell
import Quickshell.Io
import "../../components"
// eshOS's own emoji data and keyword search, so results match its picker.
import "file:///usr/share/eshos/shell/plugins/emojis/EmojiSearch.js" as EmojiSearch

// Emoji picker: the shared list view as a grid of emoji. Type to search by
// name or keyword, arrows to move, Enter or a click to insert the emoji into
// the app you were using (it's also left out of your clipboard, as eshOS's
// picker does).
ListPicker {
  id: emojis
  placeholder: "Search emoji"
  emptyText: "No emoji match"
  columns: 10
  rowHeight: 54
  visibleRows: 6
  items: EmojiSearch.filterEmojis(all, query, 1000)
  onChosen: function(entry) { insert(entry.e) }

  readonly property string eshosPath: Quickshell.env("ESHOS_PATH") || "/usr/share/eshos"
  property var all: []
  FileView {
    id: emojiFile
    path: emojis.eshosPath + "/shell/plugins/emojis/emojis.json"
    printErrors: false
    onLoaded: emojis.all = EmojiSearch.parseEmojis((typeof emojiFile.text === "function" ? emojiFile.text() : emojiFile.__text))
  }

  row: Component {
    Item {
      id: cell
      property var entry: ({})
      property bool selected: false
      // The iOS font is a 160px bitmap strike; Qt scales it down without
      // filtering and it looks chopped. Draw it large and shrink the layer
      // with mipmaps instead.
      Text {
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: 0.25
        anchors.verticalCenterOffset: 0.25
        text: String(cell.entry.e || "")
        font.family: "Apple MFFM Color Emoji"
        font.pixelSize: 64
        renderType: Text.QtRendering
        scale: emojis.host.theme.px(36) / 64
        transformOrigin: Item.Center
        layer.enabled: true
        layer.smooth: true
        layer.mipmap: false
      }
    }
  }

  // Close first so the keyboard goes back to the previous app, then paste the
  // emoji there: copy it, send Shift+Insert, and drop the clipboard offer
  // again (the same steps as eshOS's eshos-menu-emoji-insert).
  Process { id: inserter }
  function insert(emoji) {
    if (!emoji) return
    host.view = "rest"
    inserter.command = ["bash", "-c",
      'printf "%s" "$1" | wl-copy --primary --type text/plain --sensitive; ' +
      'printf "%s" "$1" | wl-copy --type text/plain --sensitive --foreground & copy=$!; ' +
      'sleep 0.25; ' +
      // zenTyping: Zen and Firefox ignore the Shift+Insert paste, so type the emoji into them.
      'case "$(hyprctl activewindow -j 2>/dev/null | jq -r .class)" in zen*|firefox*|Zen*|Firefox*) wtype -- "$1" 2>/dev/null;; *) wtype -M shift -k Insert -m shift 2>/dev/null;; esac; ' +
      'sleep 0.2; kill "$copy" 2>/dev/null',
      "--", String(emoji)]
    inserter.startDetached()
  }
}
