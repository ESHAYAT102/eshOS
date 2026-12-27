#!/usr/bin/bash
# eshOS 6.5
# - Every spinner is now the three rising dots.
# - Escape closes an open panel without stopping Pilot.
set -euo pipefail

# put <mode> <file>: replaces it with what is on stdin.
put() { install -Dm"$1" /dev/stdin "$2"; }

# source: desktop/shell/Ui/MultiSelect.qml
put 644 /usr/share/eshos/shell/Ui/MultiSelect.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Controls as QQC
import QtQuick.Window
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons

// Searchable multi-select dropdown. Trigger shape matches Dropdown /
// SearchableDropdown; the popup shows a search field, an optional refresh
// button, and a checkbox list. Click rows to toggle. Use when callers
// need to pick zero or more items from a (possibly long, possibly
// dynamic) list.
//
// Options are either:
//   - static `options`: string[] or [{ value, label, description? }]
//   - dynamic `optionsCommand`: argv array. The command's stdout is
//     parsed as JSON when it trims to start with `[`, otherwise as
//     one option per non-empty newline. Re-runs whenever the popup opens
//     and via the refresh button.
//
// `values` is the persisted selection — always an array of strings.
// Emits `changed(values)` whenever the selection mutates.
Item {
  id: root

  property string label: ""
  property var values: []
  property var options: []
  property var optionsCommand: []
  property string optionsCommandCwd: ""
  property string placeholderText: Commons.I18n.t("common.search")
  property string emptyText: Commons.I18n.t("common.noOptions")
  property string noSelectionText: Commons.I18n.t("common.noneSelected")
  property string triggerLabel: ""
  property bool showLabel: true

  property color foreground: Commons.Colors.popups.text
  property color background: Commons.Colors.popups.background
  property color popupBorder: Commons.Colors.popups.border
  property color accent: Commons.Colors.accent
  readonly property var popupBorderSpec: Border.localOrSurfaceSpec("popups", "border", popupBorder, Commons.Colors.popups.border, Style.normalBorderWidth)
  property string fontFamily: Style.font.family
  property int rowHeight: Style.spacing.controlHeight
  property int popupRowHeight: Style.spacing.popupRowHeight
  property int popupMinHeight: Style.spacing.searchablePopupMinHeight

  property bool hasCursor: false

  readonly property bool popupOpen: popup.opened
  function open() { popup.open() }
  function close() { popup.close() }
  function toggle() { popup.opened ? popup.close() : popup.open() }

  signal changed(var values)
  signal hovered(bool isHovered)

  // Loaded options after merging static + dynamic. Always normalized
  // into the [{ value, label, description }] shape for delegate use.
  property var resolvedOptions: []
  property bool loadingOptions: false
  property string optionsError: ""

  function normalizeOption(o) {
    if (o && typeof o === "object") {
      return {
        value: String(o.value),
        label: String(o.label !== undefined ? o.label : o.value),
        description: o.description ? String(o.description) : ""
      }
    }
    var s = String(o)
    return { value: s, label: s, description: "" }
  }

  // QML schema arrays sometimes arrive as JSValue lists that fail
  // `Array.isArray`. arrayFrom accepts anything array-like (`.length`
  // numeric) and returns a real JS array so the rest of the component can
  // rely on standard array operations.
  function arrayFrom(v) {
    if (!v || typeof v.length !== "number" || typeof v === "string") return []
    var out = []
    for (var i = 0; i < v.length; i++) out.push(v[i])
    return out
  }

  function normalizeAll(arr) {
    var out = []
    var src = arrayFrom(arr)
    var seen = ({})
    for (var i = 0; i < src.length; i++) {
      var n = normalizeOption(src[i])
      if (!n.value) continue
      if (seen[n.value]) continue
      seen[n.value] = true
      out.push(n)
    }
    return out
  }

  function valueSet() {
    var set = ({})
    var arr = arrayFrom(values)
    for (var i = 0; i < arr.length; i++) set[String(arr[i])] = true
    return set
  }

  function isSelected(value) {
    var set = valueSet()
    return !!set[String(value)]
  }

  function toggleValue(value) {
    var v = String(value)
    var arr = arrayFrom(values)
    var idx = arr.indexOf(v)
    if (idx === -1) arr.push(v)
    else arr.splice(idx, 1)
    root.values = arr
    root.changed(arr)
  }

  function selectionLabel() {
    var arr = arrayFrom(values)
    if (arr.length === 0) return ""
    var labels = []
    var byValue = ({})
    for (var i = 0; i < resolvedOptions.length; i++)
      byValue[resolvedOptions[i].value] = resolvedOptions[i].label
    for (var j = 0; j < arr.length; j++)
      labels.push(byValue[String(arr[j])] || String(arr[j]))
    if (labels.length <= 3) return labels.join(", ")
    return Commons.I18n.tn("multiSelect.selectedCount", arr.length).arg(Commons.I18n.formatNumber(arr.length))
  }

  property var filtered: resolvedOptions
  function recomputeFiltered() {
    var q = searchField.text.toLowerCase()
    if (!q) { filtered = resolvedOptions; return }
    var out = []
    for (var i = 0; i < resolvedOptions.length; i++) {
      var o = resolvedOptions[i]
      if (o.label.toLowerCase().indexOf(q) !== -1
          || o.description.toLowerCase().indexOf(q) !== -1
          || o.value.toLowerCase().indexOf(q) !== -1) out.push(o)
    }
    filtered = out
  }

  function rebuildFromStatic() {
    resolvedOptions = normalizeAll(options)
    recomputeFiltered()
  }

  // Parse stdout from a dynamic optionsCommand into `{ options, error }`.
  // Output starting with `[` is parsed strictly as JSON — a malformed array
  // surfaces as an error rather than silently falling back to newline
  // parsing, which would render the broken text as a literal option label.
  // Output not starting with `[` is treated as one value per non-empty line.
  function parseCommandOutput(text) {
    var raw = String(text || "").trim()
    if (raw === "") return { options: [], error: "" }
    if (raw.charAt(0) === "[") {
      try {
        var parsed = JSON.parse(raw)
        return { options: parsed, error: "" }
      } catch (e) {
        return { options: [], error: Commons.I18n.t("multiSelect.invalidJson") }
      }
    }
    var out = []
    var lines = raw.split(/\r?\n/)
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim()
      if (line !== "") out.push(line)
    }
    return { options: out, error: "" }
  }

  // Monotonic request id so stale stdout/exit signals from a previous
  // refresh can't clobber the resolvedOptions of a newer refresh, and
  // a runaway command can be detected after a timeout.
  property int refreshSeq: 0
  property bool _completed: false
  property var activeProcess: null
  readonly property int refreshTimeoutMs: 6000

  function stopActiveProcess() {
    if (!activeProcess) return
    var proc = activeProcess
    activeProcess = null
    proc.running = false
    proc.destroy()
  }

  function refresh() {
    var cmd = arrayFrom(optionsCommand)
    if (cmd.length === 0) {
      refreshSeq++
      refreshTimeoutTimer.stop()
      stopActiveProcess()
      loadingOptions = false
      optionsError = ""
      rebuildFromStatic()
      return
    }
    var seq = ++refreshSeq
    loadingOptions = true
    optionsError = ""
    stopActiveProcess()
    activeProcess = optionsProcessComponent.createObject(root, {
      seq: seq,
      command: cmd,
      workingDirectory: optionsCommandCwd,
      running: true
    })
    refreshTimeoutTimer.restart()
  }

  Timer {
    id: refreshTimeoutTimer
    interval: root.refreshTimeoutMs
    repeat: false
    onTriggered: {
      if (!root.loadingOptions) return
      root.refreshSeq++
      root.stopActiveProcess()
      root.loadingOptions = false
      root.optionsError = Commons.I18n.t("multiSelect.timedOut")
    }
  }

  onOptionsChanged: if (arrayFrom(optionsCommand).length === 0) rebuildFromStatic()
  onOptionsCommandChanged: if (_completed) refresh()
  Component.onCompleted: {
    _completed = true
    refresh()
  }
  Component.onDestruction: {
    refreshTimeoutTimer.stop()
    stopActiveProcess()
  }

  // One Process per refresh with an immutable seq so buffered stdout/exit
  // signals from a canceled run can never finish a newer refresh.
  Component {
    id: optionsProcessComponent

    Process {
      id: proc
      required property int seq
      property bool streamDone: false
      property bool processExited: false
      property string collectedStdout: ""
      property int lastExitCode: 0

      function maybeFinish() {
        if (!streamDone || !processExited) return
        if (root.activeProcess === proc) root.activeProcess = null
        if (seq === root.refreshSeq) {
          refreshTimeoutTimer.stop()
          root.loadingOptions = false
          if (lastExitCode !== 0) {
            root.optionsError = Commons.I18n.t("multiSelect.exited").arg(Commons.I18n.formatNumber(lastExitCode))
          } else {
            var result = root.parseCommandOutput(collectedStdout)
            if (result.error) {
              root.optionsError = result.error
              root.resolvedOptions = root.normalizeAll(root.options)
            } else {
              var combined = root.arrayFrom(root.options)
              for (var j = 0; j < result.options.length; j++) combined.push(result.options[j])
              root.resolvedOptions = root.normalizeAll(combined)
            }
            root.recomputeFiltered()
          }
        }
        proc.destroy()
      }

      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: {
          proc.collectedStdout = text
          proc.streamDone = true
          proc.maybeFinish()
        }
      }

      onExited: function(exitCode, exitStatus) {
        proc.lastExitCode = exitCode
        proc.processExited = true
        proc.maybeFinish()
      }
    }
  }

  implicitWidth: Style.spacing.searchableDropdownWidth
  implicitHeight: showLabel && label !== "" ? rowHeight + Style.spacing.huge : rowHeight

  PointerMoveGate {
    id: pointerGate
    referenceItem: resultList
  }

  Column {
    anchors.fill: parent
    spacing: Style.spacing.labelGap

    Text {
      textFormat: Text.PlainText
      visible: root.showLabel && root.label !== ""
      text: root.label
      color: Qt.darker(root.foreground, 1.4)
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    BorderSurface {
      id: trigger
      width: parent.width
      height: root.rowHeight
      radius: Style.cornerRadius

      readonly property bool _focused: trigger.activeFocus
      readonly property bool _hot: triggerHover.hovered || root.hasCursor
      readonly property var _borderSpec: Border.controlSpec(trigger._focused ? "focus" : (trigger._hot ? "hover-cursor" : "normal"), root.foreground, root.accent)

      color: Style.controlFill(trigger._focused, trigger._hot, root.foreground, root.accent)
      borderSpec: _borderSpec

      activeFocusOnTab: true

      HoverHandler {
        id: triggerHover
        onHoveredChanged: root.hovered(hovered)
      }

      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
            || event.key === Qt.Key_Space || event.key === Qt.Key_Down || event.text === "j") {
          popup.opened ? popup.close() : popup.open()
          event.accepted = true
        } else if (event.key === Qt.Key_Escape && popup.opened) {
          popup.close(); event.accepted = true
        }
      }

      Text {
        textFormat: Text.PlainText
        anchors.left: parent.left
        anchors.right: chevron.left
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: trigger.borderLeft + Style.spacing.controlPaddingX
        anchors.rightMargin: trigger.borderRight + Style.spacing.md
        text: root.selectionLabel() || root.triggerLabel || root.noSelectionText
        color: root.selectionLabel() ? root.foreground : Qt.darker(root.foreground, 1.5)
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
      }

      Text {
        id: chevron
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.rightMargin: trigger.borderRight + Style.spacing.controlGap
        text: "󰅀"
        color: Qt.darker(root.foreground, 1.2)
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        // CloseOnPressOutsideParent treats a press on the trigger as inside,
        // so the popup is still open here and a second click collapses it
        // instead of reopening.
        onClicked: {
          trigger.forceActiveFocus()
          popup.opened ? popup.close() : popup.open()
        }
      }

      QQC.Popup {
        id: popup
        closePolicy: QQC.Popup.CloseOnPressOutsideParent | QQC.Popup.CloseOnEscape
        // Keep the trigger as the logical parent so CloseOnPressOutsideParent
        // treats a press on the trigger as inside, leaving the toggle to the
        // trigger's onClicked. The popup item is still rendered in the window
        // overlay, so it is not clipped by the trigger's ancestors. Position
        // and available height are recomputed on open and any time the
        // trigger's geometry changes, since a binding on mapToItem alone
        // won't reliably re-evaluate when ancestors scroll or resize.
        parent: trigger
        property real _anchorX: 0
        property real _anchorY: 0
        property real _availableBelow: 0
        readonly property var _windowItem: trigger.Window.window ? trigger.Window.window.contentItem : null
        readonly property real _windowHeight: _windowItem ? _windowItem.height : 0
        readonly property real _idealContent: resultList.contentHeight + Style.space(50)
        readonly property real _maxRowsHeight: root.popupRowHeight * 6 + 5 * Style.spacing.labelGap + Style.space(50)

        function reposition() {
          if (!parent) return
          var p = trigger.mapToItem(parent, 0, trigger.height + Style.spacing.xxs)
          _anchorX = p.x
          _anchorY = p.y
          // _anchorY is relative to the trigger; the clamp below needs the
          // anchor in window coordinates.
          var win = _windowItem ? trigger.mapToItem(_windowItem, 0, trigger.height + Style.spacing.xxs) : p
          _availableBelow = Math.max(0, _windowHeight - win.y - Style.space(12))
        }

        x: _anchorX
        y: _anchorY
        width: trigger.width
        // Clamp to whatever fits below the trigger; don't force popupMinHeight
        // when there isn't room, otherwise the popup overflows the window.
        implicitHeight: Math.min(_availableBelow, _idealContent, _maxRowsHeight)
        padding: Style.spacing.hairline
        leftPadding: Border.left(root.popupBorderSpec) + Style.spacing.hairline
        rightPadding: Border.right(root.popupBorderSpec) + Style.spacing.hairline
        topPadding: Border.top(root.popupBorderSpec) + Style.spacing.hairline
        bottomPadding: Border.bottom(root.popupBorderSpec) + Style.spacing.hairline
        focus: true

        Connections {
          target: trigger
          function onXChanged() { popup.reposition() }
          function onYChanged() { popup.reposition() }
          function onWidthChanged() { popup.reposition() }
          function onHeightChanged() { popup.reposition() }
        }

        background: BorderSurface {
          color: root.background
          borderSpec: root.popupBorderSpec
          radius: Style.cornerRadius
        }

        onOpened: {
          pointerGate.reset()
          reposition()
          searchField.text = ""
          root.refresh()
          root.recomputeFiltered()
          Qt.callLater(function() { searchField.forceActiveFocus() })
        }
        onClosed: searchField.text = ""

        contentItem: Column {
          spacing: 0

          Item {
            id: searchHeader
            width: parent.width
            height: root.popupRowHeight + Style.spacing.controlPaddingX

            Row {
              anchors.fill: parent
              anchors.margins: Style.spacing.md
              spacing: Style.spacing.rowGap

              TextField {
                id: searchField
                width: parent.width - refreshButton.width - parent.spacing
                height: parent.height
                placeholderText: root.placeholderText
                foreground: root.foreground
                accent: root.accent
                font.family: root.fontFamily
                font.pixelSize: Style.font.body

                onTextChanged: {
                  pointerGate.reset()
                  root.recomputeFiltered()
                  if (resultList.count > 0) resultList.currentIndex = 0
                }

                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Escape) {
                    popup.close(); event.accepted = true
                  } else if (event.key === Qt.Key_Down) {
                    if (resultList.count > 0) {
                      pointerGate.reset()
                      resultList.currentIndex = 0
                      resultList.forceActiveFocus()
                    }
                    event.accepted = true
                  } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    if (resultList.count > 0) {
                      resultList.currentIndex = 0
                      resultList.toggleCurrent()
                    }
                    event.accepted = true
                  }
                }
              }

              BorderSurface {
                id: refreshButton
                visible: root.arrayFrom(root.optionsCommand).length > 0
                enabled: !root.loadingOptions
                width: parent.height
                height: parent.height
                radius: Style.cornerRadius
                color: refreshHover.hovered
                  ? Style.hoverFillFor(root.foreground, root.accent)
                  : Style.normalFillFor(root.foreground, root.accent)
                borderSpec: refreshHover.hovered
                  ? Border.controlSpec("hover-cursor", root.foreground, root.accent)
                  : Border.controlSpec("normal", root.foreground, root.accent)

                Text {
                  textFormat: Text.PlainText
                  anchors.centerIn: parent
                  text: root.loadingOptions ? "" : "󰑐"
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body

                }

                WaveDots {
                  anchors.centerIn: parent
                  visible: root.loadingOptions
                  running: visible && !Style.reduceMotion
                  color: root.foreground
                  dot: Style.space(3)
                }

                HoverHandler { id: refreshHover }
                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.refresh()
                }
              }
            }
          }

          Rectangle {
            width: parent.width
            height: 1
            color: Util.alpha(root.foreground, 0.10)
          }

          Item {
            width: parent.width
            height: popup.height - searchHeader.height - Style.spacing.xxs - 1

            Text {
              textFormat: Text.PlainText
              anchors.centerIn: parent
              visible: resultList.count === 0
              text: root.loadingOptions ? Commons.I18n.t("common.loading") : (root.optionsError !== "" ? root.optionsError : root.emptyText)
              color: Qt.darker(root.foreground, 1.6)
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
            }

            ListView {
              id: resultList
              anchors.fill: parent
              spacing: Style.spacing.labelGap
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              model: root.filtered
              currentIndex: -1
              keyNavigationEnabled: false

              function toggleCurrent() {
                if (currentIndex < 0 || currentIndex >= root.filtered.length) return
                root.toggleValue(root.filtered[currentIndex].value)
              }

              WheelScroll {
                flickable: resultList
                stepHeight: root.popupRowHeight
                gate: pointerGate
              }

              Keys.priority: Keys.BeforeItem
              Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Escape) {
                  popup.close(); event.accepted = true
                } else if (event.key === Qt.Key_Down || event.text === "j") {
                  if (resultList.currentIndex >= resultList.count - 1) {
                    event.accepted = true; return
                  }
                  pointerGate.reset()
                  resultList.currentIndex = resultList.currentIndex + 1
                  event.accepted = true
                } else if (event.key === Qt.Key_Up || event.text === "k") {
                  if (resultList.currentIndex <= 0) {
                    searchField.forceActiveFocus()
                    event.accepted = true; return
                  }
                  pointerGate.reset()
                  resultList.currentIndex = resultList.currentIndex - 1
                  event.accepted = true
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                           || event.key === Qt.Key_Space) {
                  resultList.toggleCurrent(); event.accepted = true
                }
              }

              delegate: Rectangle {
                id: resultRow
                required property var modelData
                required property int index

                readonly property bool selected: root.isSelected(modelData.value)

                width: resultList.width
                height: Math.max(root.popupRowHeight, rowContent.implicitHeight + Style.spacing.rowPaddingX)
                color: index === resultList.currentIndex
                  ? Style.hoverFillFor(root.foreground, root.accent)
                  : "transparent"

                Row {
                  id: rowContent
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.spacing.controlPaddingX
                  anchors.rightMargin: Style.spacing.controlPaddingX
                  spacing: Style.spacing.rowGap

                  BorderSurface {
                    id: checkbox
                    width: Style.space(16)
                    height: Style.space(16)
                    radius: Math.max(2, Style.cornerRadius / 2)
                    anchors.verticalCenter: parent.verticalCenter
                    color: selected ? Style.selectedFillFor(root.foreground, root.accent) : "transparent"
                    borderSpec: selected
                      ? Border.controlSpec("selected", root.foreground, root.accent)
                      : Border.controlSpec("normal", root.foreground, root.accent)

                    Text {
                      anchors.centerIn: parent
                      visible: selected
                      text: "✓"
                      color: Style.selectedStateColor(root.foreground, root.accent)
                      font.family: root.fontFamily
                      font.pixelSize: Math.round(checkbox.height * 0.85)
                      font.bold: true
                    }
                  }

                  Column {
                    width: parent.width - checkbox.width - parent.spacing
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.spacing.xxs

                    Text {
                      textFormat: Text.PlainText
                      text: modelData.label
                      color: index === resultList.currentIndex ? Style.hoverStateColor(root.foreground, root.accent) : root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      elide: Text.ElideRight
                      width: parent.width
                    }
                    Text {
                      textFormat: Text.PlainText
                      visible: text !== ""
                      text: modelData.description
                      color: Qt.darker(root.foreground, 1.5)
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                      width: parent.width
                    }
                  }
                }

                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onPositionChanged: function(mouse) {
                    if (pointerGate.moved(resultRow, mouse))
                      resultList.currentIndex = resultRow.index
                  }
                  onClicked: {
                    resultList.currentIndex = resultRow.index
                    root.toggleValue(resultRow.modelData.value)
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/Ui/qmldir
put 644 /usr/share/eshos/shell/Ui/qmldir <<'ESHOS_FILE'
module qs.Ui

BarIndicator 1.0 BarIndicator.qml
BarIconButton 1.0 BarIconButton.qml
BarIconContent 1.0 BarIconContent.qml
BarWidget 1.0 BarWidget.qml
BackgroundMedia 1.0 BackgroundMedia.qml
BorderOverlay 1.0 BorderOverlay.qml
BorderSurface 1.0 BorderSurface.qml
Button 1.0 Button.qml
WaveDots 1.0 WaveDots.qml
ButtonGroup 1.0 ButtonGroup.qml
ConfirmDialog 1.0 ConfirmDialog.qml
HeroButton 1.0 HeroButton.qml
CursorSurface 1.0 CursorSurface.qml
Dropdown 1.0 Dropdown.qml
FilterInput 1.0 FilterInput.qml
IconContentBounds 1.0 IconContentBounds.qml
KeyboardPanel 1.0 KeyboardPanel.qml
MultiSelect 1.0 MultiSelect.qml
NumberField 1.0 NumberField.qml
OpticalGlyph 1.0 OpticalGlyph.qml
OverlayWindow 1.0 OverlayWindow.qml
Panel 1.0 Panel.qml
PanelActionButton 1.0 PanelActionButton.qml
PanelController 1.0 PanelController.qml
PanelKeyCatcher 1.0 PanelKeyCatcher.qml
PanelHero 1.0 PanelHero.qml
PanelSectionHeader 1.0 PanelSectionHeader.qml
PanelSeparator 1.0 PanelSeparator.qml
PanelSlider 1.0 PanelSlider.qml
PanelToolTip 1.0 PanelToolTip.qml
PluginBarApi 1.0 PluginBarApi.qml
PointerMoveGate 1.0 PointerMoveGate.qml
PopupCard 1.0 PopupCard.qml
PopupMenuRow 1.0 PopupMenuRow.qml
SearchableDropdown 1.0 SearchableDropdown.qml
SizedImage 1.0 SizedImage.qml
SpeedTestOverlay 1.0 SpeedTestOverlay.qml
TextField 1.0 TextField.qml
Toggle 1.0 Toggle.qml
ToggleSwitch 1.0 ToggleSwitch.qml
WheelScroll 1.0 WheelScroll.qml
WidgetButton 1.0 WidgetButton.qml
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/ask/AnswerView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/ask/AnswerView.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../../components"
import qs.Ui as Ui

// Siri-style answers: a question typed in the launcher is sent to the chosen
// AI through its command-line tool, signed in with your own account (Claude
// Code's `claude -p`, `codex exec`, or Gemini / Antigravity's `agy -p`). Like Siri in the
// Dynamic Island, a compact pill with rising dots while it thinks, then the
// answer in large type as it arrives (Claude and Gemini stream word by word; Codex
// answers at once). Copy appears on hover. Esc closes (and stops a pending
// answer).
Item {
  id: answer
  required property var host
  // The addon (see AskAddon), which holds the question and the AI.
  required property var ask
  property bool active: false

  readonly property var provider: ask.provider
  property string question: ""
  property string text: ""
  property string error: ""
  property bool busy: false

  // What the model is told, plus facts about this install so answers about
  // the desktop are concrete instead of guesses: where things are
  // configured, the eshOS commands for common jobs, and the live list of
  // key bindings (loaded once, like the Keybindings view does).
  readonly property string systemPrompt: "You answer questions typed into the search bar of eshOS, "
    + "Be brief: give the direct answer first, then at most a few short sentences or a short list. "
    + "Reply in plain text like Siri: no Markdown, no bold, no headings, no code formatting; "
    + "write key combinations as Super+Alt+Space. For questions about this "
    + "desktop, prefer eshOS's own tools and the facts below. Only name commands, menu entries, or "
    + "key bindings that appear below or that you are sure exist; if you are unsure, say so.\n\n"
    + "Facts about this install:\n"
    + "- Hyprland is configured in Lua in ~/.config/hypr/ (bindings.lua, hyprland.lua, input.lua, "
    + "monitors.lua, looknfeel.lua, autostart.lua). There is no hyprland.conf.\n"
    + "- eshOS's own settings are in ~/.config/eshos/.\n"
    + "- The eshOS menu (Super+Alt+Space) has Style, Setup, Install, Remove, Update, and System sections.\n"
    + "- Theme: eshOS menu > Style > Theme, or `eshos-theme-set <name>` (`eshos-theme-list` lists them).\n"
    + "- Wallpaper: eshOS menu > Style > Background, `eshos-theme-bg-next` for the next one, or "
    + "`eshos-theme-bg-set <file>`. Extra wallpapers go in ~/.config/eshos/backgrounds/<theme>/.\n"
    + "- Font: eshOS menu > Style > Font, or `eshos-font-set <name>`.\n"
    + "- Update everything: `eshos-update` (eshOS menu > Update).\n"
    + "- Packages: `eshos-pkg-install` / `eshos-pkg-remove`, or the Install and Remove menus. Web apps: `eshos-webapp-install`.\n"
    + "- Restart the desktop shell: `eshos-restart-shell`.\n"
    + (bindings ? "\nKey bindings (keys → action):\n" + bindings : "")

  property string bindings: ""
  Process {
    running: true
    command: ["bash", "-c", 'set -- --print; source "$(command -v eshos-menu-keybindings)" >/dev/null; output_binding_records | cut -f1']
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: answer.bindings = String(text || "").split("\n")
        .map(function(line) { return line.replace(/\s{2,}/g, " ").trim() })
        .filter(function(line) { return line.indexOf("→") > 0 })
        .join("\n")
    }
  }

  implicitHeight: layout.implicitHeight

  onActiveChanged: {
    if (active) {
      start(ask.question)
      Qt.callLater(function() { answer.forceActiveFocus() })
    } else {
      runner.running = false
    }
  }
  Keys.onEscapePressed: host.view = "rest"

  function start(q) {
    question = String(q || "").trim()
    text = ""
    error = ""
    if (!question || !provider) return
    busy = true
    runner.running = false
    if (provider.cli === "claude") {
      var claudeModel = String(ask.claudeModel || "haiku")
      runner.command = ["claude", "-p",
        "--setting-sources", "", "--strict-mcp-config", "--tools", "",
        "--model", claudeModel, "--no-session-persistence",
        "--output-format", "stream-json", "--include-partial-messages", "--verbose",
        "--system-prompt", systemPrompt, question]
    } else if (provider.cli === "agy") {
      // No --dangerously-skip-permissions: like Claude (no tools) and Codex
      // (read-only), Gemini only answers; with an empty stdin nothing can
      // approve a tool call.
      var geminiModel = String(ask.geminiModel || "gemini-3.8-flash-low")
      var effort = /high/.test(geminiModel) ? "high" : /medium/.test(geminiModel) ? "medium" : "low"
      runner.command = ["sh", "-c", 'command -v agy >/dev/null || { echo "Gemini CLI (agy) not found" >&2; exit 127; }; exec agy -p "$1" --model "$2" --effort "$3" --output-format stream-json --disable-slash-commands < /dev/null',
        "sh", systemPrompt + "\n\nQuestion: " + question, geminiModel, effort]
    } else {
      // Codex adds anything piped to it to the prompt and waits for the
      // pipe to close, so give it an empty stdin.
      var codexModel = String(ask.codexModel || "gpt-5.6-terra")
      runner.command = ["sh", "-c", 'exec codex exec -m "$2" --json --skip-git-repo-check --ephemeral -s read-only "$1" < /dev/null',
        "sh", systemPrompt + "\n\nQuestion: " + question, codexModel]
    }
    runner.running = true
  }

  function handle(line) {
    var event
    try { event = JSON.parse(line) } catch (e) {
      var trimmed = String(line || "").trim()
      if (trimmed && !text && /error|failed|denied|unauthorized|tier/i.test(trimmed)) {
        error = trimmed
        busy = false
      }
      return
    }
    if (event.type === "stream_event" && event.event && event.event.type === "content_block_delta"
        && event.event.delta && event.event.delta.type === "text_delta") {
      text += event.event.delta.text
    } else if (event.event === "step_update" && event.step_update && event.step_update.text_delta) {
      text += event.step_update.text_delta
    } else if (event.event === "result" && event.result) {
      if (event.result.status && event.result.status !== "SUCCESS") {
        error = String(event.result.error || event.result.response || "Gemini couldn't answer")
      } else if (event.result.response) {
        text = String(event.result.response)
      }
      busy = false
    } else if (event.event === "error") {
      error = String(event.error || "Gemini couldn't answer")
      busy = false
    } else if (event.type === "result") {
      if (event.is_error) error = String(event.result || "Claude couldn't answer")
      else if (!text) text = String(event.result || "")
      busy = false
    } else if (event.type === "item.completed" && event.item && event.item.type === "agent_message") {
      text = String(event.item.text || "")
    } else if (event.type === "turn.completed") {
      busy = false
    } else if (event.type === "error" || event.type === "turn.failed") {
      error = String((event.error && event.error.message) || event.message || "Couldn't get an answer")
      busy = false
    }
  }

  Process {
    id: runner
    workingDirectory: "/tmp"
    stdout: SplitParser { onRead: function(line) { answer.handle(line) } }
    stderr: StdioCollector { id: runnerErr; waitForEnd: true }
    onExited: function(code) {
      if (answer.busy && !answer.text && !answer.error)
        answer.error = code === 0 ? "No answer came back" : (String(runnerErr.text || "").trim().split("\n").pop() || "Couldn't get an answer")
      answer.busy = false
    }
  }

  Process { id: helper }
  function copy() {
    helper.command = ["wl-copy", "--", text]
    helper.startDetached()
  }

  readonly property bool thinking: busy && !text && !error
  // A compact pill while it thinks, then wide enough for the answer.
  readonly property int surfaceWidth: thinking ? 280 : 580
  readonly property int surfacePadding: thinking ? 14 : 28
  readonly property int surfaceRadius: 44
  HoverHandler { id: hover }

  ColumnLayout {
    id: layout
    anchors.left: parent.left
    anchors.right: parent.right
    spacing: 14

    // Room for the dots (drawn over the layout, below) while it thinks.
    Item {
      visible: answer.thinking
      Layout.preferredWidth: 36
      Layout.preferredHeight: 36
      Layout.leftMargin: 2
    }

    // The answer in large type, like Siri; it grows as words stream in.
    Flickable {
      id: scroller
      OverlayScrollbar { flickable: scroller; parent: scroller; theme: answer.host.theme }
      opacity: answer.thinking ? 0 : 1
      visible: opacity > 0.01
      Behavior on opacity { MotionAnimation { theme: answer.host.theme; pace: answer.thinking ? "exit" : "fade"; curve: "fade" } }
      Layout.fillWidth: true
      Layout.preferredHeight: Math.min(body.implicitHeight, 460)
      contentHeight: body.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      Text {
        id: body
        width: scroller.width
        // Plain text, like Siri; strip any Markdown the model slips in, and
        // Codex's web-search citation markers (wrapped in private-use
        // characters, e.g. "citeturn2search1").
        text: answer.error || answer.text.replace(/[^]*/g, "").replace(/[-]/g, "")
          .replace(/\*\*(.+?)\*\*/g, "$1").replace(/__(.+?)__/g, "$1")
          .replace(/`([^`]+)`/g, "$1").replace(/^#+\s*/gm, "").replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
          .replace(/[ \t]+$/gm, "").trim()
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: answer.error ? answer.host.theme.urgent : "#ffffff"
        font.family: answer.host.theme.textFontFamily
        font.pixelSize: answer.host.theme.size.title1
        font.letterSpacing: answer.host.theme.tracking(answer.host.theme.textFontFamily, answer.host.theme.size.title1)
        lineHeight: 1.1
      }
    }
  }

  // Thinking: three rising dots in a compact pill. Over the layout rather
  // than in it, so they fade out on top of the first words instead of pushing
  // them down; they keep moving until they're gone.
  Ui.WaveDots {
    id: dots
    x: 8
    y: 6
    color: answer.host.theme.accent
    opacity: answer.thinking ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { MotionAnimation { theme: answer.host.theme; pace: answer.thinking ? "fade" : "exit"; curve: "fade" } }
    running: visible && answer.active
  }

  // Copy: out of the way until you hover, floating over the bottom corner so
  // it doesn't take space from the answer.
  Rectangle {
    anchors.right: parent.right
    anchors.bottom: parent.bottom
    anchors.bottomMargin: -4
    visible: answer.text !== "" && opacity > 0.01
    width: actions.implicitWidth + 24
    height: actions.implicitHeight + 12
    radius: height / 2
    color: answer.host.theme.background
    opacity: hover.hovered && !answer.busy ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: answer.host.theme; pace: "fade"; curve: "fade" } }
    RowLayout {
      id: actions
      anchors.centerIn: parent
      spacing: 8
      Rectangle {
        scale: copyMouse.pressed ? 0.95 : 1
        Behavior on scale { MotionAnimation { theme: answer.host.theme; pace: copyMouse.pressed ? "press" : "standard" } }
        implicitWidth: copyLabel.implicitWidth + 26
        implicitHeight: 28
        radius: 14
        color: copyMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(1, 1, 1, 0.12)
        Text {
          id: copyLabel
          anchors.centerIn: parent
          text: "Copy"
          color: answer.host.theme.text
          font.family: answer.host.theme.textFontFamily
          font.letterSpacing: answer.host.theme.tracking(answer.host.theme.textFontFamily, answer.host.theme.size.callout)
          font.pixelSize: answer.host.theme.size.callout
          font.weight: Font.Medium
        }
        MouseArea {
          id: copyMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: answer.copy()
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotAddon.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotAddon.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import ".."

// Pilot, eshOS's computer use, on the island. The daemon (eshos-pilot) decides
// everything; this draws the state it sends over its socket and sends back
// what was typed, clicked and pressed (see pilot/DESIGN.md). The view is the
// field, a confirmation, a shortcut being recorded or a long answer (PilotView);
// closed, its work and result are a pill (PilotPill); and the element being
// worked on is outlined on the screen (PilotTarget).
Addon {
  id: pilotAddon
  views: [{ name: "pilot", component: pilotView }]
  pill: Component { PilotPill { pilot: pilotAddon } }

  Component {
    id: pilotView
    PilotView { host: pilotAddon.host; pilot: pilotAddon; active: pilotAddon.host.view === "pilot" }
  }

  readonly property var theme: host.theme
  readonly property bool open: host.view === "pilot"

  // ---------- What the daemon says ----------

  property string phase: "idle"
  property bool continuous: false
  property bool compact: false
  property bool stopping: false
  onContinuousChanged: if (!continuous) stopping = false
  property string by: ""
  property string voiceState: "off"
  property string transcript: ""
  property string step: ""
  property string request: ""
  property var queued: []
  property string answer: ""
  property string error: ""
  property var confirm: null
  property var target: null
  property real level: 0

  readonly property bool working: phase === "thinking" || phase === "acting"
  readonly property bool finished: phase === "done" || phase === "error"

  // ---------- The field ----------

  // What has been typed or pasted. The words heard are shown in its place
  // while it is empty.
  property string draft: ""
  // The person took over from their voice: what was heard is not wanted.
  property bool dropped: false
  // A key was pressed and the daemon has not answered yet.
  property bool opening: false
  // The long answer was asked for from the pill.
  property bool reading: false

  readonly property string mode: !link.connected ? "offline"
    : phase === "confirm" && confirm ? "confirm"
    : phase === "keys" ? "keys"
    : reading && finished ? "answer"
    : "field"

  function openField() {
    draft = ""
    dropped = false
    reading = false
    startFailed = false
    host.view = "pilot"
  }

  // The person typed, pasted or clicked in the field.
  function edited(text, how) {
    draft = text
    if (how !== "paste") {
      dropped = true
      transcript = ""
    }
    send({ op: "field", text: text, how: how })
  }

  function submit() {
    var text = draft !== "" ? draft : transcript
    send({ op: "submit", text: text })
    // With words to go on, the keyboard is handed back at once: what Pilot
    // types next must not land in this field.
    if (text.trim() === "") return
    sent.restart()
    step = ""
    by = ""
    phase = "thinking"
    closeQuietly()
  }
  // A state sent before the daemon read the request must not reopen the field.
  Timer { id: sent; interval: 500 }

  function listen() {
    dropped = false
    draft = ""
    send({ op: "listen" })
  }

  property int answeredId: -1
  function reply(allow) {
    if (!confirm || confirm.id === answeredId) return
    answeredId = confirm.id
    send({ op: "answer", id: confirm.id, allow: allow })
    closeQuietly()
  }

  // ---------- Keys and clicks ----------

  function trigger() {
    if (host.view === "polkit") return
    if (!link.connected) {
      if (open) { closeQuietly(); return }
      wantTrigger = true
      openField()
      probe()
      return
    }
    // Working, asking or recording: the daemon decides what the key means.
    if (continuous || working || phase === "confirm" || phase === "keys") {
      send({ op: "trigger" })
      return
    }
    if (open && mode === "field") {
      opening = false
      send({ op: "trigger" })
      closeQuietly()
      return
    }
    // The field opens in this frame; the daemon catches up.
    opening = true
    openingTimeout.restart()
    showing = false
    openField()
    send({ op: "trigger" })
  }
  Timer { id: openingTimeout; interval: 1500; onTriggered: pilotAddon.opening = false }

  function stop() {
    wantTrigger = false
    if (continuous) {
      if (stopping) return
      stopping = true
    }
    send({ op: "stop" })
  }

  // Escape. With another view open it is for that view, not for Pilot. While
  // Pilot listens, Wispr Flow takes the key for itself and the view never
  // gets it, so it is closed from here.
  function endSession() {
    if (host.surfaceOpen && host.view !== "pilot") {
      // A password prompt is only answered by the prompt itself.
      if (voiceState === "listening" && host.view !== "polkit") host.view = "rest"
      return
    }
    if (!continuous) return
    stop()
    closeQuietly()
  }

  function settings() { host.openSettings("Pilot") }

  GlobalShortcut {
    appid: "eshos"
    name: "pilot.trigger"
    description: "Tell Pilot what to do"
    onPressed: pilotAddon.trigger()
  }
  GlobalShortcut {
    appid: "eshos"
    name: "pilot.stop"
    description: "Stop Pilot"
    onPressed: pilotAddon.stop()
  }
  GlobalShortcut {
    appid: "eshos"
    name: "pilot.escape"
    description: "End the ongoing Pilot session"
    onPressed: pilotAddon.endSession()
  }
  IpcHandler {
    target: "eshos.pilot"
    function settings(): void { pilotAddon.settings() }
    function trigger(): void { pilotAddon.trigger() }
    function stop(): void { pilotAddon.stop() }
    function state(): string {
      return JSON.stringify({ connected: link.connected, phase: pilotAddon.phase, view: pilotAddon.host.view, mode: pilotAddon.mode })
    }
  }

  // ---------- Closing ----------

  // Every way out of the view reaches the daemon, as that stops the
  // microphone. closeQuietly() is for when it already knows.
  property bool quiet: false
  property string shownMode: ""
  onModeChanged: if (open) shownMode = mode
  function closeQuietly() {
    if (!open) return
    quiet = true
    host.view = "rest"
    quiet = false
  }
  Connections {
    target: pilotAddon.host
    function onViewChanged() {
      if (pilotAddon.host.view === "pilot") {
        pilotAddon.shownMode = pilotAddon.mode
        pilotAddon.wasOpen = true
        return
      }
      if (!pilotAddon.wasOpen) return
      pilotAddon.wasOpen = false
      pilotAddon.reading = false
      pilotAddon.wantTrigger = false
      if (pilotAddon.quiet) return
      var to = pilotAddon.host.view
      var mode = pilotAddon.shownMode
      pilotAddon.opening = false
      if (mode === "field") pilotAddon.send({ op: "close" })
      else if (mode === "keys") pilotAddon.send({ op: "keys", keys: "" })
      else if (mode === "answer" && !pilotAddon.continuous) pilotAddon.send({ op: "dismiss" })
      // A question another view covers (a password prompt) stays asked, and
      // waits on the pill.
      else if (mode === "confirm" && to === "polkit") pilotAddon.covered = true
      else if (mode === "confirm" && to === "rest") pilotAddon.send({ op: "close" })
    }
  }
  property bool wasOpen: false

  // A question waiting behind a password prompt comes back after it.
  readonly property string hostView: host.view
  onHostViewChanged: if (hostView === "rest" && covered) Qt.callLater(reask)
  property bool covered: false
  function reask() {
    if (host.view !== "rest") return
    if (covered && (waiting || phase === "keys")) host.view = "pilot"
    covered = false
  }

  // ---------- Following the daemon ----------

  function take(s) {
    var was = phase
    var wasCompact = compact
    var wasContinuous = continuous
    var voiceWas = voiceState
    var asked = confirm ? confirm.id : -1
    var said = answer + error
    var next = String(s.phase || "idle")
    var nextCompact = next === "input" && s.compact === true
    var nextContinuous = s.continuous === true
    var ended = wasContinuous && !nextContinuous
    if (ended || next === "thinking" || next === "acting" || next === "confirm") kept = ""
    if (sent.running && next === "input" && !nextCompact && nextContinuous === wasContinuous) return
    if (next !== "input") sent.stop()

    continuous = nextContinuous
    compact = nextCompact
    if (compact && !wasCompact) {
      draft = ""
      dropped = false
    }
    by = String(s.by || "")
    voiceState = String(s.voice_state || "off")
    if (voiceState === "starting" && voiceWas !== "starting") dropped = false
    if (voiceState !== "listening") level = 0
    transcript = dropped ? "" : String(s.transcript || "")
    step = String(s.step || "")
    request = String(s.request || "")
    queued = s.queued || []
    answer = String(s.answer || "")
    error = String(s.error || "")
    confirm = s.confirm || null
    if (!confirm) answeredId = -1
    target = s.target || null
    phase = next
    if (continuous && (next === "done" || next === "error") && (next !== was || answer + error !== said)) keep()

    // Listening is over and nothing was sent by itself: what was heard is
    // now ordinary text to fix and send.
    if (voiceState === "off" && voiceWas !== "off" && next === "input" && !compact && draft === "" && transcript !== "")
      draft = transcript

    if (next !== "idle" && next !== "done" && next !== "error") opening = false
    if (next !== was || compact !== wasCompact || (ended && next === "input")) moved(next, ended)
    else if (next === "confirm" && confirm && confirm.id !== asked) show()
    else if (finished && !open && answer + error !== said) announce()
  }

  function moved(next, ended) {
    if (next === "confirm") {
      show()
    } else if (next === "keys") {
      show()
    } else if (next === "input") {
      showing = false
      if (compact || ended) closeQuietly()
      else if (host.view === "polkit") send({ op: "close" })
      else if (!open) openField()
    } else if (next === "idle") {
      showing = false
      // A key just opened the field, and the daemon is still putting the
      // last result away.
      if (!opening) closeQuietly()
    } else if (next === "thinking" || next === "acting") {
      showing = false
      closeQuietly()
    } else if (next === "done" || next === "error") {
      if (!opening) {
        closeQuietly()
        announce()
      }
    }
  }

  function show() {
    reading = false
    covered = host.view === "polkit"
    if (!covered) host.view = "pilot"
  }

  // ---------- The result on the pill ----------

  // Lines as the daemon made them: a headline, then rows.
  readonly property string message: {
    var text = phase === "error" ? error : answer
    text = String(text).replace(/[ \t]+/g, " ").trim()
    return text !== "" ? text : phase === "error" ? "Something went wrong" : "Done"
  }
  onMessageChanged: if (showing) stay.restart()

  // While it listens for a follow-up, the last reply stays under the pill.
  property string kept: ""
  Timer {
    id: forget
    interval: pilotAddon.readingTime(pilotAddon.kept)
    onTriggered: if (pilotAddon.hovered) restart(); else pilotAddon.kept = ""
  }
  function keep() {
    kept = message
    forget.restart()
  }
  // Long enough to read: longer for rows and for a question.
  function readingTime(text) {
    return /\?\s*$/.test(text) ? 25000 : Math.max(6000, Math.min(30000, 4000 + text.length * 100))
  }

  // Sized here, once for every screen's copy of the pill. Past replyHeight
  // the reply scrolls.
  readonly property real messageLimit: 360
  readonly property real replyHeight: 320
  readonly property alias messageWidth: measure.contentWidth
  readonly property alias messageHeight: measure.implicitHeight
  readonly property bool more: messageHeight > replyHeight
  PilotReply {
    id: measure
    visible: false
    theme: pilotAddon.theme
    width: pilotAddon.messageLimit
    text: pilotAddon.message
  }
  PilotReply {
    id: keptMeasure
    visible: false
    theme: pilotAddon.theme
    width: pilotAddon.messageLimit
    text: pilotAddon.kept
  }

  property bool showing: false
  property bool hovered: false
  function announce() {
    showing = true
    stay.restart()
  }
  Timer {
    id: stay
    interval: pilotAddon.readingTime(pilotAddon.message)
    onTriggered: {
      if (pilotAddon.continuous) return
      if (pilotAddon.hovered) { restart(); return }
      pilotAddon.showing = false
      pilotAddon.send({ op: "dismiss" })
    }
  }

  readonly property bool waiting: phase === "confirm" && !!confirm
  // Words are on their way from Wispr Flow, which types them, and the field is
  // not there to take them: the island holds the keyboard for that moment (see
  // PilotSink).
  readonly property bool receiving: voiceState === "pasting" && !(phase === "input" && !compact)
  readonly property string hearing: voiceState === "failed" ? "Can’t listen: " + transcript
    : voiceState === "pasting" || voiceState === "transcribing" ? "Transcribing…"
    : voiceState === "listening" ? "Listening… say “stop”" : "Starting the microphone…"
  readonly property bool pillCanStop: working || continuous
  ongoing: !open && link.connected && (compact || working || waiting || (finished && (continuous || showing)))
  // Ahead of the other addons' pills, and in the clock's place: the middle
  // is where it says what it is doing.
  pillAsks: ongoing
  readonly property bool revealIsland: true
  pillWidth: compact ? (kept === "" ? 248 : Math.max(248, keptMeasure.contentWidth + 60)) : working ? (continuous ? 360 : 320) : waiting ? 280
    : Math.max(200, messageWidth + (pillCanStop ? 92 : 76))
  pillHeight: compact ? (kept === "" ? restHeight : restHeight + Math.min(replyHeight, keptMeasure.implicitHeight) + 14)
    : working && continuous ? restHeight + (queued.length > 0 ? 38 : 20)
    : working || waiting ? restHeight : Math.max(restHeight, Math.min(replyHeight, messageHeight) + 26)
  pillRadius: pillHeight > restHeight ? 24 : 0
  function pillClicked() {
    if (compact) { send({ op: "expand" }); return }
    if (working) return
    if (waiting) { host.view = "pilot"; return }
    showing = false
    if (more) {
      reading = true
      host.view = "pilot"
    } else if (!continuous) {
      send({ op: "dismiss" })
    }
  }

  // ---------- The outline on screen ----------

  readonly property bool marking: !!target && phase !== "idle" && link.connected
  onMarkingChanged: if (marking) { marked = true; unmark.stop() } else unmark.restart()
  // The windows last just long enough to fade out, then go.
  property bool marked: false
  Timer { id: unmark; interval: 140; onTriggered: pilotAddon.marked = false }
  Variants {
    model: pilotAddon.marked ? Quickshell.screens : []
    delegate: Component { PilotTarget { pilot: pilotAddon } }
  }

  // ---------- The socket ----------

  readonly property string socketPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/eshos-pilot.sock"
  readonly property bool connected: link.connected
  // A key pressed while the daemon was away, to send once it is back.
  property bool wantTrigger: false

  function send(line) {
    if (!link.connected) return
    link.write(JSON.stringify(line) + "\n")
    link.flush()
  }

  Socket {
    id: link
    path: pilotAddon.socketPath
    parser: SplitParser {
      onRead: function(line) {
        var message
        try { message = JSON.parse(line) } catch (e) { return }
        if (message.type === "level") pilotAddon.level = Math.max(0, Math.min(1, Number(message.level) || 0))
        else if (message.type === "state") pilotAddon.take(message)
      }
    }
    onConnectionStateChanged: {
      if (connected) {
        starting = false
        pilotAddon.startFailed = false
        pilotAddon.send({ op: "watch" })
        if (pilotAddon.wantTrigger || pilotAddon.open) {
          pilotAddon.wantTrigger = false
          pilotAddon.opening = true
          openingTimeout.restart()
          pilotAddon.send({ op: "trigger" })
        }
      } else {
        pilotAddon.lost()
      }
    }
  }
  function lost() {
    phase = "idle"
    kept = ""
    continuous = false
    compact = false
    voiceState = "off"
    transcript = ""
    confirm = null
    target = null
    showing = false
    opening = false
    level = 0
  }

  // Connecting to a socket that isn't there logs a warning each time, so it
  // is looked for first (a FileView takes a socket for a missing file).
  Process {
    id: seek
    command: ["test", "-S", pilotAddon.socketPath]
    onExited: function(code) { if (code === 0 && !link.connected) pilotAddon.dial() }
  }
  function probe() { if (!link.connected) seek.running = true }
  function dial() {
    link.connected = false
    link.connected = true
  }
  property bool starting: false
  property bool startFailed: false
  Timer {
    interval: pilotAddon.starting ? 200 : 2000
    repeat: true
    running: !link.connected
    triggeredOnStart: true
    onTriggered: pilotAddon.probe()
  }

  function start() {
    if (starting) return
    starting = true
    startFailed = false
    wantTrigger = true
    starter.running = true
    giveUp.restart()
  }
  Process {
    id: starter
    command: ["systemctl", "--user", "start", "eshos-pilot"]
    onExited: function(code) {
      if (code !== 0) { pilotAddon.starting = false; pilotAddon.startFailed = true }
    }
  }
  Timer {
    id: giveUp
    interval: 6000
    onTriggered: if (!link.connected && pilotAddon.starting) { pilotAddon.starting = false; pilotAddon.startFailed = true }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotPill.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Effects
import "../../components"
import qs.Ui as Ui

// Pilot on the island while its view is closed (see PilotAddon): thinking or
// acting, listening, or showing a result. It never takes the keyboard.
Item {
  id: pill
  required property var pilot
  readonly property var host: pilot.host
  readonly property var theme: host.theme
  readonly property bool working: pilot.working
  readonly property bool waiting: pilot.waiting
  readonly property bool compact: pilot.compact
  readonly property bool failed: pilot.phase === "error"
  readonly property bool shown: pilot.pillShown

  opacity: shown ? 1 : 0
  visible: opacity > 0.01
  enabled: shown
  Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }

  PillReveal { id: reveal; theme: pill.theme; shown: pill.shown }
  HoverHandler {
    enabled: pill.shown
    onHoveredChanged: pill.pilot.hovered = hovered
  }

  PilotSink {
    pilot: pill.pilot
    wanted: pill.pilot.receiving && !pill.pilot.open
  }

  // Leading: Siri's dots while thinking; a wave of dots while acting; then the
  // check or the mark.
  Item {
    id: lead
    anchors.left: parent.left
    anchors.leftMargin: 12
    y: (pill.pilot.restHeight - height) / 2
    width: 24
    height: 24
    opacity: reveal.leadingIn
    PillPart { progress: reveal.leadingIn }

    Row {
      height: 20
      anchors.centerIn: parent
      spacing: 2
      visible: pill.compact
      Repeater {
        model: [0.45, 0.75, 1, 0.65, 0.4]
        delegate: Rectangle {
          required property real modelData
          anchors.verticalCenter: parent.verticalCenter
          width: 2.5
          radius: 1.25
          color: pill.theme.accent
          height: 3 + 15 * modelData * Math.sqrt(pill.pilot.voiceState === "listening" ? pill.pilot.level : 0)
          Behavior on height { NumberAnimation { duration: 70 } }
        }
      }
    }

    Ui.WaveDots {
      anchors.centerIn: parent
      visible: pill.pilot.phase === "thinking" || pill.pilot.phase === "acting"
      running: visible && pill.shown
      color: pill.theme.accent
    }

    Rectangle {
      anchors.fill: parent
      radius: width / 2
      visible: !pill.working && !pill.compact
      color: pill.waiting ? pill.theme.withAlpha(pill.theme.urgent, 0.22)
        : pill.failed ? pill.theme.system.red : pill.theme.system.green
      Text {
        anchors.centerIn: parent
        text: pill.waiting ? "?" : pill.failed ? "!" : "󰄬"
        color: pill.waiting ? pill.theme.urgent : "#000000"
        font.family: pill.waiting || pill.failed ? pill.theme.textFontFamily : pill.theme.fontFamily
        font.pixelSize: 14
        font.weight: Font.Bold
      }
    }

    MouseArea {
      anchors.fill: parent
      anchors.margins: -6
      enabled: pill.working
      cursorShape: Qt.PointingHandCursor
      onClicked: pill.pilot.settings()
    }
  }

  // Working: who asked for it, when not the person, over the step; under it,
  // in an ongoing session, what it hears and what comes next.
  Column {
    id: doing
    anchors.left: lead.right
    anchors.leftMargin: 10
    anchors.right: stop.left
    anchors.rightMargin: 10
    y: pill.pilot.continuous ? 6 : (pill.height - height) / 2
    visible: pill.working
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 1 }
    Text {
      width: parent.width
      visible: pill.pilot.by !== ""
      text: pill.pilot.by
      textFormat: Text.PlainText
      elide: Text.ElideRight
      color: pill.theme.secondary
      font.family: pill.theme.textFontFamily
      font.pixelSize: pill.theme.size.footnote
      font.weight: Font.Medium
      font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.footnote)
    }

    // The step changes by the old one rising out as the new one comes in.
    // Steps arriving faster than that wait their turn, and only the latest
    // is shown, so it doesn't flicker.
    Item {
      id: steps
      width: parent.width
      height: current.implicitHeight
      clip: true
      // Never the request itself: others may see the screen.
      readonly property string next: pill.pilot.step !== "" ? pill.pilot.step
        : pill.pilot.phase === "acting" ? "Working" : "Thinking"
      property string now: ""
      property string before: ""
      property real progress: 1
      function swap() {
        if (next === now || change.running || hold.running) return
        before = now
        now = next
        hold.restart()
        change.restart()
      }
      onNextChanged: swap()
      Component.onCompleted: { now = next }
      Timer { id: hold; interval: 280; onTriggered: steps.swap() }
      MotionAnimation { id: change; theme: pill.theme; target: steps; property: "progress"; from: 0; to: 1; pace: "standard" }
      StepText {
        id: current
        text: steps.now
        y: (1 - steps.progress) * height * 0.6
        opacity: steps.progress
      }
      StepText {
        text: steps.before
        visible: change.running
        y: -steps.progress * height * 0.6
        opacity: 1 - steps.progress
      }
    }
    Line {
      visible: pill.pilot.continuous
      text: pill.pilot.hearing
    }
    Line {
      visible: pill.pilot.queued.length > 0
      text: pill.pilot.queued.length === 1 ? "1 more waiting" : pill.pilot.queued.length + " more waiting"
    }
  }

  // Listening, or waiting on an answer: one line.
  Text {
    anchors.left: lead.right
    anchors.leftMargin: 12
    anchors.verticalCenter: lead.verticalCenter
    width: stop.visible ? Math.max(0, stop.x - x - 8) : parent.width - x - 16
    visible: pill.compact || pill.waiting
    text: pill.compact ? (pill.pilot.transcript.replace(/\s+/g, " ").trim() || "Listening…")
      : (pill.pilot.confirm ? pill.pilot.confirm.title : "")
    textFormat: Text.PlainText
    elide: pill.compact ? Text.ElideLeft : Text.ElideRight
    color: pill.theme.text
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.body
    font.weight: Font.Medium
    font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.body)
    opacity: reveal.middleIn
    PillPart { progress: reveal.middleIn; scaleFrom: 1 }
  }

  // The reply, whole. While listening again it sits under that line.
  Flickable {
    id: said
    readonly property bool below: pill.compact
    x: below ? 24 : lead.x + lead.width + 12
    y: below ? pill.pilot.restHeight : Math.max(0, (pill.height - height) / 2)
    width: pill.pilot.messageLimit
    height: Math.min(pill.pilot.replyHeight, body.implicitHeight)
    visible: !pill.working && !pill.waiting && (!below || pill.pilot.kept !== "")
    contentHeight: body.implicitHeight
    clip: true
    interactive: contentHeight > height
    boundsBehavior: Flickable.StopAtBounds
    opacity: reveal.middleIn
    OverlayScrollbar { flickable: said; parent: said; theme: pill.theme }
    PilotReply {
      id: body
      width: said.width
      theme: pill.theme
      text: said.below ? pill.pilot.kept : pill.pilot.message
    }
    TapHandler { onTapped: pill.pilot.pillClicked() }
  }

  Rectangle {
    id: stop
    anchors.right: parent.right
    anchors.rightMargin: 10
    y: (pill.pilot.restHeight - height) / 2
    width: 26
    height: 26
    radius: 13
    visible: pill.pilot.pillCanStop
    Accessible.role: Accessible.Button
    Accessible.name: "Stop Pilot"
    Accessible.onPressAction: pill.pilot.stop()
    color: stopMouse.containsMouse ? pill.theme.fill("stronger") : pill.theme.fill("strong")
    Behavior on color { MotionColorAnimation { theme: pill.theme } }
    opacity: reveal.trailingIn
    scale: stopMouse.pressed ? 0.92 : 1
    Behavior on scale { MotionAnimation { theme: pill.theme; pace: stopMouse.pressed ? "press" : "standard" } }
    Rectangle {
      anchors.centerIn: parent
      width: 9
      height: 9
      radius: 2
      color: pill.theme.urgent
    }
    MouseArea {
      id: stopMouse
      anchors.fill: parent
      anchors.margins: -6
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: pill.pilot.stop()
    }
    TapHandler {
      acceptedDevices: PointerDevice.TouchScreen
      gesturePolicy: TapHandler.ReleaseWithinBounds
      onTapped: pill.pilot.stop()
    }
  }

  component Line: Text {
    width: parent.width
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: pill.theme.secondary
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.footnote
    font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.footnote)
  }

  component StepText: Text {
    width: steps.width
    textFormat: Text.PlainText
    elide: Text.ElideRight
    color: pill.theme.text
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.body
    font.weight: Font.DemiBold
    font.letterSpacing: pill.theme.tracking(pill.theme.textFontFamily, pill.theme.size.body)
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/pilot/PilotView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/pilot/PilotView.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Quickshell
import "../../components"
import "../terminal"
import "Keys.js" as KeyNames
import qs.Ui as Ui

// Pilot's open view (see PilotAddon), one of: the field with the microphone
// beside it, a confirmation, a new shortcut being pressed, a long answer, or
// the daemon being away.
Item {
  id: view
  required property var host
  required property var pilot
  property bool active: false
  readonly property var theme: host.theme
  readonly property string mode: pilot.mode

  // The island takes each mode's shape.
  readonly property int surfaceWidth: mode === "answer" ? 580 : mode === "field" ? 460 : 420
  readonly property int surfacePadding: mode === "answer" ? 28 : mode === "field" ? 14 : 18
  readonly property int surfaceRadius: mode === "answer" ? 44 : mode === "field" ? 36 : 30

  implicitHeight: mode === "field" ? field.height
    : mode === "confirm" ? question.implicitHeight
    : mode === "keys" ? recorder.implicitHeight
    : mode === "answer" ? reader.implicitHeight
    : away.implicitHeight

  // The keyboard is taken as the view opens and whenever its mode changes,
  // and taken back if something else in the island gets it.
  function takeFocus() {
    if (!active || pilot.compact) return
    if (mode === "field") input.forceActiveFocus()
    else if (mode === "confirm") question.forceActiveFocus()
    else if (mode === "keys") recorder.forceActiveFocus()
    else if (mode === "answer") reader.forceActiveFocus()
    else away.forceActiveFocus()
  }
  onActiveChanged: {
    takeFocus()
    Qt.callLater(takeFocus)
  }
  onModeChanged: Qt.callLater(takeFocus)

  Keys.onEscapePressed: {
    if (pilot.continuous) pilot.endSession()
    else host.view = "rest"
  }

  // ---------- The field ----------

  Rectangle {
    id: field
    width: parent.width
    height: 44
    radius: 22
    visible: view.mode === "field"
    color: view.theme.well

    // Set while the text is changed from here, so it isn't reported as the
    // person's.
    property bool setting: false
    property bool pasting: false
    // Wispr Flow may also hand its words over through the input method: they
    // then arrive with no key pressed.
    property bool keyed: false
    readonly property string voice: view.pilot.voiceState
    property bool reportedFocus: false
    readonly property bool readyForPaste: view.active && view.mode === "field" && view.pilot.phase === "input"
      && !view.pilot.compact && voice === "pasting" && input.activeFocus && input.Window.active
    onVoiceChanged: if (voice !== "pasting") {
      keyed = false
      reportedFocus = false
    }
    onReadyForPasteChanged: {
      if (!readyForPaste || reportedFocus) return
      reportedFocus = true
      view.pilot.send({ op: "focused" })
    }
    function delivered() { return voice === "pasting" && !keyed }
    function put(text) {
      if (input.text === text) return
      setting = true
      input.text = text
      input.cursorPosition = input.length
      setting = false
    }
    Connections {
      target: view.pilot
      function onDraftChanged() { field.put(view.pilot.draft) }
    }
    Component.onCompleted: put(view.pilot.draft)

    Item {
      anchors.left: parent.left
      anchors.leftMargin: 18
      anchors.right: mic.left
      anchors.rightMargin: 10
      height: parent.height

      TextInput {
        id: input
        anchors.fill: parent
        verticalAlignment: TextInput.AlignVCenter
        clip: true
        color: view.theme.text
        selectionColor: view.theme.accentFill("ring")
        selectedTextColor: view.theme.text
        selectByMouse: true
        // The words heard stand where the text would, so no caret over them.
        cursorVisible: activeFocus && heard.text === ""
        cursorDelegate: Rectangle {
          width: 1.5
          color: view.theme.accent
          visible: input.cursorVisible
        }
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.title3
        font.letterSpacing: view.theme.tracking(view.theme.textFontFamily, view.theme.size.title3)
        onTextChanged: if (view.active && !field.setting) view.pilot.edited(text, field.pasting || field.delivered() ? "paste" : "type")
        // Composition is typing. A direct input-method commit during
        // Wispr's paste window has no key or preedit.
        onPreeditTextChanged: {
          if (!view.active || preeditText === "") return
          field.keyed = true
          if (!view.pilot.dropped) view.pilot.edited(text, "type")
        }
        onAccepted: view.pilot.submit()
        onActiveFocusChanged: if (!activeFocus) Qt.callLater(view.takeFocus)
        // A paste (yours, or Wispr Flow's Ctrl+V) is not typing.
        Keys.onPressed: function(event) {
          if (event.matches(StandardKey.Paste) || (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier))) {
            field.pasting = true
            input.paste()
            field.pasting = false
            event.accepted = true
          } else if (event.text !== "" || event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete
              || event.matches(StandardKey.Cut) || event.matches(StandardKey.Undo) || event.matches(StandardKey.Redo)) {
            field.keyed = true
          }
        }
        TapHandler {
          onPressedChanged: if (pressed) view.pilot.edited(input.text, "click")
        }
      }

      // What was heard, the newest words kept in sight.
      Text {
        id: heard
        anchors.fill: parent
        verticalAlignment: Text.AlignVCenter
        visible: text !== ""
        text: input.text === "" ? view.pilot.transcript.replace(/\s+/g, " ") : ""
        textFormat: Text.PlainText
        elide: Text.ElideLeft
        color: view.theme.text
        font: input.font
      }

      Text {
        anchors.fill: parent
        anchors.leftMargin: 3
        verticalAlignment: Text.AlignVCenter
        visible: input.text === "" && heard.text === ""
        readonly property string voice: view.pilot.voiceState
        text: voice === "listening" ? "Listening… or type"
          : voice === "transcribing" || voice === "pasting" ? "Transcribing…"
          : voice === "failed" ? (view.pilot.error || "Type what to do")
          : "Say or type what to do"
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: view.theme.placeholder
        font: input.font
      }
    }

    // The microphone: bars moving with your voice while it listens.
    Rectangle {
      id: mic
      anchors.right: parent.right
      anchors.rightMargin: 6
      anchors.verticalCenter: parent.verticalCenter
      width: 32
      height: 32
      radius: 16
      readonly property string voice: view.pilot.voiceState
      readonly property bool listening: voice === "listening"
      readonly property bool busy: voice === "transcribing" || voice === "pasting"
      color: listening ? view.theme.accentFill(micMouse.containsMouse ? "medium" : "soft")
        : micMouse.containsMouse ? view.theme.fill("strong") : "transparent"
      Behavior on color { MotionColorAnimation { theme: view.theme } }

      Row {
        anchors.centerIn: parent
        spacing: 2
        visible: mic.listening
        Repeater {
          model: [0.45, 0.75, 1, 0.65, 0.4]
          delegate: Rectangle {
            required property real modelData
            anchors.verticalCenter: parent.verticalCenter
            width: 2.5
            radius: 1.25
            color: view.theme.accent
            // Speech is quiet on a 0 to 1 scale, so the root of it moves more.
            height: 3 + 15 * modelData * Math.sqrt(view.pilot.level)
            Behavior on height { NumberAnimation { duration: 70 } }
          }
        }
      }
      Ui.WaveDots {
        anchors.centerIn: parent
        visible: mic.busy
        running: visible && view.active
        color: view.theme.accent
      }
      Text {
        anchors.centerIn: parent
        visible: !mic.listening && !mic.busy
        text: mic.voice === "failed" ? "󰍭" : "󰍬"
        color: mic.voice === "failed" ? view.theme.urgent : view.theme.secondary
        opacity: mic.voice === "starting" ? 0.5 : 1
        font.family: view.theme.fontFamily
        font.pixelSize: 17
      }
      MouseArea {
        id: micMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: {
          view.pilot.listen()
          view.takeFocus()
        }
      }
    }
  }

  // A spoken answer typed by Wispr Flow while the field is not the view's.
  PilotSink {
    pilot: view.pilot
    wanted: view.active && view.mode !== "field" && view.pilot.receiving
    onReleased: Qt.callLater(view.takeFocus)
  }

  // ---------- A confirmation ----------

  FocusScope {
    id: question
    width: parent.width
    visible: view.mode === "confirm"
    implicitHeight: asking.implicitHeight
    readonly property var ask: view.pilot.confirm || ({})
    property bool yes: false
    // Enter waits a moment, so a key meant for something else cannot approve.
    property bool armed: false
    function arm() {
      yes = false
      armed = false
      arming.restart()
    }
    onVisibleChanged: if (visible) arm()
    readonly property var askId: ask.id
    onAskIdChanged: { arm(); details.contentY = 0 }
    Timer { id: arming; interval: 400; onTriggered: question.armed = true }

    Keys.onPressed: function(event) {
      var key = event.key
      if (key === Qt.Key_Down || key === Qt.Key_Up)
        details.contentY = Math.max(0, Math.min(details.contentHeight - details.height,
          details.contentY + (key === Qt.Key_Down ? 45 : -45)))
      else if (key === Qt.Key_Left || key === Qt.Key_Right || key === Qt.Key_Tab || key === Qt.Key_Backtab)
        yes = !yes
      else if (key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space) {
        if (armed && !event.isAutoRepeat) view.pilot.reply(yes)
      } else if (key === Qt.Key_Escape) {
        if (view.pilot.continuous) view.pilot.endSession()
        else view.pilot.reply(false)
      }
      else return
      event.accepted = true
    }

    ColumnLayout {
      id: asking
      width: parent.width
      spacing: 14
      RowLayout {
        Layout.fillWidth: true
        spacing: 12
        Rectangle {
          Layout.preferredWidth: 40
          Layout.preferredHeight: 40
          Layout.alignment: Qt.AlignTop
          radius: 20
          color: view.theme.withAlpha(view.theme.urgent, 0.22)
          Text {
            anchors.centerIn: parent
            text: "󰇀"
            color: view.theme.urgent
            font.family: view.theme.fontFamily
            font.pixelSize: 20
          }
        }
        Column {
          Layout.fillWidth: true
          spacing: 2
          Text {
            width: parent.width
            text: question.ask.title || ""
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            color: view.theme.text
            font.family: view.theme.textFontFamily
            font.pixelSize: view.theme.size.body + 1
            font.weight: Font.DemiBold
          }
          Text {
            width: parent.width
            visible: view.pilot.by !== ""
            text: "Asked by " + view.pilot.by
            textFormat: Text.PlainText
            elide: Text.ElideRight
            color: view.theme.secondary
            font.family: view.theme.textFontFamily
            font.pixelSize: view.theme.size.footnote
          }
          // All of it can be read before approving: long ones scroll.
          Flickable {
            id: details
            width: parent.width
            height: Math.min(detail.implicitHeight, 180)
            visible: detail.text !== ""
            contentHeight: detail.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            OverlayScrollbar { flickable: details; parent: details; theme: view.theme }
            Text {
              id: detail
              width: parent.width
              text: question.ask.detail || ""
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              color: view.theme.secondary
              font.family: view.theme.textFontFamily
              font.pixelSize: view.theme.size.callout
            }
          }
          Text {
            visible: details.visible && details.contentHeight - details.contentY > details.height + 1
            text: "Scroll for the rest"
            color: view.theme.text
            font.family: view.theme.textFontFamily
            font.pixelSize: view.theme.size.footnote
            font.weight: Font.DemiBold
          }
        }
      }
      Text {
        Layout.fillWidth: true
        visible: view.pilot.continuous
        text: view.pilot.transcript !== "" ? "Heard: " + view.pilot.transcript
          : "Say “confirm " + String(question.ask.action || "").toLowerCase() + "” or “no”"
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: view.theme.secondary
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.footnote
      }
      RowLayout {
        Layout.alignment: Qt.AlignRight
        spacing: 8
        PanelButton {
          theme: view.theme
          label: "Cancel"
          focused: !question.yes
          onClicked: view.pilot.reply(false)
        }
        PanelButton {
          theme: view.theme
          primary: true
          label: question.ask.action || "Allow"
          focused: question.yes
          onClicked: view.pilot.reply(true)
        }
      }
    }
  }

  // ---------- A new shortcut ----------

  FocusScope {
    id: recorder
    width: parent.width
    visible: view.mode === "keys"
    implicitHeight: recording.implicitHeight
    property var mods: []
    property string pressed: ""
    onVisibleChanged: { mods = []; pressed = "" }

    Keys.onPressed: function(event) {
      event.accepted = true
      if (event.isAutoRepeat) return
      var held = KeyNames.modifiers(event, mods)
      if (KeyNames.modifierOf(event.key)) {
        mods = held
        pressed = held.join(" + ")
        return
      }
      if (event.key === Qt.Key_Escape && held.length === 0) {
        view.pilot.send({ op: "keys", keys: "" })
        view.pilot.closeQuietly()
        return
      }
      pressed = held.concat([KeyNames.name(event)]).join(" + ")
      view.pilot.send({ op: "keys", keys: pressed })
    }
    Keys.onReleased: function(event) {
      var gone = KeyNames.modifierOf(event.key)
      if (!gone) return
      mods = mods.filter(function(m) { return m !== gone })
      // Let go without a key: start over.
      if (pressed.split(" + ").every(function(p) { return KeyNames.order.indexOf(p) !== -1 })) pressed = mods.join(" + ")
      event.accepted = true
    }

    Column {
      id: recording
      width: parent.width
      spacing: 10
      Text {
        width: parent.width
        horizontalAlignment: Text.AlignHCenter
        text: "Press the new shortcut"
        color: view.theme.secondary
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.callout
      }
      Rectangle {
        width: parent.width
        height: 44
        radius: 22
        color: view.theme.well
        Text {
          anchors.fill: parent
          anchors.leftMargin: 16
          anchors.rightMargin: 16
          horizontalAlignment: Text.AlignHCenter
          verticalAlignment: Text.AlignVCenter
          text: KeyNames.pretty(recorder.pressed) || "Esc to cancel"
          textFormat: Text.PlainText
          elide: Text.ElideRight
          color: recorder.pressed ? view.theme.text : view.theme.placeholder
          font.family: view.theme.textFontFamily
          font.pixelSize: view.theme.size.title3
          font.weight: recorder.pressed ? Font.DemiBold : Font.Normal
        }
      }
    }
  }

  // ---------- A long answer ----------

  FocusScope {
    id: reader
    width: parent.width
    visible: view.mode === "answer"
    implicitHeight: scroller.height + (stopReading.visible ? stopReading.implicitHeight + 10 : 0)
    readonly property string text: view.pilot.phase === "error" ? view.pilot.error : view.pilot.answer
    function copy() { Quickshell.execDetached(["wl-copy", "--", text]) }
    HoverHandler { id: hover }
    Keys.onPressed: function(event) {
      if (event.matches(StandardKey.Copy)) copy()
      else if (event.key === Qt.Key_Down) scroller.scroll(40)
      else if (event.key === Qt.Key_Up) scroller.scroll(-40)
      else if (event.key === Qt.Key_PageDown || event.key === Qt.Key_Space) scroller.scroll(scroller.height - 40)
      else if (event.key === Qt.Key_PageUp) scroller.scroll(40 - scroller.height)
      else return
      event.accepted = true
    }

    Flickable {
      id: scroller
      OverlayScrollbar { flickable: scroller; parent: scroller; theme: view.theme }
      width: parent.width
      height: Math.min(body.implicitHeight, 460)
      contentHeight: body.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      function scroll(by) { contentY = Math.max(0, Math.min(contentHeight - height, contentY + by)) }
      PilotReply {
        id: body
        width: scroller.width
        theme: view.theme
        size: view.theme.size.title2
        text: reader.text
        color: view.pilot.phase === "error" ? view.theme.urgent : view.theme.text
      }
    }
    Rectangle {
      anchors.right: parent.right
      anchors.bottom: scroller.bottom
      anchors.bottomMargin: -4
      visible: opacity > 0.01
      width: copyButton.implicitWidth + 12
      height: copyButton.implicitHeight + 12
      radius: height / 2
      color: view.theme.background
      opacity: hover.hovered ? 1 : 0
      Behavior on opacity { MotionAnimation { theme: view.theme; pace: "fade"; curve: "fade" } }
      PanelButton {
        id: copyButton
        anchors.centerIn: parent
        theme: view.theme
        label: "Copy"
        onClicked: reader.copy()
      }
    }
    PanelButton {
      id: stopReading
      anchors.right: parent.right
      anchors.top: scroller.bottom
      anchors.topMargin: 10
      theme: view.theme
      label: "Stop Pilot"
      visible: view.pilot.continuous
      onClicked: view.pilot.endSession()
    }
  }

  // ---------- The daemon is away ----------

  FocusScope {
    id: away
    width: parent.width
    visible: view.mode === "offline"
    implicitHeight: row.implicitHeight
    Keys.onPressed: function(event) {
      if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter) return
      if (!event.isAutoRepeat) view.pilot.start()
      event.accepted = true
    }
    RowLayout {
      id: row
      width: parent.width
      spacing: 12
      Text {
        Layout.fillWidth: true
        text: view.pilot.starting ? "Starting Pilot…"
          : view.pilot.startFailed ? "Pilot didn't start" : "Pilot isn't running"
        elide: Text.ElideRight
        color: view.theme.text
        font.family: view.theme.textFontFamily
        font.pixelSize: view.theme.size.body + 1
        font.weight: Font.DemiBold
      }
      PanelButton {
        theme: view.theme
        primary: true
        enabled: !view.pilot.starting
        label: view.pilot.startFailed ? "Try again" : "Start Pilot"
        onClicked: view.pilot.start()
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/stats/StatsCards.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/stats/StatsCards.qml <<'ESHOS_FILE'
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../components"
import "../../views/settings/controls"
import qs.Ui as Ui

// The System Stats cards (CPU, memory, GPU, thermal, storage) with their
// "Loading…" state and the figures' formatting, shared by the Settings pane
// (StatsPage), also the control center zone. `view` is what the stat
// components read their colours and font sizes from: the SettingsView, or
// AddonZone's ZoneLook. `stacked` puts the cards one to a row, for
// a narrow column. Colours carry Apple's meanings (usage blue, pressure
// green to red); text and surfaces follow the theme.
ColumnLayout {
  id: cards
  required property var view
  required property var stats
  property bool shown: false
  property bool stacked: false
  spacing: 20


  readonly property var latest: stats.latest
  readonly property var cpu: latest ? latest.cpu : null
  readonly property var memory: latest ? latest.memory : null
  readonly property var gpus: latest ? latest.gpus : []

  readonly property color red: cards.view.host.theme.system.red
  readonly property color blue: cards.view.host.theme.system.blue
  readonly property color green: cards.view.host.theme.system.green
  readonly property color yellow: cards.view.host.theme.system.yellow
  readonly property color orange: cards.view.host.theme.system.orange
  readonly property color teal: cards.view.host.theme.system.cyan
  readonly property color purple: cards.view.host.theme.system.purple
  readonly property color gray: cards.view.host.theme.system.gray

  // Formatting, shared with the table.
  // `fixed` keeps one decimal ("7.0 GB"), for a column of figures.
  function bytes(b, fixed) {
    if (b === null || b === undefined) return "—"
    var units = ["bytes", "KB", "MB", "GB", "TB"]
    var i = 0
    while (Math.abs(b) >= 1000 && i < units.length - 1) { b /= 1000; i++ }
    if (i === 0) return Math.round(b) + " bytes"
    // Whole numbers without ".0", as macOS writes them ("1 TB").
    return (b >= 100 || i === 1 ? Math.round(b) : fixed ? b.toFixed(1) : Number(b.toFixed(1))) + " " + units[i]
  }
  function temperature(v) { return v === null || v === undefined ? "—" : Math.round(v) + " °C" }
  // Memory pressure, from the share of the last 10 s some task waited on
  // memory (PSI): green while nothing waits, yellow, then red.
  function pressureColor(p) { return p >= 20 ? red : p >= 2 ? yellow : green }
  function pressureName(p) { return p >= 20 ? "Critical" : p >= 2 ? "Warning" : "Normal" }

  // Load: under a quarter Low, Normal, Busy past 60%, High past 85%.
  function loadName(v) { return v >= 85 ? "High" : v >= 60 ? "Busy" : v >= 25 ? "Normal" : "Low" }
  function loadColor(v) { return v >= 85 ? red : v >= 60 ? yellow : green }
  function capitalized(name) { return name.charAt(0).toUpperCase() + name.slice(1) }
  function round(v) { return v === null || v === undefined ? "—" : Math.round(v) + "%" }

  // Until the first reading comes in (about a second), three dots in place of
  // the groups, so nothing shows empty or jumps as it fills; then they all
  // fade in at once and the rings sweep up from zero.
  readonly property bool ready: !!latest
  // They fade out over the groups as they fade in: they give up their
  // height at once and stays drawn where it was until it's gone.
  Item {
    id: loading
    opacity: cards.ready ? 0 : 1
    visible: opacity > 0.01
    Behavior on opacity { MotionAnimation { theme: cards.view.host.theme; pace: cards.ready ? "exit" : "fade"; curve: "fade" } }
    Layout.fillWidth: true
    Layout.preferredHeight: cards.ready ? 0 : 240
    Column {
      anchors.horizontalCenter: parent.horizontalCenter
      y: 120 - height / 2
      spacing: 10
      Ui.WaveDots {
        anchors.horizontalCenter: parent.horizontalCenter
        color: cards.view.textMuted
        running: loading.visible && cards.shown
      }
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        text: "Loading…"
        color: cards.view.textMuted
        font.family: cards.view.host.theme.textFontFamily
        font.letterSpacing: cards.view.host.theme.tracking(cards.view.host.theme.textFontFamily, cards.view.detailCaptionFontSize)
        font.features: { "tnum": 1 }
        font.pixelSize: cards.view.detailCaptionFontSize
      }
    }
  }

  // The groups, 20 apart down and 10 across, as the other panes' groups.
  ColumnLayout {
    Layout.fillWidth: true
    spacing: 20
    // Takes back the spacing after the collapsed dots while they fade.
    Layout.topMargin: loading.visible ? -cards.spacing : 0
    opacity: cards.ready ? 1 : 0
    visible: opacity > 0.01
    Behavior on opacity { MotionAnimation { theme: cards.view.host.theme; pace: "fade"; curve: "fade" } }

    // CPU and Memory, then the GPUs and how hot it all runs, two to a row
    // (one when stacked);
    // Thermal takes a whole row when it would be alone. Each card carries
    // its own title and status.
    GridLayout {
      Layout.fillWidth: true
      columns: cards.stacked ? 1 : 2
      columnSpacing: 12
      rowSpacing: 12
      StatCard {
        id: cpuCard
        readonly property real busy: cards.cpu ? cards.cpu.user + cards.cpu.system : 0
        view: cards.view
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        title: "CPU"
        status: cards.cpu ? cards.loadName(busy) : ""
        statusColor: cards.loadColor(busy)
        value: busy
        caption: "in use"
        ringColor: cards.blue
        rows: [
          { label: "User", value: cards.round(cards.cpu && cards.cpu.user) },
          { label: "System", value: cards.round(cards.cpu && cards.cpu.system) },
          { label: "Idle", value: cards.round(cards.cpu && cards.cpu.idle) }
        ]
      }
      StatCard {
        view: cards.view
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        title: "Memory"
        status: cards.memory ? cards.pressureName(cards.memory.pressure) : ""
        statusColor: cards.memory ? cards.pressureColor(cards.memory.pressure) : cards.green
        ringColor: cards.purple
        caption: "in use"
        value: cards.memory ? cards.memory.used / cards.memory.total * 100 : 0
        rows: cards.memory ? [
          { label: "Used", value: cards.bytes(cards.memory.used) },
          { label: "Free", value: cards.bytes(cards.memory.total - cards.memory.used) },
          { label: "Swap", value: cards.memory.swapUsed ? cards.bytes(cards.memory.swapUsed) : "None" }
        ] : []
      }
      Repeater {
        // By count: each reading's new array would otherwise rebuild the
        // cards (and replay their rings) every second.
        model: cards.gpus.length
        delegate: StatCard {
          id: gpuCard
          required property int index
          readonly property var gpu: cards.gpus[index] || ({})
          view: cards.view
          Layout.fillWidth: true
          Layout.preferredWidth: 1
          Layout.fillHeight: true
          title: cards.gpus.length > 1 ? "GPU " + (index + 1) : "GPU"
          status: gpu.usage != null ? cards.loadName(gpu.usage) : ""
          statusColor: cards.loadColor(gpu.usage || 0)
          ringColor: cards.teal
          caption: "in use"
          value: gpuCard.gpu.usage || 0
          rows: (gpuCard.gpu.temp != null ? [{ label: "Temp", value: cards.temperature(gpuCard.gpu.temp) }] : [])
            .concat(gpuCard.gpu.vramTotal ? [{ label: "VRAM", value: cards.bytes(gpuCard.gpu.vramUsed) }] : [])
            .concat(gpuCard.gpu.power != null ? [{ label: "Power", value: gpuCard.gpu.power.toFixed(0) + " W" }] : [])
        }
      }
      ThermalCard {
        view: cards.view
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.fillHeight: true
        Layout.columnSpan: !cards.stacked && cards.gpus.length % 2 === 0 ? 2 : 1
        // Each GPU named as its card is.
        temps: (cards.cpu && cards.cpu.temp !== null && cards.cpu.temp !== undefined ? [{ label: "CPU", value: cards.cpu.temp }] : [])
          .concat(cards.gpus.map(function(g, i) {
            return { label: cards.gpus.length > 1 ? "GPU " + (i + 1) : "GPU", value: g.temp }
          }).filter(function(t) { return t.value !== null && t.value !== undefined }))
          // The hottest drive stands for them all.
          .concat(cards.latest && cards.latest.ssdTemps && cards.latest.ssdTemps.length
            ? [{ label: "SSD", value: Math.max.apply(null, cards.latest.ssdTemps), ssd: true }] : [])
      }
    }

    // Storage, as System Settings shows it: each volume's name and how much
    // of it is used, a thick bar, and what's used and available. The
    // startup disk comes first.
    Section {
      view: cards.view
      visible: storage.volumes.length > 0
      Layout.fillWidth: true
      title: "Storage"
    Card {
      id: storage
      readonly property var volumes: {
        var all = cards.latest ? cards.latest.volumes : []
        return all.filter(function(v) { return v.mount === "/" }).concat(all.filter(function(v) { return v.mount !== "/" }))
      }
      view: cards.view
      flat: true
      Layout.fillWidth: true
      implicitHeight: storageBody.implicitHeight + 28

      ColumnLayout {
        id: storageBody
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 14
        spacing: 14
        // By count, so a new reading updates the volumes in place.
        Repeater {
          model: storage.volumes.length
          delegate: ColumnLayout {
            id: volume
            required property int index
            readonly property var modelData: storage.volumes[index] || ({ mount: "", size: 1, used: 0 })
            readonly property real free: modelData.size - modelData.used
            readonly property bool full: modelData.used / modelData.size > 0.9
            Layout.fillWidth: true
            spacing: 8
            // The rule between volumes runs the card's full width.
            Rectangle {
              visible: volume.index > 0
              Layout.fillWidth: true
              Layout.leftMargin: -14
              Layout.rightMargin: -14
              Layout.preferredHeight: 1
              Layout.bottomMargin: 6
              color: cards.view.divider
            }
            RowLayout {
              Layout.fillWidth: true
              spacing: 10
              PaneIcon {
                view: cards.view
                Layout.preferredWidth: 24
                Layout.preferredHeight: 24
                // A drive for the startup disk, a server for the rest.
                glyph: volume.modelData.mount === "/" ? "󰣳" : "󰒋"
                tint: cards.gray
              }
              // The volume's name as the file manager shows it (its label,
              // else its folder's), then where it's mounted.
              Text {
                text: volume.modelData.mount === "/" ? "Startup Disk" : volume.modelData.label || cards.capitalized(volume.modelData.mount.split("/").pop() || volume.modelData.mount)
                elide: Text.ElideRight
                Layout.maximumWidth: implicitWidth
                color: cards.view.text
                font.family: cards.view.host.theme.textFontFamily
                font.letterSpacing: cards.view.host.theme.tracking(cards.view.host.theme.textFontFamily, cards.view.detailFontSize)
                font.features: { "tnum": 1 }
                font.pixelSize: cards.view.detailFontSize
                font.weight: Font.DemiBold
              }
              // Where it's mounted; not for the startup disk, whose "/"
              // alone reads as a stray mark.
              Text {
                Layout.fillWidth: true
                text: volume.modelData.mount === "/" ? "" : volume.modelData.mount
                elide: Text.ElideMiddle
                color: cards.view.textMuted
                font.family: cards.view.host.theme.textFontFamily
                font.letterSpacing: cards.view.host.theme.tracking(cards.view.host.theme.textFontFamily, cards.view.detailCaptionFontSize)
                font.features: { "tnum": 1 }
                font.pixelSize: cards.view.detailCaptionFontSize
              }
              Text {
                text: cards.bytes(volume.modelData.used) + " of " + cards.bytes(volume.modelData.size) + " used"
                color: cards.view.textMuted
                font.family: cards.view.host.theme.textFontFamily
                font.letterSpacing: cards.view.host.theme.tracking(cards.view.host.theme.textFontFamily, cards.view.detailCaptionFontSize)
                font.pixelSize: cards.view.detailCaptionFontSize
                font.features: { "tnum": 1 }
              }
            }
            UsageBar {
              view: cards.view
              Layout.fillWidth: true
              barHeight: 10
              squareLegend: true
              total: volume.modelData.size
              segments: [
                { label: "Used", value: volume.modelData.used, color: volume.full ? cards.red : cards.blue,
                  text: cards.bytes(volume.modelData.used) },
                { label: "Available", value: 0, color: cards.view.host.theme.fill("stronger"),
                  text: cards.bytes(volume.free) }
              ]
            }
          }
        }
      }
    }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/storage/Card.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/storage/Card.qml <<'ESHOS_FILE'
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import "StorageLogic.js" as L
import "Dither"
import qs.Ui as Ui

// The storage view shows the used/total header, an info line, a
// nine-segment ordered-dither bar, a 3x3 legend and a footer that suggests
// clearing caches and the Trash. Drawn in the design's own units (1168 x 686) times `s`.
//
//   mode "demo"  the reference video's own numbers, timeline and texts
//   mode "real"  the numbers, paths and facts in `model` (see StorageModel)
//   demoT >= 0   a still of the reference timeline at that time (for comparing)
Item {
  id: root
  property real s: 1
  property string mode: "real"
  property var model: null
  property real demoT: -1
  property bool active: true
  property bool showShadow: false
  property var params: ({})
  onParamsChanged: { for (var key in params) L.P[key] = params[key]; bar.look = Object.assign({}, L.P) }
  readonly property real dpr: Screen.devicePixelRatio
  readonly property real k: s * dpr
  readonly property bool still: demoT >= 0
  readonly property var dset: mode === "demo" || !model ? L.DEMO : model.dataset
  // what has already been cleared this round (the Trash goes first, then the caches)
  property bool cacheDone: false
  property bool trashDone: false
  property string lastKind: ""

  width: L.CARD_W * s
  height: L.CARD_H * s

  // ---- live state ----
  property string stage: "scan"
  property real stageE: 0
  property real tNow: 0.6
  property real clk: 0
  property var hoverW: ({})
  property real dim: 0
  property string hoverRow: ""
  property string hoverBar: ""
  property string hoverBtn: ""
  property var displayedShares: [0, 0, 0, 0, 0, 0, 0, 0, 0]
  property real reveal: 0
  property var st: null
  property var v: null
  property var segs: []

  function resetHover() {
    var w = {}
    for (var i = 0; i < 9; i++) w[L.CATS[i].k] = 0
    hoverW = w; dim = 0
  }
  function setStage(name) { stage = name; stageE = 0 }
  function startScan(force) {
    displayedShares = [0, 0, 0, 0, 0, 0, 0, 0, 0]; reveal = 0
    tNow = mode === "demo" ? 0.6 : 0.62
    setStage("scan")
    if (model && mode === "real") { model.flushDeleted(); model.rescan(!!force) }
  }
  function settled() { return stage === "idle1" || stage === "idle2" || stage === "done" }
  function afterScanStage() {
    if (mode === "demo") return "idle1"
    if (dset.trashFreed > 0.05) return "idle2"      // the Trash is offered first
    if (dset.cacheFreed > 0.05) return "idle1"
    return "done"
  }
  onActiveChanged: if (active) { if (!still) startScan() }
  Component.onCompleted: { resetHover(); if (still) tick(0); else if (active) startScan() }
  onDemoTChanged: if (still) tick(0)

  // The card already shows the result (the bar drains, the freed amount is shown), so nothing is measured
  // again here; the model folds the deletion into its kept numbers when the card next starts.
  Connections {
    target: root.model
    ignoreUnknownSignals: true
    function onDeleted(kind) { if (root.model) root.model.pendingDeleted = root.model.pendingDeleted.concat([kind]) }
  }

  function advance(dt) {
    stageE += dt
    if (stage === "scan") {
      if (mode === "demo") {
        tNow = 0.6 + stageE
        if (tNow >= 4.8) { setStage("idle1"); tNow = 8 }
      } else {
        // follows the real measurement, at the reference's pace at best
        var tl = L.scanProgress(0.62 + stageE)
        var p = model ? model.progress : 0
        reveal = Math.max(reveal, Math.min(tl, p))
        tNow = Math.min(0.62 + stageE, 4.05)
        var finished = model && !model.scanning && reveal >= 0.995
        var target = finished ? dset.sizes : model ? model.partial : []
        var shape = L.scanShape(reveal)
        var next = [], distance = 0
        for (var i = 0; i < 9; i++) {
          next[i] = (target[i] || 0) / dset.total * (finished ? 1 : shape[i])
          distance += Math.abs(next[i] - displayedShares[i])
        }
        // Limit the combined movement even when several measurements arrive together.
        var blend = distance > 0 ? Math.min(1, dt * 0.5 / distance, 1 - Math.exp(-dt / 0.16)) : 1
        if (distance * L.BW < 0.2) blend = 1
        for (var j = 0; j < 9; j++) next[j] = displayedShares[j] + (next[j] - displayedShares[j]) * blend
        displayedShares = next
        if (finished && blend === 1) { setStage("settle"); tNow = 4.1 }
      }
    } else if (stage === "settle") {
      tNow = 4.1 + stageE
      if (tNow >= 4.8) { var nx = afterScanStage(); setStage(nx); tNow = nx === "idle1" ? 8 : nx === "idle2" ? 14.9 : 17.6 }
    } else if (stage === "clear") {
      tNow = 11.85 + stageE
      if (tNow >= 14.9) { cacheDone = true; lastKind = "caches"; var n2 = (mode === "demo") ? "idle2" : "done"; setStage(n2); tNow = n2 === "idle2" ? 14.9 : 17.6 }
    } else if (stage === "trash") {
      tNow = 14.95 + stageE
      if (tNow >= 17.55) { trashDone = true; lastKind = "trash"; var n3 = (mode !== "demo" && dset.cacheFreed > 0.05) ? "idle1" : "done"; setStage(n3); tNow = n3 === "idle1" ? 8 : 17.6 }
    } else if (stage === "idle1") tNow = 8
    else if (stage === "idle2") tNow = 14.9
    else if (stage === "done") tNow = 17.6
  }

  function tick(dt) {
    clk += dt
    var live = { on: !still, dim: dim, stage: stage, scanPath: null }
    var scanArg = null
    if (!still) {
      advance(dt)
      var key = settled() ? (hoverBtn || hoverBar || hoverRow) : ""
      var kk = 1 - Math.exp(-dt / 0.07), w = {}
      for (var i = 0; i < 9; i++) { var c = L.CATS[i].k; w[c] = (hoverW[c] || 0) + ((c === key ? 1 : 0) - (hoverW[c] || 0)) * kk }
      hoverW = w
      dim += ((key ? 1 : 0) - dim) * (1 - Math.exp(-dt / 0.09))
      live.dim = dim
      if (mode === "real" && stage === "scan") {
        var vals = []
        for (var j = 0; j < 9; j++) vals.push(displayedShares[j] * dset.total)
        scanArg = { vals: vals }
      } else if (mode === "real" && stage === "settle") scanArg = { vals: dset.sizes.slice() }
      if (mode === "real" && model && (stage === "scan" || stage === "settle")) live.scanPath = model.scanning ? model.scanPath : model.pathAt(stage === "settle" ? 1 : reveal)
    }
    var T = still ? demoT : tNow
    var hover = still ? L.hoverW(T) : hoverW
    var DF = Object.assign({}, dset, still ? { cacheDone: T >= 14.9, trashDone: T >= 17.55 } : { cacheDone: cacheDone, trashDone: trashDone, lastKind: lastKind, noClear: stage === "idle2" && !cacheDone && mode !== "demo" })
    var st1 = L.stateAt(T, DF, scanArg, hover, still ? 0 : clk)
    var v1 = L.view(st1, DF, live)
    st = st1; v = v1
    var sh = L.shaderState(st1, DF)
    segs = sh.segs
    bar.segs = sh.segs; bar.dim = sh.dim; bar.headKind = sh.headKind; bar.headX = sh.headX
    bar.time = still ? demoT : shimmerT
    bar.headAmt = sh.headAmt; bar.fillW = sh.fillW; bar.dotMul = sh.dotMul
    var ps = L.particleState(T, DF, sh.segs)
    if (ps) { parts.kind = ps.kind; parts.t0 = ps.t0; parts.t1 = ps.t1; parts.xStart = ps.segment.x1; parts.categoryWidth = ps.segment.w; parts.time = T }
    else parts.kind = 0
    if (!still) {
      var moving = Math.abs(dim - (settled() && (hoverBtn || hoverBar || hoverRow) ? 1 : 0)) > 0.004
      for (var z = 0; z < 9 && !moving; z++) { var wk = L.CATS[z].k, tg = (settled() && (hoverBtn || hoverBar || hoverRow) === wk) ? 1 : 0; if (Math.abs((hoverW[wk] || 0) - tg) > 0.004) moving = true }
      animating = stage === "scan" || stage === "settle" || stage === "clear" || stage === "trash" || moving
    }
  }
  // Frame-driven only while something moves (a scan, the drain, a hover easing): at rest nothing runs, the
  // scene graph has nothing to redraw and the card costs no CPU or GPU. Hover wakes it.
  property bool animating: true
  // The shimmer's clock, in 1/16 s steps so the dither crawls rather than flickers. Runs only while the card
  // is open; it repaints the bar 16 times a second and nothing else.
  property real shimmerT: 0
  Timer {
    interval: 62; repeat: true; running: root.active && !root.still
    onTriggered: { root.shimmerT += 1 / 16; bar.time = root.shimmerT }
  }
  onHoverRowChanged: animating = true
  onHoverBarChanged: animating = true
  onHoverBtnChanged: animating = true
  onStageChanged: animating = true
  FrameAnimation {
    running: root.active && !root.still && root.animating
    onTriggered: root.tick(Math.min(0.1, frameTime))
  }

  // ---- fonts ----
  FontLoader { source: Qt.resolvedUrl("fonts/Inter-Regular.ttf") }
  FontLoader { source: Qt.resolvedUrl("fonts/Inter-Medium.ttf") }
  FontLoader { source: Qt.resolvedUrl("fonts/Inter-SemiBold.ttf") }

  readonly property real baseS: root.s
  function fmt(x) { return x.toFixed(1) + " GB" }
  function px(x) { return x * s }

  // ---- header ----
  SText { id: tv; s: root.s; px: 41.8; weight: Font.Medium; spacing: -1.1; x: 44 * root.s; baselineY: 84.7
    color: "#fff"; text: root.v ? root.v.counter : ""; font.features: ({ "tnum": 1 }) }
  SText { s: root.s; px: 25; spacing: -0.1; x: tv.x + tv.adv + 12 * root.s; baselineY: 85.4; color: "#87878a"
    text: "of " + Math.round(root.dset.total) + " GB used" }

  // rescan
  Item {
    id: rescan
    readonly property bool on: root.mode === "demo" ? root.settled() : root.settled()
    SText { id: rescanText; s: root.s; px: 23.4; baselineY: 77.5; x: 1124 * root.s - adv
      opacity: root.v ? root.v.rescanO : 0.82
      color: rescanArea.containsMouse && rescan.on ? "#e4e5e8" : "#c8c9cd"; text: "Rescan" }
    Item {
      id: rescanIcon
      x: rescanText.x - (13.5 + 28) * root.s; y: 55.5 * root.s
      width: 28; height: 28
      scale: root.s; transformOrigin: Item.TopLeft
      Shape {
        width: 28; height: 28
        rotation: root.v ? root.v.rescanRot : 0
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
          strokeColor: rescan.on ? (rescanArea.containsMouse ? "#ffffff" : "#e0e1e5") : "#a0a2a8"
          strokeWidth: 3
          fillColor: "transparent"
          capStyle: ShapePath.RoundCap
          joinStyle: ShapePath.RoundJoin
          PathSvg { path: "M23 11 A9.4 9.4 0 1 0 22.6 18 M23 4 V11 H16" }
        }
      }
    }
    MouseArea {
      id: rescanArea
      x: rescanIcon.x; y: 54 * root.s; width: 1124 * root.s - rescanIcon.x; height: 30 * root.s
      hoverEnabled: true; enabled: rescan.on
      cursorShape: rescan.on ? Qt.PointingHandCursor : Qt.ArrowCursor
      onClicked: root.startScan(true)
    }
  }

  // ---- info line ----
  Item {
    id: info
    x: 45 * root.s; y: 108 * root.s; width: root.width - 2 * x; height: 30 * root.s
    // one row per category, shown while hovered
    Repeater {
      model: 9
      delegate: Row {
        id: irow
        required property int index
        readonly property real o: root.v ? root.v.rows[index].info : 0
        opacity: o; visible: o > 0.004
        Item { width: 28 * root.s; height: 30 * root.s
          Image { width: 28 * root.s; height: 28 * root.s; y: 1 * root.s; source: Qt.resolvedUrl("icons/" + L.CATS[irow.index].k + ".svg"); sourceSize: Qt.size(28 * root.k, 28 * root.k) } }
        Item { width: 10 * root.s; height: 1 }
        SText { id: inm; s: root.s; px: 23; weight: Font.Medium; baselineY: 23; color: "#f1f2f4"; text: L.CATS[irow.index].n }
        Item { width: 12 * root.s; height: 1 }
        SText { id: isz; s: root.s; px: 22.6; baselineY: 23; color: "#8b8d92"; text: root.st ? root.fmt(root.st.vals[irow.index]) : "" }
        Item { width: 19 * root.s; height: 1 }
        SText { s: root.s; px: 22.5; baselineY: 23; color: "#8b8d92"; text: root.dset.descs[irow.index]
          width: Math.max(0, info.width - x) / scale
          elide: Text.ElideRight }
      }
    }
    // idle
    SText { s: root.s; px: 22.5; baselineY: 23; color: "#848589"; text: root.v ? root.v.availIdle : ""
      opacity: root.v ? root.v.idleO : 0; visible: opacity > 0.004 }
    // scanning / clearing
    Row {
      opacity: root.v ? root.v.scanO : 0; visible: opacity > 0.004
      SText { id: scl; s: root.s; px: 23; weight: Font.Medium; baselineY: 23; color: "#f1f2f4"; text: root.v ? root.v.scanLabel : "" }
      Item { width: 14 * root.s; height: 1 }
      SText { s: root.s; px: 20.7; baselineY: 22; color: "#6a6c71"; font.family: "JetBrainsMono Nerd Font"; text: root.v ? root.v.scanPath : ""
          width: Math.max(0, info.width - x) / scale
          elide: Text.ElideRight }
    }
    // freed
    Row {
      opacity: root.v ? root.v.freedO : 0; visible: opacity > 0.004
      Item { width: 26 * root.s; height: 30 * root.s
        Image { x: -2 * root.s; width: 30 * root.s; height: 30 * root.s; y: 0; source: Qt.resolvedUrl("icons/check.svg"); sourceSize: Qt.size(30 * root.k, 30 * root.k) } }
      Item { width: 14 * root.s; height: 1 }
      SText { s: root.s; px: 23.2; weight: Font.Medium; baselineY: 23; color: "#f1f2f4"; text: root.v ? root.v.freedA : "" }
      Item { width: 9 * root.s; height: 1 }
      SText { s: root.s; px: 22.7; baselineY: 23; color: "#8b8d92"; text: root.v ? root.v.freedB : "" }
    }
  }

  // ---- the bar: one fragment shader (Dither/), plus a mouse area for hovering its segments ----
  property bool dbgBar: true
  property bool dbgParts: true
  DitherBar {
    id: bar
    visible: root.dbgBar
    s: root.s
    look: Object.assign({}, L.P)
    x: (L.BAR_X - margin) * root.s; y: (L.BAR_Y - margin) * root.s
  }
  MouseArea {
    x: L.BAR_X * root.s; y: L.BAR_Y * root.s; width: L.BW * root.s; height: L.BH * root.s
    hoverEnabled: true
    onPositionChanged: function(m) {
      var x = m.x / root.s, hit = ""
      for (var i = 0; i < root.segs.length; i++) { var g = root.segs[i]; if (g.w > 0.6 && x >= g.x0 && x < g.x1) { hit = L.CATS[i].k; break } }
      root.hoverBar = hit
    }
    onExited: root.hoverBar = ""
  }

  // ---- legend ----
  Repeater {
    model: 9
    delegate: Item {
      id: it
      required property int index
      readonly property int col: index % 3
      readonly property int row: Math.floor(index / 3)
      readonly property var rv: root.v ? root.v.rows[index] : null
      x: (33 + col * 370) * root.s; y: (378 + row * 55) * root.s
      width: 362 * root.s; height: 51 * root.s
      Rectangle { anchors.fill: parent; radius: 15 * root.s; color: "#242528"; opacity: it.rv ? it.rv.hv : 0; antialiasing: true }
      Image { x: 16 * root.s; y: 11.5 * root.s; width: 28 * root.s; height: 28 * root.s
        source: Qt.resolvedUrl("icons/" + L.CATS[it.index].k + ".svg"); sourceSize: Qt.size(28 * root.k, 28 * root.k)
        opacity: it.rv ? it.rv.icon : 0.75 }
      SText { x: 59 * root.s; s: root.s; px: 23.2; baselineY: 33.5; color: it.rv ? it.rv.nameCol : "#9d9fa4"
        text: L.CATS[it.index].n }
      SText { id: itv; s: root.s; px: 23; spacing: -0.2; baselineY: 32.9; color: it.rv ? it.rv.valCol : "#686a6f"
        text: root.st ? root.fmt(root.st.vals[it.index]) : ""; x: it.width - 22 * root.s - adv }
      MouseArea { anchors.fill: parent; hoverEnabled: true; enabled: root.settled()
        onEntered: root.hoverRow = L.CATS[it.index].k
        onExited: if (root.hoverRow === L.CATS[it.index].k) root.hoverRow = "" }
    }
  }

  // ---- footer ----
  Rectangle { x: 0; y: 571 * root.s; width: 1168 * root.s; height: Math.max(1, root.s); color: "#202124" }
  Item {
    id: foot
    y: 571 * root.s; width: 1168 * root.s; height: 115 * root.s
    // looking for things
    Item { opacity: root.v ? root.v.ms : 0; visible: opacity > 0.004
      Ui.WaveDots { x: 46 * root.s; y: (616 - 571 + 13.5) * root.s - height / 2
        dot: 6.4 * root.s; color: "#6f7176"; running: visible
      }
      SText { s: root.s; px: 22.5; x: 88 * root.s; baselineY: 637.5 - 571; color: "#6f7176"; text: "Looking for things you can clear" }
    }
    // caches
    Item { opacity: root.v ? root.v.mc : 0; visible: opacity > 0.004
      Image { x: 46 * root.s; y: 45 * root.s; width: 27 * root.s; height: 27 * root.s; source: Qt.resolvedUrl("icons/caches.svg"); sourceSize: Qt.size(27 * root.k, 27 * root.k) }
      SText { s: root.s; px: 22.5; x: 88 * root.s; baselineY: 637.5 - 571; color: "#e3e4e7"
        text: "Caches are using " + root.fmt(root.dset.sizes[7]) + ". Apps rebuild them when they need them." }
    }
    // trash
    Item { opacity: root.v ? root.v.mt : 0; visible: opacity > 0.004
      Image { x: 46 * root.s; y: 45 * root.s; width: 27 * root.s; height: 27 * root.s; source: Qt.resolvedUrl("icons/trash.svg"); sourceSize: Qt.size(27 * root.k, 27 * root.k) }
      SText { s: root.s; px: 22.3; x: 88 * root.s; baselineY: 637.5 - 571; color: "#e3e4e7"
        text: "The Trash is holding " + root.fmt(root.dset.sizes[8]) + " of things you've already deleted." }
    }
    // done
    Item { opacity: root.v ? root.v.md : 0; visible: opacity > 0.004
      Image { x: 43 * root.s; y: 43 * root.s; width: 31 * root.s; height: 31 * root.s; source: Qt.resolvedUrl("icons/check.svg"); sourceSize: Qt.size(31 * root.k, 31 * root.k) }
      SText { s: root.s; px: 22.6; x: 90 * root.s; baselineY: 637.5 - 571; color: "#e3e4e7"; text: "Nothing else is worth clearing right now." }
    }
    // buttons
    component Btn: Item {
      id: btn
      property string label: ""
      property real o: 0
      property bool live: false
      signal clicked()
      property alias hovered: ma.containsMouse
      x: 944 * root.s; y: 30 * root.s; width: 187 * root.s; height: 59 * root.s
      opacity: o; visible: o > 0.004
      scale: ma.pressed && live ? 0.97 : 1
      Behavior on scale { NumberAnimation { duration: 100 } }
      Rectangle { anchors.fill: parent; radius: 15 * root.s; antialiasing: true
        color: btn.live && ma.containsMouse ? "#34353a" : "#26272a"
        Behavior on color { ColorAnimation { duration: 150 } } }
      SText { s: root.s; px: 22.6; weight: Font.Medium; spacing: -0.1; baselineY: 639 - 571 - 30
        x: (btn.width - adv) / 2; color: "#fff"; text: btn.label }
      MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; enabled: btn.live
        cursorShape: btn.live ? Qt.PointingHandCursor : Qt.ArrowCursor; onClicked: btn.clicked() }
    }
    Btn { label: "Clear caches"; o: root.v ? root.v.bc : 0; live: root.stage === "idle1"
      onHoveredChanged: root.hoverBtn = hovered && live ? "caches" : (root.hoverBtn === "caches" ? "" : root.hoverBtn)
      onClicked: { root.hoverBtn = ""; if (root.model && root.mode === "real") root.model.clearCaches(); root.setStage("clear") } }
    Btn { label: "Empty Trash"; o: root.v ? root.v.bt : 0; live: root.stage === "idle2"
      onHoveredChanged: root.hoverBtn = hovered && live ? "trash" : (root.hoverBtn === "trash" ? "" : root.hoverBtn)
      onClicked: { root.hoverBtn = ""; if (root.model && root.mode === "real") root.model.emptyTrash(); root.setStage("trash") } }
  }

  // ---- the drain's dust, over everything ----
  DitherParticles {
    id: parts
    enabled: root.dbgParts
    s: root.s
    rate: L.P.pRate; alpha: L.P.pAlpha
    x: (L.BAR_X + xStart - categoryWidth) * root.s; y: (L.BAR_Y + boxTop) * root.s
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/terminal/ActivityRing.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/terminal/ActivityRing.qml <<'ESHOS_FILE'
import QtQuick
import "../../components"
import qs.Ui as Ui

// How a command is doing: three rising dots while it works; once it has ended,
// a ring closed around a tick, or a cross in red.
Item {
  id: ring
  required property var host
  property bool working: true
  property bool failed: false
  property real size: 24
  readonly property var theme: host.theme
  readonly property real line: size * 2.5 / 24
  readonly property color tint: failed ? theme.system.red
    : host.settings.colorfulLiveActivities ? theme.system.green : theme.accent

  width: size
  height: size

  Ui.WaveDots {
    anchors.centerIn: parent
    visible: ring.working
    running: visible
    color: ring.tint
    dot: ring.size * 4.5 / 24
  }
  Rectangle {
    anchors.fill: parent
    visible: !ring.working
    radius: width / 2
    color: "transparent"
    border.width: ring.line
    border.color: ring.tint
  }
  Text {
    anchors.centerIn: parent
    visible: !ring.working
    text: ring.failed ? "󰅖" : "󰄬"
    color: ring.tint
    font.family: ring.theme.fontFamily
    font.pixelSize: Math.round(ring.theme.px(13) * ring.size / 24)
    font.weight: Font.Bold
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/addons/voxtype/VoxtypePill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/addons/voxtype/VoxtypePill.qml <<'ESHOS_FILE'
import QtQuick
import "../../components"
import qs.Ui as Ui

// Voxtype on the island (see VoxtypeAddon): recording, a pulsing red dot, level
// bars and the length; transcribing, three rising dots and "Transcribing". The ×
// cancels what's being recorded.
Item {
  id: pill
  required property var vox
  readonly property var host: vox.host
  readonly property var theme: host.theme
  readonly property bool recording: vox.phase === "recording"
  readonly property color red: "#ff453a"

  opacity: vox.pillShown ? 1 : 0
  visible: opacity > 0.01
  Behavior on opacity { MotionAnimation { theme: pill.theme; pace: "fade"; curve: "fade" } }

  // Leading: the recording dot, or three dots while transcribing.
  Item {
    id: lead
    anchors.left: parent.left
    anchors.leftMargin: (pill.host.pillHeight - width) / 2
    anchors.verticalCenter: parent.verticalCenter
    width: 20; height: 20

    Rectangle {
      id: dot
      anchors.centerIn: parent
      width: 12; height: 12; radius: 6
      color: pill.red
      visible: pill.recording
      SequentialAnimation on opacity {
        running: pill.recording && pill.visible
        loops: Animation.Infinite
        NumberAnimation { from: 1; to: 0.35; duration: 700; easing.type: Easing.InOutSine }
        NumberAnimation { from: 0.35; to: 1; duration: 700; easing.type: Easing.InOutSine }
      }
    }
    Rectangle {
      id: ring
      anchors.centerIn: parent
      width: 12; height: 12; radius: 6
      color: "transparent"
      border.width: 2
      border.color: pill.red
      visible: pill.recording
      SequentialAnimation {
        running: pill.recording && pill.visible
        loops: Animation.Infinite
        ParallelAnimation {
          NumberAnimation { target: ring; property: "scale"; from: 1; to: 1.7; duration: 1400; easing.type: Easing.OutCubic }
          NumberAnimation { target: ring; property: "opacity"; from: 0.6; to: 0; duration: 1400; easing.type: Easing.OutCubic }
        }
      }
    }
    Ui.WaveDots {
      anchors.centerIn: parent
      dot: 4
      color: Qt.rgba(1, 1, 1, 0.9)
      visible: !pill.recording
      running: visible && pill.vox.pillShown
    }
  }

  // Middle: level bars while recording, the word while transcribing.
  Row {
    id: bars
    anchors.left: lead.right
    anchors.leftMargin: 10
    anchors.verticalCenter: parent.verticalCenter
    spacing: 3
    visible: pill.recording
    Repeater {
      model: 5
      delegate: Rectangle {
        required property int index
        anchors.verticalCenter: parent.verticalCenter
        width: 3; radius: 1.5
        color: Qt.rgba(1, 1, 1, 0.85)
        height: 6
        SequentialAnimation on height {
          running: pill.recording && pill.visible
          loops: Animation.Infinite
          PauseAnimation { duration: (index * 83) % 400 }
          NumberAnimation { to: 6 + ((index * 7) % 5) * 3.2; duration: 240 + (index % 3) * 70; easing.type: Easing.InOutSine }
          NumberAnimation { to: 4; duration: 260 + (index % 4) * 50; easing.type: Easing.InOutSine }
        }
      }
    }
  }
  Text {
    anchors.right: parent.right
    anchors.rightMargin: 16
    anchors.verticalCenter: parent.verticalCenter
    visible: !pill.recording
    text: "Transcribing"
    color: pill.theme.text
    font.family: pill.theme.textFontFamily
    font.pixelSize: pill.theme.size.body
    font.weight: Font.Medium
  }

  // Trailing: the length, with a cancel.
  Row {
    anchors.right: parent.right
    anchors.rightMargin: 14
    anchors.verticalCenter: parent.verticalCenter
    spacing: 8
    visible: pill.recording
    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: pill.vox.timeText(pill.vox.elapsed)
      color: pill.theme.text
      font.family: pill.theme.textFontFamily
      font.pixelSize: pill.theme.size.body
      font.weight: Font.Medium
      font.features: { "tnum": 1 }
    }
    Rectangle {
      width: 18; height: 18; radius: 9
      anchors.verticalCenter: parent.verticalCenter
      color: cancelMouse.containsMouse ? Qt.rgba(1, 1, 1, 0.28) : Qt.rgba(1, 1, 1, 0.16)
      Text {
        anchors.centerIn: parent
        text: "×"
        color: pill.theme.text
        font.pixelSize: 14
        font.weight: Font.Bold
      }
      MouseArea {
        id: cancelMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: pill.vox.control("cancel")
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/components/DownloadPill.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/components/DownloadPill.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import qs.Ui as Ui

// Download live activity, as iOS's, fed by DownloadTracker.qml (browser
// downloads) and PackageUpdateTracker.qml (system updates). While running:
// an arrow in a ring left of the clock, filling as it goes (three rising dots
// when the size is unknown), and the time left, speed or phase on the right.
// When done, it opens straight into a card: the file's icon, its name over
// its size and folder, and an outlined check, each coming in from a blur in
// turn.
IslandPill {
  id: pill
  readonly property var tracker: host.downloads
  // Package updates share this pill; file downloads take precedence.
  readonly property var packages: host.packages
  readonly property bool packageMode: !tracker.active && tracker.finishedName === ""
  readonly property bool downloading: host.downloadActive
  readonly property bool done: host.downloadDone
  readonly property color activityAccent: host.settings.colorfulLiveActivities ? pill.host.theme.system.green : host.theme.accent

  shown: host.downloadPill
  pillWidth: done ? 380 : tracker.active ? 240 : 280
  pillHeight: done ? 76 : host.pillHeight
  keepsClock: !done
  // The finished file, or while downloading either side, opens it (or its
  // folder); a finished update just goes.
  function clicked(mouse) {
    if (done || mouse.x < 56 || mouse.x > width - 90) host.openDownloads()
    else host.view = "controls"
  }

  function formatBytes(n) {
    if (n >= 1073741824) return (n / 1073741824).toFixed(2) + " GB"
    if (n >= 1048576) return (n / 1048576).toFixed(1) + " MB"
    if (n >= 1024) return Math.round(n / 1024) + " KB"
    return Math.round(n) + " B"
  }
  function formatTimeLeft(s) {
    if (s < 60) return Math.max(1, Math.ceil(s)) + " sec"
    if (s < 3600) return Math.ceil(s / 60) + " min"
    return Math.ceil(s / 3600) + " hr"
  }
  function folderName(path) {
    var parts = String(path || "").split("/").filter(function(p) { return p !== "" })
    return parts.length ? parts[parts.length - 1] : ""
  }

  // ---------- Downloading ----------

  Item {
    anchors.fill: parent
    opacity: pill.downloading ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: pill.host.theme; pace: "fade"; curve: "fade" } }

    // A still arrow inside a ring that fills with the progress, or three rising
    // dots when there's no size to measure against.
    Item {
      id: badge
      anchors.left: parent.left
      anchors.leftMargin: (pill.host.pillHeight - height) / 2
      anchors.verticalCenter: parent.verticalCenter
      width: 24; height: 24
      readonly property bool measured: !pill.packageMode && pill.tracker.progress >= 0
      property real sweep: measured ? Math.max(0.03, pill.tracker.progress) : 0
      Behavior on sweep { MotionAnimation { theme: pill.host.theme; pace: "expressive" } }
      onSweepChanged: progressArc.requestPaint()
      Ui.WaveDots {
        anchors.centerIn: parent
        visible: !badge.measured
        running: visible && pill.downloading && pill.visible
        color: pill.activityAccent
        dot: 4.5
      }
      Rectangle {
        anchors.fill: parent
        visible: badge.measured
        radius: width / 2
        color: "transparent"
        border.width: 2.5
        border.color: pill.host.theme.withAlpha(pill.activityAccent, 0.25)
      }
      Canvas {
        id: progressArc
        anchors.fill: parent
        visible: badge.measured
        onPaint: {
          var ctx = getContext("2d")
          ctx.reset()
          ctx.strokeStyle = pill.activityAccent
          ctx.lineWidth = 2.5
          ctx.lineCap = "round"
          ctx.beginPath()
          ctx.arc(width / 2, height / 2, width / 2 - 1.25, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * badge.sweep)
          ctx.stroke()
        }
        Connections {
          target: pill
          function onActivityAccentChanged() { progressArc.requestPaint() }
        }
      }
      Text {
        anchors.centerIn: parent
        visible: badge.measured
        text: pill.packageMode ? "󰏗" : "󰁅"
        color: pill.activityAccent
        font.family: pill.host.theme.fontFamily
        font.pixelSize: pill.host.theme.px(13)
        font.weight: Font.Bold
      }
    }

    Row {
      anchors.right: parent.right
      anchors.rightMargin: 16
      anchors.verticalCenter: parent.verticalCenter
      spacing: 5
      Text {
        visible: !pill.packageMode && pill.tracker.items.length > 1
        text: pill.tracker.items.length
        color: Qt.rgba(1, 1, 1, 0.5)
        font.family: pill.host.theme.textFontFamily
        font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.body)
        font.pixelSize: pill.host.theme.size.body
        font.weight: Font.DemiBold
        font.features: { "tnum": 1 }
      }
      Text {
        text: pill.packageMode ? pill.packages.status
          : pill.tracker.timeLeft >= 0 ? pill.formatTimeLeft(pill.tracker.timeLeft)
          : pill.tracker.awaitingSize || pill.tracker.bytes === 0 ? "0 sec"
          : pill.tracker.speed > 0 ? pill.formatBytes(pill.tracker.speed) + "/s"
          : pill.formatBytes(pill.tracker.bytes)
        textFormat: Text.PlainText
        color: pill.host.theme.text
        font.family: pill.host.theme.textFontFamily
        font.pixelSize: pill.host.theme.size.body
        font.weight: Font.DemiBold
        font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.body)
        font.features: { "tnum": 1 }
      }
    }
  }

  // ---------- Finished ----------

  PillReveal { id: reveal; theme: pill.host.theme; shown: pill.done }

  Item {
    anchors.fill: parent
    opacity: pill.done ? 1 : 0
    Behavior on opacity { MotionAnimation { theme: pill.host.theme; pace: "fade"; curve: "fade" } }

    // The file type's icon on a faint tile, as Finder's.
    Rectangle {
      id: fileTile
      anchors.left: parent.left
      anchors.leftMargin: 14
      anchors.verticalCenter: parent.verticalCenter
      width: 46; height: 46; radius: pill.host.theme.radii.large
      color: Qt.rgba(1, 1, 1, 0.06)
      border.width: 1
      border.color: Qt.rgba(1, 1, 1, 0.08)
      opacity: reveal.leadingIn
      PillPart { progress: reveal.leadingIn }
      readonly property string iconSource: pill.packageMode ? ""
        : Quickshell.iconPath(pill.tracker.finishedIcon || "text-x-generic", "text-x-generic")
      Image {
        anchors.centerIn: parent
        visible: !pill.packageMode && status === Image.Ready
        source: fileTile.iconSource
        sourceSize: Qt.size(34, 34)
        width: 34; height: 34
        asynchronous: true
      }
      Text {
        anchors.centerIn: parent
        visible: pill.packageMode
        text: "󰏗"
        color: pill.host.theme.text
        font.family: pill.host.theme.fontFamily
        font.pixelSize: pill.host.theme.px(22)
      }
    }
    Column {
      id: details
      anchors.left: fileTile.right
      anchors.leftMargin: 14
      anchors.right: bigCheck.left
      anchors.rightMargin: 12
      anchors.verticalCenter: parent.verticalCenter
      spacing: 2
      opacity: reveal.middleIn
      PillPart { progress: reveal.middleIn; scaleFrom: 1 }
      Text {
        width: parent.width
        text: pill.packageMode ? pill.packages.finishedTitle : pill.tracker.finishedName
        textFormat: Text.PlainText
        elide: Text.ElideMiddle
        color: pill.host.theme.text
        font.family: pill.host.theme.textFontFamily
        font.features: { "tnum": 1 }
        font.pixelSize: pill.host.theme.size.title3
        font.weight: Font.DemiBold
        font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.title3)
      }
      Text {
        width: parent.width
        text: pill.packageMode ? pill.packages.finishedDetail
          : (pill.tracker.finishedBytes > 0 ? pill.formatBytes(pill.tracker.finishedBytes) + " · " : "")
            + pill.folderName(pill.tracker.folder)
        textFormat: Text.PlainText
        elide: Text.ElideRight
        color: Qt.rgba(1, 1, 1, 0.55)
        font.family: pill.host.theme.textFontFamily
        font.letterSpacing: pill.host.theme.tracking(pill.host.theme.textFontFamily, pill.host.theme.size.callout)
        font.features: { "tnum": 1 }
        font.pixelSize: pill.host.theme.size.callout
      }
    }
    // Outlined, its tick drawn in once it's there; the whole pill opens the
    // file.
    CheckCircle {
      id: bigCheck
      anchors.right: parent.right
      anchors.rightMargin: 18
      anchors.verticalCenter: parent.verticalCenter
      width: 32; height: 32
      ink: "#ffffff"
      lineWidth: 2.2
      drawn: reveal.trailingIn
      opacity: Math.min(1, reveal.trailingIn * 2)
      PillPart { progress: reveal.trailingIn; scaleFrom: 1 }
    }
  }

  // A thin ring with a tick in it; `drawn` (0 to 1) draws the tick in.
  component CheckCircle: Canvas {
    id: check
    property color ink: "#ffffff"
    property real lineWidth: 1.6
    property real drawn: 1
    onInkChanged: requestPaint()
    onDrawnChanged: requestPaint()
    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      ctx.strokeStyle = ink
      ctx.lineWidth = lineWidth
      ctx.lineCap = "round"
      ctx.lineJoin = "round"
      var r = width / 2 - lineWidth / 2
      ctx.beginPath()
      ctx.arc(width / 2, height / 2, r, 0, Math.PI * 2)
      ctx.stroke()
      // The tick: a short stroke down, then a long one up, drawn in order.
      var a = [width * 0.3, height * 0.52], b = [width * 0.44, height * 0.66], c = [width * 0.7, height * 0.36]
      var first = Math.hypot(b[0] - a[0], b[1] - a[1]), second = Math.hypot(c[0] - b[0], c[1] - b[1])
      var length = (first + second) * Math.max(0, Math.min(1, drawn))
      if (length <= 0) return
      ctx.beginPath()
      ctx.moveTo(a[0], a[1])
      if (length <= first) {
        var t = length / first
        ctx.lineTo(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)
      } else {
        var u = (length - first) / second
        ctx.lineTo(b[0], b[1])
        ctx.lineTo(b[0] + (c[0] - b[0]) * u, b[1] + (c[1] - b[1]) * u)
      }
      ctx.stroke()
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/bluetooth/BluetoothView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/bluetooth/BluetoothView.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Layouts
import "../../components"
import Quickshell
import Quickshell.Bluetooth
import qs.Ui as Ui

// Bluetooth devices, opened from the Control Center's Bluetooth tile, laid out
// like the Wi-Fi view and macOS's Bluetooth module: My Devices (connected
// first, then remembered) and a collapsible Other Devices, found while the
// view scans. Bluetooth itself turns on and off from the Control Center's
// tile. Actions use eshos-bluetooth-device.
// Keyboard: ↑/↓ (or Tab, j/k) to move, Enter/Space to connect, disconnect, or
// open Other Devices; Delete/x to forget; Esc to go back to the Control
// Center.
ColumnLayout {
  id: bt
  required property var host
  property bool active: false

  readonly property color accent: host.theme.accent
  readonly property color accentInk: host.theme.accentText
  readonly property color text: host.theme.text
  readonly property color textMuted: host.theme.secondary
  readonly property color tile: host.theme.tile
  readonly property color card: host.theme.card
  readonly property color edge: host.theme.fill("quiet")
  readonly property color well: host.theme.well
  readonly property color wellHover: host.theme.wellHover
  readonly property string iconFont: host.theme.fontFamily

  readonly property var adapter: Bluetooth.defaultAdapter
  readonly property bool powered: !!(adapter && adapter.enabled)
  readonly property bool scanning: !!(adapter && adapter.discovering)
  // Set once we start a scan, cleared once BlueZ reports it down. Nothing
  // else ends the scan quickshell holds, and a lingering one starves A2DP.
  property bool owesDiscoveryStop: false
  // Address -> "connecting" | "disconnecting" | "forgetting".
  property var pending: ({})

  // Rows hold plain values only: a live BlueZ Device in a delegate can be
  // destroyed mid-incubation during discovery churn and crash quickshell.
  // Actions look the device up again by address.
  readonly property var rows: {
    var devs = Bluetooth.devices ? Bluetooth.devices.values : []
    var groups = { connected: [], known: [], nearby: [] }
    for (var i = 0; i < devs.length; i++) {
      var d = devs[i]
      if (!d) continue
      var name = String(d.deviceName || d.name || "").trim()
      if (!name || /^([0-9a-f]{2}[:-]){5}[0-9a-f]{2}$/i.test(name) || /^[0-9a-f-]{32,36}$/i.test(name)) continue
      var section = d.connected ? "connected" : (d.paired || d.bonded || d.trusted) ? "known" : "nearby"
      var action = pending[d.address] || ""
      if ((action === "connecting" && d.connected) || (action === "disconnecting" && !d.connected)
          || (action === "forgetting" && section === "nearby")) action = ""
      groups[section].push({
        address: String(d.address || ""),
        name: name,
        section: section,
        connected: !!d.connected,
        battery: d.batteryAvailable ? Math.round(d.battery * 100) : -1,
        pending: action
      })
    }
    var byName = function(a, b) { return a.name.localeCompare(b.name) }
    return groups.connected.sort(byName)
      .concat(groups.known.sort(byName))
      .concat(scanning ? groups.nearby.sort(byName) : [])
  }

  // What the list shows: My Devices (connected first, then remembered) and
  // Other Devices, which starts collapsed while a device is connected, as the
  // Wi-Fi view's Other Networks does.
  readonly property bool anyConnected: rows.some(function(r) { return !!r.connected })
  property var otherOpenChoice: null
  readonly property bool otherOpen: otherOpenChoice !== null ? otherOpenChoice : !anyConnected
  readonly property var displayRows: {
    var mine = rows.filter(function(r) { return r.address && r.section !== "nearby" })
    var other = rows.filter(function(r) { return r.address && r.section === "nearby" })
    var out = []
    if (mine.length) out = out.concat([{ header: "My Devices" }], mine)
    if (other.length || scanning) {
      out.push({ header: "Other Devices", toggle: true })
      if (otherOpen) out = out.concat(other)
    }
    return out
  }

  // Keyboard cursor, by address so it survives rows reordering; "other" is the
  // Other Devices header.
  property string selectedKey: ""
  // The keyboard highlight appears once the keys are used, as on macOS.
  property bool usingKeys: false
  readonly property var navKeys: {
    var keys = []
    for (var i = 0; i < displayRows.length; i++) {
      if (displayRows[i].address) keys.push(displayRows[i].address)
      else if (displayRows[i].toggle) keys.push("other")
    }
    return keys
  }
  readonly property string cursor: navKeys.indexOf(selectedKey) !== -1 ? selectedKey : navKeys[0] || ""
  onCursorChanged: {
    for (var i = 0; i < displayRows.length; i++) {
      var r = displayRows[i]
      if (r.address === cursor || (cursor === "other" && r.toggle)) { list.positionViewAtIndex(i, ListView.Contain); return }
    }
  }
  function move(delta) {
    if (!usingKeys) { usingKeys = true; return }
    var i = navKeys.indexOf(cursor)
    if (i !== -1) selectedKey = navKeys[Math.max(0, Math.min(navKeys.length - 1, i + delta))]
  }
  function rowFor(address) {
    for (var i = 0; i < rows.length; i++) if (rows[i].address === address) return rows[i]
    return null
  }

  function deviceFor(address) {
    var devs = Bluetooth.devices ? Bluetooth.devices.values : []
    for (var i = 0; i < devs.length; i++) if (devs[i] && devs[i].address === address) return devs[i]
    return null
  }
  function setPending(address, action) {
    var next = {}
    for (var k in pending) next[k] = pending[k]
    if (action) next[address] = action
    else delete next[address]
    pending = next
    if (action) pendingTimeout.restart()
  }
  function run(row, action, label) {
    setPending(row.address, label)
    Quickshell.execDetached(["eshos-bluetooth-device", action, row.address])
  }
  function activate(row) {
    if (row.pending) return
    if (row.connected) {
      var d = deviceFor(row.address)
      if (d && d.disconnect) d.disconnect()
      run(row, "disconnect", "disconnecting")
    } else run(row, row.section === "known" ? "connect" : "pair", "connecting")
  }

  // Pairing gives up after ~20s in eshos-bluetooth-device; drop any spinner
  // that never saw its state change.
  Timer { id: pendingTimeout; interval: 25000; onTriggered: bt.pending = ({}) }

  // BlueZ rejects StartDiscovery while the adapter powers up, and scans time
  // out on their own: keep nudging it on while the view is open.
  Timer {
    interval: 1000
    repeat: true
    triggeredOnStart: true
    running: bt.active && bt.powered && !bt.scanning
    onTriggered: { bt.owesDiscoveryStop = true; bt.adapter.discovering = true }
  }
  // Stop bound to BlueZ's confirmed state, not a write at close: quickshell
  // drops a write matching the last reported value, so a stop sent before a
  // start is confirmed would be swallowed.
  Timer {
    interval: 1000
    repeat: true
    triggeredOnStart: true
    property int attempts: 0
    running: !bt.active && bt.owesDiscoveryStop && bt.scanning
    onRunningChanged: if (running) attempts = 0
    onTriggered: {
      if (++attempts > 3) { bt.owesDiscoveryStop = false; return }
      bt.adapter.discovering = false
    }
  }
  Connections {
    target: bt.adapter
    function onDiscoveringChanged() { if (!bt.adapter.discovering) bt.owesDiscoveryStop = false }
  }

  onActiveChanged: if (active) { selectedKey = ""; otherOpenChoice = null; usingKeys = false; Qt.callLater(function() { bt.forceActiveFocus() }) }
  Keys.onPressed: function(event) {
    var k = event.key
    var row = bt.rowFor(bt.cursor)
    if (k === Qt.Key_Down || k === Qt.Key_J || (k === Qt.Key_Tab && !(event.modifiers & Qt.ShiftModifier))) bt.move(1)
    else if (k === Qt.Key_Up || k === Qt.Key_K || k === Qt.Key_Backtab) bt.move(-1)
    else if (!bt.usingKeys && (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space || k === Qt.Key_Delete || k === Qt.Key_X))
      bt.usingKeys = true
    else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
      if (bt.cursor === "other") bt.otherOpenChoice = !bt.otherOpen
      else if (row) bt.activate(row)
    } else if (k === Qt.Key_Delete || k === Qt.Key_X) {
      if (row && row.section !== "nearby" && !row.pending) bt.run(row, "forget", "forgetting")
    } else if (k === Qt.Key_Escape) bt.host.view = "controls"
    else return
    event.accepted = true
  }

  spacing: 8

  // Header: back to the Control Center and the title.
  RowLayout {
    Layout.fillWidth: true
    Layout.preferredHeight: 34
    Layout.leftMargin: 4
    Layout.rightMargin: 6
    spacing: 8
    Rectangle {
      scale: backMouse.pressed ? 0.92 : 1
      Behavior on scale { MotionAnimation { theme: bt.host.theme; pace: backMouse.pressed ? "press" : "standard" } }
      Layout.preferredWidth: 32
      Layout.preferredHeight: 32
      radius: height / 2
      color: backMouse.containsMouse ? bt.well : bt.card
      Tooltip { theme: bt.host.theme; text: "Control Center" }
      Text { anchors.centerIn: parent; text: "󰅁"; color: bt.text; font.family: bt.iconFont; font.pixelSize: bt.host.theme.px(17) }
      MouseArea { id: backMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: bt.host.view = "controls" }
    }
    Text {
      text: "Bluetooth"
      color: bt.text
      font.family: bt.host.theme.textFontFamily
      font.letterSpacing: bt.host.theme.tracking(bt.host.theme.textFontFamily, bt.host.theme.size.title2)
      font.pixelSize: bt.host.theme.size.title2
      font.weight: Font.DemiBold
    }
    Item { Layout.fillWidth: true }
  }

  Rectangle {
    Layout.fillWidth: true
    Layout.preferredHeight: body.implicitHeight + 12
    radius: bt.host.theme.radii.card
    color: bt.card
    border.width: 1
    border.color: bt.edge

    ColumnLayout {
      id: body
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: 6
      spacing: 0

      EmptyState {
        visible: !bt.displayRows.length
        Layout.fillWidth: true
        host: bt.host
        glyph: !bt.adapter || !bt.powered ? "󰂲" : "󰂯"
        text: !bt.adapter ? "No Bluetooth adapter" : !bt.powered ? "Bluetooth is off" : "Looking for devices…"
      }

      ListView {
        id: list
        OverlayScrollbar { flickable: list; parent: list; theme: bt.host.theme }
        visible: bt.displayRows.length > 0
        Layout.fillWidth: true
        // Grows and shrinks with the rows as they fade in and out, instead
        // of jumping to the new content height. Off until the list has been
        // showing for a moment, so opening the view or its first rows don't
        // grow it from nothing.
        property bool heightSettled: false
        readonly property bool settleWanted: bt.active && bt.displayRows.length > 0
        onSettleWantedChanged: {
          heightSettled = false
          if (settleWanted) heightSettleTimer.restart()
        }
        Timer {
          id: heightSettleTimer
          interval: bt.host.theme.motionDuration("morph")
          onTriggered: list.heightSettled = list.settleWanted
        }
        property real frameHeight: Math.min(contentHeight, 460)
        Behavior on frameHeight { enabled: list.heightSettled; MotionAnimation { theme: bt.host.theme; pace: "standard" } }
        Layout.preferredHeight: frameHeight
        clip: true
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        model: rowModel.model
        // Kept by key, so a scan or opening Other Devices fades rows in
        // and out and slides the rest, instead of rebuilding the list; the
        // first fill just appears.
        KeyedListModel {
          id: rowModel
          values: bt.displayRows
          keyOf: function(r) { return r.header !== undefined ? "header:" + r.header : r.address }
        }
        add: Transition {
          enabled: rowModel.primed && bt.active
          MotionAnimation { theme: bt.host.theme; property: "opacity"; from: 0; to: 1; pace: "fade"; curve: "fade" }
        }
        remove: Transition {
          enabled: bt.active
          MotionAnimation { theme: bt.host.theme; property: "opacity"; to: 0; pace: "exit"; curve: "exit" }
        }
        move: Transition {
          enabled: bt.active
          MotionAnimation { theme: bt.host.theme; property: "y"; pace: "standard" }
        }
        // Also settles opacity, in case a row was still fading in.
        displaced: Transition {
          enabled: bt.active
          MotionAnimation { theme: bt.host.theme; property: "y"; pace: "standard" }
          MotionAnimation { theme: bt.host.theme; property: "opacity"; to: 1; pace: "fade"; curve: "fade" }
        }
        delegate: Item {
          id: row
          required property var entry
          required property int index
          readonly property var modelData: entry
          readonly property bool isHeader: modelData.header !== undefined
          readonly property bool isSelected: bt.usingKeys && (isHeader ? (!!modelData.toggle && bt.cursor === "other") : modelData.address === bt.cursor)
          width: ListView.view.width
          height: isHeader ? 38 : 48

          // Section header; Other Devices opens and closes, with a spinner
          // while Bluetooth scans.
          Rectangle {
            visible: row.isHeader
            anchors.fill: parent
            // index is -1 while a removed header fades out; it keeps its gap.
            anchors.topMargin: row.index !== 0 ? 4 : 0
            radius: 8
            color: row.modelData.toggle && (headerMouse.containsMouse || row.isSelected) ? bt.tile : "transparent"
            Behavior on color { MotionColorAnimation { theme: bt.host.theme } }
            Rectangle {
              visible: row.index !== 0
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.leftMargin: 10
              anchors.rightMargin: 10
              anchors.bottom: parent.top
              anchors.bottomMargin: 2
              height: 1
              color: bt.host.theme.fill("subtle")
            }
            Text {
              anchors.left: parent.left
              anchors.leftMargin: 10
              anchors.verticalCenter: parent.verticalCenter
              text: row.modelData.header || ""
              color: bt.textMuted
              font.family: bt.host.theme.textFontFamily
              font.letterSpacing: bt.host.theme.tracking(bt.host.theme.textFontFamily, bt.host.theme.size.body)
              font.pixelSize: bt.host.theme.size.body
              font.weight: Font.DemiBold
            }
            Row {
              anchors.right: parent.right
              anchors.rightMargin: 10
              anchors.verticalCenter: parent.verticalCenter
              spacing: 8
              visible: !!row.modelData.toggle
              Ui.WaveDots {
                anchors.verticalCenter: parent.verticalCenter
                visible: bt.scanning
                running: visible && bt.active
                color: bt.textMuted
                dot: bt.host.theme.px(3.5)
              }
              Chevron {
                anchors.verticalCenter: parent.verticalCenter
                theme: bt.host.theme
                open: bt.otherOpen
                color: bt.textMuted
                pixelSize: bt.host.theme.px(17)
              }
            }
            MouseArea {
              id: headerMouse
              anchors.fill: parent
              enabled: !!row.modelData.toggle
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: bt.otherOpenChoice = !bt.otherOpen
            }
          }

          // A device: round Bluetooth icon (accent when connected), the name
          // and what it's doing, and its battery on the right.
          Rectangle {
            visible: !row.isHeader
            anchors.fill: parent
            radius: 8
            color: rowMouse.pressed ? bt.well : rowMouse.containsMouse || forgetMouse.containsMouse || row.isSelected ? bt.tile : "transparent"
            Behavior on color { MotionColorAnimation { theme: bt.host.theme } }

            Rectangle {
              id: badge
              anchors.left: parent.left
              anchors.leftMargin: 8
              anchors.verticalCenter: parent.verticalCenter
              width: 34; height: 34; radius: 17
              color: row.modelData.connected ? bt.accent : bt.well
              Text {
                anchors.centerIn: parent
                text: "󰂯"
                color: row.modelData.connected ? bt.accentInk : bt.text
                font.family: bt.iconFont
                font.pixelSize: bt.host.theme.px(18)
              }
            }
            Column {
              anchors.left: badge.right
              anchors.leftMargin: 10
              anchors.right: trailing.left
              anchors.rightMargin: 8
              anchors.verticalCenter: parent.verticalCenter
              Text {
                width: parent.width
                text: row.modelData.name || ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: bt.text
                font.family: bt.host.theme.textFontFamily
                font.letterSpacing: bt.host.theme.tracking(bt.host.theme.textFontFamily, bt.host.theme.size.title3)
                font.pixelSize: bt.host.theme.size.title3
              }
              Text {
                width: parent.width
                readonly property string status: row.modelData.pending === "connecting" ? "Connecting…"
                  : row.modelData.pending === "disconnecting" ? "Disconnecting…"
                  : row.modelData.pending === "forgetting" ? "Forgetting…"
                  : ""
                visible: status !== ""
                text: status
                color: bt.textMuted
                font.family: bt.host.theme.textFontFamily
                font.letterSpacing: bt.host.theme.tracking(bt.host.theme.textFontFamily, bt.host.theme.size.callout)
                font.pixelSize: bt.host.theme.size.callout
              }
            }
            MouseArea {
              id: rowMouse
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: row.modelData.pending ? Qt.BusyCursor : Qt.PointingHandCursor
              onClicked: bt.activate(row.modelData)
            }
            // Trailing: the battery of a connected device, as macOS shows it,
            // then forget (remembered devices, on hover).
            Row {
              id: trailing
              anchors.right: parent.right
              anchors.rightMargin: 10
              anchors.verticalCenter: parent.verticalCenter
              spacing: 8
              Row {
                visible: !!row.modelData.connected && row.modelData.battery >= 0 && !row.modelData.pending
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                readonly property bool low: row.modelData.battery <= 20
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  text: row.modelData.battery + "%"
                  color: parent.low ? bt.host.theme.system.red : bt.textMuted
                  font.family: bt.host.theme.textFontFamily
                  font.letterSpacing: bt.host.theme.tracking(bt.host.theme.textFontFamily, bt.host.theme.size.body)
                  font.pixelSize: bt.host.theme.size.body
                  font.features: { "tnum": 1 }
                }
                BatteryIcon {
                  anchors.verticalCenter: parent.verticalCenter
                  level: row.modelData.battery || 0
                  low: parent.low
                  color: bt.text
                }
              }
              Rectangle {
                id: forgetButton
                scale: forgetMouse.pressed ? 0.9 : 1
                Behavior on scale { MotionAnimation { theme: bt.host.theme; pace: forgetMouse.pressed ? "press" : "standard" } }
                // Fades in on hover and out quicker, and takes no clicks
                // while it fades out.
                readonly property bool shown: row.modelData.section !== "nearby" && !row.modelData.pending
                  && (rowMouse.containsMouse || forgetMouse.containsMouse || row.isSelected)
                opacity: shown ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { MotionAnimation { theme: bt.host.theme; pace: forgetButton.shown ? "fade" : "exit"; curve: forgetButton.shown ? "fade" : "exit" } }
                anchors.verticalCenter: parent.verticalCenter
                width: 26; height: 26; radius: 13
                color: forgetMouse.containsMouse ? bt.wellHover : "transparent"
                Tooltip { theme: bt.host.theme; text: "Forget This Device" }
                Text {
                  anchors.centerIn: parent
                  text: "󰅖"
                  color: forgetMouse.containsMouse ? bt.text : bt.textMuted
                  font.family: bt.iconFont
                  font.pixelSize: bt.host.theme.px(15)
                }
                MouseArea {
                  id: forgetMouse
                  anchors.fill: parent
                  enabled: forgetButton.shown
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: bt.run(row.modelData, "forget", "forgetting")
                }
              }
            }
          }
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/addons/guilhermerisu.island/views/wifi/WifiView.qml
put 644 /usr/share/eshos/shell/addons/guilhermerisu.island/views/wifi/WifiView.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Layouts
import "../../components"
import "../../services"
import Quickshell.Io
import Quickshell.Networking
import qs.Ui as Ui

// Wi-Fi networks, opened from the Control Center's Wi-Fi tile, laid out like
// macOS's Wi-Fi module: Known Networks (the connected one first),
// a collapsible Other Networks, and Wi-Fi Settings. Connect, disconnect, and
// forget go through NetworkManager; secured networks that aren't saved ask for
// a password inline.
// Keyboard: ↑/↓ (or Tab, j/k) to move, Enter/Space to toggle, connect or
// disconnect, open Other Networks, or open settings; Delete/x to forget; Esc
// to cancel a password or go back to the Control Center. A Speed Test row
// above the footer measures download and upload with eshOS's own helper
// (SpeedTest) while a connection is up.
ColumnLayout {
  id: wf
  required property var host
  property bool active: false

  readonly property color accent: host.theme.accent
  readonly property color accentInk: host.theme.accentText
  readonly property color text: host.theme.text
  readonly property color textMuted: host.theme.secondary
  readonly property color tile: host.theme.tile
  readonly property color card: host.theme.card
  readonly property color edge: host.theme.fill("quiet")
  readonly property color well: host.theme.well
  readonly property color wellHover: host.theme.wellHover
  readonly property string iconFont: host.theme.fontFamily

  readonly property var device: {
    var devs = Networking.devices ? Networking.devices.values : []
    var fallback = null
    for (var i = 0; i < devs.length; i++) {
      var d = devs[i]
      if (!d || d.type !== DeviceType.Wifi) continue
      if (d.connected) return d
      if (!fallback) fallback = d
    }
    return fallback
  }
  readonly property bool powered: !!device && Networking.wifiEnabled
  readonly property bool scanning: !!(device && device.scannerEnabled)

  // Any live link will do (Ethernet included): the helper tests the default
  // route, not this view's adapter.
  readonly property bool online: {
    var devs = Networking.devices ? Networking.devices.values : []
    return devs.some(function(d) { return !!d && !!d.connected })
  }
  readonly property bool canSpeedTest: speed.available && online
  onCanSpeedTestChanged: if (!canSpeedTest) speed.stop()
  SpeedTest { id: speed; active: wf.active }
  // The dials' full scale: the smallest stop that holds both readings, so
  // they share one scale and it only grows during a run.
  readonly property real speedScale: {
    var top = Math.max(speed.download, speed.upload)
    var stops = [100, 250, 500, 1000, 2500, 5000, 10000]
    for (var i = 0; i < stops.length; i++) if (top <= stops[i] * 0.92) return stops[i]
    return stops[stops.length - 1]
  }

  // The most the network list may take: its usual 460, less on a screen too
  // short for that and everything around it (the island's margin and padding,
  // the header, the card's padding and footer, the Speed Test row and dials).
  readonly property real listRoom: {
    var speedRoom = !canSpeedTest ? 0 : 51 + (speed.error !== "" ? 12 : 0) + (speed.running || speed.done ? 128 : 0)
    return Window.height > 0 ? Math.min(460, Math.max(120, Window.height - 197 - speedRoom)) : 460
  }

  // Network being joined, so its connectionFailed can be reported.
  property var attempt: null
  property string failedName: ""
  property string failedReason: ""
  // Name of the network whose password field is open.
  property string passwordFor: ""
  // Kept here, not in the field: a row's delegate goes when it leaves the list.
  property string passwordText: ""
  // Show the typed password in clear; reset whenever a field opens or the view closes.
  property bool revealPassword: false
  onPasswordForChanged: revealPassword = false

  // Rows hold plain values only, as in the Bluetooth view: networks come and
  // go during scans. Actions look the network up again by name.
  readonly property var rows: {
    var nets = device && device.networks ? device.networks.values : []
    var groups = { connected: [], known: [], nearby: [] }
    for (var i = 0; i < nets.length; i++) {
      var n = nets[i]
      if (!n) continue
      var name = String(n.name || "").trim()
      if (!name) continue
      var section = n.connected ? "connected" : n.known ? "known" : "nearby"
      var pending = n.state === ConnectionState.Connecting ? "connecting"
        : n.state === ConnectionState.Disconnecting ? "disconnecting" : ""
      groups[section].push({
        address: name,
        name: name,
        section: section,
        connected: !!n.connected,
        secure: n.security !== WifiSecurityType.Open && n.security !== WifiSecurityType.Owe,
        strength: n.signalStrength,
        pending: pending
      })
    }
    var byName = function(a, b) { return a.name.localeCompare(b.name) }
    return groups.connected.sort(byName)
      .concat(groups.known.sort(byName))
      .concat(groups.nearby.sort(function(a, b) { return b.strength - a.strength }))
  }

  // What the list shows: Known Networks (connected first, then saved) and
  // Other Networks, which starts collapsed while a network is connected, as
  // on macOS.
  readonly property bool anyConnected: rows.some(function(r) { return !!r.connected })
  property var otherOpenChoice: null
  readonly property bool otherOpen: otherOpenChoice !== null ? otherOpenChoice : !anyConnected
  readonly property var displayRows: {
    var known = rows.filter(function(r) { return r.address && r.section !== "nearby" })
    var other = rows.filter(function(r) { return r.address && r.section === "nearby" })
    var out = []
    if (known.length) out = out.concat([{ header: "Known Networks" }], known)
    if (other.length) {
      out.push({ header: "Other Networks", toggle: true })
      if (otherOpen) out = out.concat(other)
    }
    return out
  }

  // Keyboard cursor, by name so it survives rows reordering; "other" is the
  // Other Networks header, "settings" the footer.
  property string selectedKey: ""
  // The keyboard highlight appears once the keys are used, as on macOS.
  property bool usingKeys: false
  readonly property var navKeys: {
    var keys = []
    for (var i = 0; i < displayRows.length; i++) {
      if (displayRows[i].address) keys.push(displayRows[i].address)
      else if (displayRows[i].toggle) keys.push("other")
    }
    if (canSpeedTest) keys.push("speed")
    keys.push("settings")
    return keys
  }
  readonly property string cursor: navKeys.indexOf(selectedKey) !== -1 ? selectedKey : navKeys[0] || ""
  onCursorChanged: {
    for (var i = 0; i < displayRows.length; i++) {
      var r = displayRows[i]
      if (r.address === cursor || (cursor === "other" && r.toggle)) { list.positionViewAtIndex(i, ListView.Contain); return }
    }
  }
  function move(delta) {
    if (!usingKeys) { usingKeys = true; return }
    var i = navKeys.indexOf(cursor)
    if (i !== -1) selectedKey = navKeys[Math.max(0, Math.min(navKeys.length - 1, i + delta))]
  }
  function rowFor(name) {
    for (var i = 0; i < rows.length; i++) if (rows[i].address === name) return rows[i]
    return null
  }

  function networkFor(name) {
    var nets = device && device.networks ? device.networks.values : []
    for (var i = 0; i < nets.length; i++) if (nets[i] && nets[i].name === name) return nets[i]
    return null
  }
  function toggleSpeedTest() { if (speed.running) speed.stop(); else speed.start() }
  // Settings → Network.
  function openSettings() { host.openSettings("Network") }
  function activate(row) {
    if (row.pending) return
    var n = networkFor(row.address)
    if (!n) return
    failedName = ""
    if (row.connected) { n.disconnect(); return }
    if (row.section === "nearby" && row.secure) { passwordText = ""; passwordFor = row.address; return }
    attempt = n
    n.connect()
  }
  function join(name, psk) {
    var n = networkFor(name)
    passwordFor = ""
    if (!n || !psk) return
    failedName = ""
    attempt = n
    n.connectWithPsk(psk)
  }
  function forget(row) {
    var n = networkFor(row.address)
    if (n && !row.pending) n.forget()
  }

  Connections {
    target: wf.attempt
    function onConnectionFailed(reason) {
      wf.failedName = wf.attempt.name
      wf.failedReason = reason === ConnectionFailReason.NoSecrets || reason === ConnectionFailReason.WifiAuthTimeout
        ? "Wrong password" : "Couldn't connect"
    }
  }

  // Scan only while the view is open.
  Binding {
    when: !!wf.device
    target: wf.device
    property: "scannerEnabled"
    value: wf.active && wf.powered
    restoreMode: Binding.RestoreNone
  }

  onActiveChanged: if (active) { selectedKey = ""; passwordFor = ""; revealPassword = false; failedName = ""; otherOpenChoice = null; usingKeys = false; Qt.callLater(function() { wf.forceActiveFocus() }) }
  Keys.onPressed: function(event) {
    var k = event.key
    var row = wf.rowFor(wf.cursor)
    if (k === Qt.Key_Down || k === Qt.Key_J || (k === Qt.Key_Tab && !(event.modifiers & Qt.ShiftModifier))) wf.move(1)
    else if (k === Qt.Key_Up || k === Qt.Key_K || k === Qt.Key_Backtab) wf.move(-1)
    else if (!wf.usingKeys && (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space || k === Qt.Key_Delete || k === Qt.Key_X))
      wf.usingKeys = true
    else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) {
      if (wf.cursor === "other") wf.otherOpenChoice = !wf.otherOpen
      else if (wf.cursor === "speed") wf.toggleSpeedTest()
      else if (wf.cursor === "settings") wf.openSettings()
      else if (row) wf.activate(row)
    } else if (k === Qt.Key_Delete || k === Qt.Key_X) {
      if (row && row.section !== "nearby") wf.forget(row)
    } else if (k === Qt.Key_Escape) wf.host.view = "controls"
    else return
    event.accepted = true
  }

  spacing: 8

  // Header: back to the Control Center and the title. Wi-Fi itself turns on
  // and off from the Control Center's tile.
  RowLayout {
    Layout.fillWidth: true
    Layout.preferredHeight: 34
    Layout.leftMargin: 4
    Layout.rightMargin: 6
    spacing: 8
    Rectangle {
      scale: backMouse.pressed ? 0.92 : 1
      Behavior on scale { MotionAnimation { theme: wf.host.theme; pace: backMouse.pressed ? "press" : "standard" } }
      Layout.preferredWidth: 32
      Layout.preferredHeight: 32
      radius: height / 2
      color: backMouse.containsMouse ? wf.well : wf.card
      Tooltip { theme: wf.host.theme; text: "Control Center" }
      Text { anchors.centerIn: parent; text: "󰅁"; color: wf.text; font.family: wf.iconFont; font.pixelSize: wf.host.theme.px(17) }
      MouseArea { id: backMouse; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: wf.host.view = "controls" }
    }
    Text {
      text: "Wi-Fi"
      color: wf.text
      font.family: wf.host.theme.textFontFamily
      font.letterSpacing: wf.host.theme.tracking(wf.host.theme.textFontFamily, wf.host.theme.size.title2)
      font.pixelSize: wf.host.theme.size.title2
      font.weight: Font.DemiBold
    }
    Item { Layout.fillWidth: true }
  }

  Rectangle {
    Layout.fillWidth: true
    Layout.preferredHeight: body.implicitHeight + 12
    radius: wf.host.theme.radii.card
    color: wf.card
    border.width: 1
    border.color: wf.edge

    ColumnLayout {
      id: body
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: 6
      spacing: 0

      EmptyState {
        visible: !wf.displayRows.length
        Layout.fillWidth: true
        host: wf.host
        glyph: !wf.device || !wf.powered ? "󰖪" : "󰤨"
        text: !wf.device ? "No Wi-Fi adapter" : !wf.powered ? "Wi-Fi is off" : "Looking for networks…"
      }

      ListView {
        id: list
        OverlayScrollbar { flickable: list; parent: list; theme: wf.host.theme }
        visible: wf.displayRows.length > 0
        Layout.fillWidth: true
        // Grows and shrinks with the rows as they fade in and out, instead
        // of jumping to the new content height. Off until the list has been
        // showing for a moment, so opening the view or its first rows don't
        // grow it from nothing.
        property bool heightSettled: false
        readonly property bool settleWanted: wf.active && wf.displayRows.length > 0
        onSettleWantedChanged: {
          heightSettled = false
          if (settleWanted) heightSettleTimer.restart()
        }
        Timer {
          id: heightSettleTimer
          interval: wf.host.theme.motionDuration("morph")
          onTriggered: list.heightSettled = list.settleWanted
        }
        property real frameHeight: Math.min(contentHeight, wf.listRoom)
        Behavior on frameHeight { enabled: list.heightSettled; MotionAnimation { theme: wf.host.theme; pace: "standard" } }
        Layout.preferredHeight: frameHeight
        clip: true
        interactive: contentHeight > height
        boundsBehavior: Flickable.StopAtBounds
        model: rowModel.model
        // Kept by key, so a scan or opening Other Networks fades rows in
        // and out and slides the rest, instead of rebuilding the list; the
        // first fill just appears.
        KeyedListModel {
          id: rowModel
          values: wf.displayRows
          keyOf: function(r) { return r.header !== undefined ? "header:" + r.header : r.address }
        }
        add: Transition {
          enabled: rowModel.primed && wf.active
          MotionAnimation { theme: wf.host.theme; property: "opacity"; from: 0; to: 1; pace: "fade"; curve: "fade" }
        }
        remove: Transition {
          enabled: wf.active
          MotionAnimation { theme: wf.host.theme; property: "opacity"; to: 0; pace: "exit"; curve: "exit" }
        }
        move: Transition {
          enabled: wf.active
          MotionAnimation { theme: wf.host.theme; property: "y"; pace: "standard" }
        }
        // Also settles opacity, in case a row was still fading in.
        displaced: Transition {
          enabled: wf.active
          MotionAnimation { theme: wf.host.theme; property: "y"; pace: "standard" }
          MotionAnimation { theme: wf.host.theme; property: "opacity"; to: 1; pace: "fade"; curve: "fade" }
        }
        delegate: Item {
          id: row
          required property var entry
          required property int index
          readonly property var modelData: entry
          readonly property bool isHeader: modelData.header !== undefined
          readonly property bool isSelected: wf.usingKeys && (isHeader ? (!!modelData.toggle && wf.cursor === "other") : modelData.address === wf.cursor)
          readonly property bool askingPassword: !isHeader && modelData.address === wf.passwordFor
          width: ListView.view.width
          height: isHeader ? 38 : 48

          // Section header; Other Networks opens and closes, with a spinner
          // while Wi-Fi scans.
          Rectangle {
            visible: row.isHeader
            anchors.fill: parent
            // index is -1 while a removed header fades out; it keeps its gap.
            anchors.topMargin: row.index !== 0 ? 4 : 0
            radius: 8
            color: row.modelData.toggle && (headerMouse.containsMouse || row.isSelected) ? wf.tile : "transparent"
            Behavior on color { MotionColorAnimation { theme: wf.host.theme } }
            Rectangle {
              visible: row.index !== 0
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.leftMargin: 10
              anchors.rightMargin: 10
              anchors.bottom: parent.top
              anchors.bottomMargin: 2
              height: 1
              color: wf.host.theme.fill("subtle")
            }
            Text {
              anchors.left: parent.left
              anchors.leftMargin: 10
              anchors.verticalCenter: parent.verticalCenter
              text: row.modelData.header || ""
              color: wf.textMuted
              font.family: wf.host.theme.textFontFamily
              font.letterSpacing: wf.host.theme.tracking(wf.host.theme.textFontFamily, wf.host.theme.size.body)
              font.pixelSize: wf.host.theme.size.body
              font.weight: Font.DemiBold
            }
            Row {
              anchors.right: parent.right
              anchors.rightMargin: 10
              anchors.verticalCenter: parent.verticalCenter
              spacing: 8
              visible: !!row.modelData.toggle
              Ui.WaveDots {
                anchors.verticalCenter: parent.verticalCenter
                visible: wf.scanning
                running: visible && wf.active
                color: wf.textMuted
                dot: wf.host.theme.px(3.5)
              }
              Chevron {
                anchors.verticalCenter: parent.verticalCenter
                theme: wf.host.theme
                open: wf.otherOpen
                color: wf.textMuted
                pixelSize: wf.host.theme.px(17)
              }
            }
            MouseArea {
              id: headerMouse
              anchors.fill: parent
              enabled: !!row.modelData.toggle
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: wf.otherOpenChoice = !wf.otherOpen
            }
          }

          // A network: round signal icon (accent when connected), the name,
          // and a lock for secured ones.
          Rectangle {
            visible: !row.isHeader
            anchors.fill: parent
            radius: 8
            color: rowMouse.pressed ? wf.well : rowMouse.containsMouse || forgetMouse.containsMouse || row.isSelected || row.askingPassword ? wf.tile : "transparent"
            Behavior on color { MotionColorAnimation { theme: wf.host.theme } }

            Rectangle {
              id: badge
              anchors.left: parent.left
              anchors.leftMargin: 8
              anchors.verticalCenter: parent.verticalCenter
              width: 34; height: 34; radius: 17
              color: row.modelData.connected ? wf.accent : wf.well
              // The same glyph as the Control Center's Wi-Fi tile.
              Text {
                anchors.centerIn: parent
                text: "\uf1eb"
                color: row.modelData.connected ? wf.accentInk : wf.text
                font.family: wf.iconFont
                font.pixelSize: wf.host.theme.px(18)
              }
            }
            Column {
              visible: !row.askingPassword
              anchors.left: badge.right
              anchors.leftMargin: 10
              anchors.right: trailing.left
              anchors.rightMargin: 8
              anchors.verticalCenter: parent.verticalCenter
              Text {
                width: parent.width
                text: row.modelData.name || ""
                textFormat: Text.PlainText
                elide: Text.ElideRight
                color: wf.text
                font.family: wf.host.theme.textFontFamily
                font.letterSpacing: wf.host.theme.tracking(wf.host.theme.textFontFamily, wf.host.theme.size.title3)
                font.pixelSize: wf.host.theme.size.title3
              }
              Text {
                width: parent.width
                readonly property string status: row.modelData.pending === "connecting" ? "Connecting…"
                  : row.modelData.pending === "disconnecting" ? "Disconnecting…"
                  : row.modelData.name === wf.failedName ? wf.failedReason
                  : ""
                visible: status !== ""
                text: status
                color: wf.textMuted
                font.family: wf.host.theme.textFontFamily
                font.letterSpacing: wf.host.theme.tracking(wf.host.theme.textFontFamily, wf.host.theme.size.callout)
                font.pixelSize: wf.host.theme.size.callout
              }
            }
            MouseArea {
              id: rowMouse
              anchors.fill: parent
              enabled: !row.askingPassword
              hoverEnabled: true
              cursorShape: row.modelData.pending ? Qt.BusyCursor : Qt.PointingHandCursor
              onClicked: wf.activate(row.modelData)
            }
            // Password for joining a secured network: a macOS-style field.
            // Enter joins, Esc cancels.
            Rectangle {
              visible: row.askingPassword
              anchors.left: badge.right
              anchors.leftMargin: 10
              anchors.right: parent.right
              anchors.rightMargin: 8
              anchors.verticalCenter: parent.verticalCenter
              height: 32
              radius: wf.host.theme.radii.medium
              color: wf.well
              border.width: 2
              border.color: wf.host.theme.accentFill("ring")
              TextInput {
                id: password
                anchors.left: parent.left
                anchors.leftMargin: 8
                anchors.right: reveal.left
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                echoMode: wf.revealPassword ? TextInput.Normal : TextInput.Password
                color: wf.text
                selectionColor: wf.host.theme.accentFill("ring")
                selectedTextColor: wf.text
                font.family: wf.host.theme.textFontFamily
                font.letterSpacing: wf.host.theme.tracking(wf.host.theme.textFontFamily, wf.host.theme.size.title3)
                font.pixelSize: wf.host.theme.size.title3
                clip: true
                function sync() { if (row.askingPassword) { text = wf.passwordText; forceActiveFocus() } }
                Component.onCompleted: sync()
                onVisibleChanged: sync()
                onTextChanged: if (row.askingPassword) wf.passwordText = text
                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) wf.join(row.modelData.address, text)
                  else if (event.key === Qt.Key_Escape) wf.passwordFor = ""
                  else return
                  event.accepted = true
                  wf.forceActiveFocus()
                }
                Text {
                  anchors.fill: parent
                  verticalAlignment: Text.AlignVCenter
                  visible: password.text === ""
                  text: "Password for " + (row.modelData.name || "")
                  color: wf.textMuted
                  font: password.font
                }
              }
              // Eye toggle. Hands focus back to the field so Enter/Esc keep working.
              Rectangle {
                id: reveal
                anchors.right: parent.right
                anchors.rightMargin: 4
                anchors.verticalCenter: parent.verticalCenter
                width: 24; height: 24; radius: 12
                color: revealMouse.containsMouse ? wf.wellHover : "transparent"
                Tooltip { theme: wf.host.theme; text: wf.revealPassword ? "Hide Password" : "Show Password" }
                Text {
                  anchors.centerIn: parent
                  text: wf.revealPassword ? "󰈉" : "󰈈"
                  color: revealMouse.containsMouse ? wf.text : wf.textMuted
                  font.family: wf.iconFont
                  font.pixelSize: wf.host.theme.px(15)
                }
                MouseArea {
                  id: revealMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: { wf.revealPassword = !wf.revealPassword; password.forceActiveFocus() }
                }
              }
            }
            // Trailing: forget (saved networks, on hover) and the lock.
            Row {
              id: trailing
              visible: !row.askingPassword
              anchors.right: parent.right
              anchors.rightMargin: 10
              anchors.verticalCenter: parent.verticalCenter
              spacing: 6
              Rectangle {
                id: forgetButton
                scale: forgetMouse.pressed ? 0.9 : 1
                Behavior on scale { MotionAnimation { theme: wf.host.theme; pace: forgetMouse.pressed ? "press" : "standard" } }
                // Fades in on hover and out quicker, and takes no clicks
                // while it fades out.
                readonly property bool shown: row.modelData.section !== "nearby" && !row.modelData.pending
                  && (rowMouse.containsMouse || forgetMouse.containsMouse || row.isSelected)
                opacity: shown ? 1 : 0
                visible: opacity > 0.01
                Behavior on opacity { MotionAnimation { theme: wf.host.theme; pace: forgetButton.shown ? "fade" : "exit"; curve: forgetButton.shown ? "fade" : "exit" } }
                anchors.verticalCenter: parent.verticalCenter
                width: 26; height: 26; radius: 13
                color: forgetMouse.containsMouse ? wf.wellHover : "transparent"
                Tooltip { theme: wf.host.theme; text: "Forget This Network" }
                Text {
                  anchors.centerIn: parent
                  text: "󰅖"
                  color: forgetMouse.containsMouse ? wf.text : wf.textMuted
                  font.family: wf.iconFont
                  font.pixelSize: wf.host.theme.px(15)
                }
                MouseArea {
                  id: forgetMouse
                  anchors.fill: parent
                  enabled: forgetButton.shown
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: wf.forget(row.modelData)
                }
              }
              Text {
                visible: !!row.modelData.secure
                anchors.verticalCenter: parent.verticalCenter
                text: "󰌾"
                color: wf.textMuted
                font.family: wf.iconFont
                font.pixelSize: wf.host.theme.px(15)
              }
            }
          }
        }
      }

      // Speed Test: a row that starts and cancels the test, and under it the
      // download and upload dials while it runs and once it is done.
      ColumnLayout {
        visible: wf.canSpeedTest
        Layout.fillWidth: true
        spacing: 0
        Rectangle {
          Layout.fillWidth: true
          Layout.leftMargin: 10
          Layout.rightMargin: 10
          Layout.topMargin: 4
          Layout.bottomMargin: 4
          Layout.preferredHeight: 1
          color: wf.host.theme.fill("subtle")
        }
        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: speed.error !== "" ? 54 : 42
          radius: 8
          color: speedMouse.pressed ? wf.well : speedMouse.containsMouse || (wf.usingKeys && wf.cursor === "speed") ? wf.tile : "transparent"
          Behavior on color { MotionColorAnimation { theme: wf.host.theme } }
          Column {
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.right: speedAction.left
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            Text {
              width: parent.width
              text: speed.phase === "down" ? "Measuring download…" : speed.phase === "up" ? "Measuring upload…" : "Speed Test"
              elide: Text.ElideRight
              color: wf.text
              font.family: wf.host.theme.textFontFamily
              font.letterSpacing: wf.host.theme.tracking(wf.host.theme.textFontFamily, wf.host.theme.size.title3)
              font.pixelSize: wf.host.theme.size.title3
            }
            Text {
              width: parent.width
              visible: speed.error !== ""
              text: speed.error
              textFormat: Text.PlainText
              elide: Text.ElideRight
              color: wf.host.theme.urgent
              font.family: wf.host.theme.textFontFamily
              font.letterSpacing: wf.host.theme.tracking(wf.host.theme.textFontFamily, wf.host.theme.size.callout)
              font.pixelSize: wf.host.theme.size.callout
            }
          }
          Text {
            id: speedAction
            anchors.right: parent.right
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            text: speed.running ? "Cancel" : speed.done || speed.error !== "" ? "Run Again" : "Start"
            color: wf.textMuted
            font.family: wf.host.theme.textFontFamily
            font.letterSpacing: wf.host.theme.tracking(wf.host.theme.textFontFamily, wf.host.theme.size.body)
            font.pixelSize: wf.host.theme.size.body
          }
          MouseArea {
            id: speedMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: wf.toggleSpeedTest()
          }
        }
        Item {
          id: speedDials
          readonly property bool shown: speed.running || speed.done
          Layout.fillWidth: true
          Layout.preferredHeight: shown ? 128 : 0
          Behavior on Layout.preferredHeight { MotionAnimation { theme: wf.host.theme; pace: "standard" } }
          opacity: shown ? 1 : 0
          Behavior on opacity { MotionAnimation { theme: wf.host.theme; pace: speedDials.shown ? "fade" : "exit"; curve: speedDials.shown ? "fade" : "exit" } }
          clip: true
          Row {
            anchors.centerIn: parent
            spacing: 56
            Repeater {
              model: [
                { label: "Download", mbps: speed.download, live: speed.phase === "down" },
                { label: "Upload", mbps: speed.upload, live: speed.phase === "up" }
              ]
              delegate: Column {
                id: dial
                required property var modelData
                spacing: 4
                // The dial that has no figure yet waits dimmed.
                opacity: modelData.live || modelData.mbps > 0 ? 1 : 0.5
                Behavior on opacity { MotionAnimation { theme: wf.host.theme; pace: "fade"; curve: "fade" } }
                Ring {
                  anchors.horizontalCenter: parent.horizontalCenter
                  view: wf
                  width: 88
                  height: 88
                  color: wf.accent
                  value: Math.min(100, dial.modelData.mbps / wf.speedScale * 100)
                  text: dial.modelData.mbps <= 0 ? "–" : dial.modelData.mbps < 10 ? dial.modelData.mbps.toFixed(1) : String(Math.round(dial.modelData.mbps))
                  caption: "Mbps"
                }
                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  text: dial.modelData.label
                  color: wf.textMuted
                  font.family: wf.host.theme.textFontFamily
                  font.letterSpacing: wf.host.theme.tracking(wf.host.theme.textFontFamily, wf.host.theme.size.callout)
                  font.pixelSize: wf.host.theme.size.callout
                }
              }
            }
          }
        }
      }

      // Footer: Wi-Fi Settings, below a hairline, as on macOS.
      Rectangle {
        Layout.fillWidth: true
        Layout.leftMargin: 10
        Layout.rightMargin: 10
        Layout.topMargin: 4
        Layout.bottomMargin: 4
        Layout.preferredHeight: 1
        color: wf.host.theme.fill("subtle")
      }
      Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 42
        radius: 8
        color: settingsMouse.pressed ? wf.well : settingsMouse.containsMouse || (wf.usingKeys && wf.cursor === "settings") ? wf.tile : "transparent"
        Text {
          anchors.left: parent.left
          anchors.leftMargin: 10
          anchors.verticalCenter: parent.verticalCenter
          text: "Wi-Fi Settings…"
          color: wf.text
          font.family: wf.host.theme.textFontFamily
          font.letterSpacing: wf.host.theme.tracking(wf.host.theme.textFontFamily, wf.host.theme.size.title3)
          font.pixelSize: wf.host.theme.size.title3
        }
        MouseArea {
          id: settingsMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: wf.openSettings()
        }
      }
    }
  }
}
ESHOS_FILE

# source: desktop/shell/plugins/panels/tailscale/Panel.qml
put 644 /usr/share/eshos/shell/plugins/panels/tailscale/Panel.qml <<'ESHOS_FILE'
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root
  moduleName: "eshos.tailscale"
  ipcTarget: "eshos.tailscale"
  manageIpc: false

  // Items inside the panel's lazily built content, null until it first
  // opens. Code inside the content reaches its own ids directly.
  readonly property Item panelFlick: panel.loadedContent ? panel.loadedContent.panelFlick : null
  readonly property Item hero: panel.loadedContent ? panel.loadedContent.hero : null
  readonly property Item exitNodeColumn: panel.loadedContent ? panel.loadedContent.exitNodeColumn : null
  readonly property Item mullvadSearch: panel.loadedContent ? panel.loadedContent.mullvadSearch : null
  readonly property Item mullvadRegionColumn: panel.loadedContent ? panel.loadedContent.mullvadRegionColumn : null
  readonly property Item peerSearch: panel.loadedContent ? panel.loadedContent.peerSearch : null
  readonly property Item peerList: panel.loadedContent ? panel.loadedContent.peerList : null
  readonly property var sharedCopyPopup: panel.loadedContent ? panel.loadedContent.sharedCopyPopup : null

  property string focusSection: "header"
  property int headerIndex: 0
  property int accountIndex: 0
  property int peerIndex: 0
  property int exitNodeIndex: 0
  property int mullvadRegionIndex: 0
  property bool cursorActive: false
  property bool copyMenuOpen: false
  property bool mullvadPickerOpen: false
  property string mullvadQuery: ""
  // The connection currently showing its inline rename field, by profile id.
  property string editingAccountId: ""
  // The draft lives at panel level so a row rebuilt by an accounts refresh
  // can put the same text back into its replacement's editor.
  property string editingDraft: ""

  function accountIdExists(id) {
    for (var i = 0; i < tailscale.accounts.length; i++) {
      if (String(tailscale.accounts[i].id || "") === String(id || "")) return true
    }
    return false
  }
  property int phraseIndex: 0
  readonly property var activePhrases: [
    Commons.I18n.t("tailscale.phrase1"),
    Commons.I18n.t("tailscale.phrase2"),
    Commons.I18n.t("tailscale.phrase3"),
    Commons.I18n.t("tailscale.phrase4"),
    Commons.I18n.t("tailscale.phrase5"),
    Commons.I18n.t("tailscale.phrase6"),
    Commons.I18n.t("tailscale.phrase7"),
    Commons.I18n.t("tailscale.phrase8"),
    Commons.I18n.t("tailscale.phrase9"),
    Commons.I18n.t("tailscale.phrase10")
  ]
  readonly property string heroPhraseText: activePhrases[phraseIndex % activePhrases.length]

  readonly property color foreground: bar ? bar.foreground : Commons.Colors.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Colors.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property bool showConnections: tailscale.accounts.length > 1 || tailscale.accountsAccessDenied
  readonly property bool showPeers: tailscale.active && filteredPeers.length > 0
  readonly property var recentMullvadRegions: settings.recentMullvadRegions instanceof Array ? settings.recentMullvadRegions : (settings.recentMullvadCountries instanceof Array ? settings.recentMullvadCountries : [])
  readonly property var recentMullvadExitNodes: recentMullvadNodes()
  readonly property var exitNodes: displayExitNodes()
  readonly property bool showExitNodes: tailscale.active && (exitNodes.length > 0 || tailscale.mullvadRegions.length > 0)
  readonly property var filteredMullvadRegions: filteredMullvadRegionNodes()
  // Only claim the header cursor when the switch is actually on screen —
  // "header" stays navigable, but an absent CLI leaves nothing to highlight.
  readonly property bool headerHasCursor: cursorActive && focusSection === "header" && tailscale.installed
  readonly property color iconColor: tailscale.active ? foreground : dim
  readonly property string toggleHint: tailscale.active ? Commons.I18n.t("tailscale.turnOff") : (tailscale.needsLogin ? Commons.I18n.t("tailscale.authorizeDevice") : Commons.I18n.t("tailscale.turnOn"))
  readonly property color barIconColor: tailscale.active ? barForeground : Qt.darker(barForeground, 1.55)
  readonly property color hoverFill: bar ? Style.hoverFillFor(bar.foreground, Commons.Colors.accent) : "transparent"
  readonly property color selectedFill: bar ? Style.selectedFillFor(bar.foreground, Commons.Colors.accent) : "transparent"

  // Large tailnets: the machine list renders through a virtualized
  // ListView over this filtered view instead of one eager row per peer.
  property string peerQuery: ""
  readonly property var filteredPeers: {
    var query = peerQuery.trim().toLowerCase()
    if (query === "") return tailscale.peers
    var result = []
    for (var i = 0; i < tailscale.peers.length; i++) {
      var p = tailscale.peers[i]
      var ip = p.TailscaleIPs && p.TailscaleIPs.length > 0 ? String(p.TailscaleIPs[0]) : ""
      var hay = (String(p.DisplayName || "") + " " + String(p.DNSName || "") + " " + ip).toLowerCase()
      if (hay.indexOf(query) !== -1) result.push(p)
    }
    return result
  }

  // One shared copy menu for whichever row summoned it, instead of a Popup
  // instantiated inside every machine row.
  property var copyPeer: null
  property int copyIndex: 0
  readonly property var copyOptions: copyOptionsFor(copyPeer)

  function copyOptionsFor(peer) {
    var options = []
    if (!peer) return options
    var name = String(peer.DisplayName || peer.HostName || "")
    var dns = String(peer.DNSName || "")
    var ipv6 = peer.TailscaleIPv6 && peer.TailscaleIPv6.length > 0 ? String(peer.TailscaleIPv6[0] || "") : ""
    var ip = peer.TailscaleIPs && peer.TailscaleIPs.length > 0 ? String(peer.TailscaleIPs[0]) : ""
    if (name !== "") options.push({ kind: "name", label: name })
    if (dns !== "") options.push({ kind: "dns", label: dns })
    if (ipv6 !== "") options.push({ kind: "ipv6", label: ipv6 })
    if (ip !== "") options.push({ kind: "ip", label: ip })
    return options
  }

  function clampCopyIndex() {
    copyIndex = Math.max(0, Math.min(copyIndex, copyOptions.length - 1))
  }

  function moveCopyCursor(delta) {
    if (copyOptions.length === 0) return
    copyIndex = Math.max(0, Math.min(copyOptions.length - 1, copyIndex + delta))
  }

  function copyOption(kind) {
    var peer = copyPeer
    if (peer) {
      if (kind === "name") tailscale.copyPeerName(peer)
      else if (kind === "dns") tailscale.copyPeerDnsName(peer)
      else if (kind === "ipv6") {
        var ipv6 = peer.TailscaleIPv6 && peer.TailscaleIPv6.length > 0 ? String(peer.TailscaleIPv6[0] || "") : ""
        tailscale.copyToClipboard(ipv6, String(peer.DisplayName || peer.HostName || "") + " IPv6")
      } else if (kind === "ip") tailscale.copyPeerIp(peer)
    }
    if (sharedCopyPopup) sharedCopyPopup.close()
  }

  function copyCurrentOption() {
    clampCopyIndex()
    if (copyOptions.length === 0) return
    copyOption(copyOptions[copyIndex].kind)
  }

  function openCopyMenuFor(peer, row) {
    if (!peer || !peerList || !sharedCopyPopup || copyOptionsFor(peer).length === 0) return
    // The popup is shared across rows, so a cursor position left over from
    // another machine's menu must not carry into this one.
    if (!copyPeer || String(copyPeer.id || "") !== String(peer.id || "")) copyIndex = 0
    copyPeer = peer
    clampCopyIndex()
    var anchor = row || peerList
    var point = anchor.mapToItem(peerList, 0, anchor.height)
    // Opens toward the row, from whichever end its copy button sits at.
    var x = peerList.LayoutMirroring.enabled ? point.x : point.x + anchor.width - sharedCopyPopup.width
    sharedCopyPopup.x = Math.max(0, Math.min(peerList.width - sharedCopyPopup.width, x))
    sharedCopyPopup.y = point.y + Style.space(4)
    sharedCopyPopup.open()
  }

  function selectedPeer() {
    if (filteredPeers.length === 0) return null
    return filteredPeers[Math.max(0, Math.min(peerIndex, filteredPeers.length - 1))]
  }

  function selectedExitNode() {
    if (exitNodes.length === 0) return null
    return exitNodes[Math.max(0, Math.min(exitNodeIndex, exitNodes.length - 1))]
  }

  function selectedMullvadRegion() {
    if (filteredMullvadRegions.length === 0) return null
    return filteredMullvadRegions[Math.max(0, Math.min(mullvadRegionIndex, filteredMullvadRegions.length - 1))]
  }

  function displayExitNodes() {
    var nodes = []
    for (var i = 0; i < tailscale.tailnetExitNodes.length; i++) nodes.push(tailscale.tailnetExitNodes[i])
    for (var j = 0; j < recentMullvadExitNodes.length; j++) nodes.push(recentMullvadExitNodes[j])
    if (tailscale.mullvadRegions.length > 0) nodes.push({ id: "mullvad:add", AddMullvad: true, DisplayName: Commons.I18n.t("tailscale.chooseMullvadRegion") })
    return nodes
  }

  function recentMullvadNodes() {
    var nodes = []
    var seen = {}
    for (var a = 0; a < tailscale.mullvadRegions.length && nodes.length < 5; a++) {
      var active = tailscale.mullvadRegions[a]
      var activeKey = mullvadRegionKey(active)
      if (active.ExitNode === true && activeKey !== "" && !seen[activeKey]) {
        nodes.push(active)
        seen[activeKey] = true
      }
    }
    for (var i = 0; i < recentMullvadRegions.length && nodes.length < 5; i++) {
      var region = String(recentMullvadRegions[i] || "")
      if (region === "" || seen[region]) continue
      var node = mullvadRegionNode(region)
      if (node) {
        nodes.push(node)
        seen[region] = true
      }
    }
    return nodes
  }

  function mullvadRegionKey(node) {
    if (!node) return ""
    var country = String(node.Country || "")
    var city = String(node.City || "")
    if (country === "" || city === "") return ""
    return country + "\n" + city
  }

  function mullvadRegionNode(region) {
    for (var i = 0; i < tailscale.mullvadRegions.length; i++) {
      var node = tailscale.mullvadRegions[i]
      if (mullvadRegionKey(node) === String(region || "")) return node
      if (String(node.Country || "") === String(region || "")) return node
    }
    return null
  }

  function filteredMullvadRegionNodes() {
    var query = String(mullvadQuery || "").trim().toLowerCase()
    var result = []
    for (var i = 0; i < tailscale.mullvadRegions.length; i++) {
      var node = tailscale.mullvadRegions[i]
      var label = (String(node.City || "") + " " + String(node.Country || "")).toLowerCase()
      if (query === "" || label.indexOf(query) !== -1) result.push(node)
    }
    return result
  }

  function mullvadRegionTitle(peer) {
    if (!peer) return Commons.I18n.t("tailscale.unknown")
    var city = String(peer.City || "").trim()
    var country = String(peer.Country || "").trim()
    if (city === "" || city === "Any") return country || String(peer.DisplayName || Commons.I18n.t("tailscale.unknown"))
    return city
  }

  function mullvadRegionSubtitle(peer) {
    if (!peer) return ""
    return String(peer.Country || "").trim()
  }

  function persistRecentMullvad(region) {
    var name = String(region || "")
    if (name === "") return
    var next = [name]
    for (var i = 0; i < recentMullvadRegions.length && next.length < 5; i++) {
      var existing = String(recentMullvadRegions[i] || "")
      if (existing !== "" && existing !== name && next.indexOf(existing) === -1) next.push(existing)
    }
    if (!root.bar || !root.bar.shell || typeof root.bar.shell.updateEntryInline !== "function") return
    var entry = { id: root.moduleName }
    for (var key in settings) if (key !== "id") entry[key] = settings[key]
    entry.recentMullvadRegions = next
    root.bar.shell.updateEntryInline(root.moduleName, entry)
  }

  function chooseExitNode(peer) {
    if (!peer) return
    if (peer.AddMullvad === true) {
      mullvadPickerOpen = !mullvadPickerOpen
      mullvadRegionIndex = 0
      if (mullvadPickerOpen) Qt.callLater(function() { if (mullvadSearch) mullvadSearch.forceActiveFocus() })
      return
    }
    if (peer.Mullvad === true) persistRecentMullvad(mullvadRegionKey(peer))
    tailscale.setExitNode(peer)
    mullvadPickerOpen = false
  }

  function selectedAccount() {
    if (tailscale.accounts.length === 0) return null
    return tailscale.accounts[Math.max(0, Math.min(accountIndex, tailscale.accounts.length - 1))]
  }

  function ensureCursor() {
    if (headerIndex < 0) headerIndex = 0
    if (headerIndex > 0) headerIndex = 0
    if (accountIndex >= tailscale.accounts.length) accountIndex = Math.max(0, tailscale.accounts.length - 1)
    if (peerIndex >= filteredPeers.length) peerIndex = Math.max(0, filteredPeers.length - 1)
    if (exitNodeIndex >= exitNodes.length) exitNodeIndex = Math.max(0, exitNodes.length - 1)
    if (mullvadRegionIndex >= filteredMullvadRegions.length) mullvadRegionIndex = Math.max(0, filteredMullvadRegions.length - 1)
    if (focusSection === "auth" && !tailscale.accountsAccessDenied) focusSection = tailscale.accounts.length > 1 ? "accounts" : (showExitNodes ? "exitNodes" : (showPeers ? "peers" : "header"))
    if (focusSection === "accounts" && tailscale.accounts.length <= 1) focusSection = tailscale.accountsAccessDenied ? "auth" : (showExitNodes ? "exitNodes" : (showPeers ? "peers" : "header"))
    if (focusSection === "peers" && !showPeers) focusSection = showExitNodes ? "exitNodes" : (tailscale.accountsAccessDenied ? "auth" : (tailscale.accounts.length > 1 ? "accounts" : "header"))
    if (focusSection === "exitNodes" && !showExitNodes) focusSection = showPeers ? "peers" : (tailscale.accountsAccessDenied ? "auth" : (tailscale.accounts.length > 1 ? "accounts" : "header"))
  }

  function moveCursor(dx, dy) {
    cursorActive = true
    ensureCursor()
    if (dy !== 0) {
      if (focusSection === "header") {
        if (dy > 0) {
          if (tailscale.accountsAccessDenied) focusSection = "auth"
          else if (tailscale.accounts.length > 1) focusSection = "accounts"
          else if (showExitNodes) focusSection = "exitNodes"
          else if (showPeers) focusSection = "peers"
        }
      } else if (focusSection === "auth") {
        if (dy < 0) focusSection = "header"
        else if (tailscale.accounts.length > 1) focusSection = "accounts"
        else if (showExitNodes) focusSection = "exitNodes"
        else if (showPeers) focusSection = "peers"
      } else if (focusSection === "accounts") {
        if (dy < 0) {
          if (accountIndex <= 0) focusSection = tailscale.accountsAccessDenied ? "auth" : "header"
          else accountIndex--
        } else {
          if (accountIndex < tailscale.accounts.length - 1) accountIndex++
          else if (showExitNodes) focusSection = "exitNodes"
          else if (showPeers) focusSection = "peers"
        }
      } else if (focusSection === "peers") {
        if (dy < 0) {
          if (peerIndex <= 0) focusSection = showExitNodes ? "exitNodes" : (tailscale.accounts.length > 1 ? "accounts" : (tailscale.accountsAccessDenied ? "auth" : "header"))
          else peerIndex--
        } else if (peerIndex < filteredPeers.length - 1) {
          peerIndex++
        }
      } else if (focusSection === "exitNodes") {
        if (dy < 0) {
          if (exitNodeIndex <= 0) focusSection = tailscale.accounts.length > 1 ? "accounts" : (tailscale.accountsAccessDenied ? "auth" : "header")
          else exitNodeIndex--
        } else if (exitNodeIndex < exitNodes.length - 1) {
          exitNodeIndex++
        } else if (showPeers) {
          focusSection = "peers"
        }
      }
    }
    ensureCursor()
    scrollCursorIntoView()
  }

  function activateCursor() {
    ensureCursor()
    if (focusSection === "header") {
      tailscale.toggleTailscale()
    } else if (focusSection === "auth") {
      tailscale.authorizeTailscaleOperator()
    } else if (focusSection === "accounts") {
      var account = selectedAccount()
      if (account) tailscale.switchAccount(account.id)
    } else if (focusSection === "peers") {
      openSelectedPeerCopyMenu()
    } else if (focusSection === "exitNodes") {
      chooseExitNode(selectedExitNode())
    }
  }

  function moveMullvadRegionCursor(delta) {
    if (filteredMullvadRegions.length === 0) return
    cursorActive = true
    mullvadRegionIndex = Math.max(0, Math.min(filteredMullvadRegions.length - 1, mullvadRegionIndex + delta))
    scrollMullvadRegionCursorIntoView()
  }

  function activateMullvadRegionCursor() {
    var region = selectedMullvadRegion()
    if (region) chooseExitNode(region)
  }

  function scrollItemIntoView(item) {
    if (!panelFlick || !item) return
    Qt.callLater(function() {
      if (!item) return
      var margin = Style.space(6)
      var point = item.mapToItem(panelFlick.contentItem, 0, 0)
      var top = point.y
      var bottom = top + item.height
      var viewTop = panelFlick.contentY
      var viewBottom = viewTop + panelFlick.height
      var maxY = Math.max(0, panelFlick.contentHeight - panelFlick.height)
      if (top < viewTop + margin) panelFlick.contentY = Math.max(0, top - margin)
      else if (bottom > viewBottom - margin) panelFlick.contentY = Math.min(maxY, bottom + margin - panelFlick.height)
    })
  }

  function scrollCursorIntoView() {
    if (focusSection === "peers" && peerList && filteredPeers.length > 0) {
      peerList.positionViewAtIndex(Math.max(0, Math.min(peerIndex, filteredPeers.length - 1)), ListView.Contain)
      peerList.rememberPosition()
      scrollItemIntoView(peerList)
    } else if (focusSection === "exitNodes" && exitNodeColumn && exitNodeIndex >= 0 && exitNodeIndex < exitNodeColumn.children.length) scrollItemIntoView(exitNodeColumn.children[exitNodeIndex])
  }

  function scrollMullvadRegionCursorIntoView() {
    if (mullvadRegionColumn && mullvadRegionIndex >= 0 && mullvadRegionIndex < mullvadRegionColumn.children.length) scrollItemIntoView(mullvadRegionColumn.children[mullvadRegionIndex])
  }

  function setPeerCursor(index) {
    cursorActive = true
    focusSection = "peers"
    peerIndex = index
    scrollCursorIntoView()
  }

  // The file picker takes over from here, so get the panel out of the way.
  function sendPeerFile(peer) {
    if (!tailscale.canSendFiles(peer)) return
    tailscale.sendFile(peer)
    close()
  }

  function openSelectedPeerCopyMenu() {
    if (filteredPeers.length === 0 || !peerList) return
    ensureCursor()
    peerList.positionViewAtIndex(peerIndex, ListView.Contain)
    peerList.rememberPosition()
    openCopyMenuFor(selectedPeer(), peerList.itemAtIndex(peerIndex))
  }

  function setExitNodeCursor(index) {
    cursorActive = true
    focusSection = "exitNodes"
    exitNodeIndex = index
    scrollCursorIntoView()
  }

  function setAccountCursor(index) {
    cursorActive = true
    focusSection = "accounts"
    accountIndex = index
  }

  function beginAccountRenameAt(index) {
    var row = accountRepeater ? accountRepeater.itemAt(index) : null
    if (row) row.beginRename()
  }

  function setAuthCursor() {
    cursorActive = true
    focusSection = "auth"
  }

  function setHeaderCursor() {
    cursorActive = true
    focusSection = "header"
    headerIndex = 0
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: if (opened) {
    cursorActive = false
    if (panelFlick) panelFlick.contentY = 0
    if (peerList) {
      peerList.rememberedY = 0
      peerList.positionViewAtBeginning()
    }
    tailscale.refresh(false, true)
    Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
  } else {
    // An unfinished rename must not survive the panel: reopening would land
    // on a surprise input box instead of the list.
    editingAccountId = ""
    if (peerSearch && peerSearch.text !== "") {
      // A query must not survive the panel: reopening to a silently filtered
      // list looks like machines are missing.
      peerSearch.text = ""
    }
  }
  onPeerIndexChanged: scrollCursorIntoView()
  onExitNodeIndexChanged: scrollCursorIntoView()
  onMullvadRegionIndexChanged: if (mullvadPickerOpen) scrollMullvadRegionCursorIntoView()
  onShowConnectionsChanged: ensureCursor()
  onShowPeersChanged: ensureCursor()
  onFilteredPeersChanged: ensureCursor()
  onShowExitNodesChanged: ensureCursor()
  onFilteredMullvadRegionsChanged: ensureCursor()

  Service {
    id: tailscale
    settings: root.settings
    peersWanted: root.opened
  }

  Connections {
    id: serviceEvents
    target: tailscale
    property string lastAccountId: ""
    function onPeersChanged() { root.ensureCursor() }
    function onAccountsChanged() {
      root.ensureCursor()
      // A refresh that removed the connection being renamed closes the
      // editor; one that kept it lets the rebuilt row restore the draft.
      if (root.editingAccountId !== "" && !root.accountIdExists(root.editingAccountId)) {
        root.editingAccountId = ""
        root.editingDraft = ""
      }
    }
    function onAccountsAccessDeniedChanged() { root.ensureCursor() }
    function onSelectedAccountIdChanged() {
      // A remembered scroll position belongs to the tailnet it was scrolled
      // in; restoring it midway into another account's machine list would
      // land the user somewhere they have never been.
      var next = tailscale.selectedAccountId
      // A failed account poll publishes an empty id for the tailnet the user
      // is still on, so compare against the last one actually seen.
      if (next === "" || next === serviceEvents.lastAccountId) return
      serviceEvents.lastAccountId = next
      root.peerIndex = 0
      if (!root.peerList) return
      root.peerList.rememberedY = 0
      root.peerList.positionViewAtBeginning()
    }
  }

  ShellIpc {
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function refresh(): string { tailscale.refresh(false, true); return "ok" }
    function up(): string { tailscale.loginOrUp(); return "ok" }
    function down(): string { tailscale.down(); return "ok" }
    function toggleTailscale(): string { tailscale.toggleTailscale(); return "ok" }
    function status(): string { return tailscale.statusText }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    iconComponent: Component {
      Item {
        TailscaleIcon {
          x: (parent.width - width) / 2
          y: (parent.height - height) / 2
          iconSize: button.iconSize
          color: root.barIconColor
          badgeColor: root.urgent
          crossed: !tailscale.active && !tailscale.needsLogin
          warning: tailscale.needsLogin
        }
      }
    }
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) tailscale.toggleTailscale()
      else if (buttonCode === Qt.MiddleButton) tailscale.refresh(false, true)
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(560))

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias panelFlick: panelFlick
      property alias hero: hero
      property alias exitNodeColumn: exitNodeColumn
      property alias mullvadSearch: mullvadSearch
      property alias mullvadRegionColumn: mullvadRegionColumn
      property alias peerSearch: peerSearch
      property alias peerList: peerList
      property alias sharedCopyPopup: sharedCopyPopup
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      blocked: root.copyMenuOpen
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) { root.cursorActive = true; return }
        root.moveCursor(dx, dy)
      }
      onActivateRequested: if (root.cursorActive) root.activateCursor()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "t" || t === "T") tailscale.toggleTailscale()
        else if (t === "c" || t === "C") tailscale.copyPeerIp(root.selectedPeer())
        else if (t === "n" || t === "N") tailscale.copyPeerName(root.selectedPeer())
        else if (t === "d" || t === "D") tailscale.copyPeerDnsName(root.selectedPeer())
        else if (t === "s" || t === "S") root.sendPeerFile(root.selectedPeer())
        else if (t === "/" && peerSearch.visible) peerSearch.forceActiveFocus()
        else if ((t === "r" || t === "R") && root.focusSection === "accounts") root.beginAccountRenameAt(root.accountIndex)
      }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: panelFlick.width
          spacing: Style.space(12)

          Item {
            id: header
            width: parent.width
            implicitHeight: hero.implicitHeight
            // Exposed for the hero's trailingControl, whose `root` resolves to
            // PanelHero (not this Panel) — reach panel state via `header`.
            readonly property bool ringVisible: root.headerHasCursor
            function focusHero() { root.setHeaderCursor() }

            PanelHero {
              id: hero
              width: parent.width
              title: tailscale.installed ? (tailscale.selfName || "Tailscale") : "Tailscale"
              meta: tailscale.active ? root.heroPhraseText : Commons.I18n.t("tailscale.disconnectedMeta")
              foreground: root.foreground
              fontFamily: root.fontFamily
              iconOpacity: tailscale.active ? 1.0 : 0.5
              // Status only — the switch owns toggling, mouse and keyboard alike.
              iconComponent: Component {
                TailscaleIcon {
                  iconSize: Style.font.display
                  color: root.iconColor
                  badgeColor: root.urgent
                  crossed: !tailscale.active && !tailscale.needsLogin
                  warning: tailscale.needsLogin
                }
              }

              // Compact on/off switch on the trailing edge of the hero, and the
              // header's only cursor target. The service already flips `active`
              // optimistically, so the knob throws the instant you click it.
              trailingControl: Component {
                ToggleSwitch {
                  id: powerSwitch
                  visible: tailscale.installed
                  checked: tailscale.active
                  busy: tailscale.busy
                  hasCursor: header.ringVisible
                  foreground: hero.foreground
                  onHovered: function(on) { if (on) header.focusHero() }
                  onToggled: tailscale.toggleTailscale()

                  PanelToolTip {
                    visible: powerSwitch.containsMouse
                    text: root.toggleHint
                    fontFamily: hero.fontFamily
                  }
                }
              }
            }
          }

          Text {
            textFormat: Text.PlainText
            visible: tailscale.actionStatus !== "" || tailscale.lastError !== ""
            width: parent.width
            text: tailscale.actionStatus !== "" ? tailscale.actionStatus : tailscale.lastError
            color: tailscale.lastError !== "" && tailscale.actionStatus === "" ? root.urgent : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          CursorSurface {
            visible: !tailscale.installed
            width: parent.width
            implicitHeight: missingText.implicitHeight + Style.spacing.rowPaddingX
            foreground: root.foreground

            Text {
              id: missingText
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.margins: Style.space(12)
              text: Commons.I18n.t("tailscale.notInstalled")
              textFormat: Text.PlainText
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.WordWrap
            }
          }

          PanelSeparator {
            visible: root.showConnections
            foreground: root.foreground
          }

          Column {
            visible: root.showConnections
            width: parent.width
            spacing: Style.space(10)

            PanelSectionHeader {
              text: Commons.I18n.t("tailscale.connections")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            AuthRow {
              visible: tailscale.accountsAccessDenied
              width: parent.width
            }

            Repeater {
              id: accountRepeater
              model: tailscale.accounts
              AccountRow {
                required property var modelData
                required property int index
                width: parent.width
                account: modelData
                rowIndex: index
              }
            }
          }

          PanelSeparator {
            visible: root.showExitNodes
            foreground: root.foreground
          }

          Column {
            visible: root.showExitNodes
            width: parent.width
            spacing: Style.space(10)

            PanelSectionHeader {
              text: Commons.I18n.t("tailscale.exitNodes")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Column {
              id: exitNodeColumn
              width: parent.width
              spacing: Style.space(6)

              Repeater {
                model: root.exitNodes
                ExitNodeRow {
                  required property var modelData
                  required property int index
                  width: exitNodeColumn.width
                  peer: modelData
                  rowIndex: index
                }
              }

              Column {
                visible: root.mullvadPickerOpen
                width: parent.width
                spacing: Style.space(6)

                TextField {
                  id: mullvadSearch
                  width: parent.width
                  foreground: root.foreground
                  placeholderText: Commons.I18n.t("tailscale.searchRegions")
                  text: root.mullvadQuery
                  onTextChanged: {
                    root.mullvadQuery = text
                    root.mullvadRegionIndex = 0
                  }
                  onAccepted: {
                    root.activateMullvadRegionCursor()
                  }
                  Keys.onPressed: function(event) {
                    if (event.key === Qt.Key_Down) {
                      root.moveMullvadRegionCursor(1)
                      event.accepted = true
                      return
                    }
                    if (event.key === Qt.Key_Up) {
                      root.moveMullvadRegionCursor(-1)
                      event.accepted = true
                      return
                    }
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                      root.activateMullvadRegionCursor()
                      event.accepted = true
                      return
                    }
                    if (event.key === Qt.Key_Escape) {
                      root.mullvadPickerOpen = false
                      keyCatcher.forceActiveFocus()
                      event.accepted = true
                    }
                  }
                }

                Text {
                  visible: root.filteredMullvadRegions.length === 0
                  width: parent.width
                  text: Commons.I18n.t("tailscale.noRegions")
                  textFormat: Text.PlainText
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  horizontalAlignment: Text.AlignHCenter
                }

                Column {
                  id: mullvadRegionColumn
                  width: parent.width
                  spacing: Style.space(6)

                  Repeater {
                    model: root.filteredMullvadRegions
                    MullvadRegionRow {
                      required property var modelData
                      required property int index
                      width: parent.width
                      peer: modelData
                      rowIndex: index
                    }
                  }
                }
              }
            }
          }

          PanelSeparator {
            visible: tailscale.installed && tailscale.active
            foreground: root.foreground
          }

          Column {
            visible: tailscale.installed && tailscale.active
            width: parent.width
            spacing: Style.space(10)

            PanelSectionHeader {
              text: {
                if (tailscale.peers.length === 0) return Commons.I18n.t("tailscale.machines")
                var total = Commons.I18n.formatNumber(tailscale.peers.length)
                if (root.peerQuery.trim() === "") return Commons.I18n.t("tailscale.machinesCount").arg(total)
                return Commons.I18n.t("tailscale.machinesFiltered").arg(Commons.I18n.formatNumber(root.filteredPeers.length)).arg(total)
              }
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            TextField {
              id: peerSearch
              visible: tailscale.peers.length > 8
              width: parent.width
              foreground: root.foreground
              placeholderText: Commons.I18n.t("tailscale.searchMachines")
              // The field can disappear (account switch to a small tailnet)
              // while a query is typed; a filter with no visible box and no
              // `/` shortcut to clear it would look like missing machines.
              onVisibleChanged: if (!visible && text !== "") text = ""
              onTextChanged: {
                root.peerQuery = text
                root.peerIndex = 0
                peerList.rememberedY = 0
                peerList.positionViewAtBeginning()
              }
              onAccepted: {
                root.setPeerCursor(0)
                keyCatcher.forceActiveFocus()
              }
              Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Down) {
                  root.setPeerCursor(0)
                  keyCatcher.forceActiveFocus()
                  event.accepted = true
                  return
                }
                if (event.key === Qt.Key_Up) {
                  // Unhandled Up propagates past the field and moves the
                  // panel's section cursor out from under the query.
                  keyCatcher.forceActiveFocus()
                  event.accepted = true
                  return
                }
                if (event.key === Qt.Key_Escape) {
                  if (peerSearch.text !== "") peerSearch.text = ""
                  else keyCatcher.forceActiveFocus()
                  event.accepted = true
                }
              }
            }

            Text {
              // Only claim an empty tailnet once a full peer fetch has
              // answered; before that the panel is simply still loading.
              visible: tailscale.installed && tailscale.active && tailscale.peersLoaded && tailscale.peers.length === 0
              width: parent.width
              text: Commons.I18n.t("tailscale.noMachines")
              textFormat: Text.PlainText
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              horizontalAlignment: Text.AlignHCenter
            }

            Text {
              visible: tailscale.installed && tailscale.active && !tailscale.peersLoaded && tailscale.peers.length === 0
              width: parent.width
              text: Commons.I18n.t("tailscale.loadingMachines")
              textFormat: Text.PlainText
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              horizontalAlignment: Text.AlignHCenter
            }

            Text {
              visible: tailscale.peers.length > 0 && root.filteredPeers.length === 0
              width: parent.width
              text: Commons.I18n.t("tailscale.noMatchingMachines")
              textFormat: Text.PlainText
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              horizontalAlignment: Text.AlignHCenter
            }

            // Virtualized: only the visible slice of the tailnet exists as
            // delegates, and rows are pooled instead of destroyed on refresh.
            ListView {
              id: peerList
              visible: root.showPeers
              width: parent.width
              height: Math.min(contentHeight, Style.space(300))
              clip: true
              spacing: Style.space(6)
              model: root.filteredPeers
              reuseItems: true
              boundsBehavior: Flickable.StopAtBounds
              flickableDirection: Flickable.VerticalFlick
              interactive: contentHeight > height
              // Qt resets contentY whenever a JS-array model is reassigned,
              // and any poll where a peer changed publishes a new array — so
              // without this a background refresh scrolls the list to the top
              // under the user's finger. Remember the position the user (or
              // keyboard cursor) chose and put it back; filter changes and
              // panel opens reset it explicitly instead.
              property real rememberedY: 0
              function rememberPosition() { rememberedY = contentY }
              onContentYChanged: if (moving || dragging) rememberedY = contentY
              onModelChanged: contentY = Math.max(0, Math.min(rememberedY, Math.max(0, contentHeight - height)))
              ScrollBar.vertical: ScrollBar {
                policy: ScrollBar.AsNeeded
                onPressedChanged: if (!pressed) peerList.rememberPosition()
              }

              delegate: PeerRow {
                required property var modelData
                required property int index
                width: peerList.width
                peer: modelData
                rowIndex: index
              }
            }

            Popup {
              id: sharedCopyPopup
              parent: peerList
              width: Style.space(280)
              padding: 0
              // Modal so clicking outside closes the menu without passing
              // through to a peer row underneath and reopening it.
              modal: true
              dim: false
              focus: true
              closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
              function handleKey(event) {
                if (event.key === Qt.Key_Escape) {
                  close()
                  event.accepted = true
                  return
                }
                if (event.key === Qt.Key_Down || event.text === "j") {
                  root.moveCopyCursor(1)
                  event.accepted = true
                  return
                }
                if (event.key === Qt.Key_Up || event.text === "k") {
                  root.moveCopyCursor(-1)
                  event.accepted = true
                  return
                }
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                  root.copyCurrentOption()
                  event.accepted = true
                }
              }
              onOpenedChanged: {
                root.copyMenuOpen = opened
                if (opened) {
                  root.clampCopyIndex()
                  Qt.callLater(function() { sharedCopyContent.forceActiveFocus() })
                } else if (root.opened) {
                  Qt.callLater(function() { keyCatcher.forceActiveFocus() })
                }
              }
              background: BorderSurface {
                color: Commons.Colors.background
                borderSpec: Border.flat(root.dim, 1)
                radius: Style.cornerRadius
              }

              contentItem: Column {
                id: sharedCopyContent
                width: parent.width
                focus: true
                Keys.priority: Keys.BeforeItem
                Keys.onPressed: function(event) { sharedCopyPopup.handleKey(event) }

                Repeater {
                  model: root.copyOptions
                  CopyChoice {
                    required property var modelData
                    required property int index
                    width: parent.width
                    label: String(modelData.label || "")
                    selected: root.copyIndex === index
                    onHovered: root.copyIndex = index
                    onChosen: root.copyOption(String(modelData.kind || ""))
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  Timer {
    id: phraseTimer
    interval: 2800
    running: root.opened && tailscale.active
    repeat: true
    onTriggered: phraseSwap.restart()
  }

  SequentialAnimation {
    id: phraseSwap
    PropertyAnimation {
      target: hero; property: "metaOpacity"
      to: 0.0; duration: Style.duration(150); easing.type: Easing.OutCubic
    }
    ScriptAction {
      script: root.phraseIndex = (root.phraseIndex + 1) % root.activePhrases.length
    }
    PropertyAnimation {
      target: hero; property: "metaOpacity"
      to: 1.0; duration: Style.duration(200); easing.type: Easing.OutCubic
    }
  }

  component AuthRow: CursorSurface {
    id: authRow

    hasCursor: root.cursorActive && root.focusSection === "auth"
    foreground: root.foreground

    implicitHeight: row.implicitHeight + Style.spacing.rowPaddingX

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: tailscale.busy ? Qt.ArrowCursor : Qt.PointingHandCursor
      enabled: !tailscale.busy
      onEntered: root.setAuthCursor()
      onClicked: tailscale.authorizeTailscaleOperator()
    }

    RowLayout {
      id: row
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      spacing: Style.space(8)

      Text {
        text: "󰒃"
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.heading
        Layout.alignment: Qt.AlignVCenter
      }

      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(1)

        Text {
          Layout.fillWidth: true
          text: Commons.I18n.t("tailscale.authorizeOperator")
          textFormat: Text.PlainText
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          elide: Text.ElideRight
        }

        Text {
          Layout.fillWidth: true
          text: Commons.I18n.t("tailscale.authorizeHelp")
          textFormat: Text.PlainText
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }

    }
  }

  component AccountRow: CursorSurface {
    id: accountRow
    property var account: null
    property int rowIndex: 0
    readonly property bool selectedAccount: account && account.selected === true
    readonly property bool switchingAccount: account && tailscale.switchingAccountId === String(account.id || "")
    readonly property bool renaming: account && root.editingAccountId === String(account.id || "")
    readonly property bool renameInFlight: account && tailscale.renamingAccountId === String(account.id || "")
    readonly property string accountText: account ? tailscale.accountLabel(account) : Commons.I18n.t("tailscale.account")

    hasCursor: root.cursorActive && root.focusSection === "accounts" && root.accountIndex === rowIndex
    current: selectedAccount
    foreground: root.foreground
    fill: root.hoverFill
    currentFill: root.selectedFill

    implicitHeight: accountInner.implicitHeight + Style.spacing.xl

    // Enter renames, Escape or clicking away leaves the name as it was —
    // the same contract as the agent panel's account rename.
    function beginRename() {
      if (!account || switchingAccount || renameInFlight) return
      root.editingAccountId = String(account.id || "")
      // Seed the draft with the current label: if the field already shows
      // that text, no textChanged fires and a rebuilt row would otherwise
      // restore an empty editor.
      root.editingDraft = accountText
      renameField.text = accountText
      renameField.forceActiveFocus()
      renameField.selectAll()
    }

    function finishRename(save) {
      if (!account || !renaming) return
      var value = renameField.text.trim()
      root.editingAccountId = ""
      root.editingDraft = ""
      keyCatcher.forceActiveFocus()
      if (save && value !== "" && value !== accountText) tailscale.renameAccount(account.id, value)
    }

    // A delegate rebuilt by an accounts refresh mid-edit comes back with an
    // empty, unfocused editor; put the panel-level draft back into it, even
    // when the user had cleared the field on purpose.
    Component.onCompleted: {
      if (!accountRow.renaming) return
      renameField.text = root.editingDraft
      Qt.callLater(function() {
        if (!accountRow.renaming) return
        renameField.forceActiveFocus()
        renameField.selectAll()
      })
    }

    // Declared before the row content so the pen button stacks above it and
    // keeps its own clicks — a full-row MouseArea on top would swallow them.
    MouseArea {
      id: accountMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: root.setAccountCursor(accountRow.rowIndex)
      onClicked: if (accountRow.account && !accountRow.renaming && tailscale.switchingAccountId === "" && tailscale.renamingAccountId === "") tailscale.switchAccount(accountRow.account.id)
    }

    RowLayout {
      id: accountInner
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(6)
      anchors.rightMargin: Style.space(6)
      spacing: Style.space(8)

      Text {
        id: accountGlyph
        text: "\ueb01"
        color: accountRow.selectedAccount || accountRow.switchingAccount ? root.foreground : root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        Layout.preferredWidth: Style.space(22)
        horizontalAlignment: Text.AlignHCenter
        Layout.alignment: Qt.AlignVCenter
        opacity: accountRow.switchingAccount || accountRow.renameInFlight ? 0.45 : 1.0

        SequentialAnimation on opacity {
          running: (accountRow.switchingAccount || accountRow.renameInFlight) && !Style.reduceMotion
          NumberAnimation { to: 1.0; duration: Style.duration(420); easing.type: Easing.InOutQuad }
          NumberAnimation { to: 0.45; duration: Style.duration(420); easing.type: Easing.InOutQuad }
          loops: Animation.Infinite
        }
      }

      TextField {
        id: renameField
        visible: accountRow.renaming
        Layout.fillWidth: true
        foreground: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        horizontalPadding: Style.space(4)
        verticalPadding: Style.space(1)
        onAccepted: accountRow.finishRename(true)
        onTextChanged: root.editingDraft = text
        onActiveFocusChanged: if (!activeFocus && accountRow.renaming) accountRow.finishRename(false)
        Keys.onEscapePressed: function(event) {
          accountRow.finishRename(false)
          event.accepted = true
        }
      }

      Text {
        id: nameLabel
        visible: !accountRow.renaming
        textFormat: Text.PlainText
        text: accountRow.accountText
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        font.bold: accountRow.selectedAccount
        elide: Text.ElideRight
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignVCenter
      }

      PanelActionButton {
        id: renameButton
        visible: !accountRow.renaming && !accountRow.switchingAccount
        // Space is reserved even when hidden — revealing the pen on hover
        // must not squeeze the connection name sideways.
        readonly property bool hot: accountMouse.containsMouse || accountRow.hasCursor
        opacity: hot ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: Style.duration(120) } }
        iconText: "󰏫"
        tooltipText: Commons.I18n.t("tailscale.renameConnection")
        foreground: root.foreground
        fontFamily: root.fontFamily
        // Disabled while invisible so clicks fall through to the row.
        enabled: hot && !tailscale.busy
        Layout.alignment: Qt.AlignVCenter
        onClicked: accountRow.beginRename()
      }
    }
  }

  component PeerRow: CursorSurface {
    id: peerRow
    property var peer: null
    property int rowIndex: 0
    readonly property string peerName: peer ? String(peer.DisplayName || peer.HostName || Commons.I18n.t("tailscale.unknown")) : Commons.I18n.t("tailscale.unknown")
    readonly property string peerIp: peer && peer.TailscaleIPs && peer.TailscaleIPs.length > 0 ? String(peer.TailscaleIPs[0]) : ""
    readonly property string peerIpv6: {
      if (!peer || !peer.TailscaleIPv6 || peer.TailscaleIPv6.length === 0) return ""
      return String(peer.TailscaleIPv6[0] || "")
    }
    readonly property string peerDns: peer ? String(peer.DNSName || "") : ""
    hasCursor: root.cursorActive && root.focusSection === "peers" && root.peerIndex === rowIndex
    foreground: root.foreground

    implicitHeight: Math.max(peerContent.implicitHeight, copyButton.implicitHeight) + Style.spacing.rowPaddingX

    function openCopyMenu() {
      root.openCopyMenuFor(peer, peerRow)
    }

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton
      hoverEnabled: true
      cursorShape: copyButton.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
      onContainsMouseChanged: if (containsMouse) root.setPeerCursor(peerRow.rowIndex)
      onClicked: {
        root.setPeerCursor(peerRow.rowIndex)
        peerRow.openCopyMenu()
      }
    }

    RowLayout {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(8)
      spacing: Style.space(8)

      Text {
        textFormat: Text.PlainText
        text: tailscale.osIcon(peer ? peer.OS : "")
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.icon
        Layout.alignment: Qt.AlignVCenter
      }

      ColumnLayout {
        id: peerContent
        Layout.fillWidth: true
        spacing: Style.space(1)

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: peerRow.peerName
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          elide: Text.ElideRight
        }

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: {
            var parts = []
            if (peerRow.peerIp !== "") parts.push(peerRow.peerIp)
            if (peerRow.peerDns !== "") parts.push(peerRow.peerDns)
            return parts.join(" · ")
          }
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }

      PanelActionButton {
        id: sendButton
        visible: tailscale.canSendFiles(peerRow.peer)
        iconText: "󰒊"
        tooltipText: Commons.I18n.t("tailscale.sendFiles")
        foreground: root.foreground
        fontFamily: root.fontFamily
        Layout.alignment: Qt.AlignVCenter
        onClicked: root.sendPeerFile(peerRow.peer)
      }

      PanelActionButton {
        id: copyButton
        iconText: "󰆏"
        tooltipText: Commons.I18n.t("network.copyToClipboard")
        foreground: root.foreground
        fontFamily: root.fontFamily
        enabled: peerRow.peerIp !== "" || peerRow.peerName !== "" || peerRow.peerDns !== "" || peerRow.peerIpv6 !== ""
        Layout.alignment: Qt.AlignVCenter
        onClicked: peerRow.openCopyMenu()
      }
    }
  }

  component CopyChoice: CursorSurface {
    id: copyChoice
    signal chosen()
    signal hovered()
    property string label: ""
    property bool selected: false

    visible: enabled
    foreground: root.foreground
    hasCursor: selected
    implicitHeight: Style.space(48)
    radius: 0

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: copyChoice.hovered()
      onClicked: copyChoice.chosen()
    }

    RowLayout {
      anchors.fill: parent
      anchors.leftMargin: Style.space(12)
      anchors.rightMargin: Style.space(12)
      spacing: Style.space(10)

      Text {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        text: copyChoice.label
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
      }

      Text {
        text: "󰆏"
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.icon
        Layout.alignment: Qt.AlignVCenter
      }
    }
  }

  component ExitNodeRow: CursorSurface {
    id: exitNodeRow
    property var peer: null
    property int rowIndex: 0
    readonly property bool addMullvad: peer && peer.AddMullvad === true
    readonly property bool activeExitNode: peer && peer.ExitNode === true
    readonly property bool settingExitNode: peer && tailscale.settingExitNodeId === String(peer.id || "")
    readonly property string peerName: peer ? String(peer.DisplayName || peer.HostName || Commons.I18n.t("tailscale.unknown")) : Commons.I18n.t("tailscale.unknown")
    readonly property string actionTooltip: addMullvad ? "" : (activeExitNode ? Commons.I18n.t("tailscale.disconnect") : Commons.I18n.t("tailscale.connect"))

    hasCursor: root.cursorActive && root.focusSection === "exitNodes" && root.exitNodeIndex === rowIndex
    current: activeExitNode || settingExitNode || (addMullvad && root.mullvadPickerOpen)
    foreground: root.foreground
    fill: root.hoverFill
    currentFill: root.selectedFill

    implicitHeight: exitNodeInner.implicitHeight + Style.spacing.xl

    Row {
      id: exitNodeInner
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(6)
      anchors.rightMargin: Style.space(6)
      spacing: Style.space(8)

      Text {
        id: exitNodeGlyph
        textFormat: Text.PlainText
        text: exitNodeRow.settingExitNode ? "" : exitNodeRow.addMullvad ? "+" : (peer && peer.Mullvad === true ? "󰖂" : "󱇢")
        color: exitNodeRow.activeExitNode || exitNodeRow.settingExitNode || exitNodeRow.addMullvad ? root.foreground : root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        width: Style.space(22)
        horizontalAlignment: Text.AlignHCenter
        anchors.verticalCenter: parent.verticalCenter

        WaveDots {
          anchors.centerIn: parent
          visible: exitNodeRow.settingExitNode
          running: visible && !Style.reduceMotion
          color: exitNodeGlyph.color
          dot: Style.space(4)
        }
      }

      Text {
        textFormat: Text.PlainText
        text: exitNodeRow.peerName
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        font.bold: exitNodeRow.activeExitNode
        elide: Text.ElideRight
        width: parent.width - Style.space(22) - Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    MouseArea {
      id: exitNodeMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: root.setExitNodeCursor(exitNodeRow.rowIndex)
      onClicked: root.chooseExitNode(exitNodeRow.peer)
    }

    PanelToolTip {
      visible: exitNodeRow.actionTooltip !== "" && exitNodeMouse.containsMouse
      text: exitNodeRow.actionTooltip
      fontFamily: root.fontFamily
    }
  }

  component MullvadRegionRow: CursorSurface {
    id: regionRow

    property var peer: null
    property int rowIndex: 0
    readonly property string regionName: root.mullvadRegionTitle(peer)
    readonly property string regionDetail: root.mullvadRegionSubtitle(peer)
    readonly property bool activeExitNode: peer && peer.ExitNode === true
    readonly property bool settingExitNode: peer && tailscale.settingExitNodeId === String(peer.id || "")
    readonly property bool selectedRegion: root.mullvadPickerOpen && root.mullvadRegionIndex === rowIndex
    readonly property string actionTooltip: activeExitNode ? Commons.I18n.t("tailscale.disconnect") : Commons.I18n.t("tailscale.connect")

    foreground: root.foreground
    fill: root.hoverFill
    currentFill: root.selectedFill
    current: activeExitNode || settingExitNode || selectedRegion
    implicitHeight: row.implicitHeight + Style.spacing.lg

    Row {
      id: row
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(6)
      anchors.rightMargin: Style.space(6)
      spacing: Style.space(8)

      Text {
        text: "󰖂"
        color: regionRow.current ? root.foreground : root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        width: Style.space(22)
        horizontalAlignment: Text.AlignHCenter
        anchors.verticalCenter: parent.verticalCenter
      }

      Column {
        width: parent.width - Style.space(30)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(1)

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: regionRow.regionName
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          font.bold: regionRow.activeExitNode
          elide: Text.ElideRight
        }

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: regionRow.regionDetail
          visible: text !== ""
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }
    }

    MouseArea {
      id: regionMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: root.mullvadRegionIndex = regionRow.rowIndex
      onClicked: root.chooseExitNode(regionRow.peer)
    }

    PanelToolTip {
      visible: regionMouse.containsMouse
      text: regionRow.actionTooltip
      fontFamily: root.fontFamily
    }
  }
}
ESHOS_FILE

# source: desktop/shell/plugins/panels/weather/Panel.qml
put 644 /usr/share/eshos/shell/plugins/panels/weather/Panel.qml <<'ESHOS_FILE'
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "eshos.weather"
  ipcTarget: "eshos.weather"
  manageIpc: false

  property var anchorItem: null
  property bool openedFromHotkey: false

  // The bar tracks the widget mounted in its slot — BarWidget.qml — not this
  // nested panel. Everything the bar identifies a panel by has to be that
  // widget: the popout coordinator (and with it the open-panel dot under the
  // pill) compares against `slot.activeItem`, and switchPanelFrom looks the
  // slot up the same way.
  property var hostWidget: null
  readonly property var barIdentity: hostWidget || root

  // Open-Meteo's API answers curl's default User-Agent with 403 Forbidden,
  // which leaves the forecast fetch failing and the bar widget hidden.
  // Identify the caller the way the API asks and the same query answers 200.
  readonly property string openMeteoUserAgent: "eshos-shell"

  function open() {
    openedFromHotkey = false
    root.controller.show()
    locationFile.reload()
    root.refresh()
  }

  function openFromHotkey() {
    openedFromHotkey = true
    root.controller.show()
    locationFile.reload()
    root.refresh()
  }

  function close() {
    if (root.editingLocation) root.cancelEditingLocation()
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.openFromHotkey()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  // Parsed wttr.in j1 response. Kept on failure so stale data stays visible.
  property var report: null
  property var dailyForecastReport: null

  // Configured location, read from the weather.json state file (owned by
  // eshos-weather-location). The watch makes hand edits take effect live.
  property var configuredLocationState: ({ name: "", latitude: null, longitude: null })
  readonly property string configuredLocation: configuredLocationState.name

  // With nothing configured, where the location lookup places this network, in the
  // same shape. Kept when a later lookup fails.
  property var detectedLocationState: ({ name: "", latitude: null, longitude: null })
  property bool detectingLocation: false
  readonly property bool autoLocation: Model.isAutoLocation(configuredLocationState)
  onAutoLocationChanged: if (autoLocation) detectLocation()

  // The query is the wttr.in path segment (coordinates when known, else the
  // encoded name); empty means wttr.in's own IP auto-detect, used only when
  // the location lookup could not answer.
  readonly property var locationState: Model.effectiveLocation(configuredLocationState, detectedLocationState)
  readonly property string locationQuery: Model.wttrLocationQuery(locationState.name, locationState.latitude, locationState.longitude)

  // Keep the previous report visible while the new location loads. The
  // editor remains open with a spinner, so stale data is never presented
  // under the newly configured location label.
  onLocationQueryChanged: {
    if (savingLocation) savingLocationQueryStarted = true
    forecastRetries = 0
    dailyForecastRetries = 0
    forecastProc.running = false
    dailyForecastProc.running = false
    Qt.callLater(refresh)
  }

  property FileView locationFile: FileView {
    path: Quickshell.env("HOME") + "/.local/state/eshos/settings/weather.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.configuredLocationState = Model.parseLocationFile(text())
    onLoadFailed: root.configuredLocationState = Model.parseLocationFile("")
  }

  // The first read can race shell startup (observed sporadically), leaving a
  // stored location unhonored until the next file write. One delayed reload
  // self-corrects; if the first read was fine it's a no-op, since identical
  // state doesn't change locationQuery and so triggers no refetch.
  Timer {
    interval: 1500
    running: true
    onTriggered: locationFile.reload()
  }

  property int forecastRetries: 0
  property int dailyForecastRetries: 0

  // Click-to-edit state for the location label.
  property bool editingLocation: false
  property bool savingLocation: false
  property bool savingLocationQueryStarted: false
  property var locationSuggestions: []
  property int suggestionIndex: 0
  property string geocodePendingQuery: ""
  property string geocodeActiveQuery: ""

  // Shared hero/bar icon state, updated with each successful weather response.
  property string label: ""

  // wttr's current conditions when available; open-meteo's (bundled with the
  // much faster daily forecast fetch) fill the hero while wttr is in flight.
  readonly property bool hasConfiguredCoordinates: !isNaN(parseFloat(String(configuredLocationState.latitude))) && !isNaN(parseFloat(String(configuredLocationState.longitude)))
  readonly property bool hasCoordinates: !isNaN(parseFloat(String(locationState.latitude))) && !isNaN(parseFloat(String(locationState.longitude)))
  readonly property var openMeteoCurrent: Model.openMeteoCurrentCondition(dailyForecastReport)
  readonly property var current: (hasCoordinates && openMeteoCurrent) ? openMeteoCurrent : ((report && report.current_condition && report.current_condition[0]) ? report.current_condition[0] : openMeteoCurrent)
  readonly property var areaInfo: report && report.nearest_area && report.nearest_area[0] ? report.nearest_area[0] : null
  readonly property var forecastDays: buildForecastDays()
  readonly property string reportCountry: areaInfo && areaInfo.country && areaInfo.country[0] ? areaInfo.country[0].value : ""

  readonly property bool useImperial: Model.shouldUseImperial(setting("unit", ""), Qt.locale().name, reportCountry)

  // Auto-refresh interval in minutes; clamped to a sane minimum.
  readonly property int refreshMinutes: Math.max(1, parseInt(setting("refreshMinutes", 15), 10) || 15)

  readonly property string reportLocation:  configuredLocation || (autoLocation ? detectedLocationState.name : "") || (areaInfo && areaInfo.areaName && areaInfo.areaName[0] ? areaInfo.areaName[0].value : "")
  readonly property string reportTempNum:   current ? displayNumber(useImperial ? current.temp_F : current.temp_C) : ""
  readonly property string tempUnit:        "°" + (useImperial ? "F" : "C")
  readonly property string reportFeels:     current ? formatTemp(useImperial ? current.FeelsLikeF : current.FeelsLikeC) : ""
  readonly property string reportWind:      current ? (useImperial ? (displayNumber(current.windspeedMiles) + " mph") : (displayNumber(current.windspeedKmph) + " km/h")) : ""
  readonly property string reportHumidity:  current ? (displayNumber(current.humidity) + "%") : ""

  // The report's numbers arrive as strings ("13"), and blank when missing.
  function displayNumber(value) {
    if (value === undefined || value === null || value === "") return ""
    return Commons.I18n.formatNumber(value)
  }

  function refresh() {
    // Each full refresh cycle gets a fresh retry budget, so an earlier
    // exhausted round (e.g. waking with the network still down) doesn't
    // starve retries for the rest of the session.
    forecastRetries = 0
    dailyForecastRetries = 0
    // Until the location lookup answers there is nothing to ask for: wait for it
    // rather than have wttr.in look this machine up. Its answer, or its
    // failure, refreshes again.
    if (detectingLocation && locationQuery === "") return
    if (!forecastProc.running) forecastProc.running = true
    // With coordinates this fetches open-meteo right away — no need to wait
    // for the slow wttr response. Without them it's a no-op until wttr
    // reports the area.
    refreshDailyForecast(null)
  }

  function detectLocation() {
    if (locationProc.running) return
    detectingLocation = true
    locationProc.running = true
  }

  function refreshDailyForecast(sourceReport) {
    if (dailyForecastProc.running) return

    var lat = parseFloat(String(root.locationState.latitude))
    var lon = parseFloat(String(root.locationState.longitude))
    if (isNaN(lat) || isNaN(lon)) {
      var area = sourceReport && sourceReport.nearest_area && sourceReport.nearest_area[0] ? sourceReport.nearest_area[0] : root.areaInfo
      if (!area) return
      lat = parseFloat(String(area.latitude || ""))
      lon = parseFloat(String(area.longitude || ""))
    }
    if (isNaN(lat) || isNaN(lon)) return

    var url = "https://api.open-meteo.com/v1/forecast"
      + "?latitude=" + encodeURIComponent(String(lat))
      + "&longitude=" + encodeURIComponent(String(lon))
      + "&daily=weather_code,temperature_2m_max,temperature_2m_min"
      + "&current=temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,weather_code,is_day"
      + "&forecast_days=4"
      + "&timezone=auto"
    dailyForecastProc.command = ["curl", "-fsS", "--max-time", "5", "-A", root.openMeteoUserAgent, url]
    dailyForecastProc.running = true
  }

  // ---- Location editing. Clicking the location label swaps it for a search
  //      field; picking a geocoded suggestion persists name + coordinates to
  //      the module's shell.json entry. An empty commit returns to auto.
  // The search field lives in the panel's lazily built content.
  function locationInput() {
    return panel.loadedContent ? panel.loadedContent.locationField : null
  }

  function startEditingLocation() {
    editingLocation = true
    savingLocation = false
    savingLocationQueryStarted = false
    locationSuggestions = []
    suggestionIndex = 0
    Qt.callLater(function() {
      var locationField = root.locationInput()
      if (!locationField) return
      locationField.text = root.configuredLocation
      locationField.selectAll()
      locationField.forceActiveFocus()
    })
  }

  function cancelEditingLocation() {
    editingLocation = false
    savingLocation = false
    savingLocationQueryStarted = false
    locationSuggestions = []
    geocodeDebounce.stop()
    Qt.callLater(function() { if (panel.loadedContent) panel.loadedContent.forceActiveFocus() })
  }

  function commitLocation() {
    var locationField = root.locationInput()
    if (!locationField) return
    var location = Model.locationCommit(locationField.text, locationSuggestions, suggestionIndex)
    if (location.name === "") {
      clearLocation()
      return
    }
    savingLocation = true
    savingLocationQueryStarted = false
    configuredLocationState = {
      name: location.name,
      latitude: location.latitude,
      longitude: location.longitude
    }
    persistLocation(location.name, location.latitude, location.longitude)
  }

  function clearLocation() {
    persistLocation("", null, null)
    cancelEditingLocation()
  }

  function pickSuggestion(suggestion) {
    if (!suggestion) return
    savingLocation = true
    savingLocationQueryStarted = false
    configuredLocationState = {
      name: suggestion.name,
      latitude: suggestion.latitude,
      longitude: suggestion.longitude
    }
    persistLocation(suggestion.name, suggestion.latitude, suggestion.longitude)
  }

  function finishSavingLocation() {
    if (savingLocation && savingLocationQueryStarted) cancelEditingLocation()
  }

  function persistLocation(name, latitude, longitude) {
    if (name && latitude !== null && longitude !== null)
      locationSaveProc.command = ["eshos-weather-location", "--set", name, latitude + "," + longitude]
    else if (name)
      locationSaveProc.command = ["eshos-weather-location", "--set", name]
    else
      locationSaveProc.command = ["eshos-weather-location", "--clear"]
    locationSaveProc.running = true
  }

  // Debounced geocoding. Only one curl runs at a time; if the query moved on
  // while a fetch was in flight, the latest query is fetched right after.
  function requestGeocode() {
    var locationField = root.locationInput()
    var query = locationField ? locationField.text.trim() : ""
    if (query.length < 2) {
      locationSuggestions = []
      return
    }
    geocodePendingQuery = query
    if (!geocodeProc.running) startGeocode()
  }

  function startGeocode() {
    geocodeActiveQuery = geocodePendingQuery
    geocodeProc.command = ["curl", "-fsS", "--max-time", "5", "-A", root.openMeteoUserAgent,
      "https://geocoding-api.open-meteo.com/v1/search?name=" + encodeURIComponent(geocodeActiveQuery) + "&count=5&language=en&format=json"]
    geocodeProc.running = true
  }

  function buildForecastDays() {
    return Model.buildForecastDays(report, dailyForecastReport, Qt.formatDate(new Date(), "yyyy-MM-dd"))
  }

  function openMeteoForecastDays() {
    return Model.openMeteoForecastDays(dailyForecastReport, Qt.formatDate(new Date(), "yyyy-MM-dd"))
  }

  function wttrNextForecastDays() {
    return Model.wttrNextForecastDays(report, Qt.formatDate(new Date(), "yyyy-MM-dd"))
  }

  function isFutureForecastDate(dateString) {
    return Model.isFutureForecastDate(dateString, Qt.formatDate(new Date(), "yyyy-MM-dd"))
  }

  function roundedTemp(value) {
    return Model.roundedTemp(value)
  }

  function celsiusToFahrenheit(value) {
    return Model.celsiusToFahrenheit(value)
  }

  function formatTemp(value) {
    return Model.formatTemp(value, useImperial, Commons.I18n.formatNumber)
  }

  function dayName(dateString) {
    var locale = Qt.locale(Commons.I18n.formatLocale)
    return Model.dayName(dateString, function(date) { return locale.standaloneDayName(date.getDay(), Locale.LongFormat) })
  }

  // Bare degree value (no unit letter), used in the forecast row.
  function bareTempForDay(day, kind) {
    return Model.bareTempForDay(day, kind, useImperial, Commons.I18n.formatNumber)
  }

  // Representative icon for a forecast day: the hourly entry nearest noon.
  function dayIcon(day) {
    return Model.dayIcon(day)
  }

  function iconForOpenMeteoCode(code) {
    return Model.iconForOpenMeteoCode(code)
  }

  // Mirrors eshos-weather-icon's wttr.in code → nerd-font glyph mapping.
  function iconForCode(code, night) {
    return Model.iconForCode(code, night)
  }

  Process {
    id: forecastProc
    command: ["curl", "-fsS", "--max-time", "10", "https://wttr.in/" + root.locationQuery + "?format=j1"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var raw = String(text || "").trim()
        if (!raw) {
          root.scheduleForecastRetry()
          return
        }
        try {
          var parsed = JSON.parse(raw)
          root.report = parsed
          if (!root.hasConfiguredCoordinates)
            root.label = Model.provisionalCurrentIcon(parsed.current_condition && parsed.current_condition[0], root.label)
          root.forecastRetries = 0
          if (Model.weatherResponseCompletesSave(root.hasConfiguredCoordinates, "wttr"))
            root.finishSavingLocation()
          // Known coordinates already drove the fast open-meteo fetch from
          // refresh(); only a name, or wttr's own IP lookup, needs the area
          // wttr reported.
          if (!root.hasCoordinates)
            root.refreshDailyForecast(parsed)
        } catch (e) {
          // Keep last-good report visible, but try again shortly.
          root.scheduleForecastRetry()
        }
      }
    }
  }

  // wttr.in can be slow or flaky, especially for a location it hasn't
  // cached yet. Retry a few times before leaving it to the refresh timer.
  function scheduleForecastRetry() {
    if (forecastRetries >= 3) return
    forecastRetries++
    forecastRetryTimer.restart()
  }

  Timer {
    id: forecastRetryTimer
    interval: 2500
    onTriggered: if (!forecastProc.running) forecastProc.running = true
  }

  // With configured coordinates this fetch is the only thing that updates the
  // bar icon, so a dropped response (e.g. waking before the network is back)
  // must retry rather than wait out the refresh timer with a stale icon.
  function scheduleDailyForecastRetry() {
    if (dailyForecastRetries >= 3) return
    dailyForecastRetries++
    dailyForecastRetryTimer.restart()
  }

  Timer {
    id: dailyForecastRetryTimer
    interval: 2500
    onTriggered: root.refreshDailyForecast(null)
  }

  Process {
    id: dailyForecastProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var raw = String(text || "").trim()
        if (!raw) {
          root.scheduleDailyForecastRetry()
          return
        }
        try {
          var parsed = JSON.parse(raw)
          var parsedCurrent = Model.openMeteoCurrentCondition(parsed)
          root.dailyForecastReport = parsed
          root.label = Model.currentIcon(parsedCurrent, root.label)
          root.dailyForecastRetries = 0
          if (Model.weatherResponseCompletesSave(root.hasConfiguredCoordinates, "open-meteo"))
            root.finishSavingLocation()
        } catch (e) {
          // Keep last-good daily forecast visible, but try again shortly.
          root.scheduleDailyForecastRetry()
        }
      }
    }
  }

  Process {
    id: geocodeProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.locationSuggestions = root.editingLocation ? Model.parseGeocodingResults(text) : []
        root.suggestionIndex = 0
        if (root.geocodePendingQuery !== root.geocodeActiveQuery) Qt.callLater(root.startGeocode)
      }
    }
  }

  Timer {
    id: geocodeDebounce
    interval: 300
    onTriggered: root.requestGeocode()
  }

  Process {
    id: locationSaveProc
    onExited: function(exitCode) {
      if (exitCode !== 0 || !root.savingLocation) return

      // FileView handles changed locations. Explicitly refresh here too so
      // saving the already-active location cannot strand the spinner.
      locationFile.reload()
      if (!root.savingLocationQueryStarted) {
        root.savingLocationQueryStarted = true
        root.forecastRetries = 0
        root.dailyForecastRetries = 0
        forecastProc.running = false
        dailyForecastProc.running = false
        Qt.callLater(root.refresh)
      }
    }
  }

  // eshOS's own lookup: city and coordinates from Cloudflare's view of
  // this network, in weather.json's shape.
  Process {
    id: locationProc
    command: ["true"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.detectingLocation = false
        var detected = Model.parseLocationFile(text)
        var query = Model.wttrLocationQuery(detected.name, detected.latitude, detected.longitude)
        // A new place changes locationQuery, which refreshes. An unchanged
        // one was already fetched; a failure keeps the last place, or with
        // none falls back to wttr.in's own lookup.
        if (query !== "" && query !== root.locationQuery)
          root.detectedLocationState = detected
        else if (root.locationQuery === "")
          root.refresh()
      }
    }
  }

  // Refetch the moment NetworkManager reports full internet connectivity, so a
  // slow Wi-Fi join at boot or wake doesn't leave the bar empty until the next
  // scheduled refresh. Restarting the timer fetches at once (triggeredOnStart)
  // and counts the next scheduled refresh from there.
  readonly property bool online: Networking.connectivity === NetworkConnectivity.Full
  onOnlineChanged: if (online) refreshTimer.restart()

  Timer {
    id: refreshTimer
    interval: root.refreshMinutes * 60 * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      if (root.autoLocation) root.detectLocation()
      root.refresh()
    }
  }

  ShellIpc {
    target: root.ipcTarget

    function open(): void { root.openFromHotkey() }
    function close(): void { root.close() }
    function show(): void { root.openFromHotkey() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function edit(): void { root.openFromHotkey(); root.startEditingLocation() }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    // Anchor under the widget rather than the middle of the bar, so the
    // popup follows wherever the widget is placed.
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(480))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias locationField: locationField
      implicitHeight: weatherColumn.implicitHeight
      anchors.fill: parent
      blocked: root.editingLocation
      onReturnRequested: root.startEditingLocation()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Flickable {
        id: weatherScroll
        anchors.fill: parent
        contentWidth: width
        contentHeight: weatherColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height

        Column {
          id: weatherColumn
          width: weatherScroll.width
          spacing: Style.space(14)

      // ---- Hero row: big icon + temp on the left; location and stats stacked on the right.
      Item {
        width: parent.width
        height: Math.max(heroLeft.height, heroRight.height)

        Row {
          id: heroLeft
          anchors.left: parent.left
          anchors.leftMargin: Style.space(16)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(16)

          Text {
            id: heroIcon
            textFormat: Text.PlainText
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 5
            text: root.label || "—"
            color: root.bar.foreground
            font.family: root.bar.fontFamily
            // Decorative condition emoji; intentionally larger than the
            // Style.font.* scale's displayLarge (28).
            font.pixelSize: 64
          }

          Row {
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)
            // A reading and its unit ("13 °C") stay in that order in a
            // right-to-left layout too, the way bidi text keeps them.
            LayoutMirroring.enabled: false

            Text {
              id: tempBig
              textFormat: Text.PlainText
              text: root.reportTempNum || "—"
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              // Hero temperature read-out; deliberately oversized, outside
              // the Style.font.* scale.
              font.pixelSize: 56
              font.bold: true
            }
            Text {
              textFormat: Text.PlainText
              text: root.current ? root.tempUnit : ""
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.display
              anchors.top: tempBig.top
              anchors.topMargin: Style.space(10)
            }
          }
        }

        Column {
          id: heroRight
          width: Math.max(Style.space(190), weatherStats.implicitWidth)
          anchors.right: parent.right
          anchors.rightMargin: Style.space(20)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(12)

          Row {
            visible: !root.editingLocation && root.reportLocation !== ""
            spacing: Style.space(6)

            TapHandler {
              onTapped: root.startEditingLocation()
            }
            HoverHandler {
              cursorShape: Qt.PointingHandCursor
            }

            Text {
              text: ""  // nf-fa-map_marker
              color: Qt.darker(root.bar.foreground, 1.4)
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.body
              anchors.verticalCenter: parent.verticalCenter
            }
            Text {
              textFormat: Text.PlainText
              text: (root.reportLocation || "").toUpperCase()
              color: Qt.darker(root.bar.foreground, 1.4)
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.body
              font.letterSpacing: 1
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          TextField {
            id: locationField
            visible: root.editingLocation
            width: parent.width
            trailingPadding: locationEditActions.width + Style.space(8)
            enabled: !root.savingLocation
            placeholderText: Commons.I18n.t("weather.searchCity")
            foreground: root.bar.foreground
            font.family: root.bar.fontFamily

            onTextChanged: if (root.editingLocation && !root.savingLocation) geocodeDebounce.restart()

            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_Escape) {
                root.cancelEditingLocation()
                event.accepted = true
              } else if (event.key === Qt.Key_Down) {
                if (root.suggestionIndex < root.locationSuggestions.length - 1) root.suggestionIndex++
                event.accepted = true
              } else if (event.key === Qt.Key_Up) {
                if (root.suggestionIndex > 0) root.suggestionIndex--
                event.accepted = true
              } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                root.commitLocation()
                event.accepted = true
              }
            }

            // Reset a saved city back to IP auto-detect or cancel editing
            // without changing it. While a committed location is loading, the
            // spinner occupies the same box.
            Row {
              id: locationEditActions
              visible: !root.savingLocation
              anchors.right: parent.right
              anchors.rightMargin: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              PanelActionButton {
                visible: root.configuredLocation !== ""
                iconText: "󰆤"
                tooltipText: Commons.I18n.t("weather.useAutoLocation")
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                onClicked: root.clearLocation()
              }

              PanelActionButton {
                iconText: "✕"
                fontSize: Style.font.bodySmall
                tooltipText: Commons.I18n.t("common.cancel")
                foreground: root.bar.foreground
                fontFamily: root.bar.fontFamily
                onClicked: root.cancelEditingLocation()
              }
            }

            WaveDots {
              visible: root.savingLocation
              anchors.centerIn: locationEditActions
              running: visible && !Style.reduceMotion
              color: Qt.darker(root.bar.foreground, 1.4)
              dot: Style.space(4)
            }
          }

          Row {
            id: weatherStats
            visible: !!root.current
            spacing: Style.space(36)

            Column {
              spacing: Style.space(5)
              Text {
                text: Commons.I18n.t("weather.feels")
                textFormat: Text.PlainText
                color: Qt.darker(root.bar.foreground, 1.5)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.letterSpacing: 1
              }
              Text {
                textFormat: Text.PlainText
                text: root.reportFeels
                color: root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.title
              }
            }

            Column {
              spacing: Style.space(5)
              Text {
                text: Commons.I18n.t("weather.wind")
                textFormat: Text.PlainText
                color: Qt.darker(root.bar.foreground, 1.5)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.letterSpacing: 1
              }
              Text {
                textFormat: Text.PlainText
                text: root.reportWind
                color: root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.title
              }
            }

            Column {
              spacing: Style.space(5)
              Text {
                text: Commons.I18n.t("weather.humid")
                textFormat: Text.PlainText
                color: Qt.darker(root.bar.foreground, 1.5)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.bodySmall
                font.letterSpacing: 1
              }
              Text {
                textFormat: Text.PlainText
                text: root.reportHumidity
                color: root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.title
              }
            }
          }
        }
      }

      // ---- Geocoding suggestions while the location is being edited.
      Column {
        visible: root.editingLocation && !root.savingLocation && root.locationSuggestions.length > 0
        width: parent.width
        spacing: 0

        Repeater {
          model: root.locationSuggestions

          Rectangle {
            required property var modelData
            required property int index
            width: parent.width
            height: suggestionRow.implicitHeight + Style.space(12)
            radius: Style.cornerRadius
            color: index === root.suggestionIndex ? Style.hoverFillFor(root.bar.foreground, Commons.Colors.accent) : "transparent"

            Row {
              id: suggestionRow
              anchors.left: parent.left
              anchors.leftMargin: Style.space(16)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                text: modelData.name
                color: index === root.suggestionIndex ? Style.hoverStateColor(root.bar.foreground, Commons.Colors.accent) : root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.body
              }
              Text {
                textFormat: Text.PlainText
                visible: text !== ""
                text: modelData.description
                color: Qt.darker(root.bar.foreground, 1.5)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.bodySmall
                anchors.verticalCenter: parent.verticalCenter
              }
            }

            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onPositionChanged: root.suggestionIndex = index
              onClicked: root.pickSuggestion(modelData)
            }
          }
        }
      }

      Text {
        visible: !root.current
        text: Commons.I18n.t("weather.fetching")
        textFormat: Text.PlainText
        color: Qt.darker(root.bar.foreground, 1.5)
        font.family: root.bar.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.italic: true
      }

      // ---- Divider between current conditions and forecast.
      Rectangle {
        visible: root.forecastDays.length > 0
        width: parent.width
        height: Style.spacing.hairline
        color: root.bar.foreground
        opacity: 0.12
      }

      // ---- Forecast row: each cell has the day icon left of a day-name + hi/lo column.
      //      Wrapped in an Item so the block of cells can be centered within the popup.
      Item {
        visible: root.forecastDays.length > 0
        width: parent.width
        height: forecastRow.height

        Row {
          id: forecastRow
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(44)

          Repeater {
            model: root.forecastDays

            Row {
              required property var modelData
              required property int index
              spacing: Style.space(10)

              Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: root.dayIcon(modelData)
                color: root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.display
              }

              Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                Text {
                  textFormat: Text.PlainText
                  text: root.dayName(modelData.date).toUpperCase()
                  color: Qt.darker(root.bar.foreground, 1.4)
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                  font.letterSpacing: 1
                }

                Row {
                  spacing: Style.space(6)

                  Text {
                    textFormat: Text.PlainText
                    text: root.bareTempForDay(modelData, "max")
                    color: root.bar.foreground
                    font.family: root.bar.fontFamily
                    font.pixelSize: Style.font.body
                  }
                  Text {
                    textFormat: Text.PlainText
                    text: root.bareTempForDay(modelData, "min")
                    color: Qt.darker(root.bar.foreground, 1.5)
                    font.family: root.bar.fontFamily
                    font.pixelSize: Style.font.body
                  }
                }
              }
            }
          }
        }
      }
    }
  }
  }
  }

}
ESHOS_FILE

# source: desktop/shell/Ui/WaveDots.qml
put 644 /usr/share/eshos/shell/Ui/WaveDots.qml <<'ESHOS_FILE'
import QtQuick

// Three dots that rise one after another: the one loading mark of eshOS. The
// timer only runs while `running`. `dot` is the size of a dot; the rest follows.
Row {
  id: wave
  property color color: "white"
  property bool running: true
  property real dot: 5
  property real turn: 0
  property real lastTick: 0
  spacing: dot * 0.6
  height: dot * 4.8

  Timer {
    interval: 16
    repeat: true
    running: wave.running
    onRunningChanged: wave.lastTick = Date.now()
    onTriggered: {
      var now = Date.now()
      wave.turn = (wave.turn + Math.min(64, Math.max(0, now - wave.lastTick)) / 1100) % 1
      wave.lastTick = now
    }
  }

  Repeater {
    model: 3
    delegate: Rectangle {
      required property int index
      readonly property real lift: Math.max(0, Math.sin((wave.turn - index * 0.16) * Math.PI * 2))
      width: wave.dot
      height: wave.dot
      radius: wave.dot / 2
      y: (wave.height - height) / 2 - wave.dot * 0.8 * lift
      color: wave.color
      opacity: 0.4 + 0.6 * lift
    }
  }
}
ESHOS_FILE

# The old loading marks.
rm -f /usr/share/eshos/shell/addons/guilhermerisu.island/addons/storage/icons/spin.svg
rm -f /usr/share/eshos/shell/addons/guilhermerisu.island/components/SiriDots.qml
rm -f /usr/share/eshos/shell/addons/guilhermerisu.island/components/WaveDots.qml
