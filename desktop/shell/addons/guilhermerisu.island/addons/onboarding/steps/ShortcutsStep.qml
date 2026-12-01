import QtQuick

// The keys worth knowing, each ticked when it is pressed.
Step {
  id: step
  readonly property var shortcuts: [
    { id: "menu", keys: ["Super", "Space"], label: "The menu, on the notch" },
    { id: "apps", keys: ["Alt", "Space"], label: "Search apps and more" },
    { id: "terminal", keys: ["Super", "Enter"], label: "A terminal" },
    { id: "screenshot", keys: ["Super", "Print"], label: "A screenshot (Esc to close)" }
  ]
  readonly property bool done: !!setup && setup.isDone("shortcuts")
  ready: done
  // Enter does nothing here until all are tried: Super+Enter opens a terminal.

  Column {
    anchors.horizontalCenter: parent.horizontalCenter
    width: 420
    spacing: 4
    Repeater {
      model: step.shortcuts
      delegate: Rectangle {
        id: row
        required property var modelData
        readonly property bool pressed: !!step.setup && (step.done || !!step.setup.pressed[modelData.id])
        width: parent.width
        height: 40
        radius: 12
        color: step.theme ? step.theme.fill("quiet") : "transparent"
        Row {
          anchors.left: parent.left
          anchors.leftMargin: 12
          anchors.verticalCenter: parent.verticalCenter
          spacing: 6
          Repeater {
            model: row.modelData.keys
            delegate: Rectangle {
              required property string modelData
              width: cap.implicitWidth + 16
              height: 24
              radius: 7
              color: step.theme ? step.theme.fill("strong") : "transparent"
              Text {
                id: cap
                anchors.centerIn: parent
                text: parent.modelData
                color: step.theme ? step.theme.text : "white"
                font.family: step.theme ? step.theme.textFontFamily : "sans"
                font.pixelSize: step.theme ? step.theme.size.callout : 12
                font.weight: Font.DemiBold
              }
            }
          }
        }
        Text {
          anchors.right: tick.left
          anchors.rightMargin: 10
          anchors.verticalCenter: parent.verticalCenter
          text: row.modelData.label
          color: step.theme ? step.theme.muted : "gray"
          font.family: step.theme ? step.theme.textFontFamily : "sans"
          font.pixelSize: step.theme ? step.theme.size.callout : 12
        }
        Text {
          id: tick
          anchors.right: parent.right
          anchors.rightMargin: 14
          anchors.verticalCenter: parent.verticalCenter
          text: row.pressed ? "󰗠" : "󰔰"
          color: !step.theme ? "gray" : row.pressed ? step.theme.system.green : step.theme.fill("stronger")
          font.family: step.theme ? step.theme.fontFamily : "monospace"
          font.pixelSize: step.theme ? step.theme.size.title3 : 15
        }
      }
    }
  }
}
