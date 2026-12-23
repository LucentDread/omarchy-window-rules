import QtQuick
import qs.Commons
import qs.Ui

// Bar button: left click picks a window to make permanent, right click opens
// the list of rules.
BarWidget {
  id: root
  moduleName: "lucentdread.window-rules"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function openEditor(payload) {
    var json = JSON.stringify(payload)
    if (bar && bar.shell && typeof bar.shell.toggle === "function" && bar.shell.toggle(moduleName, json)) return
    if (bar) bar.run("omarchy-shell shell toggle " + moduleName + " '" + json + "'")
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󱂬"
    tooltipText: strings.t("bar.tooltip")
    onPressed: function(mouseButton) { root.openEditor({ pick: mouseButton !== Qt.RightButton }) }
  }
}
