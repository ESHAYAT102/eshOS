import QtQuick
import QtQuick.Layouts
import qs.Commons

ColumnLayout {
  spacing: 8
  Text {
    Layout.alignment: Qt.AlignHCenter
    text: "Alarm   " + Qt.formatTime(new Date(AlarmState.data.ringing * 1000), "h:mm AP")
    color: "#ffab38"
    font.pixelSize: 19
    font.weight: Font.DemiBold
  }
  RowLayout {
    spacing: 8
    Repeater {
      model: ["Snooze · 9 min", "Dismiss"]
      Rectangle {
        required property int index
        required property string modelData
        Layout.fillWidth: true
        Layout.preferredWidth: 1
        Layout.preferredHeight: 38
        radius: 19
        color: index === 0 ? "#ffab38" : "#38383a"
        opacity: hit.pressed ? 0.7 : 1
        Accessible.role: Accessible.Button
        Accessible.name: modelData
        function act() { AlarmState.send([index === 0 ? "snooze" : "dismiss"]) }
        Accessible.onPressAction: act()
        Text {
          anchors.centerIn: parent
          text: parent.modelData
          color: parent.index === 0 ? "#111111" : "white"
          font.pixelSize: 14
          font.weight: Font.Medium
        }
        MouseArea { id: hit; anchors.fill: parent; onClicked: parent.act() }
      }
    }
  }
}
