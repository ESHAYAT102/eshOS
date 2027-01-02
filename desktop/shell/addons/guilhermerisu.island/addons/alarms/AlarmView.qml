import QtQuick
import QtQuick.Layouts
import qs.Commons
import "../../components"

ColumnLayout {
  id: page
  required property var host
  readonly property var theme: host.theme
  property int hour: 7
  readonly property int displayHour: hour % 12 || 12
  readonly property string period: hour < 12 ? "AM" : "PM"
  function togglePeriod() { hour = (hour + 12) % 24 }
  property int minute: 0
  property int mode: 0
  readonly property var days: ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
  property int selected: 0
  readonly property bool canSave: mode !== 3 || selected !== 0
  property string route: "alarms"
  readonly property bool picker: route === "alarms"
  readonly property bool clearing: route === "alarm-clear"
  property bool active: host && host.view === route
  property bool expanded: false
  property bool editMinute: false
  readonly property color tint: theme.system.orange
  onActiveChanged: if (active) {
    expanded = false
    mode = 0
    selected = 0
    Qt.callLater(function() { page.forceActiveFocus() })
  }
  Connections {
    target: AlarmState
    function onSaved() { if (page.active) page.host.view = "rest" }
  }
  function save() {
    if (!picker) return
    if (!canSave) { expanded = true; return }
    var repeat = mode === 3 ? days.filter(function(day, i) { return selected & (1 << i) }).join(",")
                            : ["once", "daily", "weekdays"][mode]
    AlarmState.send(["set", two(hour) + ":" + two(minute), repeat])
  }
  function turn(minutes, step) {
    if (!step) return
    var wheel = minutes ? minuteWheel : hourWheel
    wheel.rollFrom(minutes ? minute : displayHour, step)
    if (minutes) minute = (minute + step % 60 + 60) % 60
    else hour = (hour + step % 24 + 24) % 24
  }
  Keys.onEscapePressed: if (expanded) expanded = false; else host.view = "rest"
  Keys.onReturnPressed: save()
  Keys.onEnterPressed: save()
  Keys.onLeftPressed: editMinute = false
  Keys.onRightPressed: editMinute = true
  Keys.onUpPressed: turn(editMinute, 1)
  Keys.onDownPressed: turn(editMinute, -1)
  spacing: 12
  function two(n) { return String(n).padStart(2, "0") }
  component Label: Text {
    color: page.theme.text
    font.family: page.theme.textFontFamily
    font.pixelSize: 15
  }
  component Action: Rectangle {
    property string label
    property bool primary: false
    signal clicked()
    implicitWidth: caption.implicitWidth + 24
    implicitHeight: 34
    radius: 17
    color: primary ? "#ffab38" : pointer.containsMouse ? page.theme.wellHover : page.theme.well
    activeFocusOnTab: true
    border.width: activeFocus ? 2 : 0
    border.color: page.theme.text
    Accessible.name: label
    Accessible.role: Accessible.Button
    Accessible.onPressAction: clicked()
    Keys.onReturnPressed: clicked()
    Keys.onSpacePressed: clicked()
    Label {
      id: caption
      anchors.centerIn: parent
      text: parent.label
      color: parent.primary ? "#111111" : page.theme.text
      font.pixelSize: 14
    }
    MouseArea { id: pointer; anchors.fill: parent; hoverEnabled: true; onClicked: parent.clicked() }
  }
  component Face: Text {
    property real shift: 0
    anchors.horizontalCenter: parent.horizontalCenter
    y: (parent.height - height) / 2 + shift * parent.height * 0.8
    color: page.tint
    font.family: page.theme.textFontFamily
    font.pixelSize: page.theme.px(46)
    font.weight: Font.Light
    font.features: { "tnum": 1, "case": 1 }
    font.letterSpacing: page.theme.tracking(page.theme.textFontFamily, page.theme.px(46))
    transform: Scale {
      origin.y: height / 2
      yScale: Math.max(0, 1 - Math.abs(shift) * 0.6)
    }
  }
  component Drum: Item {
    id: drum
    property bool minutes: false
    property string leaving: ""
    property int direction: 1
    function rollFrom(value, step) {
      leaving = page.two(value)
      direction = step > 0 ? -1 : 1
      roller.restart()
    }
    implicitWidth: digits.implicitWidth + 8
    implicitHeight: 56
    clip: true
    Rectangle {
      anchors.fill: parent
      radius: 14
      color: Qt.rgba(1, 159 / 255, 10 / 255, 0.22)
      opacity: drag.containsMouse || drag.pressed ? 0.4 : 0
      Behavior on opacity { MotionAnimation { theme: page.theme; pace: "fade"; curve: "fade" } }
    }
    NumberAnimation {
      id: roller
      target: roller
      property real roll: 0
      property: "roll"
      from: 1
      to: 0
      duration: page.theme.motionDuration("expressive")
      easing.type: Easing.BezierSpline
      easing.bezierCurve: page.theme.motionCurve("settle")
    }
    Face {
      visible: roller.roll > 0
      text: drum.leaving
      shift: -drum.direction * (1 - roller.roll)
      opacity: roller.roll
    }
    Face {
      id: digits
      text: page.two(drum.minutes ? page.minute : page.displayHour)
      shift: drum.direction * roller.roll
      opacity: 1 - roller.roll * 0.8
    }
    MouseArea {
      id: drag
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.SizeVerCursor
      property real held: 0
      property real lastY: 0
      onWheel: function(event) {
        page.editMinute = minutes
        held += event.angleDelta.y
        var steps = Math.trunc(held / 120)
        page.turn(minutes, steps)
        held -= steps * 120
      }
      onPressed: function(mouse) {
        page.forceActiveFocus()
        page.editMinute = minutes
        lastY = mouse.y
      }
      onPositionChanged: function(mouse) {
        if (!pressed) return
        var steps = Math.trunc((mouse.y - lastY) / 18)
        page.turn(minutes, steps)
        lastY += steps * 18
      }
    }
  }
  RowLayout {
    visible: !page.picker
    Layout.fillWidth: true
    Label {
      Layout.fillWidth: true
      text: !AlarmState.ready ? "Loading alarms…" : !AlarmState.alarms.length
        ? "No alarms set" : page.clearing ? "Clear all alarms?" : "Alarms"
      font.weight: Font.Medium
    }
    Action {
      label: page.clearing && AlarmState.alarms.length ? "Cancel" : "Done"
      onClicked: page.host.view = "rest"
    }
    Action {
      visible: page.clearing && AlarmState.alarms.length > 0
      label: "Clear all"
      primary: true
      onClicked: AlarmState.send(["clear"])
    }
  }
  Item {
    visible: page.picker
    Layout.fillWidth: true
    implicitHeight: 52
    Row {
      spacing: 12
      Repeater {
        model: ["󰄬", "󰅖"]
        Rectangle {
          required property int index
          required property string modelData
          opacity: index || page.canSave ? 1 : 0.4
          width: 52
          height: 52
          radius: 26
          color: index ? "#48484a" : Qt.rgba(1, 159 / 255, 10 / 255, 0.22)
          scale: button.pressed ? 0.92 : 1
          Behavior on scale { MotionAnimation { theme: page.theme; pace: button.pressed ? "press" : "standard" } }
          Accessible.role: Accessible.Button
          Accessible.name: index ? "Cancel" : "Set alarm"
          function act() { if (index) page.host.view = "rest"; else page.save() }
          Accessible.onPressAction: act()
          Text {
            anchors.centerIn: parent
            text: parent.modelData
            color: parent.index ? "white" : page.tint
            font.family: page.theme.fontFamily
            font.pixelSize: 36
          }
          MouseArea {
            id: button
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.act()
          }
        }
      }
    }
    Row {
      id: clock
      anchors.verticalCenter: parent.verticalCenter
      anchors.right: parent.right
      anchors.rightMargin: -4
      Drum { id: hourWheel }
      Label {
        anchors.verticalCenter: parent.verticalCenter
        text: ":"
        font.pixelSize: page.theme.px(42)
        font.weight: Font.Light
        color: page.tint
      }
      Drum { id: minuteWheel; minutes: true }
      Label {
        anchors.verticalCenter: parent.verticalCenter
        width: 44
        height: 52
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        text: page.period
        color: page.tint
        font.pixelSize: page.theme.px(18)
        font.weight: Font.Medium
        font.underline: activeFocus || periodMouse.containsMouse
        activeFocusOnTab: true
        Accessible.role: Accessible.Button
        Accessible.name: text + ", switch AM or PM"
        Accessible.onPressAction: page.togglePeriod()
        Keys.onSpacePressed: page.togglePeriod()
        Keys.onReturnPressed: page.togglePeriod()
        MouseArea {
          id: periodMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: page.togglePeriod()
          onWheel: function(event) {
            if (event.angleDelta.y) page.hour = page.displayHour % 12 + (event.angleDelta.y > 0 ? 12 : 0)
          }
        }
      }
    }
    Label {
      anchors.right: clock.left
      anchors.rightMargin: 6
      anchors.bottom: parent.bottom
      anchors.bottomMargin: 4
      text: ["Alarm", "Daily", "Weekdays", "Custom"][page.mode] + (page.expanded ? " ⌃" : " ⌄")
      font.pixelSize: page.theme.px(18)
      font.weight: Font.Medium
      color: page.tint
      activeFocusOnTab: true
      Accessible.role: Accessible.Button
      Accessible.name: "Repeat and saved alarms"
      function toggle() { page.expanded = !page.expanded }
      Accessible.onPressAction: toggle()
      Keys.onSpacePressed: toggle()
      Keys.onReturnPressed: toggle()
      MouseArea {
        anchors.fill: parent
        anchors.topMargin: -18
        cursorShape: Qt.PointingHandCursor
        onClicked: parent.toggle()
      }
    }
  }
  AlarmControls { visible: AlarmState.ringing; Layout.fillWidth: true }
  ListView {
    id: list
    Layout.fillWidth: true
    Layout.preferredHeight: Math.min(page.picker ? 3 : 6, count) * 46
    visible: (page.expanded || page.route === "alarm-list") && count > 0
    clip: true
    model: AlarmState.alarms
    delegate: RowLayout {
      required property var modelData
      width: list.width
      height: 46
      Label {
        text: Qt.formatDateTime(new Date(modelData.due * 1000), "ddd h:mm AP")
        font.pixelSize: 18
      }
      Label {
        text: modelData.repeat.split(",").join(", ")
        color: page.theme.secondary
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        font.pixelSize: 13
        wrapMode: Text.WordWrap
      }
      Action { label: "Remove"; onClicked: AlarmState.send(["remove", modelData.id]) }
    }
  }
  RowLayout {
    visible: page.expanded
    Layout.fillWidth: true
    Repeater {
      model: ["Once", "Daily", "Weekdays", "Custom"]
      Action {
        required property string modelData
        required property int index
        label: modelData
        Layout.fillWidth: true
        primary: page.mode === index
        onClicked: {
          if (index === 3 && page.mode !== 3)
            page.selected = [0, 127, 31][page.mode]
          page.mode = index
        }
      }
    }
  }
  RowLayout {
    visible: page.expanded && page.mode === 3
    Layout.fillWidth: true
    Repeater {
      model: page.days
      Action {
        required property string modelData
        required property int index
        label: modelData
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        primary: !!(page.selected & (1 << index))
        Accessible.role: Accessible.CheckBox
        Accessible.checked: primary
        onClicked: page.selected ^= 1 << index
      }
    }
  }
  Label {
    Layout.fillWidth: true
    wrapMode: Text.Wrap
    font.pixelSize: 13
    color: page.theme.secondary
    visible: text.length > 0
    text: AlarmState.error || (AlarmState.alarms.length && !AlarmState.data.wake
      ? "Wake unavailable. Keep the computer awake." : "")
  }
}
