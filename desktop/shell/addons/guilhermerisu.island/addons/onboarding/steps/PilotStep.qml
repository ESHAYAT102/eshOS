import QtQuick

Step {
  id: step
  Text {
    anchors.horizontalCenter: parent.horizontalCenter
    text: "“Open my Downloads folder and sort by size.”"
    color: step.theme ? step.theme.accent : "white"
    font.family: step.theme ? step.theme.textFontFamily : ""
    font.pixelSize: step.theme ? step.theme.size.title3 : 15
    font.weight: Font.Medium
  }
  Column {
    anchors.horizontalCenter: parent.horizontalCenter
    spacing: 4
    Repeater {
      model: [
        { label: "Open Pilot", keys: ["Super", "."] },
        { label: "Stop Pilot", keys: ["Super", "Shift", "."] }
      ]
      delegate: Rectangle {
        id: row
        required property var modelData
        width: 420; height: 40; radius: 12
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
              width: Math.max(26, key.implicitWidth + 16); height: 24; radius: 6
              color: step.theme ? step.theme.fill("stronger") : "transparent"
              Text {
                id: key
                anchors.centerIn: parent
                text: parent.modelData
                color: step.theme ? step.theme.text : "white"
                font.family: step.theme ? step.theme.textFontFamily : ""
                font.weight: Font.DemiBold
              }
            }
          }
        }
        Text {
          anchors.right: parent.right
          anchors.rightMargin: 12
          anchors.verticalCenter: parent.verticalCenter
          text: row.modelData.label
          color: step.theme ? step.theme.muted : "white"
          font.family: step.theme ? step.theme.textFontFamily : ""
        }
      }
    }
  }
}
