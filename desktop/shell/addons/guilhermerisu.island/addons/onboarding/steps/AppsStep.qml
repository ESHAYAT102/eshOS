import QtQuick

// The apps to install now that there is a network, the recommended ones ticked.
// Press A to tick them all. Once "Install" starts, setup moves on and the
// installation carries on behind it.
Step {
  id: step
  readonly property var groups: setup && setup.info.apps ? setup.info.apps.groups || [] : []
  readonly property string state_: setup ? setup.appsState : ""
  readonly property bool running: state_ === "running"
  // id -> true for what is ticked; null until the list has arrived.
  property var picked: null
  // Asking for the password, once something is chosen.
  property bool asking: false

  readonly property var all: {
    var found = []
    groups.forEach(function(group) { group.apps.forEach(function(app) { found.push(app) }) })
    return found
  }
  readonly property var chosen: all.filter(function(app) { return !app.installed && picked && picked[app.id] })
    .map(function(app) { return app.id })
  readonly property bool needsPassword: asking && !!setup && !setup.password

  ownsPicture: true
  primary: running || chosen.length === 0 ? "Continue"
    : "Install " + chosen.length + (chosen.length === 1 ? " app" : " apps")
  ready: running || chosen.length === 0
    || (!!setup && !setup.verifying && (!needsPassword || password.text !== ""))

  // What was chosen before, or the recommended apps the first time.
  function begin() {
    if (picked !== null || !all.length) return
    var before = setup.info.apps.selected, next = {}
    all.forEach(function(app) {
      if (before ? before.indexOf(app.id) !== -1 : !!app.recommended) next[app.id] = true
    })
    picked = next
  }
  onAllChanged: begin()
  Component.onCompleted: Qt.callLater(begin)

  function toggle(id) {
    if (running || !picked) return
    var next = Object.assign({}, picked)
    next[id] = !next[id]
    picked = next
  }
  function pickAll(on) {
    if (running) return
    var next = {}
    if (on) all.forEach(function(app) { next[app.id] = true })
    picked = next
    asking = false
    view_.takeFocus()
  }

  function activate() {
    if (running || !chosen.length) { setup.forward(); return }
    if (!setup.password && !asking) { asking = true; password.take(); return }
    var ids = chosen
    setup.withPassword(password.text, function() { setup.installApps(ids); setup.forward() })
  }
  function takeFocus() { if (!needsPassword) return false; password.take(); return true }
  function key(event) {
    if (event.key !== Qt.Key_A || running) return false
    pickAll(true)
    return true
  }

  Note {
    theme: step.theme
    visible: step.all.length === 0
    text: "Looking up the apps…"
  }

  Row {
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: 40
    visible: step.all.length > 0
    Repeater {
      model: 2
      delegate: Column {
        id: side
        required property int index
        width: 230
        spacing: 10
        Repeater {
          model: step.groups.filter(function(group) { return (group.column || 0) === side.index })
          delegate: Column {
            id: section
            required property var modelData
            width: side.width
            spacing: 1
            Text {
              text: section.modelData.title
              color: step.theme ? step.theme.muted : "gray"
              font.family: step.theme ? step.theme.textFontFamily : "sans"
              font.pixelSize: step.theme ? step.theme.size.callout : 12
              font.weight: Font.DemiBold
              bottomPadding: 3
            }
            Repeater {
              model: section.modelData.apps
              delegate: Rectangle {
                id: row
                required property var modelData
                readonly property bool installed: !!modelData.installed
                readonly property bool ticked: installed || !!(step.picked && step.picked[modelData.id])
                readonly property string progress: step.setup ? step.setup.appsStatus[modelData.id] || "" : ""
                width: section.width
                height: 23
                radius: 7
                color: !step.theme ? "transparent" : mouse.containsMouse && !installed && !step.running
                  ? step.theme.fill("quiet") : "transparent"
                Rectangle {
                  id: box
                  anchors.left: parent.left
                  anchors.leftMargin: 4
                  anchors.verticalCenter: parent.verticalCenter
                  width: 15; height: 15; radius: 7.5
                  color: !step.theme || !row.ticked ? "transparent" : row.installed ? step.theme.fill("stronger") : step.theme.accent
                  border.width: row.ticked ? 0 : 1.5
                  border.color: step.theme ? step.theme.fill("stronger") : "gray"
                  Text {
                    anchors.centerIn: parent
                    visible: row.ticked
                    text: "󰄬"
                    color: step.theme && !row.installed ? step.theme.accentText : "#ffffff"
                    font.family: step.theme ? step.theme.fontFamily : "sans"
                    font.pixelSize: 11
                  }
                }
                Text {
                  anchors.left: box.right
                  anchors.leftMargin: 9
                  anchors.verticalCenter: parent.verticalCenter
                  text: row.modelData.name
                  color: step.theme ? step.theme.text : "white"
                  opacity: row.installed ? 0.6 : 1
                  font.family: step.theme ? step.theme.textFontFamily : "sans"
                  font.pixelSize: step.theme ? step.theme.size.body : 13
                }
                Text {
                  anchors.right: parent.right
                  anchors.rightMargin: 6
                  anchors.verticalCenter: parent.verticalCenter
                  text: row.progress === "installing" ? "Installing…" : row.progress === "failed" ? "Failed"
                    : row.installed || row.progress === "done" ? "Installed" : ""
                  color: !step.theme ? "gray" : row.progress === "failed" ? step.theme.system.red : step.theme.muted
                  font.family: step.theme ? step.theme.textFontFamily : "sans"
                  font.pixelSize: step.theme ? step.theme.size.subheadline : 11
                }
                MouseArea {
                  id: mouse
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: !row.installed && !step.running
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: step.toggle(row.modelData.id)
                }
              }
            }
          }
        }
      }
    }
  }

  Item {
    anchors.horizontalCenter: parent.horizontalCenter
    width: 500
    height: 18
    visible: step.all.length > 0 && !step.running
    Text {
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      text: step.chosen.length + " selected"
      color: step.theme ? step.theme.muted : "gray"
      font.family: step.theme ? step.theme.textFontFamily : "sans"
      font.pixelSize: step.theme ? step.theme.size.callout : 12
    }
    Row {
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: 14
      Repeater {
        model: [{ label: "Select all (A)", on: true }, { label: "Clear", on: false }]
        delegate: Text {
          required property var modelData
          text: modelData.label
          color: step.theme ? step.theme.accent : "white"
          font.family: step.theme ? step.theme.textFontFamily : "sans"
          font.pixelSize: step.theme ? step.theme.size.callout : 12
          font.weight: Font.DemiBold
          MouseArea {
            anchors.fill: parent
            anchors.margins: -6
            cursorShape: Qt.PointingHandCursor
            onClicked: step.pickAll(parent.modelData.on)
          }
        }
      }
    }
  }

  Field {
    id: password
    view_: step.view_
    visible: step.needsPassword
    secret: true
    placeholder: "Your login password"
    onSubmitted: step.activate()
  }

  Note {
    theme: step.theme
    bad: !!step.setup && (step.setup.passwordError !== "" || step.state_ === "error")
    text: !step.setup ? "" : step.setup.passwordError ? step.setup.passwordError
      : step.state_ === "error" ? step.setup.appsMessage
      : step.running ? "Installing. It carries on while you do the next steps." : ""
  }
}
