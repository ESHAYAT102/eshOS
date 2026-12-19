#!/usr/bin/bash
# eshOS 5.3
# - Clear the clipboard, middle-click selection and history together with Ctrl+Shift+D or the clear button, even when the history is empty.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/shell/plugins/clipboard/Clipboard.qml
put 644 /usr/share/eshos/shell/plugins/clipboard/Clipboard.qml <<'ESHOS_FILE'
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "ClipboardHistory.js" as ClipboardHistory

Item {
  id: root

  property string eshosPath: Quickshell.env("ESHOS_PATH")
  property bool opened: false
  property string filterText: ""
  property int selectedIndex: 0
  property bool cursorActive: false
  property bool clearConfirmOpen: false
  property var history: []
  property bool historyReady: false
  property bool historyLoaded: false
  property var pendingEntries: []

  property string historyPath: Quickshell.env("HOME") + "/.local/state/eshos/clipboard-history.json"
  readonly property string imageDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/eshos/clipboard-images"
  property string captureScript: root.eshosPath + "/shell/plugins/clipboard/capture.sh"
  property string sweepScript: root.eshosPath + "/shell/plugins/clipboard/sweep.sh"
  // Shares the [menu] surface tokens — themes that style the menu also
  // style the clipboard. Selected-row colors composed in the
  // singleton so consumers drop them straight into Rectangle bindings.
  property color background: Commons.Colors.menu.background
  property color foreground: Commons.Colors.menu.text
  property color border: Commons.Colors.menu.border
  property var borderSpec: Border.surfaceSpec("menu", "border", border, Math.max(1, Style.space(2)))
  property color scrim: Commons.Colors.menu.scrim
  property color selectedBackground: Commons.Colors.menu.selectedBackground
  property color selectedText: Commons.Colors.menu.selectedText
  readonly property int cornerRadius: Style.cornerRadius
  property string fontFamily: Style.font.menuFamily
  property int contentMargin: Style.spacing.panelPadding
  property int headerHeight: Math.max(Style.space(34), Style.font.title + Style.spacing.controlPaddingY * 2)
  property int contentSpacing: Style.spacing.md
  property int cardWidth: Math.min(Style.space(875), panel.width - Style.gapsOut * 2)
  property int cardHeight: Math.min(Style.space(600), panel.height - Style.gapsOut * 2)
  property int rowHeight: Math.max(Style.space(50), Style.font.body + Style.font.caption + Style.spacing.rowPaddingX * 2)
  property int historyLimit: 500

  function open(payloadJson) {
    root.opened = true
    root.filterText = ""
    root.selectedIndex = 0
    root.cursorActive = true
    root.disarmPointer()
    root.rebuildDisplay()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() {
    root.cancelClearHistory()
    root.opened = false
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open("{}")
  }

  function normalizeEntry(value) {
    return ClipboardHistory.normalizeEntry(value)
  }

  function entryKey(entry) {
    return ClipboardHistory.entryKey(entry)
  }

  function pruneRemovedImages(previousHistory, nextHistory) {
    var removed = ClipboardHistory.removedImageEntries(previousHistory, nextHistory, root.imageDir)
    if (removed.length === 0) return

    var args = []
    for (var i = 0; i < removed.length; i++)
      args.push(removed[i].path, removed[i].inode)

    // Serialize with capture.sh on the same lock and check the recorded inode
    // so a delayed prune can never unlink a freshly re-captured copy of the
    // same image hash.
    Quickshell.execDetached([
      "bash", "-c",
      "dir=$1; shift\n" +
      "[[ -d $dir ]] || exit 0\n" +
      "(\n" +
      "  flock 9 || exit 0\n" +
      "  while (( $# >= 2 )); do\n" +
      "    path=$1; expected_inode=$2; shift 2\n" +
      "    [[ -f $path && ! -L $path ]] || continue\n" +
      "    if [[ -n $expected_inode && $(stat -c '%i' -- \"$path\" 2>/dev/null) == \"$expected_inode\" ]]; then\n" +
      "      rm -f -- \"$path\"\n" +
      "    fi\n" +
      "  done\n" +
      ") 9>\"$dir/.lock\"\n",
      "eshos-clipboard-prune",
      root.imageDir
    ].concat(args))
  }

  function loadHistory(raw) {
    if (root.historyLoaded) return
    root.historyLoaded = true

    var loaded = ClipboardHistory.parseHistory(raw)
    var pending = root.pendingEntries
    root.pendingEntries = []

    var next = loaded
    for (var i = 0; i < pending.length; i++)
      next = ClipboardHistory.addEntry(next, pending[i], root.historyLimit)

    root.history = next
    if (pending.length > 0) {
      root.pruneRemovedImages(loaded, next)
      root.saveHistory()
    }
    if (root.opened) root.rebuildDisplay()
  }

  function saveHistory() {
    if (!root.historyLoaded) return
    historyFile.setText(JSON.stringify(root.history.slice(0, root.historyLimit), null, 2) + "\n")
  }

  function addClipboardEntry(entry) {
    var normalized = ClipboardHistory.normalizeEntry(entry)
    if (!normalized) return

    if (!root.historyLoaded) {
      root.pendingEntries = root.pendingEntries.concat([normalized])
      return
    }

    var previous = root.history
    var next = ClipboardHistory.addEntry(previous, normalized, root.historyLimit)
    root.history = next
    root.pruneRemovedImages(previous, next)
    root.saveHistory()
    if (root.opened) root.rebuildDisplay()
  }

  function addClipboardJson(line) {
    root.addClipboardEntry(ClipboardHistory.parseEntryJson(line))
  }

  function requestClearHistory() {
    clearConfirm.selectedIndex = 1
    root.clearConfirmOpen = true
  }

  function cancelClearHistory() {
    root.clearConfirmOpen = false
    root.disarmPointer()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function confirmClearHistory() {
    // Publish empty text so paste targets receive a replacement selection.
    Quickshell.execDetached(["wl-copy", "--type", "text/plain", ""])
    Quickshell.execDetached(["wl-copy", "--primary", "--type", "text/plain", ""])
    var previous = root.history
    root.history = ClipboardHistory.clearHistory()
    root.pruneRemovedImages(previous, root.history)
    root.saveHistory()
    root.selectedIndex = 0
    root.cursorActive = false
    root.disarmPointer()
    root.clearConfirmOpen = false
    root.rebuildDisplay()
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function removeDisplayIndex(index) {
    if (index < 0 || index >= displayModel.count) return

    var row = displayModel.get(index)
    var previous = root.history
    root.history = ClipboardHistory.removeEntryAt(previous, row.historyIndex)
    root.pruneRemovedImages(previous, root.history)
    root.saveHistory()

    if (displayModel.count <= 1) {
      root.selectedIndex = 0
      root.cursorActive = false
    } else if (root.selectedIndex >= displayModel.count - 1) {
      root.selectedIndex = displayModel.count - 2
    }

    root.disarmPointer()
    root.rebuildDisplay(true)
  }

  function rebuildDisplay(preserveScroll) {
    var savedY = resultList.contentY
    var rows = ClipboardHistory.displayRows(root.history, root.filterText, 50, Commons.I18n.t, Commons.I18n.tn, Commons.I18n.formatNumber)

    displayModel.clear()
    for (var i = 0; i < rows.length; i++) {
      var row = rows[i]
      displayModel.append({
        entryType: row.entryType,
        fullText: row.fullText,
        previewText: row.previewText,
        previewImage: row.previewImage ? Util.fileUrl(row.previewImage) : "",
        path: row.path,
        mime: row.mime,
        historyIndex: row.index
      })
    }

    if (displayModel.count === 0) selectedIndex = 0
    else if (selectedIndex >= displayModel.count) selectedIndex = displayModel.count - 1
    else if (selectedIndex < 0) selectedIndex = 0

    Qt.callLater(function() {
      if (displayModel.count === 0) return
      if (preserveScroll) Util.clampContentY(resultList, savedY)
      resultList.positionViewAtIndex(root.selectedIndex, ListView.Contain)
    })
  }

  // Preview text is composed imperatively, so rebuild it when the
  // language (and with it the string catalog) changes under an open panel.
  Connections {
    target: Commons.I18n
    function onStringsChanged() { if (root.opened) root.rebuildDisplay() }
  }

  function select(delta) {
    if (displayModel.count === 0) return
    root.disarmPointer()
    if (!cursorActive) {
      cursorActive = true
      selectedIndex = delta < 0 ? displayModel.count - 1 : 0
    } else {
      selectedIndex = (selectedIndex + delta + displayModel.count) % displayModel.count
    }
    resultList.positionViewAtIndex(selectedIndex, ListView.Contain)
  }

  function selectAbsolute(index) {
    if (displayModel.count === 0) return
    root.disarmPointer()
    root.cursorActive = true
    root.selectedIndex = Math.max(0, Math.min(index, displayModel.count - 1))
    resultList.positionViewAtIndex(root.selectedIndex, ListView.Contain)
  }

  function setFilter(nextFilter) {
    root.filterText = nextFilter
    root.selectedIndex = 0
    root.cursorActive = true
    root.disarmPointer()
    root.rebuildDisplay()
  }

  function disarmPointer() {
    pointerGate.reset()
  }

  function selectFromPointer(index, item, mouse) {
    if (!pointerGate.moved(item, mouse)) return
    root.cursorActive = true
    root.selectedIndex = index
  }

  function activateIndex(index) {
    if (index < 0 || index >= displayModel.count) return
    var row = displayModel.get(index)
    root.applySelected(row)
  }

  function copyIndex(index) {
    if (index < 0 || index >= displayModel.count) return
    var row = displayModel.get(index)
    root.copySelected(row)
  }

  function openIndex(index) {
    if (index < 0 || index >= displayModel.count) return
    var row = displayModel.get(index)
    root.openSelected(row)
  }

  function applySelected(row) {
    if (!row) return
    root.opened = false
    if (row.entryType === "image") {
      Quickshell.execDetached([root.eshosPath + "/bin/eshos-clipboard-paste-file", row.mime, row.path])
    } else if (row.fullText) {
      Quickshell.execDetached([root.eshosPath + "/bin/eshos-clipboard-paste-text", "--shift-insert", "--history-index", String(row.historyIndex)])
    }
  }

  function copySelected(row) {
    if (!row) return
    root.opened = false
    if (row.entryType === "image") {
      Quickshell.execDetached([root.eshosPath + "/bin/eshos-clipboard-paste-file", "--copy-only", row.mime, row.path])
    } else if (row.fullText) {
      Quickshell.execDetached([root.eshosPath + "/bin/eshos-clipboard-paste-text", "--copy-only", "--history-index", String(row.historyIndex)])
    }
  }

  function openSelected(row) {
    if (!row) return
    root.opened = false
    Quickshell.execDetached([root.eshosPath + "/bin/eshos-clipboard-open", "--history-index", String(row.historyIndex)])
  }

  Component.onCompleted: initProc.running = true

  ListModel { id: displayModel }

  component PreviewAction: Button {
    foreground: root.foreground
    accent: root.selectedText
    fontFamily: root.fontFamily
    fontSize: Style.font.bodySmall
    iconSize: Style.font.bodySmall
  }

  PointerMoveGate {
    id: pointerGate
    referenceItem: card
  }

  // Sole writer: atomicWrites preserves the 0600 mode prepared by initProc,
  // and omitting watchChanges avoids re-reading and re-parsing history on our
  // own writes or unrelated changes under ~/.local/state/eshos.
  FileView {
    id: historyFile
    path: root.historyReady ? root.historyPath : ""
    atomicWrites: true
    printErrors: false
    onLoaded: if (root.historyReady) root.loadHistory(text())
    onLoadFailed: if (root.historyReady) root.loadHistory("[]")
  }

  // Prepare the private history file at 0600, reap watchers left behind by a
  // previous shell instance, then load history and start our own watchers.
  // The pdeathsig on the watchers makes the kernel kill them whenever the
  // shell exits, however it exits, so no further lifecycle management.
  Process {
    id: initProc
    command: ["bash", "-c",
      "umask 077\n" +
      "file=$1; dir=$2; sweep=$3\n" +
      "mkdir -p -- \"$(dirname -- \"$file\")\" || true\n" +
      "if [[ -L $file ]]; then rm -f -- \"$file\"; fi\n" +
      "had_history=0\n" +
      "if [[ -f $file ]]; then chmod 600 -- \"$file\"; had_history=1; elif [[ ! -e $file ]]; then printf '[]\\n' >\"$file\"; fi\n" +
      "pkill -f 'wl-paste .*--watch .*/shell/plugins/clipboard/capture\\.sh' || true\n" +
      "if (( had_history )) && [[ -d $dir ]]; then \"$sweep\" \"$file\" \"$dir\" || true; fi\n",
      "eshos-clipboard-init", root.historyPath, root.imageDir, root.sweepScript]
    onExited: {
      root.historyReady = true
      currentProc.running = true
      textWatchProc.running = true
      imageWatchProc.running = true
    }
  }

  Process {
    id: currentProc
    command: [root.captureScript]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.addClipboardJson(text)
    }
  }

  Process {
    id: textWatchProc
    command: ["setpriv", "--pdeathsig", "TERM", "wl-paste", "--type", "text", "--watch", root.captureScript, "text"]
    onExited: watchRestartTimer.restart()
    stdout: SplitParser {
      onRead: function(data) { root.addClipboardJson(data) }
    }
  }

  Process {
    id: imageWatchProc
    command: ["setpriv", "--pdeathsig", "TERM", "wl-paste", "--type", "image/png", "--watch", root.captureScript, "image/png"]
    onExited: watchRestartTimer.restart()
    stdout: SplitParser {
      onRead: function(data) { root.addClipboardJson(data) }
    }
  }

  // A watcher that dies takes clipboard history with it, silently: copying still
  // works, the picker still opens, and the old entries are all still there, so
  // nothing recorded until the next shell reload. Bring it back instead.
  Timer {
    id: watchRestartTimer
    interval: 1000
    repeat: false
    onTriggered: {
      if (!textWatchProc.running) textWatchProc.running = true
      if (!imageWatchProc.running) imageWatchProc.running = true
    }
  }

  OverlayWindow {
    id: panel
    shown: root.opened
    WlrLayershell.namespace: "eshos-clipboard"

    Rectangle {
      anchors.fill: parent
      color: root.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.close()
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: root.cardHeight
      radius: root.cornerRadius
      anchors.centerIn: parent
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      MouseArea { anchors.fill: parent; onClicked: {} }

      Item {
        id: keyCatcher
        anchors.fill: parent
        z: root.clearConfirmOpen ? 20 : 0
        focus: true

        Keys.priority: Keys.BeforeItem
        Keys.onPressed: function(event) {
          if (root.clearConfirmOpen) {
            if (clearConfirm.handleKey(event)) event.accepted = true
            return
          }

          if (event.key === Qt.Key_Escape) {
            if (root.filterText) root.setFilter("")
            else root.close()
            event.accepted = true
          } else if (event.key === Qt.Key_D && event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier)) {
            root.requestClearHistory()
            event.accepted = true
          } else if (Util.editsFilter(event, root.filterText)) {
            root.setFilter(Util.editedFilter(event, root.filterText))
            event.accepted = true
          } else if (event.key === Qt.Key_Delete) {
            if (event.modifiers & Qt.ShiftModifier) root.requestClearHistory()
            else root.removeDisplayIndex(root.selectedIndex)
            event.accepted = true
          } else if (event.key === Qt.Key_Up) {
            root.select(-1)
            event.accepted = true
          } else if (event.key === Qt.Key_Down) {
            root.select(1)
            event.accepted = true
          } else if (event.key === Qt.Key_PageUp) {
            root.select(-6)
            event.accepted = true
          } else if (event.key === Qt.Key_PageDown) {
            root.select(6)
            event.accepted = true
          } else if (event.key === Qt.Key_Home) {
            root.selectAbsolute(0)
            event.accepted = true
          } else if (event.key === Qt.Key_End) {
            root.selectAbsolute(displayModel.count - 1)
            event.accepted = true
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (root.cursorActive && (event.modifiers & Qt.AltModifier)) root.openIndex(root.selectedIndex)
            else if (root.cursorActive && (event.modifiers & Qt.ShiftModifier)) root.copyIndex(root.selectedIndex)
            else if (root.cursorActive) root.activateIndex(root.selectedIndex)
            else if (displayModel.count > 0) root.cursorActive = true
            event.accepted = true
          } else if (event.text && event.text.length === 1 && event.text.charCodeAt(0) >= 32 && event.text.charCodeAt(0) !== 127) {
            root.setFilter(root.filterText + event.text)
            event.accepted = true
          }
        }

        ConfirmDialog {
          id: clearConfirm

          anchors.fill: parent
          opened: root.clearConfirmOpen
          z: 10
          message: Commons.I18n.t("clipboard.confirmClearAll")
          confirmText: Commons.I18n.t("common.delete")
          background: root.background
          foreground: root.foreground
          scrim: root.scrim
          selectedBackground: root.selectedBackground
          selectedText: root.selectedText
          fontFamily: root.fontFamily
          cornerRadius: root.cornerRadius
          onCanceled: root.cancelClearHistory()
          onConfirmed: root.confirmClearHistory()
        }
      }

      Column {
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: root.contentSpacing

        Rectangle {
          width: parent.width
          height: root.headerHeight
          radius: root.cornerRadius
          color: "transparent"

          Text {
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.right: clearHistoryButton.left
            anchors.rightMargin: Style.spacing.sm
            anchors.verticalCenter: parent.verticalCenter
            text: root.filterText || Commons.I18n.t("clipboard.search")
            color: root.foreground
            opacity: root.filterText ? 1 : 0.58
            font.family: root.fontFamily
            font.pixelSize: Style.font.heading
            elide: Text.ElideRight
          }

          PanelActionButton {
            id: clearHistoryButton
            enabled: !root.clearConfirmOpen
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰆴"
            tooltipText: Commons.I18n.t("clipboard.clearAll") + " (Ctrl+Shift+D)"
            foreground: Util.alpha(root.foreground, 0.55)
            hoverColor: Commons.Colors.urgent
            fontFamily: root.fontFamily
            onClicked: root.requestClearHistory()
          }
        }

        Item {
          width: parent.width
          height: parent.height - root.headerHeight - root.contentSpacing

          Row {
            anchors.fill: parent
            spacing: 0

            Item {
              width: parent.width / 2
              height: parent.height
              clip: true

              ListView {
                id: resultList
                anchors.fill: parent
                anchors.rightMargin: root.contentMargin
                model: displayModel
                clip: true
                spacing: Style.space(4)
                boundsBehavior: Flickable.StopAtBounds

                WheelHandler {
                  acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                  target: null
                  onWheel: function(event) { Util.wheelScroll(resultList, event, root.rowHeight * 3) }
                }

                delegate: Rectangle {
                  id: row
                  required property int index
                  required property string entryType
                  required property string previewText
                  required property string fullText
                  required property string previewImage

                  readonly property bool hasCursor: root.cursorActive && index === root.selectedIndex

                  width: ListView.view.width
                  height: root.rowHeight
                  radius: root.cornerRadius
                  color: hasCursor ? root.selectedBackground : "transparent"

                  HoverHandler { id: rowHover }

                  Row {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(12)
                    anchors.rightMargin: deleteButton.width + Style.space(14)
                    anchors.topMargin: Style.space(8)
                    anchors.bottomMargin: Style.space(8)
                    spacing: Style.space(10)

                    SizedImage {
                      visible: parent.parent.previewImage.length > 0
                      width: visible ? parent.height : 0
                      height: parent.height
                      url: parent.parent.previewImage
                      asynchronous: true
                      smooth: true
                    }

                    Text {
                      textFormat: Text.PlainText
                      width: parent.width - (parent.parent.previewImage.length > 0 ? parent.height + parent.spacing : 0)
                      height: parent.height
                      text: parent.parent.previewText
                      color: parent.parent.hasCursor ? root.selectedText : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.title
                      opacity: parent.parent.entryType === "image" || parent.parent.entryType === "file" ? 0.72 : 1.0
                      elide: Text.ElideRight
                      wrapMode: Text.NoWrap
                      verticalAlignment: Text.AlignVCenter
                    }
                  }

                  MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onPositionChanged: function(mouse) {
                      root.selectFromPointer(row.index, row, mouse)
                    }
                    onClicked: {
                      root.cursorActive = true
                      root.selectedIndex = row.index
                      root.activateIndex(row.index)
                    }
                  }

                  PanelActionButton {
                    id: deleteButton
                    visible: row.hasCursor && rowHover.hovered && !root.clearConfirmOpen
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    iconText: "✕"
                    tooltipText: Commons.I18n.t("common.delete")
                    foreground: Util.alpha(root.selectedText, 0.55)
                    hoverColor: Commons.Colors.urgent
                    fontFamily: root.fontFamily
                    fontSize: Style.font.body
                    onClicked: root.removeDisplayIndex(row.index)
                  }
                }
              }
            }

            Item {
              id: previewPane
              width: parent.width / 2
              height: parent.height
              clip: true

              property var activeRow: displayModel.count > 0 && root.selectedIndex >= 0 && root.selectedIndex < displayModel.count ? displayModel.get(root.selectedIndex) : null
              readonly property bool hasPreviewImage: activeRow !== null && activeRow.previewImage.length > 0

              Rectangle {
                visible: displayModel.count > 0
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: Style.normalBorderWidth
                color: Util.alpha(root.border, 0.28)
              }

              Flickable {
                id: previewFlick
                visible: previewPane.activeRow !== null && !previewPane.hasPreviewImage
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: previewActions.top
                anchors.leftMargin: root.contentMargin
                anchors.bottomMargin: Style.spacing.md
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                contentWidth: width
                contentHeight: previewTextItem.implicitHeight

                WheelHandler {
                  acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                  target: null
                  onWheel: function(event) { Util.wheelScroll(previewFlick, event, Style.font.title * 4) }
                }

                Text {
                  id: previewTextItem
                  textFormat: Text.PlainText
                  width: previewFlick.width
                  text: previewPane.activeRow ? previewPane.activeRow.fullText : ""
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                  wrapMode: Text.WrapAnywhere
                  onTextChanged: previewFlick.contentY = 0
                }
              }

              SizedImage {
                visible: previewPane.hasPreviewImage
                anchors.fill: previewFlick
                url: previewPane.activeRow ? previewPane.activeRow.previewImage : ""
                verticalAlignment: Image.AlignTop
                asynchronous: true
                smooth: true
              }

              Row {
                id: previewActions
                visible: previewPane.activeRow !== null
                enabled: !root.clearConfirmOpen
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                spacing: Style.spacing.sm

                PreviewAction {
                  iconText: "󰆏"
                  text: Commons.I18n.t("common.copy")
                  onClicked: root.copyIndex(root.selectedIndex)
                }

                PreviewAction {
                  iconText: "󰏌"
                  text: Commons.I18n.t("common.open")
                  onClicked: root.openIndex(root.selectedIndex)
                }
              }
            }
          }

          Column {
            anchors.centerIn: parent
            width: parent.width - 2 * root.contentMargin
            spacing: Style.space(8)
            visible: displayModel.count === 0

            Text {
              text: "󰅌"
              color: root.selectedText
              opacity: 0.8
              font.family: root.fontFamily
              font.pixelSize: Style.font.displayLarge
              horizontalAlignment: Text.AlignHCenter
              anchors.horizontalCenter: parent.horizontalCenter
            }

            Text {
              textFormat: Text.PlainText
              text: root.history.length === 0 ? Commons.I18n.t("clipboard.empty") : Commons.I18n.t("common.noMatchesFor").arg(root.filterText)
              color: root.foreground
              opacity: 0.7
              font.family: root.fontFamily
              font.pixelSize: Style.font.title
              horizontalAlignment: Text.AlignHCenter
              width: parent.width
              elide: Text.ElideRight
            }
          }
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/default/i18n/en/shell.json
put 644 /usr/share/eshos/default/i18n/en/shell.json <<'ESHOS_FILE'
{
  "agents.addKinds": "Subscription, per use, or local",
  "agents.addTitle": "Add an agent",
  "agents.blockNetworkModel": "USE A NETWORK MODEL",
  "agents.blockOwnModel": "USE A LOCAL MODEL",
  "agents.blockProviders": "USE PAY AS YOU GO",
  "agents.blockSubscriptions": "USE A SUBSCRIPTION",
  "agents.firstBecomesDefault": "The first one is your default",
  "agents.app": "App",
  "agents.backToLimits": "Back to the limits",
  "agents.balance": "Balance",
  "agents.balanceUnavailable": "Balance unavailable",
  "agents.busiestDay": "Busiest day: %1",
  "agents.checkingCode": "Checking the code…",
  "agents.checkingKey": "Checking the key…",
  "agents.enterApiKey": "Paste your API key",
  "agents.confirmCode": "Confirm this code in your browser",
  "agents.durationDaysHours": "%1d %2h",
  "agents.durationHoursMinutes": "%1h %2m",
  "agents.durationMinutes": "%1m",
  "agents.durationNow": "now",
  "agents.freeResets": {
    "one": "%1 free reset",
    "other": "%1 free resets"
  },
  "agents.freeResetsExpires": {
    "one": "%1 free reset · next expires in %2",
    "other": "%1 free resets · next expires in %2"
  },
  "agents.game": "Game",
  "agents.helpFireworksSignIn": "Set %1, run %2, or sign in to Fireworks in pi or opencode.",
  "agents.helpNotInPath": "%1 not found in PATH",
  "agents.helpRunToAuthenticate": "Run %1 to authenticate.",
  "agents.helpRunToRestoreUsage": "Run %1 to restore authoritative usage.",
  "agents.helpScanFailed": "%1 usage scan failed",
  "agents.helpSignInExpired": "%1's saved sign-in expired. Start %1 to refresh it.",
  "agents.helpStartOrRunToSignIn": "Start %1, or run %2, to sign in.",
  "agents.helpStartToSeeLimits": "Start %1 to see its limits; signing in again is not needed.",
  "agents.lastUpdatedAgo": "Last updated %1 ago",
  "agents.lastUpdatedJustNow": "Last updated less than a minute ago",
  "agents.lastUpdatedUnknown": "Last updated time unavailable",
  "agents.limitsPaused": "Limits paused",
  "agents.makeSomethingCool": "MAKE SOMETHING COOL",
  "agents.merged": {
    "one": "Merged from %1 device",
    "other": "Merged from %1 devices"
  },
  "agents.modelMonthly": "%1 Monthly",
  "agents.modelSession": "%1 Session",
  "agents.modelWeekly": "%1 Weekly",
  "agents.mostlyModel": "Mostly %1",
  "agents.nameAccount": "Name this account. It signs in through a private window, so your browser's current account isn't picked up.",
  "agents.outOfCredits": "Out of credits",
  "agents.pasteCode": "If the page shows a code instead of finishing, paste it here.",
  "agents.pasteCodeLink": "Page showing a code instead?",
  "agents.placeholderApiKey": "API key",
  "agents.placeholderCode": "Code",
  "agents.placeholderWork": "Work",
  "agents.plugin": "Plugin",
  "agents.promptsToday": {
    "one": "%1 prompt today",
    "other": "%1 prompts today"
  },
  "agents.providerLimitsUnavailable": "%1 limits unavailable",
  "agents.providerUnavailable": "%1 unavailable",
  "agents.reopenSignIn": "Open the sign-in page again",
  "agents.scopedMonthly": "%1: %2% of its monthly allowance",
  "agents.scopedOther": "%1: %2% of its %3 allowance",
  "agents.scopedSession": "%1: %2% of its session allowance",
  "agents.scopedWeekly": "%1: %2% of its weekly allowance",
  "agents.sessionsToday": {
    "one": "%1 session today",
    "other": "%1 sessions today"
  },
  "agents.signInAgainAccount": "Sign in to this account again",
  "agents.signInAgainProvider": "Sign in to %1 again",
  "agents.signInExpired": "Sign-in expired",
  "agents.signInRequired": "Sign-in required",
  "agents.signInUnfinished": "The sign-in didn't finish.",
  "agents.downloadingMeter": "Downloading",
  "agents.verifyingMeter": "Verifying",
  "agents.installingMeter": "Installing",
  "agents.downloadRate": "%1 MB/s",
  "agents.loginBrowser": "Log in through your browser",
  "agents.editInstructions": "Edit AGENTS.md, the instructions every agent follows",
  "agents.forgetAccountConfirm": "Remove %1?",
  "agents.removeFailed": "Couldn't remove %1",
  "agents.removeDefaultLocalModelConfirm": "Delete %1 from this machine? It stops, its download is deleted, + can set it up again, and the agent at the top becomes the default.",
  "agents.removeLocalModelConfirm": "Delete %1 from this machine? It stops, its download is deleted, and + can set it up again.",
  "agents.memoryShort": "Needs %1 GB memory (only %2 GB free)",
  "agents.unlink": "Unlink",
  "agents.unlinkModelConfirm": "Unlink %1?",
  "agents.hideProviderConfirm": "Hide %1 from the panel? Credentials and sign-in will be kept.",
  "agents.isDefault": "Your default agent",
  "agents.launchHarness": "Start %1",
  "agents.more": "More",
  "agents.moreInOpenCode": "Another provider in OpenCode…",
  "agents.openDesktopApp": "Open %1",
  "agents.makeSomethingWith": "Make something with %1",
  "agents.makeWith": "Make a new %1 with %2",
  "agents.makeDefault": "Make %1 your default agent",
  "agents.spendDay": "%1: %2",
  "agents.spendDayTokens": {
    "one": "%1: %2 for %3 token",
    "other": "%1: %2 for %3 tokens"
  },
  "agents.spendEstimated": "≈ %1",
  "agents.spendLast30Days": "Last 30 days",
  "agents.spendOfCap": "%1 of %2",
  "agents.spendThisMonth": "This month",
  "agents.startOnNew": "Start your default agent on a new %1",
  "agents.settingUp": "Setting up",
  "agents.signingInAgain": "Signing in again",
  "agents.starting": "Starting…",
  "agents.letsMakeSomethingCool": "Let's make something cool",
  "agents.syncMkdirFailed": "Usage sync mkdir failed",
  "agents.syncScanFailed": "Usage sync scan failed",
  "agents.theme": "Theme",
  "agents.tierPrepaid": "Prepaid",
  "agents.setUpTitle": "Set up your agent",
  "agents.title": "Agents",
  "agents.tokensThisWeek": {
    "one": "%1 token this week",
    "other": "%1 tokens this week"
  },
  "agents.tokensToday": {
    "one": "%1 token today",
    "other": "%1 tokens today"
  },
  "agents.unknownModel": "Unknown",
  "agents.waitingForAuth": "Waiting for auth",
  "agents.windowLimit": "Limit",
  "agents.windowMonthly": "Monthly",
  "agents.windowSession": "Session",
  "agents.windowSpendLimit": "Spend limit",
  "agents.windowUsed": "%1: %2% used",
  "agents.windowUsedResets": "%1: %2% used · resets in %3",
  "agents.windowWeekly": "Weekly",
  "fingerprint.allEnrolled": "All ten fingers are registered",
  "fingerprint.authorize": "Set up fingerprint authentication",
  "fingerprint.done": "Fingerprint registered",
  "fingerprint.failDenied": "Authorization was refused",
  "fingerprint.failDisconnected": "The reader was disconnected",
  "fingerprint.failDuplicate": "That finger is already registered",
  "fingerprint.failEnroll": "The scan stopped before it finished",
  "fingerprint.failFull": "The reader has no room for another fingerprint",
  "fingerprint.failNoMatch": "The new fingerprint didn't verify, so nothing else was changed",
  "fingerprint.failNoReader": "No fingerprint reader found",
  "fingerprint.failStopped": "Fingerprint setup stopped unexpectedly",
  "fingerprint.preparing": "Getting the reader ready",
  "fingerprint.retryAgain": "That one didn't read, try again",
  "fingerprint.retryCenter": "Not centered: use the middle of the sensor",
  "fingerprint.retryFast": "Too fast, try again",
  "fingerprint.retryLift": "Lift your finger off the sensor, then try again",
  "fingerprint.retryNoMatch": "No match, try again",
  "fingerprint.retryShort": "Too short, try again",
  "fingerprint.secure": "Securing your system",
  "fingerprint.swipe": "Swipe across the sensor",
  "fingerprint.swipeAgain": "Swipe again",
  "fingerprint.touch": "Touch the sensor",
  "fingerprint.touchAgain": "Lift and touch again",
  "fingerprint.verifySwipe": "Swipe once more to verify",
  "fingerprint.verifyTouch": "Touch once more to verify",
  "localModels.contextFact": "%1K context",
  "localModels.installingMeter": "Installing",
  "localModels.linkOffer": "%1 is cabled to this Spark",
  "localModels.linkOfferUnnamed": "Another DGX Spark is cabled to this one",
  "localModels.linkSetUp": "Set both up to run models across them",
  "localModels.loadingMeter": "Loading",
  "localModels.memoryFact": "%1 GiB memory",
  "localModels.networkPairFailed": "Couldn't pair with %1",
  "localModels.networkPairing": "Pairing with %1…",
  "localModels.networkShare": "Share on your tailnet",
  "localModels.networkSharedUsers": {
    "one": "Shared with %1 user · stop sharing",
    "other": "Shared with %1 users · stop sharing"
  },
  "localModels.networkStopSharing": "Shared on your tailnet · stop sharing",
  "localModels.notEnoughMemory": "Not enough memory",
  "localModels.recommended": "Recommended",
  "localModels.removingMeter": "Removing",
  "localModels.setupFailed": "Setup failed",
  "localModels.showLogsTip": "Open this model's logs in a terminal",
  "localModels.speedFact": "%1 tok/s",
  "localModels.start": "Start",
  "localModels.stop": "Stop",
  "localModels.stoppingMeter": "Stopping",
  "localModels.update": "Update available · restarts the model",
  "localModels.updateDownloadGb": "Update available · %1 GB to download · restarts the model",
  "localModels.updateDownloadMb": "Update available · %1 MB to download · restarts the model",
  "localModels.updating": "Updating",
  "appLibrary.launching": "Launching %1…",
  "appLibrary.launchingApp": "Launching application…",
  "audio.input": "INPUT",
  "audio.level.concertHall": "Concert hall",
  "audio.level.crankedUp": "Cranked up",
  "audio.level.easyListening": "Easy listening",
  "audio.level.murmur": "Murmur",
  "audio.level.muted": "Muted",
  "audio.level.partyMode": "Party mode",
  "audio.level.silenced": "Silenced",
  "audio.level.steadyGroove": "Steady groove",
  "audio.level.whisper": "Whisper",
  "audio.mute": "Mute",
  "audio.output": "OUTPUT",
  "audio.sources": "SOURCES",
  "audio.stream": "Stream",
  "audio.title": "Audio",
  "audio.unknownDevice": "Unknown",
  "audio.unmute": "Unmute",
  "bar.allowIdleLock": "Allow Idle Lock & Screensaver",
  "bar.allowNotifications": "Allow Notifications",
  "bar.dayLight": "Day Light",
  "bar.disablePasswordlessLogin": "Disable Passwordless Login",
  "bar.disablePasswordlessSudo": "Disable Passwordless Sudo",
  "bar.microphoneInUse": "Microphone in use",
  "bar.microphoneLive": "Microphone live",
  "bar.microphoneMuted": "Microphone muted",
  "bar.nightLight": "Night Light",
  "bar.passwordlessLogin": "Passwordless Login",
  "bar.passwordlessSudo": "Passwordless Sudo",
  "bar.passwordlessSudoDisableFailed": "Could not disable passwordless sudo",
  "bar.passwordlessSudoDisableFailedBody": "Check the sudo configuration and try again.",
  "bar.pendingUpdates": "Pending eshOS Updates",
  "bar.remoteSession": "Remote session",
  "bar.remoteSessionFrom": "Remote session from %1",
  "bar.screenRecording": "Screen Recording",
  "bar.silenceNotifications": "Silence Notifications",
  "bar.stayAwake": "Stay Awake",
  "bar.stopRecording": "Stop recording",
  "bluetooth.available": "AVAILABLE",
  "bluetooth.connect": "Connect",
  "bluetooth.connected": "CONNECTED",
  "bluetooth.connectedStatus": "Connected",
  "bluetooth.connecting": "Connecting…",
  "bluetooth.device": "Device",
  "bluetooth.disconnect": "Disconnect",
  "bluetooth.disconnecting": "Disconnecting…",
  "bluetooth.forget": "Forget",
  "bluetooth.forgetting": "Forgetting…",
  "bluetooth.noAdapter": "No adapter",
  "bluetooth.noBluetoothAdapter": "No Bluetooth adapter",
  "bluetooth.pair": "Pair",
  "bluetooth.paired": "PAIRED",
  "bluetooth.phrase1": "Untangling wires",
  "bluetooth.phrase2": "Streaming vikings",
  "bluetooth.phrase3": "Pairing mysteries",
  "bluetooth.phrase4": "Herding headsets",
  "bluetooth.phrase5": "Taming radios",
  "bluetooth.phrase6": "Summoning speakers",
  "bluetooth.phrase7": "Wrangling codecs",
  "bluetooth.phrase8": "Polishing packets",
  "bluetooth.scanning": "Scanning for devices…",
  "bluetooth.title": "Bluetooth",
  "bluetooth.turnOff": "Turn Bluetooth off",
  "bluetooth.turnOn": "Turn Bluetooth on",
  "bluetooth.turnOnToScan": "Turn Bluetooth on to scan",
  "bluetooth.turnedOff": "Turned Off",
  "clipboard.clearAll": "Clear clipboard and history",
  "clipboard.confirmClearAll": "Clear the current clipboard, the middle-click selection, and all clipboard history?",
  "clipboard.empty": "Clipboard is empty",
  "clipboard.files": {
    "one": "%1 file",
    "other": "%1 files"
  },
  "clipboard.image": "Image",
  "clipboard.imageFrom": "Image from %1",
  "clipboard.screenshotFrom": "Screenshot from %1",
  "clipboard.search": "Search clipboard…",
  "clock.backToToday": "Back to today",
  "clock.born": "BORN",
  "clock.dayMonthFormat": "MMMM d",
  "clock.life": "LIFE",
  "clock.liveTo": "LIVE TO",
  "clock.monthYear": "%1 %2",
  "clock.nextMonth": "Next month",
  "clock.previousMonth": "Previous month",
  "clock.startWeeksOn": "Start weeks on %1",
  "clock.toggleFormat": "Right-click to toggle format",
  "clock.weekShort": "W",
  "clock.year": "year",
  "common.apply": "Apply",
  "common.back": "Back",
  "common.cancel": "Cancel",
  "common.confirm": "Confirm",
  "common.copy": "Copy",
  "common.delete": "Delete",
  "common.loading": "Loading…",
  "common.noMatches": "No matches",
  "common.noMatchesFor": "No matches for “%1”",
  "common.noOptions": "No options",
  "common.noneSelected": "None selected",
  "common.open": "Open",
  "common.search": "Search...",
  "common.uninstall": "Uninstall",
  "common.uninstallConfirm": "Do you want to uninstall %1?",
  "diskSpeedtest.failed": "Disk speed test failed",
  "diskSpeedtest.read": "READ",
  "diskSpeedtest.write": "WRITE",
  "dock.keepInDock": "Keep in Dock",
  "dock.layout": "Layout",
  "dock.layoutFloating": "Floating",
  "dock.layoutScrolling": "Scrolling",
  "dock.layoutTiling": "Tiling",
  "dock.newWindow": "New Window",
  "dock.noAppsMatch": "No apps match “%1”",
  "dock.open": "Open",
  "dock.position": "Position",
  "dock.positionBottom": "Bottom",
  "dock.positionLeft": "Left",
  "dock.positionRight": "Right",
  "dock.positionTop": "Top",
  "dock.quit": "Quit",
  "dock.removeFromDock": "Remove from Dock",
  "dock.searchApps": "Search apps…",
  "dock.uninstall": "Uninstall",
  "dock.visibility": "Visibility",
  "dock.visibilityAlways": "Always on",
  "dock.visibilityFirstApp": "First app hides",
  "dock.visibilityHidden": "Always hidden",
  "dropbox.commandFailed": "Dropbox command failed",
  "dropbox.daysAgo": "%1d ago",
  "dropbox.hoursAgo": "%1h ago",
  "dropbox.installHelp": "Install Dropbox from the service menu",
  "dropbox.justNow": "Just now",
  "dropbox.login": "Login to Dropbox",
  "dropbox.loginFailed": "Dropbox login failed",
  "dropbox.loginHelp": "Start the authentication flow",
  "dropbox.minutesAgo": "%1m ago",
  "dropbox.monthsAgo": "%1mo ago",
  "dropbox.noFiles": "No synced files found.",
  "dropbox.notInstalled": "Dropbox CLI is not installed",
  "dropbox.openedLogin": "Opened Dropbox login",
  "dropbox.pauseSyncing": "Pause syncing",
  "dropbox.phrase1": "Filing files",
  "dropbox.phrase10": "Cataloging chaos",
  "dropbox.phrase2": "Distributing data",
  "dropbox.phrase3": "Shuffling folders",
  "dropbox.phrase4": "Boxing bytes",
  "dropbox.phrase5": "Sorting stuff",
  "dropbox.phrase6": "Syncing secrets",
  "dropbox.phrase7": "Packing packets",
  "dropbox.phrase8": "Moving memories",
  "dropbox.phrase9": "Wrangling revisions",
  "dropbox.recentFiles": "RECENT FILES",
  "dropbox.resumeSyncing": "Resume syncing",
  "dropbox.startingLogin": "Starting Dropbox login…",
  "dropbox.statusParseFailed": "Failed to parse Dropbox status",
  "dropbox.statusReadFailed": "Could not read Dropbox status",
  "dropbox.syncing": "Syncing…",
  "dropbox.syncingFiles": "Syncing %1 files",
  "dropbox.syncingOne": "Syncing %1 file",
  "dropbox.downloadingFiles": "Downloading %1 files",
  "dropbox.downloadingOne": "Downloading %1 file",
  "dropbox.uploadingFiles": "Uploading %1 files",
  "dropbox.uploadingOne": "Uploading %1 file",
  "dropbox.etaSeconds": "%1 secs",
  "dropbox.etaSecondsOne": "%1 sec",
  "dropbox.etaMinutes": "%1 mins",
  "dropbox.etaMinutesOne": "%1 min",
  "dropbox.etaHours": "%1 hours",
  "dropbox.etaHoursOne": "%1 hour",
  "dropbox.etaDays": "%1 days",
  "dropbox.etaDaysOne": "%1 day",
  "dropbox.stored": "Stored",
  "dropbox.syncingPaused": "Syncing paused",
  "dropbox.title": "Dropbox",
  "dropbox.unknownTime": "Unknown time",
  "dropbox.untitled": "Untitled",
  "dropbox.usedOfQuota": "%1 of %2",
  "dropbox.yearsAgo": "%1y ago",
  "elsewhen.addCity": "+  Add a city",
  "elsewhen.badgeHome": "home",
  "elsewhen.badgeTracked": "tracked",
  "elsewhen.clock": "Clock",
  "elsewhen.dateFormat": "ddd MMM d",
  "elsewhen.daysAhead": {
    "one": "+%1 day",
    "other": "+%1 days"
  },
  "elsewhen.daysBehind": {
    "one": "-%1 day",
    "other": "-%1 days"
  },
  "elsewhen.daysShort": "%1d",
  "elsewhen.editPeople": "Who's here",
  "elsewhen.here": "It's %1 here",
  "elsewhen.hereIn": "It's %1 here in %2",
  "elsewhen.hoursShort": "%1h",
  "elsewhen.jumpToCity": "Jump to a city",
  "elsewhen.loadingCities": "Loading cities…",
  "elsewhen.loadingZones": "Loading zones…",
  "elsewhen.minutesShort": "%1m",
  "elsewhen.peoplePlaceholder": "Names or @github handles, comma separated",
  "elsewhen.remove": "Remove",
  "elsewhen.searchCities": "Search cities…",
  "elsewhen.searchingPlaces": "Searching places…",
  "elsewhen.sunriseAt": "Sunrise %1",
  "elsewhen.sunsetAt": "Sunset %1",
  "elsewhen.timezoneChanged": "Now in %1, and the clock is on %2",
  "elsewhen.timezoneFailed": "Couldn't move the clock to %1",
  "elsewhen.tomorrow": "Tomorrow",
  "elsewhen.whereAreYou": "Where are you?",
  "elsewhen.world": "World",
  "elsewhen.worldClock": "World clock",
  "elsewhen.yesterday": "Yesterday",
  "emojis.noMatches": "No matches for “%1”",
  "emojis.search": "Search emojis…",
  "imagePicker.deleteTheme": "Do you want to delete %1?",
  "lock.authenticationFailed": "Authentication failed (%1)",
  "lock.checking": "Checking…",
  "lock.enterPassword": "Enter Password",
  "lock.fingerprintUnavailable": "Fingerprint reader unavailable",
  "media.mediaSource": "Media source",
  "media.next": "Next",
  "media.nothingPlaying": "Nothing playing",
  "media.pause": "Pause",
  "media.play": "Play",
  "media.playPause": "Play/pause",
  "media.previous": "Previous",
  "media.source": "Source",
  "menu.inputPrompt": "Input",
  "menu.nothingHere": "Nothing here yet",
  "menu.powerProfileBalanced": "balanced",
  "menu.powerProfilePerformance": "performance",
  "menu.powerProfilePowerSaver": "power-saver",
  "menu.selectPrompt": "Select",
  "menu.selectedCount": {
    "one": "%1 selected",
    "other": "%1 selected"
  },
  "monitor.brightness": "BRIGHTNESS",
  "monitor.builtInDisplay": "Built-in Display",
  "monitor.display": "Display",
  "monitor.extend": "Extend",
  "monitor.layout": "LAYOUT",
  "monitor.layoutHint": "ctrl+arrows or drag to arrange · r to rotate",
  "monitor.mirror": "Mirror",
  "monitor.refreshRate": "REFRESH RATE",
  "monitor.resolution": "RESOLUTION",
  "monitor.rotate180": "180°",
  "monitor.rotate270": "270°",
  "monitor.rotate90": "90°",
  "monitor.rotateHint": "r or right-click to rotate",
  "monitor.rotateNormal": "Normal",
  "monitor.scale": "SCALE",
  "monitor.textSize": "TEXT SIZE",
  "mv7plus.compressorDesc": "Evens out the gap between quiet and loud speech",
  "mv7plus.compressorHeavy": "Heavy",
  "mv7plus.compressorLabel": "Compressor",
  "mv7plus.compressorLight": "Light",
  "mv7plus.compressorMedium": "Medium",
  "mv7plus.compressorOff": "Off",
  "mv7plus.denoiserDesc": "Suppresses steady background and room noise in real time",
  "mv7plus.denoiserLabel": "Denoiser",
  "mv7plus.errorPermission": "Cannot open MV7+ HID device. Check %1.",
  "mv7plus.gainLabel": "Gain",
  "mv7plus.gainValue": "%1 dB",
  "mv7plus.heroTitle": "Shure MV7+",
  "mv7plus.hpf150": "150 Hz",
  "mv7plus.hpf75": "75 Hz",
  "mv7plus.hpfDesc": "Cuts low-frequency rumble below the chosen frequency",
  "mv7plus.hpfLabel": "High-Pass Filter",
  "mv7plus.hpfOff": "Off",
  "mv7plus.limiterDesc": "Prevents clipping on loud vocal peaks",
  "mv7plus.limiterLabel": "Limiter",
  "mv7plus.metaAuto": "Auto Level",
  "mv7plus.metaManual": "Manual · %1 dB",
  "mv7plus.metaMuted": "Muted",
  "mv7plus.modeAuto": "Auto Level",
  "mv7plus.modeManual": "Manual",
  "mv7plus.monitorMic": "Mic",
  "mv7plus.monitorMicDesc": "How much of your own voice you hear in the headphones",
  "mv7plus.monitorPlayback": "Playback",
  "mv7plus.monitorPlaybackDesc": "How much computer audio you hear in the headphones",
  "mv7plus.mute": "Mute microphone",
  "mv7plus.percentValue": "%1%",
  "mv7plus.popperDesc": "Softens harsh P and B plosives digitally",
  "mv7plus.popperLabel": "Popper Stopper",
  "mv7plus.presetFactory": "Factory Defaults",
  "mv7plus.presetFactoryDesc": "Auto Level, flat tone, and full monitor levels",
  "mv7plus.presetNeutral": "Neutral (DSP Off)",
  "mv7plus.presetNeutralDesc": "Manual level with every processor switched off",
  "mv7plus.reverbHall": "Hall",
  "mv7plus.reverbIntensity": "Intensity",
  "mv7plus.reverbLabel": "Reverb",
  "mv7plus.reverbMonitor": "Direct Monitor",
  "mv7plus.reverbMonitorDesc": "Hear the reverb in the microphone's headphone jack",
  "mv7plus.reverbOutputDesc": "Add room reverb to the microphone signal",
  "mv7plus.reverbPlate": "Plate",
  "mv7plus.reverbStudio": "Studio",
  "mv7plus.reverbType": "Type",
  "mv7plus.sectionDsp": "Voice Processing",
  "mv7plus.sectionLevel": "Level",
  "mv7plus.sectionMonitor": "Monitor Mix",
  "mv7plus.sectionPresets": "Presets",
  "mv7plus.toneBright": "Bright +%1%",
  "mv7plus.toneDark": "Dark %1%",
  "mv7plus.toneLabel": "Tone",
  "mv7plus.toneNatural": "Natural",
  "mv7plus.tooltipLive": "Shure MV7+ · %1",
  "mv7plus.tooltipMuted": "Shure MV7+ · Muted",
  "mv7plus.unmute": "Unmute microphone",
  "multiSelect.exited": "Options command exited %1",
  "multiSelect.invalidJson": "Options command emitted invalid JSON",
  "multiSelect.selectedCount": {
    "one": "%1 selected",
    "other": "%1 selected"
  },
  "multiSelect.timedOut": "Options command timed out",
  "network.automatic": "AUTOMATIC",
  "network.bandAuto": "Auto",
  "network.bandAutoTooltip": "Let Wi-Fi pick the band",
  "network.connect": "Connect",
  "network.connected": "Connected",
  "network.connecting": "Connecting…",
  "network.connectionFailed": "Connection failed",
  "network.copyGateway": "Copy gateway",
  "network.copyIp": "Copy IP",
  "network.copyToClipboard": "Copy to clipboard",
  "network.disconnected": "Disconnected",
  "network.disconnecting": "Disconnecting…",
  "network.dnsCustom": "Custom",
  "network.dnsFromDhcp": "Use DNS from DHCP",
  "network.dnsProvider": "DNS PROVIDER",
  "network.downloaded": "Downloaded",
  "network.ethernet": "Ethernet",
  "network.failed": "Failed",
  "network.failedToConnect": "Failed to connect",
  "network.forgetNetwork": "Forget network",
  "network.forgetting": "Forgetting…",
  "network.gateway": "Gateway",
  "network.hidden": "Hidden",
  "network.hidePassword": "Hide password",
  "network.identity": "Identity (user@domain)",
  "network.ipAddress": "IP Address",
  "network.knownNetworks": "KNOWN NETWORKS",
  "network.limitedAccess": "Limited internet access",
  "network.limitedAccessHeader": "LIMITED INTERNET ACCESS",
  "network.networkLost": "Network lost",
  "network.noConnection": "No connection",
  "network.notConnected": "NOT CONNECTED",
  "network.openCaptivePortal": "Sign into network",
  "network.otherNetworks": "OTHER NETWORKS",
  "network.packetLoss": "Packet Loss",
  "network.passphrase": "Passphrase",
  "network.passphraseRequired": "Passphrase required",
  "network.phrase1": "Wiring bits",
  "network.phrase2": "Handling packets",
  "network.phrase3": "Sorting frames",
  "network.phrase4": "Hauling bytes",
  "network.phrase5": "Routing crumbs",
  "network.phrase6": "Counting collisions",
  "network.phrase7": "Bending light",
  "network.ping": "Ping",
  "network.receiving": "Receiving",
  "network.runSpeedTest": "Run a speed test",
  "network.scanningWifi": "SCANNING WI-FI…",
  "network.sending": "Sending",
  "network.setCustomDns": "Set custom DNS servers",
  "network.setDnsTo": "Set DNS to %1",
  "network.showPassword": "Show password",
  "network.showQrCode": "Show QR code",
  "network.signInRequired": "Sign-in required",
  "network.signInToNetwork": "Sign in to this network",
  "network.stayOnBand": "Stay on %1",
  "network.timedOutConnecting": "Timed out connecting",
  "network.timedOutDisconnecting": "Timed out disconnecting",
  "network.timedOutForgetting": "Timed out forgetting",
  "network.timeout": "Timeout",
  "network.turnWifiOff": "Turn Wi-Fi off",
  "network.turnWifiOn": "Turn Wi-Fi on",
  "network.uploaded": "Uploaded",
  "network.wifiBand": "WI-FI BAND",
  "network.wifiBandCurrent": "WI-FI BAND: %1",
  "network.wrongPassword": "Wrong password",
  "notifications.copyCode": "Copy code",
  "notifications.copyThisCode": "Copy %1",
  "notifications.minutesAgo": "%1m",
  "notifications.noneRecent": "No recent notifications",
  "notifications.redactedBody": "Code hidden",
  "notifications.redactedSummary": "Verification notification",
  "notifications.yesterday": "yesterday",
  "polkit.authenticationNeeded": "Authentication is needed...",
  "polkit.authorizeAgentCommand": "Authorize %1 to run command",
  "polkit.authorizeCommand": "Authorize running command",
  "polkit.authorizeFormatting": "Authorize formatting of %1",
  "polkit.checking": "Checking...",
  "polkit.enterPassword": "Enter password",
  "polkit.unlockDrive": "Unlock %1",
  "polkit.wrong": "Wrong",
  "power.battery": "Battery",
  "power.batteryHealth": "Battery health",
  "power.batterySize": "Battery size",
  "power.batteryState": "Battery state",
  "power.chargeCycles": "Charge cycles",
  "power.chargeLimit": "Charge limit",
  "power.chargeLimitFailed": "Could not update charge limit",
  "power.chargeLimitSection": "CHARGE LIMIT",
  "power.charging": "Charging",
  "power.chargingPhrase1": "Pumping power",
  "power.chargingPhrase2": "Injecting electrons",
  "power.chargingPhrase3": "Pouring juice",
  "power.chargingPhrase4": "Amassing watts",
  "power.chargingPhrase5": "Hoarding joules",
  "power.chargingPhrase6": "Sucking volts",
  "power.chargingPhrase7": "Topping reserves",
  "power.chargingPhrase8": "Soaking amps",
  "power.chargingPhrase9": "Inhaling kilowatts",
  "power.discharging": "Discharging",
  "power.dischargingPhrase1": "Slurping power",
  "power.dischargingPhrase2": "Spending joules",
  "power.dischargingPhrase3": "Draining watts",
  "power.dischargingPhrase4": "Burning electrons",
  "power.dischargingPhrase5": "Sipping juice",
  "power.dischargingPhrase6": "Spending coulombs",
  "power.dischargingPhrase7": "Bleeding amps",
  "power.dischargingPhrase8": "Guzzling volts",
  "power.dischargingPhrase9": "Munching reserves",
  "power.fullyCharged": "Fully charged",
  "power.holding": "Holding",
  "power.holdingAt": "Holding at %1",
  "power.lastSleep": "Last sleep",
  "power.onBattery": "On battery",
  "power.powerProfile": "POWER PROFILE",
  "power.profileBalanced": "Balanced",
  "power.profilePerformance": "Performance",
  "power.profilePowerSaver": "Power-saver",
  "power.shallowSleep": "Last sleep stayed shallow (S0ix %1)",
  "power.threshold": "Threshold",
  "power.timeLeft": "Time left",
  "power.timeToFull": "Time to full",
  "power.topUpOnce": "Top up to 100% once",
  "power.toppingUpNext": "Next charge goes to 100%",
  "power.toppingUpOnce": "Charging to 100% once",
  "reminders.invalidBody": "Enter the number of minutes",
  "reminders.invalidTitle": "Invalid reminder",
  "reminders.messagePrompt": "Reminder message...",
  "reminders.minutesPrompt": "Remind in minutes...",
  "speedtest.download": "DOWNLOAD",
  "speedtest.failed": "Speed test failed",
  "speedtest.measureAgain": "Measure again",
  "speedtest.measureAgainVia": "Measure again via %1",
  "speedtest.runAgain": "Run Again",
  "speedtest.upload": "UPLOAD",
  "tailscale.account": "Account",
  "tailscale.authorizationFailed": "Tailscale authorization failed",
  "tailscale.authorizeDevice": "Authorize this device",
  "tailscale.authorizeHelp": "Allow this user to operate this Tailscale profile",
  "tailscale.authorizeOperator": "Authorize Tailscale operator",
  "tailscale.authorizeToShowConnections": "Authorize Tailscale operator to show connections",
  "tailscale.authorizingOperator": "Authorizing Tailscale operator...",
  "tailscale.chooseMullvadRegion": "Choose Mullvad region",
  "tailscale.commandFailed": "Tailscale command failed",
  "tailscale.connect": "Connect",
  "tailscale.connections": "CONNECTIONS",
  "tailscale.disconnect": "Disconnect",
  "tailscale.disconnectedMeta": "Tailscale is disconnected",
  "tailscale.exitNodeFailed": "Exit node selection failed",
  "tailscale.exitNodes": "EXIT NODES",
  "tailscale.listConnectionsFailed": "Could not list Tailscale connections",
  "tailscale.loadingMachines": "Loading machines…",
  "tailscale.loginLinkUnavailable": "Tailscale login link not available yet",
  "tailscale.machines": "MACHINES",
  "tailscale.machinesCount": "MACHINES · %1",
  "tailscale.machinesFiltered": "MACHINES · %1 OF %2",
  "tailscale.noMachines": "No machines found on this tailnet.",
  "tailscale.noMatchingMachines": "No machines match.",
  "tailscale.noRegions": "No Mullvad regions found.",
  "tailscale.notInstalled": "Tailscale CLI is not installed or not on PATH.",
  "tailscale.operatorAuthorized": "Tailscale operator authorized",
  "tailscale.phrase1": "Encrypting connections",
  "tailscale.phrase10": "Watching machines",
  "tailscale.phrase2": "Sending secrets",
  "tailscale.phrase3": "Guarding wires",
  "tailscale.phrase4": "Braiding packets",
  "tailscale.phrase5": "Polishing tunnels",
  "tailscale.phrase6": "Hiding routes",
  "tailscale.phrase7": "Sealing ports",
  "tailscale.phrase8": "Sorting tailnets",
  "tailscale.phrase9": "Shuffling keys",
  "tailscale.searchMachines": "Search machines  ( / )",
  "tailscale.searchRegions": "Search regions",
  "tailscale.sendFiles": "Send files",
  "tailscale.startingLogin": "Starting Tailscale login…",
  "tailscale.statusParseFailed": "Failed to parse tailscale status",
  "tailscale.renameConnection": "Rename connection",
  "tailscale.renameFailed": "Could not rename Tailscale connection",
  "tailscale.switchFailed": "Account switch failed",
  "tailscale.turnOff": "Turn Tailscale off",
  "tailscale.turnOn": "Turn Tailscale on",
  "tailscale.unknown": "Unknown",
  "tailscale.unknownAccount": "Unknown account",
  "tailscale.upFailed": "tailscale up failed",
  "tray.empty": "No tray items reporting.",
  "tray.help": "Pinned icons stay visible. Hidden icons never show.",
  "tray.hide": "Hide",
  "tray.pin": "Pin",
  "tray.show": "Show",
  "tray.title": "Tray icons",
  "tray.unknown": "Unknown",
  "tray.unpin": "Unpin",
  "weather.feels": "FEELS",
  "weather.fetching": "Fetching forecast…",
  "weather.humid": "HUMID",
  "weather.searchCity": "Search city",
  "weather.useAutoLocation": "Use automatic location",
  "weather.wind": "WIND",
  "wifiqr.generateFailed": "Could not generate the Wi-Fi QR code",
  "wifiqr.generating": "Generating QR code…",
  "wifiqr.passwordFailed": "Could not read the Wi-Fi password",
  "wifiqr.scanToJoin": "Scan to join this network",
  "camera.brightness": "Brightness",
  "camera.contrast": "Contrast",
  "camera.gamma": "Gamma",
  "camera.liveMeta": "Live tuning",
  "camera.resetTooltip": "Restore default camera tuning",
  "camera.saturation": "Saturation",
  "camera.tint": "Tint",
  "camera.title": "Camera",
  "camera.tooltipActive": "Camera active — click to tune image",
  "camera.warmth": "Warmth",
  "wifiqr.showPassword": "Show password"
}
ESHOS_FILE

# source: desktop/default/i18n/bn/shell.json
put 644 /usr/share/eshos/default/i18n/bn/shell.json <<'ESHOS_FILE'
{
  "agents.addKinds": "সাবস্ক্রিপশন, ব্যবহার অনুযায়ী, বা লোকাল",
  "agents.addTitle": "এজেন্ট যোগ করুন",
  "agents.app": "অ্যাপ",
  "agents.backToLimits": "সীমাতে ফিরে যান",
  "agents.balance": "ব্যালান্স",
  "agents.balanceUnavailable": "ব্যালান্স পাওয়া যাচ্ছে না",
  "agents.blockNetworkModel": "নেটওয়ার্ক মডেল ব্যবহার করুন",
  "agents.blockOwnModel": "লোকাল মডেল ব্যবহার করুন",
  "agents.blockProviders": "ব্যবহার অনুযায়ী পে করুন",
  "agents.blockSubscriptions": "সাবস্ক্রিপশন ব্যবহার করুন",
  "agents.busiestDay": "সবচেয়ে ব্যস্ত দিন: %1",
  "agents.checkingCode": "কোড যাচাই করা হচ্ছে…",
  "agents.checkingKey": "কী যাচাই করা হচ্ছে…",
  "agents.confirmCode": "ব্রাউজারে এই কোডটি নিশ্চিত করুন",
  "agents.downloadRate": "%1 MB/s",
  "agents.downloadingMeter": "ডাউনলোড হচ্ছে",
  "agents.durationDaysHours": "%1দিন %2ঘণ্টা",
  "agents.durationHoursMinutes": "%1ঘণ্টা %2মিনিট",
  "agents.durationMinutes": "%1মিনিট",
  "agents.durationNow": "এখন",
  "agents.editInstructions": "AGENTS.md সম্পাদনা করুন, সব এজেন্ট যে নির্দেশনা মানে",
  "agents.enterApiKey": "আপনার API কী পেস্ট করুন",
  "agents.firstBecomesDefault": "প্রথমটিই আপনার ডিফল্ট",
  "agents.forgetAccountConfirm": "%1 সরাবেন?",
  "agents.freeResets": {
    "one": "%1টি ফ্রি রিসেট",
    "other": "%1টি ফ্রি রিসেট"
  },
  "agents.freeResetsExpires": {
    "one": "%1টি ফ্রি রিসেট · পরেরটির মেয়াদ %2 পরে শেষ",
    "other": "%1টি ফ্রি রিসেট · পরেরটির মেয়াদ %2 পরে শেষ"
  },
  "agents.game": "গেম",
  "agents.helpFireworksSignIn": "%1 সেট করুন, %2 চালান, অথবা pi বা opencode-এ Fireworks-এ সাইন-ইন করুন।",
  "agents.helpNotInPath": "PATH-এ %1 পাওয়া যায়নি",
  "agents.helpRunToAuthenticate": "প্রমাণীকরণের জন্য %1 চালান।",
  "agents.helpRunToRestoreUsage": "প্রামাণ্য ব্যবহার পুনরুদ্ধার করতে %1 চালান।",
  "agents.helpScanFailed": "%1 ব্যবহার স্ক্যান ব্যর্থ হয়েছে",
  "agents.helpSignInExpired": "%1-এর সংরক্ষিত সাইন-ইনের মেয়াদ শেষ। রিফ্রেশ করতে %1 চালু করুন।",
  "agents.helpStartOrRunToSignIn": "সাইন-ইন করতে %1 চালু করুন, অথবা %2 চালান।",
  "agents.helpStartToSeeLimits": "এর সীমা দেখতে %1 চালু করুন; আবার সাইন-ইন করতে হবে না।",
  "agents.hideProviderConfirm": "প্যানেল থেকে %1 লুকাবেন? ক্রেডেনশিয়াল ও সাইন-ইন সংরক্ষিত থাকবে।",
  "agents.installingMeter": "ইনস্টল হচ্ছে",
  "agents.isDefault": "আপনার ডিফল্ট এজেন্ট",
  "agents.lastUpdatedAgo": "শেষ আপডেট %1 আগে",
  "agents.lastUpdatedJustNow": "শেষ আপডেট এক মিনিটেরও কম আগে",
  "agents.lastUpdatedUnknown": "শেষ আপডেটের সময় পাওয়া যাচ্ছে না",
  "agents.launchHarness": "%1 শুরু করুন",
  "agents.letsMakeSomethingCool": "চলুন দারুণ কিছু বানাই",
  "agents.limitsPaused": "সীমা বিরতিতে",
  "agents.loginBrowser": "ব্রাউজার দিয়ে লগ ইন করুন",
  "agents.makeDefault": "%1-কে আপনার ডিফল্ট এজেন্ট করুন",
  "agents.makeSomethingCool": "দারুণ কিছু বানান",
  "agents.makeSomethingWith": "%1 দিয়ে কিছু বানান",
  "agents.makeWith": "%2 দিয়ে নতুন %1 বানান",
  "agents.memoryShort": "%1 GB মেমোরি প্রয়োজন (মাত্র %2 GB ফাঁকা আছে)",
  "agents.merged": {
    "one": "%1টি ডিভাইস থেকে একত্রিত",
    "other": "%1টি ডিভাইস থেকে একত্রিত"
  },
  "agents.modelMonthly": "%1 মাসিক",
  "agents.modelSession": "%1 সেশন",
  "agents.modelWeekly": "%1 সাপ্তাহিক",
  "agents.more": "আরও",
  "agents.moreInOpenCode": "OpenCode-এ আরেকটি প্রোভাইডার…",
  "agents.mostlyModel": "মূলত %1",
  "agents.nameAccount": "এই অ্যাকাউন্টের নাম দিন। এটি একটি ব্যক্তিগত উইন্ডো দিয়ে সাইন-ইন করে, তাই ব্রাউজারের বর্তমান অ্যাকাউন্টটি ব্যবহার হবে না।",
  "agents.openDesktopApp": "%1 খুলুন",
  "agents.outOfCredits": "ক্রেডিট শেষ",
  "agents.pasteCode": "পেজে শেষ হওয়ার বদলে কোড দেখালে এখানে পেস্ট করুন।",
  "agents.pasteCodeLink": "এর বদলে কোড দেখানো পেজ?",
  "agents.placeholderApiKey": "API কী",
  "agents.placeholderCode": "কোড",
  "agents.placeholderWork": "কাজ",
  "agents.plugin": "প্লাগইন",
  "agents.promptsToday": {
    "one": "আজ %1টি প্রম্পট",
    "other": "আজ %1টি প্রম্পট"
  },
  "agents.providerLimitsUnavailable": "%1-এর সীমা পাওয়া যাচ্ছে না",
  "agents.providerUnavailable": "%1 পাওয়া যাচ্ছে না",
  "agents.removeDefaultLocalModelConfirm": "এই মেশিন থেকে %1 মুছে ফেলবেন? এটি বন্ধ হবে, এর ডাউনলোড মুছে যাবে, + দিয়ে আবার সেট আপ করা যাবে, এবং উপরের এজেন্টটি ডিফল্ট হবে।",
  "agents.removeFailed": "%1 সরানো যায়নি",
  "agents.removeLocalModelConfirm": "এই মেশিন থেকে %1 মুছে ফেলবেন? এটি বন্ধ হবে, এর ডাউনলোড মুছে যাবে, এবং + দিয়ে আবার সেট আপ করা যাবে।",
  "agents.reopenSignIn": "সাইন-ইন পেজ আবার খুলুন",
  "agents.scopedMonthly": "%1: মাসিক বরাদ্দের %2%",
  "agents.scopedOther": "%1: %3 বরাদ্দের %2%",
  "agents.scopedSession": "%1: সেশন বরাদ্দের %2%",
  "agents.scopedWeekly": "%1: সাপ্তাহিক বরাদ্দের %2%",
  "agents.sessionsToday": {
    "one": "আজ %1টি সেশন",
    "other": "আজ %1টি সেশন"
  },
  "agents.setUpTitle": "আপনার এজেন্ট সেট আপ করুন",
  "agents.settingUp": "সেটআপ করা হচ্ছে",
  "agents.signInAgainAccount": "এই অ্যাকাউন্টে আবার সাইন-ইন করুন",
  "agents.signInAgainProvider": "%1-এ আবার সাইন-ইন করুন",
  "agents.signInExpired": "সাইন-ইনের মেয়াদ শেষ",
  "agents.signInRequired": "সাইন-ইন প্রয়োজন",
  "agents.signInUnfinished": "সাইন-ইন শেষ হয়নি।",
  "agents.signingInAgain": "আবার সাইন ইন করা হচ্ছে",
  "agents.spendDay": "%1: %2",
  "agents.spendDayTokens": {
    "one": "%1: একটি টোকেনের জন্য %2",
    "other": "%1: %3 টোকেনের জন্য %2"
  },
  "agents.spendEstimated": "≈ %1",
  "agents.spendLast30Days": "গত ৩০ দিন",
  "agents.spendOfCap": "%2-এর মধ্যে %1",
  "agents.spendThisMonth": "এই মাস",
  "agents.startOnNew": "নতুন %1-এ ডিফল্ট এজেন্ট চালু করুন",
  "agents.starting": "চালু হচ্ছে…",
  "agents.syncMkdirFailed": "ব্যবহার সিঙ্কে mkdir ব্যর্থ হয়েছে",
  "agents.syncScanFailed": "ব্যবহার সিঙ্ক স্ক্যান ব্যর্থ হয়েছে",
  "agents.theme": "থিম",
  "agents.tierPrepaid": "প্রিপেইড",
  "agents.title": "এজেন্ট",
  "agents.tokensThisWeek": {
    "one": "এ সপ্তাহে %1টি টোকেন",
    "other": "এ সপ্তাহে %1টি টোকেন"
  },
  "agents.tokensToday": {
    "one": "আজ %1টি টোকেন",
    "other": "আজ %1টি টোকেন"
  },
  "agents.unknownModel": "অজানা",
  "agents.unlink": "আনলিঙ্ক করুন",
  "agents.unlinkModelConfirm": "%1-এর লিংক সরাবেন?",
  "agents.verifyingMeter": "যাচাই করা হচ্ছে",
  "agents.waitingForAuth": "প্রমাণীকরণের অপেক্ষায়",
  "agents.windowLimit": "সীমা",
  "agents.windowMonthly": "মাসিক",
  "agents.windowSession": "সেশন",
  "agents.windowSpendLimit": "খরচের সীমা",
  "agents.windowUsed": "%1: %2% ব্যবহৃত",
  "agents.windowUsedResets": "%1: %2% ব্যবহৃত · %3-এ রিসেট হবে",
  "agents.windowWeekly": "সাপ্তাহিক",
  "appLibrary.launching": "%1 চালু হচ্ছে…",
  "appLibrary.launchingApp": "অ্যাপ চালু হচ্ছে…",
  "audio.input": "ইনপুট",
  "audio.level.concertHall": "কনসার্ট হল",
  "audio.level.crankedUp": "জোরে ওঠানো",
  "audio.level.easyListening": "সহজ শ্রবণ",
  "audio.level.murmur": "গুনগুন",
  "audio.level.muted": "মিউট",
  "audio.level.partyMode": "পার্টি মোড",
  "audio.level.silenced": "নীরব",
  "audio.level.steadyGroove": "স্থির তাল",
  "audio.level.whisper": "ফিসফিস",
  "audio.mute": "মিউট",
  "audio.output": "আউটপুট",
  "audio.sources": "উৎসসমূহ",
  "audio.stream": "স্ট্রিম",
  "audio.title": "অডিও",
  "audio.unknownDevice": "অজানা",
  "audio.unmute": "আনমিউট",
  "bar.allowIdleLock": "নিষ্ক্রিয় লক ও স্ক্রিনসেভারের অনুমতি দিন",
  "bar.allowNotifications": "বিজ্ঞপ্তির অনুমতি দিন",
  "bar.dayLight": "দিনের আলো",
  "bar.disablePasswordlessLogin": "পাসওয়ার্ডবিহীন লগইন বন্ধ করুন",
  "bar.disablePasswordlessSudo": "পাসওয়ার্ডবিহীন Sudo বন্ধ করুন",
  "bar.microphoneInUse": "মাইক্রোফোন ব্যবহার হচ্ছে",
  "bar.microphoneLive": "মাইক্রোফোন লাইভ",
  "bar.microphoneMuted": "মাইক্রোফোন মিউট করা",
  "bar.nightLight": "রাতের আলো",
  "bar.passwordlessLogin": "পাসওয়ার্ডবিহীন লগইন",
  "bar.passwordlessSudo": "পাসওয়ার্ডবিহীন Sudo",
  "bar.passwordlessSudoDisableFailed": "পাসওয়ার্ডবিহীন sudo বন্ধ করা যায়নি",
  "bar.passwordlessSudoDisableFailedBody": "sudo কনফিগারেশন যাচাই করে আবার চেষ্টা করুন।",
  "bar.pendingUpdates": "মুলতুবি eshOS আপডেট",
  "bar.remoteSession": "রিমোট সেশন",
  "bar.remoteSessionFrom": "%1 থেকে রিমোট সেশন",
  "bar.screenRecording": "স্ক্রিন রেকর্ডিং",
  "bar.silenceNotifications": "বিজ্ঞপ্তি নীরব",
  "bar.stayAwake": "জাগ্রত রাখুন",
  "bar.stopRecording": "রেকর্ডিং থামান",
  "bluetooth.available": "উপলব্ধ",
  "bluetooth.connect": "সংযুক্ত করুন",
  "bluetooth.connected": "সংযুক্ত",
  "bluetooth.connectedStatus": "সংযুক্ত",
  "bluetooth.connecting": "সংযুক্ত হচ্ছে…",
  "bluetooth.device": "ডিভাইস",
  "bluetooth.disconnect": "বিচ্ছিন্ন করুন",
  "bluetooth.disconnecting": "বিচ্ছিন্ন হচ্ছে…",
  "bluetooth.forget": "ভুলে যান",
  "bluetooth.forgetting": "ভুলে যাচ্ছে…",
  "bluetooth.noAdapter": "কোনো অ্যাডাপ্টার নেই",
  "bluetooth.noBluetoothAdapter": "কোনো Bluetooth অ্যাডাপ্টার নেই",
  "bluetooth.pair": "জোড়া বাঁধুন",
  "bluetooth.paired": "জোড়াবদ্ধ",
  "bluetooth.phrase1": "তার গোছানো",
  "bluetooth.phrase2": "ভাইকিং ভাসানো",
  "bluetooth.phrase3": "রহস্য মেলানো",
  "bluetooth.phrase4": "হেডসেট তাড়ানো",
  "bluetooth.phrase5": "রেডিও পোষমানানো",
  "bluetooth.phrase6": "স্পিকার ডাকা",
  "bluetooth.phrase7": "কোডেক সামলানো",
  "bluetooth.phrase8": "প্যাকেট পালিশ",
  "bluetooth.scanning": "ডিভাইস খোঁজা হচ্ছে…",
  "bluetooth.title": "Bluetooth",
  "bluetooth.turnOff": "Bluetooth বন্ধ করুন",
  "bluetooth.turnOn": "Bluetooth চালু করুন",
  "bluetooth.turnOnToScan": "স্ক্যান করতে Bluetooth চালু করুন",
  "bluetooth.turnedOff": "বন্ধ",
  "camera.brightness": "উজ্জ্বলতা",
  "camera.contrast": "কনট্রাস্ট",
  "camera.gamma": "গামা",
  "camera.liveMeta": "লাইভ টিউনিং",
  "camera.resetTooltip": "ডিফল্ট ক্যামেরা টিউনিং পুনরুদ্ধার করুন",
  "camera.saturation": "স্যাচুরেশন",
  "camera.tint": "টিন্ট",
  "camera.title": "ক্যামেরা",
  "camera.tooltipActive": "ক্যামেরা সক্রিয় — ছবি টিউন করতে ক্লিক করুন",
  "camera.warmth": "উষ্ণতা",
  "clipboard.clearAll": "ক্লিপবোর্ড ও ইতিহাস সাফ করুন",
  "clipboard.confirmClearAll": "ক্লিপবোর্ডের বর্তমান বিষয়বস্তু, মাউসের মাঝের বোতাম দিয়ে পেস্ট করার জন্য নির্বাচিত লেখা ও ক্লিপবোর্ডের সম্পূর্ণ ইতিহাস মুছে ফেলবেন?",
  "clipboard.empty": "ক্লিপবোর্ড খালি",
  "clipboard.files": {
    "one": "%1টি ফাইল",
    "other": "%1টি ফাইল"
  },
  "clipboard.image": "ছবি",
  "clipboard.imageFrom": "%1 থেকে ছবি",
  "clipboard.screenshotFrom": "%1 থেকে স্ক্রিনশট",
  "clipboard.search": "ক্লিপবোর্ড খুঁজুন…",
  "clock.backToToday": "আজে ফিরে যান",
  "clock.born": "জন্ম",
  "clock.dayMonthFormat": "d MMMM",
  "clock.life": "জীবন",
  "clock.liveTo": "বাঁচতে চাই",
  "clock.monthYear": "%1 %2",
  "clock.nextMonth": "পরের মাস",
  "clock.previousMonth": "আগের মাস",
  "clock.startWeeksOn": "সপ্তাহ শুরু হোক %1-এ",
  "clock.toggleFormat": "ফরম্যাট বদলাতে ডান-ক্লিক করুন",
  "clock.weekShort": "স",
  "clock.year": "বছর",
  "common.apply": "প্রয়োগ করুন",
  "common.back": "পিছনে",
  "common.cancel": "বাতিল করুন",
  "common.confirm": "নিশ্চিত করুন",
  "common.copy": "কপি করুন",
  "common.delete": "মুছে ফেলুন",
  "common.loading": "লোড হচ্ছে…",
  "common.noMatches": "কোনো মিল নেই",
  "common.noMatchesFor": "“%1”-এর কোনো মিল নেই",
  "common.noOptions": "কোনো অপশন নেই",
  "common.noneSelected": "কিছুই বেছে নেওয়া হয়নি",
  "common.open": "খুলুন",
  "common.search": "খুঁজুন...",
  "common.uninstall": "আনইনস্টল",
  "common.uninstallConfirm": "আপনি কি %1 আনইনস্টল করতে চান?",
  "diskSpeedtest.failed": "ডিস্ক গতি পরীক্ষা ব্যর্থ",
  "diskSpeedtest.read": "পঠন",
  "diskSpeedtest.write": "লিখন",
  "dock.keepInDock": "Dock-এ রাখুন",
  "dock.layout": "লেআউট",
  "dock.layoutFloating": "ভাসমান",
  "dock.layoutScrolling": "স্ক্রলিং",
  "dock.layoutTiling": "টাইলিং",
  "dock.newWindow": "নতুন উইন্ডো",
  "dock.noAppsMatch": "“%1”-এর সাথে মেলে এমন অ্যাপ নেই",
  "dock.open": "খুলুন",
  "dock.position": "অবস্থান",
  "dock.positionBottom": "নিচে",
  "dock.positionLeft": "বামে",
  "dock.positionRight": "ডানে",
  "dock.positionTop": "উপরে",
  "dock.quit": "বন্ধ করুন",
  "dock.removeFromDock": "Dock থেকে সরান",
  "dock.searchApps": "অ্যাপ খুঁজুন…",
  "dock.uninstall": "আনইনস্টল",
  "dock.visibility": "দৃশ্যমানতা",
  "dock.visibilityAlways": "সবসময় চালু",
  "dock.visibilityFirstApp": "প্রথম অ্যাপে লুকায়",
  "dock.visibilityHidden": "সবসময় লুকানো",
  "dropbox.commandFailed": "Dropbox কমান্ড ব্যর্থ হয়েছে",
  "dropbox.daysAgo": "%1 দিন আগে",
  "dropbox.downloadingFiles": "%1টি ফাইল ডাউনলোড হচ্ছে",
  "dropbox.downloadingOne": "%1টি ফাইল ডাউনলোড হচ্ছে",
  "dropbox.etaDays": "%1 দিন",
  "dropbox.etaDaysOne": "%1 দিন",
  "dropbox.etaHours": "%1 ঘণ্টা",
  "dropbox.etaHoursOne": "%1 ঘণ্টা",
  "dropbox.etaMinutes": "%1 মিনিট",
  "dropbox.etaMinutesOne": "%1 মিনিট",
  "dropbox.etaSeconds": "%1 সেকেন্ড",
  "dropbox.etaSecondsOne": "%1 সেকেন্ড",
  "dropbox.hoursAgo": "%1 ঘণ্টা আগে",
  "dropbox.installHelp": "সার্ভিস মেনু থেকে Dropbox ইনস্টল করুন",
  "dropbox.justNow": "এইমাত্র",
  "dropbox.login": "Dropbox-এ লগইন করুন",
  "dropbox.loginFailed": "Dropbox লগইন ব্যর্থ",
  "dropbox.loginHelp": "প্রমাণীকরণ প্রক্রিয়া শুরু করুন",
  "dropbox.minutesAgo": "%1মি আগে",
  "dropbox.monthsAgo": "%1মাস আগে",
  "dropbox.noFiles": "সিঙ্ক করা ফাইল পাওয়া যায়নি।",
  "dropbox.notInstalled": "Dropbox CLI ইনস্টল করা নেই",
  "dropbox.openedLogin": "Dropbox লগইন খোলা হয়েছে",
  "dropbox.pauseSyncing": "সিঙ্ক বিরতি দিন",
  "dropbox.phrase1": "ফাইল গোছানো",
  "dropbox.phrase10": "বিশৃঙ্খলা সাজানো",
  "dropbox.phrase2": "ডেটা ছড়ানো",
  "dropbox.phrase3": "ফোল্ডার ওলটপালট",
  "dropbox.phrase4": "বাইট বাক্সবন্দি",
  "dropbox.phrase5": "জিনিস সাজানো",
  "dropbox.phrase6": "গোপন সিঙ্ক",
  "dropbox.phrase7": "প্যাকেট বাঁধা",
  "dropbox.phrase8": "স্মৃতি সরানো",
  "dropbox.phrase9": "সংশোধন সামলানো",
  "dropbox.recentFiles": "সাম্প্রতিক ফাইল",
  "dropbox.resumeSyncing": "সিঙ্ক আবার শুরু করুন",
  "dropbox.startingLogin": "Dropbox লগইন শুরু হচ্ছে…",
  "dropbox.statusParseFailed": "Dropbox-এর অবস্থা পার্স করা যায়নি",
  "dropbox.statusReadFailed": "Dropbox-এর অবস্থা পড়া যায়নি",
  "dropbox.stored": "সংরক্ষিত",
  "dropbox.syncing": "সিঙ্ক হচ্ছে…",
  "dropbox.syncingFiles": "%1টি ফাইল সিঙ্ক হচ্ছে",
  "dropbox.syncingOne": "%1টি ফাইল সিঙ্ক হচ্ছে",
  "dropbox.syncingPaused": "সিঙ্ক বিরতিতে",
  "dropbox.title": "Dropbox",
  "dropbox.unknownTime": "অজানা সময়",
  "dropbox.untitled": "শিরোনামহীন",
  "dropbox.uploadingFiles": "%1টি ফাইল আপলোড হচ্ছে",
  "dropbox.uploadingOne": "%1টি ফাইল আপলোড হচ্ছে",
  "dropbox.usedOfQuota": "%2-এর মধ্যে %1",
  "dropbox.yearsAgo": "%1বছর আগে",
  "elsewhen.addCity": "+  শহর যোগ করুন",
  "elsewhen.badgeHome": "বাড়ি",
  "elsewhen.badgeTracked": "ট্র্যাক করা",
  "elsewhen.clock": "ঘড়ি",
  "elsewhen.dateFormat": "ddd d MMM",
  "elsewhen.daysAhead": {
    "one": "+%1 দিন",
    "other": "+%1 দিন"
  },
  "elsewhen.daysBehind": {
    "one": "-%1 দিন",
    "other": "-%1 দিন"
  },
  "elsewhen.daysShort": "%1দিন",
  "elsewhen.editPeople": "কে কে এখানে",
  "elsewhen.here": "এখানে এখন %1",
  "elsewhen.hereIn": "%2-এ এখানে এখন %1",
  "elsewhen.hoursShort": "%1ঘ",
  "elsewhen.jumpToCity": "শহরে যান",
  "elsewhen.loadingCities": "শহর লোড হচ্ছে…",
  "elsewhen.loadingZones": "সময় অঞ্চল লোড হচ্ছে…",
  "elsewhen.minutesShort": "%1মি",
  "elsewhen.peoplePlaceholder": "নাম বা @github হ্যান্ডল, কমা দিয়ে আলাদা করুন",
  "elsewhen.remove": "সরান",
  "elsewhen.searchCities": "শহর খুঁজুন…",
  "elsewhen.searchingPlaces": "জায়গা খোঁজা হচ্ছে…",
  "elsewhen.sunriseAt": "সূর্যোদয় %1",
  "elsewhen.sunsetAt": "সূর্যাস্ত %1",
  "elsewhen.timezoneChanged": "এখন %1-এ আছেন, ঘড়ি %2 অনুযায়ী চলছে",
  "elsewhen.timezoneFailed": "ঘড়ি %1-এ সরানো যায়নি",
  "elsewhen.tomorrow": "আগামীকাল",
  "elsewhen.whereAreYou": "আপনি কোথায়?",
  "elsewhen.world": "বিশ্ব",
  "elsewhen.worldClock": "বিশ্ব ঘড়ি",
  "elsewhen.yesterday": "গতকাল",
  "emojis.noMatches": "“%1”-এর জন্য কোনো মিল নেই",
  "emojis.search": "ইমোজি খুঁজুন…",
  "fingerprint.allEnrolled": "দশটি আঙুলই নিবন্ধিত",
  "fingerprint.authorize": "ফিঙ্গারপ্রিন্ট প্রমাণীকরণ সেটআপ করুন",
  "fingerprint.done": "ফিঙ্গারপ্রিন্ট নিবন্ধিত হয়েছে",
  "fingerprint.failDenied": "অনুমোদন প্রত্যাখ্যাত হয়েছে",
  "fingerprint.failDisconnected": "রিডারের সংযোগ বিচ্ছিন্ন হয়েছে",
  "fingerprint.failDuplicate": "ওই আঙুলটি ইতিমধ্যে নিবন্ধিত",
  "fingerprint.failEnroll": "শেষ হওয়ার আগেই স্ক্যান বন্ধ হয়ে গেছে",
  "fingerprint.failFull": "রিডারে আর কোনো ফিঙ্গারপ্রিন্টের জায়গা নেই",
  "fingerprint.failNoMatch": "নতুন ফিঙ্গারপ্রিন্ট যাচাই হয়নি, তাই আর কিছু পরিবর্তন হয়নি",
  "fingerprint.failNoReader": "কোনো ফিঙ্গারপ্রিন্ট রিডার পাওয়া যায়নি",
  "fingerprint.failStopped": "ফিঙ্গারপ্রিন্ট সেটআপ অপ্রত্যাশিতভাবে বন্ধ হয়ে গেছে",
  "fingerprint.preparing": "রিডার প্রস্তুত করা হচ্ছে",
  "fingerprint.retryAgain": "ওটা পড়া যায়নি, আবার চেষ্টা করুন",
  "fingerprint.retryCenter": "মাঝখানে নয়: সেন্সরের মাঝখান ব্যবহার করুন",
  "fingerprint.retryFast": "খুব দ্রুত হয়েছে, আবার চেষ্টা করুন",
  "fingerprint.retryLift": "সেন্সর থেকে আঙুল তুলুন, তারপর আবার চেষ্টা করুন",
  "fingerprint.retryNoMatch": "মিলেনি, আবার চেষ্টা করুন",
  "fingerprint.retryShort": "খুব সংক্ষিপ্ত হয়েছে, আবার চেষ্টা করুন",
  "fingerprint.secure": "আপনার সিস্টেম সুরক্ষিত করা হচ্ছে",
  "fingerprint.swipe": "সেন্সরের উপর দিয়ে সোয়াইপ করুন",
  "fingerprint.swipeAgain": "আবার সোয়াইপ করুন",
  "fingerprint.touch": "সেন্সরে স্পর্শ করুন",
  "fingerprint.touchAgain": "তুলে আবার স্পর্শ করুন",
  "fingerprint.verifySwipe": "যাচাই করতে আরেকবার সোয়াইপ করুন",
  "fingerprint.verifyTouch": "যাচাই করতে আরেকবার স্পর্শ করুন",
  "imagePicker.deleteTheme": "আপনি কি %1 মুছে ফেলতে চান?",
  "localModels.contextFact": "%1K কনটেক্সট",
  "localModels.installingMeter": "ইনস্টল হচ্ছে",
  "localModels.linkOffer": "%1 এই Spark-এর সঙ্গে কেবলে যুক্ত",
  "localModels.linkOfferUnnamed": "আরেকটি DGX Spark এর সঙ্গে কেবলে যুক্ত",
  "localModels.linkSetUp": "দুটো জুড়ে মডেল চালাতে দুটোই সেট আপ করুন",
  "localModels.loadingMeter": "লোড হচ্ছে",
  "localModels.memoryFact": "%1 GiB মেমরি",
  "localModels.networkPairFailed": "%1-এর সঙ্গে পেয়ার করা যায়নি",
  "localModels.networkPairing": "%1-এর সঙ্গে পেয়ার করা হচ্ছে…",
  "localModels.networkShare": "আপনার tailnet-এ শেয়ার করুন",
  "localModels.networkSharedUsers": {
    "one": "%1 জন ব্যবহারকারীর সঙ্গে শেয়ার করা · শেয়ার বন্ধ করুন",
    "other": "%1 জন ব্যবহারকারীর সঙ্গে শেয়ার করা · শেয়ার বন্ধ করুন"
  },
  "localModels.networkStopSharing": "আপনার tailnet-এ শেয়ার করা আছে · শেয়ার বন্ধ করুন",
  "localModels.notEnoughMemory": "পর্যাপ্ত মেমরি নেই",
  "localModels.recommended": "প্রস্তাবিত",
  "localModels.removingMeter": "সরানো হচ্ছে",
  "localModels.setupFailed": "সেট আপ ব্যর্থ হয়েছে",
  "localModels.showLogsTip": "টার্মিনালে এই মডেলের লগ খুলুন",
  "localModels.speedFact": "%1 tok/s",
  "localModels.start": "চালু করুন",
  "localModels.stop": "বন্ধ করুন",
  "localModels.stoppingMeter": "বন্ধ হচ্ছে",
  "localModels.update": "আপডেট উপলব্ধ · মডেল পুনরায় চালু হবে",
  "localModels.updateDownloadGb": "আপডেট উপলব্ধ · %1 GB ডাউনলোড · মডেল পুনরায় চালু হবে",
  "localModels.updateDownloadMb": "আপডেট উপলব্ধ · %1 MB ডাউনলোড · মডেল পুনরায় চালু হবে",
  "localModels.updating": "আপডেট করা হচ্ছে",
  "lock.authenticationFailed": "প্রমাণীকরণ ব্যর্থ হয়েছে (%1)",
  "lock.checking": "যাচাই হচ্ছে…",
  "lock.enterPassword": "পাসওয়ার্ড দিন",
  "lock.fingerprintUnavailable": "ফিঙ্গারপ্রিন্ট রিডার পাওয়া যাচ্ছে না",
  "media.mediaSource": "মিডিয়ার উৎস",
  "media.next": "পরবর্তী",
  "media.nothingPlaying": "কিছুই চলছে না",
  "media.pause": "বিরতি",
  "media.play": "চালান",
  "media.playPause": "চালান/বিরতি",
  "media.previous": "আগের",
  "media.source": "উৎস",
  "menu.inputPrompt": "ইনপুট",
  "menu.nothingHere": "এখানে এখনো কিছু নেই",
  "menu.powerProfileBalanced": "ভারসাম্যপূর্ণ",
  "menu.powerProfilePerformance": "পারফরম্যান্স",
  "menu.powerProfilePowerSaver": "বিদ্যুৎ সাশ্রয়ী",
  "menu.selectPrompt": "নির্বাচন করুন",
  "menu.selectedCount": {
    "one": "%1টি নির্বাচিত",
    "other": "%1টি নির্বাচিত"
  },
  "monitor.brightness": "উজ্জ্বলতা",
  "monitor.builtInDisplay": "অন্তর্নির্মিত ডিসপ্লে",
  "monitor.display": "ডিসপ্লে",
  "monitor.extend": "বিস্তৃত",
  "monitor.layout": "লেআউট",
  "monitor.layoutHint": "ctrl+arrows বা টেনে সাজান · r দিয়ে ঘোরান",
  "monitor.mirror": "মিরর",
  "monitor.refreshRate": "রিফ্রেশ রেট",
  "monitor.resolution": "রেজোলিউশন",
  "monitor.rotate180": "180°",
  "monitor.rotate270": "270°",
  "monitor.rotate90": "90°",
  "monitor.rotateHint": "r বা right-click দিয়ে ঘোরান",
  "monitor.rotateNormal": "স্বাভাবিক",
  "monitor.scale": "স্কেল",
  "monitor.textSize": "টেক্সট সাইজ",
  "multiSelect.exited": "অপশন কমান্ড %1 নিয়ে বেরিয়ে গেছে",
  "multiSelect.invalidJson": "অপশন কমান্ড অবৈধ JSON পাঠিয়েছে",
  "multiSelect.selectedCount": {
    "one": "%1টি নির্বাচিত",
    "other": "%1টি নির্বাচিত"
  },
  "multiSelect.timedOut": "অপশন কমান্ডের সময় শেষ",
  "mv7plus.compressorDesc": "নরম ও জোরালো কথার ব্যবধান সমান করে",
  "mv7plus.compressorHeavy": "ভারী",
  "mv7plus.compressorLabel": "কম্প্রেসর",
  "mv7plus.compressorLight": "হালকা",
  "mv7plus.compressorMedium": "মাঝারি",
  "mv7plus.compressorOff": "বন্ধ",
  "mv7plus.denoiserDesc": "রিয়েল টাইমে স্থির ব্যাকগ্রাউন্ড ও কক্ষের শব্দ দমন করে",
  "mv7plus.denoiserLabel": "ডিনয়েজার",
  "mv7plus.errorPermission": "MV7+ HID ডিভাইস খোলা যাচ্ছে না। %1 পরীক্ষা করুন।",
  "mv7plus.gainLabel": "গেইন",
  "mv7plus.gainValue": "%1 dB",
  "mv7plus.heroTitle": "Shure MV7+",
  "mv7plus.hpf150": "150 Hz",
  "mv7plus.hpf75": "75 Hz",
  "mv7plus.hpfDesc": "নির্বাচিত ফ্রিকোয়েন্সির নিচে নিম্ন-ফ্রিকোয়েন্সির গমগম শব্দ কেটে দেয়",
  "mv7plus.hpfLabel": "হাই-পাস ফিল্টার",
  "mv7plus.hpfOff": "বন্ধ",
  "mv7plus.limiterDesc": "জোরালো কণ্ঠের চূড়ায় ক্লিপিং প্রতিরোধ করে",
  "mv7plus.limiterLabel": "লিমিটার",
  "mv7plus.metaAuto": "অটো লেভেল",
  "mv7plus.metaManual": "ম্যানুয়াল · %1 dB",
  "mv7plus.metaMuted": "মিউট করা",
  "mv7plus.modeAuto": "অটো লেভেল",
  "mv7plus.modeManual": "ম্যানুয়াল",
  "mv7plus.monitorMic": "মাইক",
  "mv7plus.monitorMicDesc": "হেডফোনে নিজের কণ্ঠ কতটা শুনবেন",
  "mv7plus.monitorPlayback": "প্লেব্যাক",
  "mv7plus.monitorPlaybackDesc": "হেডফোনে কম্পিউটারের অডিও কতটা শুনবেন",
  "mv7plus.mute": "মাইক্রোফোন মিউট করুন",
  "mv7plus.percentValue": "%1%",
  "mv7plus.popperDesc": "ডিজিটালভাবে তীব্র P ও B প্লোসিভ নরম করে",
  "mv7plus.popperLabel": "পপার স্টপার",
  "mv7plus.presetFactory": "ফ্যাক্টরি ডিফল্ট",
  "mv7plus.presetFactoryDesc": "অটো লেভেল, ফ্ল্যাট টোন এবং পূর্ণ মনিটর লেভেল",
  "mv7plus.presetNeutral": "নিউট্রাল (DSP বন্ধ)",
  "mv7plus.presetNeutralDesc": "সব প্রসেসর বন্ধসহ ম্যানুয়াল লেভেল",
  "mv7plus.reverbHall": "হল",
  "mv7plus.reverbIntensity": "তীব্রতা",
  "mv7plus.reverbLabel": "রিভার্ব",
  "mv7plus.reverbMonitor": "সরাসরি মনিটর",
  "mv7plus.reverbMonitorDesc": "মাইক্রোফোনের হেডফোন জ্যাকে রিভার্ব শুনুন",
  "mv7plus.reverbOutputDesc": "মাইক্রোফোন সিগন্যালে রুম রিভার্ব যোগ করুন",
  "mv7plus.reverbPlate": "প্লেট",
  "mv7plus.reverbStudio": "স্টুডিও",
  "mv7plus.reverbType": "ধরন",
  "mv7plus.sectionDsp": "কণ্ঠ প্রসেসিং",
  "mv7plus.sectionLevel": "লেভেল",
  "mv7plus.sectionMonitor": "মনিটর মিক্স",
  "mv7plus.sectionPresets": "প্রিসেট",
  "mv7plus.toneBright": "উজ্জ্বল +%1%",
  "mv7plus.toneDark": "গাঢ় %1%",
  "mv7plus.toneLabel": "টোন",
  "mv7plus.toneNatural": "স্বাভাবিক",
  "mv7plus.tooltipLive": "Shure MV7+ · %1",
  "mv7plus.tooltipMuted": "Shure MV7+ · মিউট করা",
  "mv7plus.unmute": "মাইক্রোফোন আনমিউট করুন",
  "network.automatic": "স্বয়ংক্রিয়",
  "network.bandAuto": "স্বয়ংক্রিয়",
  "network.bandAutoTooltip": "Wi-Fi-কে ব্যান্ড বেছে নিতে দিন",
  "network.connect": "সংযোগ করুন",
  "network.connected": "সংযুক্ত",
  "network.connecting": "সংযোগ হচ্ছে…",
  "network.connectionFailed": "সংযোগ ব্যর্থ",
  "network.copyGateway": "গেটওয়ে কপি করুন",
  "network.copyIp": "IP কপি করুন",
  "network.copyToClipboard": "ক্লিপবোর্ডে কপি করুন",
  "network.disconnected": "সংযোগ বিচ্ছিন্ন",
  "network.disconnecting": "সংযোগ বিচ্ছিন্ন হচ্ছে…",
  "network.dnsCustom": "কাস্টম",
  "network.dnsFromDhcp": "DHCP থেকে DNS ব্যবহার করুন",
  "network.dnsProvider": "DNS সরবরাহকারী",
  "network.downloaded": "ডাউনলোড করা",
  "network.ethernet": "Ethernet",
  "network.failed": "ব্যর্থ",
  "network.failedToConnect": "সংযোগ করতে ব্যর্থ",
  "network.forgetNetwork": "নেটওয়ার্ক ভুলে যান",
  "network.forgetting": "ভুলে যাচ্ছে…",
  "network.gateway": "গেটওয়ে",
  "network.hidden": "লুকানো",
  "network.hidePassword": "পাসওয়ার্ড লুকান",
  "network.identity": "পরিচয় (user@domain)",
  "network.ipAddress": "IP ঠিকানা",
  "network.knownNetworks": "পরিচিত নেটওয়ার্ক",
  "network.limitedAccess": "সীমিত ইন্টারনেট অ্যাক্সেস",
  "network.limitedAccessHeader": "সীমিত ইন্টারনেট অ্যাক্সেস",
  "network.networkLost": "নেটওয়ার্ক হারিয়ে গেছে",
  "network.noConnection": "কোনো সংযোগ নেই",
  "network.notConnected": "সংযুক্ত নয়",
  "network.openCaptivePortal": "নেটওয়ার্কে সাইন-ইন করুন",
  "network.otherNetworks": "অন্যান্য নেটওয়ার্ক",
  "network.packetLoss": "প্যাকেট হারানো",
  "network.passphrase": "পাসফ্রেজ",
  "network.passphraseRequired": "পাসফ্রেজ প্রয়োজন",
  "network.phrase1": "বিট বুনছে",
  "network.phrase2": "প্যাকেট সামলাচ্ছে",
  "network.phrase3": "ফ্রেম সাজাচ্ছে",
  "network.phrase4": "বাইট টানছে",
  "network.phrase5": "টুকরো এগিয়ে দিচ্ছে",
  "network.phrase6": "ধাক্কা গুনছে",
  "network.phrase7": "আলো বাঁকাচ্ছে",
  "network.ping": "Ping",
  "network.receiving": "পাচ্ছে",
  "network.runSpeedTest": "গতি পরীক্ষা করুন",
  "network.scanningWifi": "Wi-Fi স্ক্যান হচ্ছে…",
  "network.sending": "পাঠাচ্ছে",
  "network.setCustomDns": "কাস্টম DNS সার্ভার সেট করুন",
  "network.setDnsTo": "DNS %1-এ সেট করুন",
  "network.showPassword": "পাসওয়ার্ড দেখান",
  "network.showQrCode": "QR কোড দেখান",
  "network.signInRequired": "সাইন-ইন প্রয়োজন",
  "network.signInToNetwork": "এই নেটওয়ার্কে সাইন-ইন করুন",
  "network.stayOnBand": "%1-এ থাকুন",
  "network.timedOutConnecting": "সংযোগ করতে সময় শেষ",
  "network.timedOutDisconnecting": "বিচ্ছিন্ন করতে সময় শেষ",
  "network.timedOutForgetting": "ভুলে যাওয়ার সময়সীমা শেষ",
  "network.timeout": "সময়সীমা শেষ",
  "network.turnWifiOff": "Wi-Fi বন্ধ করুন",
  "network.turnWifiOn": "Wi-Fi চালু করুন",
  "network.uploaded": "আপলোড করা",
  "network.wifiBand": "Wi-Fi ব্যান্ড",
  "network.wifiBandCurrent": "Wi-Fi ব্যান্ড: %1",
  "network.wrongPassword": "ভুল পাসওয়ার্ড",
  "notifications.copyCode": "কোড কপি করুন",
  "notifications.copyThisCode": "%1 কপি করুন",
  "notifications.minutesAgo": "%1মিনিট",
  "notifications.noneRecent": "সাম্প্রতিক বিজ্ঞপ্তি নেই",
  "notifications.redactedBody": "কোড লুকানো আছে",
  "notifications.redactedSummary": "যাচাইকরণের বিজ্ঞপ্তি",
  "notifications.yesterday": "গতকাল",
  "polkit.authenticationNeeded": "প্রমাণীকরণ প্রয়োজন...",
  "polkit.authorizeAgentCommand": "%1-কে কমান্ড চালানোর অনুমতি দিন",
  "polkit.authorizeCommand": "কমান্ড চালানোর অনুমতি দিন",
  "polkit.authorizeFormatting": "%1 ফরম্যাট করার অনুমতি দিন",
  "polkit.checking": "যাচাই হচ্ছে...",
  "polkit.enterPassword": "পাসওয়ার্ড দিন",
  "polkit.unlockDrive": "%1 আনলক করুন",
  "polkit.wrong": "ভুল",
  "power.battery": "ব্যাটারি",
  "power.batteryHealth": "ব্যাটারির স্বাস্থ্য",
  "power.batterySize": "ব্যাটারির সাইজ",
  "power.batteryState": "ব্যাটারির অবস্থা",
  "power.chargeCycles": "চার্জ সাইকেল",
  "power.chargeLimit": "চার্জ সীমা",
  "power.chargeLimitFailed": "চার্জ সীমা আপডেট করা যায়নি",
  "power.chargeLimitSection": "চার্জ সীমা",
  "power.charging": "চার্জ হচ্ছে",
  "power.chargingPhrase1": "শক্তি ভরছে",
  "power.chargingPhrase2": "ইলেকট্রন ঢুকছে",
  "power.chargingPhrase3": "রস ঢালছে",
  "power.chargingPhrase4": "ওয়াট জমাচ্ছে",
  "power.chargingPhrase5": "জুল মজুত করছে",
  "power.chargingPhrase6": "ভোল্ট শুষছে",
  "power.chargingPhrase7": "সঞ্চয় ভরছে",
  "power.chargingPhrase8": "অ্যাম্পে ভিজছে",
  "power.chargingPhrase9": "কিলোওয়াট টানছে",
  "power.discharging": "ডিসচার্জ হচ্ছে",
  "power.dischargingPhrase1": "শক্তি গিলছে",
  "power.dischargingPhrase2": "জুল খরচাচ্ছে",
  "power.dischargingPhrase3": "ওয়াট ফুরাচ্ছে",
  "power.dischargingPhrase4": "ইলেকট্রন পোড়াচ্ছে",
  "power.dischargingPhrase5": "চার্জ চুমুকাচ্ছে",
  "power.dischargingPhrase6": "কুলম্ব খরচাচ্ছে",
  "power.dischargingPhrase7": "অ্যাম্প ঝরছে",
  "power.dischargingPhrase8": "ভোল্ট গিলছে",
  "power.dischargingPhrase9": "সঞ্চয় চিবোচ্ছে",
  "power.fullyCharged": "সম্পূর্ণ চার্জ",
  "power.holding": "চার্জ ধরে আছে",
  "power.holdingAt": "%1-এ ধরে আছে",
  "power.lastSleep": "শেষ স্লিপ",
  "power.onBattery": "ব্যাটারিতে চলছে",
  "power.powerProfile": "পাওয়ার প্রোফাইল",
  "power.profileBalanced": "ভারসাম্য",
  "power.profilePerformance": "কর্মক্ষমতা",
  "power.profilePowerSaver": "সাশ্রয়ী",
  "power.shallowSleep": "শেষ স্লিপ গভীর হয়নি (S0ix %1)",
  "power.threshold": "থ্রেশোল্ড",
  "power.timeLeft": "বাকি সময়",
  "power.timeToFull": "পূর্ণ হতে সময়",
  "power.topUpOnce": "একবার 100% চার্জ করুন",
  "power.toppingUpNext": "পরেরবার 100% চার্জ হবে",
  "power.toppingUpOnce": "একবার 100% পর্যন্ত চার্জ হচ্ছে",
  "reminders.invalidBody": "মিনিটের সংখ্যা লিখুন",
  "reminders.invalidTitle": "অবৈধ রিমাইন্ডার",
  "reminders.messagePrompt": "রিমাইন্ডারের বার্তা...",
  "reminders.minutesPrompt": "কত মিনিটে মনে করাবেন...",
  "speedtest.download": "ডাউনলোড",
  "speedtest.failed": "গতি পরীক্ষা ব্যর্থ",
  "speedtest.measureAgain": "আবার মাপুন",
  "speedtest.measureAgainVia": "%1 দিয়ে আবার মাপুন",
  "speedtest.runAgain": "আবার চালান",
  "speedtest.upload": "আপলোড",
  "tailscale.account": "অ্যাকাউন্ট",
  "tailscale.authorizationFailed": "Tailscale অনুমোদন ব্যর্থ",
  "tailscale.authorizeDevice": "এই ডিভাইসটি অনুমোদন করুন",
  "tailscale.authorizeHelp": "এই ব্যবহারকারীকে এই Tailscale প্রোফাইল চালানোর অনুমতি দিন",
  "tailscale.authorizeOperator": "Tailscale অপারেটর অনুমোদন করুন",
  "tailscale.authorizeToShowConnections": "সংযোগ দেখাতে Tailscale অপারেটর অনুমোদন করুন",
  "tailscale.authorizingOperator": "Tailscale অপারেটর অনুমোদন করা হচ্ছে...",
  "tailscale.chooseMullvadRegion": "Mullvad অঞ্চল বেছে নিন",
  "tailscale.commandFailed": "Tailscale কমান্ড ব্যর্থ",
  "tailscale.connect": "সংযোগ করুন",
  "tailscale.connections": "সংযোগসমূহ",
  "tailscale.disconnect": "সংযোগ বিচ্ছিন্ন করুন",
  "tailscale.disconnectedMeta": "Tailscale সংযোগ বিচ্ছিন্ন আছে",
  "tailscale.exitNodeFailed": "এক্সিট নোড নির্বাচন ব্যর্থ হয়েছে",
  "tailscale.exitNodes": "এক্সিট নোডসমূহ",
  "tailscale.listConnectionsFailed": "Tailscale সংযোগের তালিকা করা যায়নি",
  "tailscale.loadingMachines": "মেশিন লোড হচ্ছে…",
  "tailscale.loginLinkUnavailable": "Tailscale লগইন লিংক এখনো পাওয়া যায়নি",
  "tailscale.machines": "মেশিনসমূহ",
  "tailscale.machinesCount": "মেশিন · %1",
  "tailscale.machinesFiltered": "মেশিন · %2-এর মধ্যে %1",
  "tailscale.noMachines": "এই tailnet-এ কোনো মেশিন পাওয়া যায়নি।",
  "tailscale.noMatchingMachines": "কোনো মেশিন মিলছে না।",
  "tailscale.noRegions": "কোনো Mullvad অঞ্চল পাওয়া যায়নি।",
  "tailscale.notInstalled": "Tailscale CLI ইনস্টল করা নেই বা PATH-এ নেই।",
  "tailscale.operatorAuthorized": "Tailscale অপারেটর অনুমোদিত হয়েছে",
  "tailscale.phrase1": "সংযোগ এনক্রিপ্ট করছি",
  "tailscale.phrase10": "মেশিনে নজর রাখছি",
  "tailscale.phrase2": "গোপন বার্তা পাঠাচ্ছি",
  "tailscale.phrase3": "তার পাহারা দিচ্ছি",
  "tailscale.phrase4": "প্যাকেট বুনছি",
  "tailscale.phrase5": "টানেল ঝকঝকে করছি",
  "tailscale.phrase6": "রুট লুকাচ্ছি",
  "tailscale.phrase7": "পোর্ট সিল করছি",
  "tailscale.phrase8": "tailnet সাজাচ্ছি",
  "tailscale.phrase9": "চাবি এলোমেলো করছি",
  "tailscale.renameConnection": "সংযোগের নাম বদলান",
  "tailscale.renameFailed": "Tailscale সংযোগের নাম বদলানো যায়নি",
  "tailscale.searchMachines": "মেশিন খুঁজুন  ( / )",
  "tailscale.searchRegions": "অঞ্চল খুঁজুন",
  "tailscale.sendFiles": "ফাইল পাঠান",
  "tailscale.startingLogin": "Tailscale লগইন শুরু হচ্ছে…",
  "tailscale.statusParseFailed": "tailscale status পার্স করা ব্যর্থ হয়েছে",
  "tailscale.switchFailed": "অ্যাকাউন্ট বদল ব্যর্থ হয়েছে",
  "tailscale.turnOff": "Tailscale বন্ধ করুন",
  "tailscale.turnOn": "Tailscale চালু করুন",
  "tailscale.unknown": "অজানা",
  "tailscale.unknownAccount": "অজানা অ্যাকাউন্ট",
  "tailscale.upFailed": "tailscale up ব্যর্থ হয়েছে",
  "tray.empty": "কোনো ট্রে আইটেম রিপোর্ট করছে না।",
  "tray.help": "পিন করা আইকন সবসময় দেখা যায়। লুকানো আইকন কখনো দেখা যায় না।",
  "tray.hide": "লুকান",
  "tray.pin": "পিন করুন",
  "tray.show": "দেখান",
  "tray.title": "ট্রে আইকন",
  "tray.unknown": "অজানা",
  "tray.unpin": "আনপিন করুন",
  "weather.feels": "অনুভূতি",
  "weather.fetching": "পূর্বাভাস আনা হচ্ছে…",
  "weather.humid": "আর্দ্রতা",
  "weather.searchCity": "শহর খুঁজুন",
  "weather.useAutoLocation": "স্বয়ংক্রিয় অবস্থান ব্যবহার করুন",
  "weather.wind": "বাতাস",
  "wifiqr.generateFailed": "Wi-Fi QR কোড তৈরি করা যায়নি",
  "wifiqr.generating": "QR কোড তৈরি হচ্ছে…",
  "wifiqr.passwordFailed": "Wi-Fi পাসওয়ার্ড পড়া যায়নি",
  "wifiqr.scanToJoin": "নেটওয়ার্কে যোগ দিতে স্ক্যান করুন",
  "wifiqr.showPassword": "পাসওয়ার্ড দেখান"
}
ESHOS_FILE
