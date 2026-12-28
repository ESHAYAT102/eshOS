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
  readonly property bool steering: pilot.working || pilot.waiting

  // The island takes each mode's shape.
  readonly property int surfaceWidth: mode === "answer" ? 580 : mode === "field" ? 460 : 420
  readonly property int surfacePadding: mode === "answer" ? 28 : mode === "field" ? 14 : 18
  readonly property int surfaceRadius: mode === "answer" ? 44 : mode === "field" ? 36 : 30

  implicitHeight: mode === "field" ? field.height
    : mode === "confirm" ? question.implicitHeight
    : mode === "keys" ? recorder.implicitHeight
    : mode === "answer" ? reader.implicitHeight
    : away.implicitHeight

  // The keyboard is taken as the view opens and whenever its mode changes.
  function takeFocus() {
    if (!active || pilot.compact) return
    if (voiceSink.wanted) voiceSink.forceActiveFocus()
    else if (mode === "field" || mode === "confirm") input.forceActiveFocus()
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
    if (pilot.continuous) pilot.escapePressed()
    else if (mode === "confirm") pilot.reply(false, view.Window.window)
    else host.view = "rest"
  }

  // ---------- The field ----------

  Rectangle {
    id: field
    parent: view.mode === "confirm" ? steeringSlot : view
    width: parent.width
    height: 44
    radius: 22
    visible: view.mode === "field" || view.mode === "confirm"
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
      anchors.right: mic.visible ? mic.left : parent.right
      anchors.rightMargin: mic.visible ? 10 : 18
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
        onTextChanged: if (view.active && field.visible && !field.setting)
          view.pilot.edited(text, field.pasting || field.delivered() ? "paste" : "type")
        // Composition is typing. A direct input-method commit during
        // Wispr's paste window has no key or preedit.
        onPreeditTextChanged: {
          if (!view.active || !field.visible || preeditText === "") return
          field.keyed = true
          if (!view.pilot.dropped) view.pilot.edited(text, "type")
        }
        onAccepted: if (view.active && !inputMethodComposing) view.pilot.submit(view.Window.window)
        // A paste (yours, or Wispr Flow's Ctrl+V) is not typing.
        Keys.onPressed: function(event) {
          if (event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            event.accepted = true
          } else if (view.mode === "confirm" && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
            if (!event.isAutoRepeat) question.chooseButton(event.key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier))
            event.accepted = true
          } else if (view.mode === "confirm" && (event.key === Qt.Key_Down || event.key === Qt.Key_Up)) {
            question.scroll(event.key === Qt.Key_Down ? 45 : -45)
            event.accepted = true
          } else if (event.matches(StandardKey.Paste) || (event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier))) {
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
        text: input.text === "" && !view.steering ? view.pilot.transcript.replace(/\s+/g, " ") : ""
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
        text: view.steering ? "Type to change course"
          : voice === "listening" ? "Listening… or type"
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
      visible: !view.steering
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
    id: voiceSink
    pilot: view.pilot
    wanted: view.active && view.pilot.receiving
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
      Qt.callLater(view.takeFocus)
    }
    function chooseButton(allow) {
      yes = allow
      buttonKeys.forceActiveFocus()
    }
    function scroll(by) {
      details.contentY = Math.max(0, Math.min(details.contentHeight - details.height, details.contentY + by))
    }
    onVisibleChanged: if (visible) arm()
    readonly property var askId: ask.id
    onAskIdChanged: { arm(); details.contentY = 0 }
    Timer { id: arming; interval: 400; onTriggered: question.armed = true }
    Item { id: buttonKeys }

    Keys.onPressed: function(event) {
      var key = event.key
      if (!buttonKeys.activeFocus) return
      if (key === Qt.Key_Down || key === Qt.Key_Up) scroll(key === Qt.Key_Down ? 45 : -45)
      else if (key === Qt.Key_Left || key === Qt.Key_Right) {
        if (!event.isAutoRepeat) yes = key === Qt.Key_Right
      }
      else if (key === Qt.Key_Tab || key === Qt.Key_Backtab) {
        if (!event.isAutoRepeat) {
          var back = key === Qt.Key_Backtab || (event.modifiers & Qt.ShiftModifier) !== 0
          if (yes !== back) input.forceActiveFocus()
          else yes = !yes
        }
      }
      else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
        if (armed && !event.isAutoRepeat) view.pilot.reply(yes, view.Window.window)
      } else if (event.matches(StandardKey.Paste)) {
        input.forceActiveFocus()
        input.paste()
      } else if (event.text !== "" && !/[\x00-\x1f\x7f]/.test(event.text)
          && !(event.modifiers & (Qt.ControlModifier | Qt.MetaModifier))) {
        input.forceActiveFocus()
        input.insert(input.cursorPosition, event.text)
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
      Item {
        id: steeringSlot
        Layout.fillWidth: true
        implicitHeight: field.height
      }
      RowLayout {
        Layout.alignment: Qt.AlignRight
        spacing: 8
        PanelButton {
          theme: view.theme
          label: "Cancel"
          focused: buttonKeys.activeFocus && !question.yes
          onClicked: view.pilot.reply(false, view.Window.window)
        }
        PanelButton {
          theme: view.theme
          primary: true
          label: question.ask.action || "Allow"
          focused: buttonKeys.activeFocus && question.yes
          onClicked: view.pilot.reply(true, view.Window.window)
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
