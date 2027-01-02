import QtQuick
import qs.Commons
import ".."
import "../../views/control-center"

Addon {
  id: alarms
  views: [
    { name: "alarms", width: 440, padding: 20, component: page },
    { name: "alarm-list", width: 440, padding: 20, component: listPage },
    { name: "alarm-clear", width: 440, padding: 20, component: clearPage }
  ]
  tiles: [{ key: "alarms", title: "Alarms", component: tile }]
  ongoing: AlarmState.ringing
  pillAsks: true
  pillWidth: 340
  pillHeight: 102
  function pillClicked() {}
  pill: Component {
    Item {
      visible: alarms.pillShown
      AlarmControls { anchors.fill: parent; anchors.margins: 14 }
    }
  }
  Component {
    id: tile
    CcTile {
      center: parent.center
      anchors.fill: parent
      title: "Alarms"
      icon: "󰀠"
      checked: AlarmState.ringing || AlarmState.alarms.length > 0
      subtitle: AlarmState.ringing ? "Ringing" : checked
        ? Qt.formatDateTime(new Date(AlarmState.alarms[0].due * 1000), "ddd h:mm AP") : "Off"
      onClicked: alarms.host.view = "alarms"
    }
  }
  Component { id: page; AlarmView { host: alarms.host } }
  Component { id: listPage; AlarmView { host: alarms.host; route: "alarm-list" } }
  Component { id: clearPage; AlarmView { host: alarms.host; route: "alarm-clear" } }
}
