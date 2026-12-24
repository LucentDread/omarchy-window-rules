import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "RuleStore.js" as RuleStore

// Window rules editor. Opened from the bar widget, or with
// `omarchy-shell shell toggle lucentdread.window-rules '{"pick":true}'`.
// With "pick" the user clicks a window first and the editor opens on it, with
// "active" it opens on the focused window; without, on the list of rules.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string pluginId: "lucentdread.window-rules"
  property string script: decodeURIComponent(String(Qt.resolvedUrl("window-rules.sh")).replace(/^file:\/\//, ""))

  property bool opened: false
  property bool picking: false
  property bool loaded: false
  property var targetScreen: null
  // Where a cancelled pick goes back to.
  property bool returnToEditor: false

  property var files: []
  property var clients: []
  property var monitors: []
  property var rows: []
  property var gaps: null
  property var border: null
  property int hoveredAxis: -1

  // What the form is editing: a window, a rule, or both when a picked window
  // already has its rule. ruleIndex -1 adds a rule to filePath.
  property bool editing: false
  property var client: null
  property string filePath: ""
  property int ruleIndex: -1
  property var info: null
  property string alsoBy: ""

  // The form's switches; the values are in the fields themselves.
  property bool classOn: false
  property bool titleOn: false
  property bool workspaceOn: false
  property bool modeOn: false
  property bool sizeOn: false
  property bool moveOn: false
  property string mode: "float"

  property string status: ""
  property bool statusIsError: false
  property bool confirmDelete: false
  // Set while saving: what to select and say once the files are read again.
  property var pending: null

  // Themes make this translucent, counting on a blur that is only set up for
  // Omarchy's own menu; the card draws it opaque to stay readable.
  readonly property color background: Commons.Color.menu.background
  readonly property color foreground: Commons.Color.menu.text
  readonly property color accent: Commons.Color.accent
  readonly property string fontFamily: Style.font.menuFamily

  readonly property var draft: ({
    "class": classOn ? classField.text : null,
    title: titleOn ? titleField.text : null,
    workspace: workspaceOn ? workspaceField.text : null,
    mode: modeOn ? mode : null,
    size: sizeOn ? [widthField.text, heightField.text] : null,
    move: moveOn ? [xField.text, yField.text] : null
  })
  readonly property string problem: editing ? RuleStore.problem(draft, info) : ""
  readonly property var result: editing && problem === "" ? RuleStore.applyDraft(fileText(filePath), ruleIndex, draft) : null
  readonly property bool dirty: !!result && result.text !== fileText(filePath)
  readonly property bool busy: saveProc.running || pending !== null

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // ------------------------------------------------------------ open / close

  function open(payloadJson) {
    var payload = {}
    try { payload = JSON.parse(payloadJson || "{}") || {} } catch (e) { payload = {} }
    targetScreen = focusedScreen()
    editing = false
    loaded = false
    say("", false)
    opened = true
    pending = payload.active === true ? { active: true } : null
    if (payload.pick === true) startPick(false)
    else refresh()
  }

  function close() {
    opened = false
    picking = false
    pickProc.running = false
  }

  function dismiss() {
    if (shell && typeof shell.hide === "function" && shell.hide((manifest && manifest.id) || pluginId)) return
    close()
  }

  function focusedScreen() {
    var monitor = Hyprland.focusedMonitor
    var name = monitor ? String(monitor.name || "") : ""
    for (var i = 0; i < Quickshell.screens.length; i++)
      if (Quickshell.screens[i].name === name) return Quickshell.screens[i]
    return Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
  }

  function say(text, isError) {
    status = text
    statusIsError = isError
    confirmDelete = false
  }

  // ----------------------------------------------------------------- loading

  function startPick(fromEditor) {
    returnToEditor = fromEditor
    picking = true
    var c = accent
    function hex(v) { return ("0" + Math.round(v * 255).toString(16)).slice(-2) }
    pickProc.command = ["bash", script, "pick", "#" + hex(c.r) + hex(c.g) + hex(c.b)]
    pickProc.running = true
  }

  function finishPick(address) {
    if (!picking) return
    if (address === "") {
      picking = false
      if (!returnToEditor) dismiss()
      return
    }
    pending = { address: address }
    refresh()
  }

  function refresh() {
    listProc.running = true
  }

  function finishList(text) {
    var data = null
    try { data = JSON.parse(text) } catch (e) { data = null }
    var next = pending
    pending = null
    picking = false
    if (!data || !Array.isArray(data.files) || data.files.length === 0) {
      say(strings.t("error.load"), true)
      return
    }
    editing = false // The old rule number may be gone from the new text.
    files = data.files
    clients = data.clients
    monitors = data.monitors
    gaps = data.gaps
    border = data.border
    loaded = true
    rebuildRows()

    if (next && (next.address || next.active)) {
      for (var i = 0; i < clients.length; i++)
        if (next.active ? clients[i].focusHistoryID === 0 : clients[i].address === next.address) editClient(clients[i], true)
      targetScreen = focusedScreen()
    } else if (next) {
      if (next.index >= 0) editRule(next.path, next.index)
      say(next.status, next.isError === true)
    }
  }

  function fileOf(path) {
    for (var i = 0; i < files.length; i++) if (files[i].path === path) return files[i]
    return null
  }

  function fileText(path) {
    var file = fileOf(path)
    return file ? file.text : ""
  }

  // New rules go where Omarchy keeps them, or in the main file without it.
  function defaultPath() {
    for (var i = 0; i < files.length; i++) if (files[i].name === "windows.lua") return files[i].path
    return files[0].path
  }

  function rebuildRows() {
    var out = [{ kind: "section", title: "section.rules" }]
    for (var f = 0; f < files.length; f++) {
      var rules = RuleStore.parseRules(files[f].text)
      var names = RuleStore.constants(files[f].text)
      for (var r = 0; r < rules.length; r++) {
        out.push({ kind: "rule", path: files[f].path, fileName: files[f].name, line: rules[r].line,
          index: r, removable: rules[r].removable, info: RuleStore.describe(files[f].text, rules[r], names), app: "" })
        // Named after the open window it is for, so both read the same.
        var row = out[out.length - 1]
        for (var w = 0; w < clients.length && !row.app; w++)
          if (RuleStore.isFor(row.info, clients[w], clients)) row.app = RuleStore.className(clients[w])
      }
    }
    var ruleRows = out.slice(1)
    if (ruleRows.length === 0) out.push({ kind: "none" })
    out.push({ kind: "section", title: "section.windows" })
    var sorted = clients.slice().sort(function(a, b) { return a.focusHistoryID - b.focusHistoryID })
    for (var c = 0; c < sorted.length; c++) out.push({ kind: "window", client: sorted[c], rule: ownRule(ruleRows, sorted[c]) })
    rows = out
  }

  // The rule that is about this window, the last one as Hyprland has it win.
  function ownRule(ruleRows, target) {
    for (var i = ruleRows.length - 1; i >= 0; i--)
      if (ruleRows[i].kind === "rule" && RuleStore.isFor(ruleRows[i].info, target, clients)) return ruleRows[i]
    return null
  }

  function ruleRow(path, index) {
    for (var i = 0; i < rows.length; i++)
      if (rows[i].kind === "rule" && rows[i].path === path && rows[i].index === index) return rows[i]
    return null
  }

  // ----------------------------------------------------------------- editing

  // The window's settings are filled in, and its rule's switches are on. When
  // the application has a rule already, that is the one to change.
  function editClient(target, reuse) {
    var own = ownRule(rows, target)
    var others = []
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].kind !== "rule") continue
      if (RuleStore.affects(rows[i].info, target)) others.push(rows[i])
    }
    if (!reuse) own = null
    editing = false
    alsoBy = others.filter(function(r) { return r !== own }).map(function(r) { return r.fileName + ":" + r.line }).join(", ")
    client = target
    filePath = own ? own.path : defaultPath()
    ruleIndex = own ? own.index : -1
    info = own ? own.info : null
    fill(own ? own.info : null, RuleStore.windowDraft(target, monitors), true)
  }

  function editRule(path, index) {
    var row = ruleRow(path, index)
    editing = false
    if (!row) return
    var values = null
    for (var i = 0; i < clients.length && !values; i++)
      if (RuleStore.affects(row.info, clients[i])) values = RuleStore.windowDraft(clients[i], monitors)
    client = null
    alsoBy = ""
    filePath = path
    ruleIndex = index
    info = row.info
    fill(row.info, values, false)
  }

  // Values come from the window when it was picked, else from the rule, with
  // an open window's as suggestions for what the rule leaves out.
  function fill(rule, values, picked) {
    function value(key, fallback) {
      if (rule && rule[key].on && !rule[key].locked && (!picked || key === "class" || key === "title")) return rule[key].value
      return values ? values[key] : fallback
    }
    function on(key) { return !!rule && rule[key].on && !rule[key].locked }
    var size = value("size", ["", ""])
    var move = value("move", ["", ""])
    classField.text = value("class", "")
    titleField.text = value("title", "")
    workspaceField.text = value("workspace", "")
    widthField.text = size[0]
    heightField.text = size[1]
    xField.text = move[0]
    yField.text = move[1]
    mode = value("mode", "float")
    classOn = rule ? on("class") : classField.text !== ""
    titleOn = rule ? on("title") : classField.text === ""
    workspaceOn = on("workspace")
    modeOn = on("mode")
    sizeOn = on("size")
    moveOn = on("move")
    editing = true
    say("", false)
    var fields = [classField, titleField, workspaceField, widthField, heightField, xField, yField]
    for (var i = 0; i < fields.length; i++) fields[i].cursorPosition = 0
    keys.forceActiveFocus()
  }

  // Size and position do nothing on a tiled window.
  function placementTurnedOn() {
    if (info && info.mode.locked) return
    modeOn = true
    mode = "float"
  }

  // The picked window's monitor, else the one the editor is on.
  readonly property var spots: {
    var monitor = null
    for (var i = 0; i < monitors.length; i++)
      if (client ? monitors[i].id === client.monitor : targetScreen && monitors[i].name === targetScreen.name) monitor = monitors[i]
    return RuleStore.placements(monitor, gaps, border)
  }

  function placeAt(column, row) {
    setMove(RuleStore.place([xField.text, yField.text], column, row, spots))
  }

  // Centers across (axis 0) or down (axis 1), leaving the other coordinate.
  function centerAxis(axis) {
    setMove(RuleStore.center([xField.text, yField.text], axis, spots))
  }

  function setMove(move) {
    xField.text = move[0]
    yField.text = move[1]
    xField.cursorPosition = 0
    yField.cursorPosition = 0
    moveOn = true
    placementTurnedOn()
  }

  function save() {
    if (!dirty || busy) return
    var name = fileOf(filePath).name
    write(result.text, { path: filePath, index: result.index, status: strings.t("status.saved").arg(name) })
  }

  function removeRule() {
    if (busy) return
    if (!confirmDelete) { confirmDelete = true; return }
    var text = RuleStore.removeRule(fileText(filePath), ruleIndex)
    if (text !== null) write(text, { path: filePath, index: -1, status: strings.t("status.deleted").arg(fileOf(filePath).name) })
  }

  function write(text, after) {
    say("", false)
    saveProc.after = after
    saveProc.command = ["bash", script, "save", filePath, fileText(filePath), text]
    saveProc.running = true
  }

  function finishSave(code, message) {
    if (code === 0) {
      pending = saveProc.after
      refresh()
    } else if (code === 3) {
      pending = { index: -1, status: strings.t("error.changed"), isError: true }
      refresh()
    } else {
      say(strings.t(code === 4 ? "error.rejected" : "error.save").arg(message.replace(/\s+/g, " ").trim()), true)
    }
  }

  function copy() {
    if (!result) return
    Quickshell.execDetached(["wl-copy", "--", result.rule])
    say(strings.t("status.copied"), false)
  }

  function openFile() {
    Quickshell.execDetached(["omarchy-launch-editor", filePath])
    dismiss()
  }

  // ------------------------------------------------------------------- texts

  function ruleTitle(info, app) {
    var parts = []
    if (app) parts.push(app)
    else if (info["class"].on) parts.push(info["class"].locked ? info["class"].raw : RuleStore.plainPattern(info["class"].value))
    if (info.title.on) parts.push("“" + (info.title.locked ? info.title.raw : RuleStore.plainPattern(info.title.value)) + "”")
    if (parts.length === 0) parts.push(info.name || info.otherMatches.join(", ") || "?")
    return parts.join(" ")
  }

  function ruleSummary(info) {
    var parts = []
    if (info.workspace.on) parts.push(strings.t("list.workspace").arg(info.workspace.locked ? (info.workspace.resolved || info.workspace.raw) : info.workspace.value))
    if (info.mode.on) parts.push(info.mode.locked ? info.mode.raw : strings.t("list." + info.mode.value))
    if (info.size.on) parts.push(info.size.locked ? strings.t("field.size").toLowerCase() : info.size.value.join("×"))
    if (info.move.on) parts.push(info.move.locked ? strings.t("field.move").toLowerCase() : info.move.value.join(", "))
    return parts.concat(info.others).join(" · ")
  }

  function windowSummary(c) {
    return strings.t("list.workspace").arg(c.workspace.name) + " · " + c.title
  }

  function tint(alpha) { return Qt.rgba(foreground.r, foreground.g, foreground.b, alpha) }

  // --------------------------------------------------------------- processes

  Process {
    id: pickProc
    stdout: StdioCollector { id: pickOut; waitForEnd: true }
    onExited: root.finishPick(pickOut.text.trim())
  }

  Process {
    id: listProc
    command: ["bash", root.script, "list"]
    stdout: StdioCollector { id: listOut; waitForEnd: true }
    onExited: root.finishList(listOut.text)
  }

  Process {
    id: saveProc
    property var after: null
    stderr: StdioCollector { id: saveErr; waitForEnd: true }
    onExited: function(code) { root.finishSave(code, saveErr.text) }
  }

  // -------------------------------------------------------------- components

  component Label: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component Input: TextField {
    foreground: root.foreground
    font.family: root.fontFamily
    selectByMouse: true
    onAccepted: root.save()
    Keys.onEscapePressed: root.dismiss()
  }

  // A switch, its label and the controls for its value. A locked setting shows
  // the code it comes from instead.
  component Setting: Item {
    id: setting
    property string label: ""
    property bool checked: false
    property var locked: null
    default property alias controls: holder.data
    signal toggled()

    readonly property bool isLocked: !!locked && locked.locked
    width: parent.width
    height: Style.space(34)

    ToggleSwitch {
      id: toggle
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      cursorRing: false
      visible: !setting.isLocked
      foreground: root.foreground
      checked: setting.checked
      onToggled: setting.toggled()
    }
    Label {
      anchors.horizontalCenter: toggle.horizontalCenter
      anchors.verticalCenter: parent.verticalCenter
      visible: setting.isLocked
      text: "󰌾"
      opacity: 0.6
      font.pixelSize: Style.font.icon
    }
    Label {
      id: caption
      anchors.left: toggle.right
      anchors.leftMargin: Style.spacing.xl
      anchors.verticalCenter: parent.verticalCenter
      width: Style.space(130)
      text: setting.label
      opacity: setting.checked || setting.isLocked ? 1 : 0.6

      MouseArea {
        anchors.fill: parent
        enabled: !setting.isLocked
        cursorShape: Qt.PointingHandCursor
        onClicked: setting.toggled()
      }
    }
    Item {
      id: holder
      anchors.left: caption.right
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      height: parent.height
      visible: !setting.isLocked
      opacity: setting.checked ? 1 : 0.45
    }
    Label {
      anchors.left: caption.right
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      visible: setting.isLocked
      opacity: 0.6
      text: strings.t("locked") + (setting.locked && setting.locked.raw ? " (" + setting.locked.raw.replace(/\s+/g, " ")
        + (setting.locked.resolved ? " = " + setting.locked.resolved : "") + ")" : "")
    }
  }

  component Pair: Row {
    id: pair
    property alias first: firstHolder.data
    property alias second: secondHolder.data
    property string separator: "×"
    anchors.fill: parent
    spacing: Style.spacing.md
    readonly property real cell: (width - divider.width - spacing * 2) / 2
    Item { id: firstHolder; width: pair.cell; height: pair.height }
    Label { id: divider; anchors.verticalCenter: parent.verticalCenter; text: pair.separator; opacity: 0.6 }
    Item { id: secondHolder; width: pair.cell; height: pair.height }
  }

  // Centers one coordinate, under its field.
  component CenterButton: Button {
    property int axis: 0
    width: parent.width
    text: strings.t(axis === 0 ? "center.x" : "center.y")
    foreground: root.foreground
    fontFamily: root.fontFamily
    fontSize: Style.font.bodySmall
    horizontalPadding: Style.space(4)
    verticalPadding: Style.space(3)
    bordered: true
    selected: root.moveOn && (axis === 0 ? xField : yField).text.trim() === root.spots[axis][1]
    onClicked: root.centerAxis(axis)
    onHovered: function(isHovered) {
      if (isHovered) root.hoveredAxis = axis
      else if (root.hoveredAxis === axis) root.hoveredAxis = -1
    }
  }

  // The screen in small, with nine spots to put the window at.
  component SpotGrid: Rectangle {
    id: grid
    readonly property var names: ["topLeft", "top", "topRight", "left", "center", "right", "bottomLeft", "bottom", "bottomRight"]
    readonly property var spot: root.moveOn ? RuleStore.spotOf([xField.text, yField.text], root.spots) : null
    property int hoveredIndex: -1
    LayoutMirroring.enabled: false // Left is left on the screen, in any language.
    LayoutMirroring.childrenInherit: true
    width: Style.space(132)
    radius: Style.cornerRadius
    color: root.tint(0.06)
    border.width: 1
    border.color: root.tint(0.2)

    Grid {
      anchors.fill: parent
      anchors.margins: Style.space(3)
      columns: 3
      Repeater {
        model: 9
        Item {
          id: cell
          required property int index
          readonly property int column: index % 3
          readonly property int row: Math.floor(index / 3)
          readonly property bool chosen: !!grid.spot && grid.spot[0] === column && grid.spot[1] === row
          width: parent.width / 3
          height: parent.height / 3
          Rectangle {
            anchors.fill: parent
            anchors.margins: Style.space(2)
            radius: Math.min(Style.cornerRadius, Style.space(3))
            color: cell.chosen ? root.accent : root.tint(area.containsMouse ? 0.35 : 0.12)
          }
          MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onContainsMouseChanged: {
              if (containsMouse) grid.hoveredIndex = cell.index
              else if (grid.hoveredIndex === cell.index) grid.hoveredIndex = -1
            }
            onClicked: root.placeAt(cell.column, cell.row)
          }
        }
      }
    }
  }

  // ------------------------------------------------------------------ window

  PanelWindow {
    id: panel
    visible: root.opened && !root.picking && !!root.targetScreen
    screen: root.targetScreen
    anchors { top: true; bottom: true; left: true; right: true }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    WlrLayershell.namespace: "lucentdread-window-rules"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    Rectangle { anchors.fill: parent; color: Commons.Color.menu.scrim }
    MouseArea { anchors.fill: parent; onClicked: root.dismiss() }

    BorderSurface {
      id: card
      width: Math.min(Style.space(920), panel.width - Style.gapsOut * 2)
      height: Math.min(Style.space(600), panel.height - Style.gapsOut * 2)
      anchors.centerIn: parent
      radius: Style.cornerRadius
      color: Qt.rgba(root.background.r, root.background.g, root.background.b, 1)
      borderSpec: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2)))
      padding: Style.spacing.panelPadding

      MouseArea { anchors.fill: parent; onClicked: keys.forceActiveFocus() }

      FocusScope {
        id: keys
        focus: true
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        Keys.onEscapePressed: root.dismiss()

        // --------------------------------------------------- rules / windows
        Item {
          id: side
          width: Math.round(parent.width * 0.36)
          height: parent.height

          Label {
            id: title
            anchors.left: parent.left
            anchors.right: pickButton.left
            anchors.verticalCenter: pickButton.verticalCenter
            text: strings.t("title")
            font.pixelSize: Style.font.heading
            font.bold: true
          }
          Button {
            id: pickButton
            anchors.right: parent.right
            iconText: "󰆣"
            tooltipText: strings.t("pick")
            foreground: root.foreground
            fontFamily: root.fontFamily
            bordered: true
            enabled: !root.busy
            onClicked: root.startPick(true)
          }

          ListView {
            id: list
            anchors.top: pickButton.bottom
            anchors.topMargin: Style.spacing.md
            anchors.bottom: parent.bottom
            width: parent.width
            clip: true
            model: root.rows
            boundsBehavior: Flickable.StopAtBounds

            delegate: Item {
              id: row
              required property var modelData
              readonly property bool isRow: modelData.kind === "rule" || modelData.kind === "window"
              readonly property bool current: root.editing && (modelData.kind === "rule"
                ? root.ruleIndex === modelData.index && root.filePath === modelData.path
                : modelData.kind === "window" && root.ruleIndex < 0 && !!root.client && root.client.address === modelData.client.address)
              width: list.width
              height: isRow ? Style.space(46) : Style.space(30)

              Label {
                visible: !row.isRow
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Style.spacing.sm
                width: parent.width
                text: row.modelData.kind === "section" ? strings.t(row.modelData.title) : row.isRow ? "" : strings.t("list.empty")
                font.pixelSize: Style.font.bodySmall
                opacity: 0.6
              }

              Rectangle {
                visible: row.isRow
                anchors.fill: parent
                radius: Style.cornerRadius
                color: row.current ? Commons.Color.menu.selectedBackground : rowMouse.containsMouse ? root.tint(0.08) : "transparent"

                Column {
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.margins: Style.spacing.lg
                  spacing: Style.space(2)
                  Label {
                    width: parent.width - (ruleMark.visible ? ruleMark.width + Style.spacing.lg : 0)
                    text: row.modelData.kind === "rule" ? root.ruleTitle(row.modelData.info, row.modelData.app)
                      : row.modelData.kind === "window" ? (row.modelData.client.initialClass || row.modelData.client.title) : ""
                    color: row.current ? Commons.Color.menu.selectedText : root.foreground
                  }
                  Label {
                    width: parent.width
                    text: row.modelData.kind === "rule" ? root.ruleSummary(row.modelData.info)
                      : row.modelData.kind === "window" ? root.windowSummary(row.modelData.client) : ""
                    color: row.current ? Commons.Color.menu.selectedText : root.foreground
                    font.pixelSize: Style.font.bodySmall
                    opacity: 0.6
                  }
                }
                Label {
                  id: ruleMark
                  visible: row.modelData.kind === "window" && !!row.modelData.rule
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.spacing.lg
                  text: strings.t("list.hasRule")
                  color: root.accent
                  font.pixelSize: Style.font.bodySmall
                }
                MouseArea {
                  id: rowMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  enabled: row.isRow && !root.busy
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (row.modelData.kind === "rule") root.editRule(row.modelData.path, row.modelData.index)
                    else root.editClient(row.modelData.client, true)
                  }
                }
              }
            }
          }
        }

        Rectangle {
          id: divider
          anchors.left: side.right
          anchors.leftMargin: Style.spacing.panelPadding
          width: 1
          height: parent.height
          color: root.tint(0.15)
        }

        // -------------------------------------------------------------- form
        Item {
          id: main
          anchors.left: divider.right
          anchors.leftMargin: Style.spacing.panelPadding
          anchors.right: parent.right
          height: parent.height

          Label {
            anchors.centerIn: parent
            visible: !root.editing && root.loaded
            text: strings.t("empty")
            opacity: 0.6
          }

          Column {
            id: form
            visible: root.editing
            enabled: !root.busy
            width: parent.width
            spacing: Style.spacing.sm

            Item {
              width: parent.width
              height: Math.max(heading.implicitHeight, separate.height)
              Label {
                id: heading
                anchors.left: parent.left
                anchors.right: separate.visible ? separate.left : parent.right
                anchors.verticalCenter: parent.verticalCenter
                text: {
                  if (root.ruleIndex < 0) return strings.t("heading.new").arg(root.client ? (root.client.initialClass || root.client.title) : "")
                  var r = root.ruleRow(root.filePath, root.ruleIndex)
                  return r ? strings.t("heading.edit").arg(r.fileName).arg(r.line) : ""
                }
                font.pixelSize: Style.font.title
                font.bold: true
              }
              Button {
                id: separate
                anchors.right: parent.right
                visible: !!root.client && root.ruleIndex >= 0
                text: strings.t("separate")
                foreground: root.foreground
                fontFamily: root.fontFamily
                bordered: true
                onClicked: root.editClient(root.client, false)
              }
            }
            Label {
              width: parent.width
              visible: root.alsoBy !== ""
              text: strings.t("alsoBy").arg(root.alsoBy)
              font.pixelSize: Style.font.bodySmall
              opacity: 0.6
            }

            Item { width: 1; height: Style.spacing.sm }
            Label { text: strings.t("match"); font.pixelSize: Style.font.bodySmall; opacity: 0.6 }

            Setting {
              label: strings.t("field.class")
              checked: root.classOn
              locked: root.info ? root.info["class"] : null
              onToggled: root.classOn = !root.classOn
              Input { id: classField; width: parent.width; anchors.verticalCenter: parent.verticalCenter; onTextEdited: root.classOn = true }
            }
            Setting {
              label: strings.t("field.title")
              checked: root.titleOn
              locked: root.info ? root.info.title : null
              onToggled: root.titleOn = !root.titleOn
              Input { id: titleField; width: parent.width; anchors.verticalCenter: parent.verticalCenter; onTextEdited: root.titleOn = true }
            }

            Item { width: 1; height: Style.spacing.md }
            Label { text: strings.t("permanent"); font.pixelSize: Style.font.bodySmall; opacity: 0.6 }

            Setting {
              label: strings.t("field.workspace")
              checked: root.workspaceOn
              locked: root.info ? root.info.workspace : null
              onToggled: root.workspaceOn = !root.workspaceOn
              Input { id: workspaceField; width: parent.width; anchors.verticalCenter: parent.verticalCenter; onTextEdited: root.workspaceOn = true }
            }
            Setting {
              label: strings.t("field.mode")
              checked: root.modeOn
              locked: root.info ? root.info.mode : null
              onToggled: root.modeOn = !root.modeOn
              Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.spacing.md
                Repeater {
                  model: ["float", "tile"]
                  Button {
                    required property string modelData
                    text: strings.t("mode." + modelData)
                    foreground: root.foreground
                    fontFamily: root.fontFamily
                    bordered: true
                    selected: root.mode === modelData
                    onClicked: { root.mode = modelData; root.modeOn = true }
                  }
                }
              }
            }
            Setting {
              label: strings.t("field.size")
              checked: root.sizeOn
              locked: root.info ? root.info.size : null
              onToggled: { root.sizeOn = !root.sizeOn; if (root.sizeOn) root.placementTurnedOn() }
              Pair {
                first: Input { id: widthField; width: parent.width; anchors.verticalCenter: parent.verticalCenter; onTextEdited: root.sizeOn = true }
                second: Input { id: heightField; width: parent.width; anchors.verticalCenter: parent.verticalCenter; onTextEdited: root.sizeOn = true }
              }
            }
            Setting {
              label: strings.t("field.move")
              checked: root.moveOn
              locked: root.info ? root.info.move : null
              onToggled: { root.moveOn = !root.moveOn; if (root.moveOn) root.placementTurnedOn() }
              height: isLocked ? Style.space(34) : Style.space(104)
              Label {
                anchors.left: parent.left
                anchors.right: spotGrid.left
                anchors.rightMargin: Style.spacing.lg
                anchors.bottom: parent.bottom
                text: strings.t(root.hoveredAxis >= 0 ? (root.hoveredAxis === 0 ? "center.x.hint" : "center.y.hint")
                  : spotGrid.hoveredIndex < 0 ? "spot.hint" : "spot." + spotGrid.names[spotGrid.hoveredIndex])
                wrapMode: Text.Wrap
                maximumLineCount: 2
                font.pixelSize: Style.font.bodySmall
                opacity: 0.6
              }
              SpotGrid {
                id: spotGrid
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.topMargin: Style.space(2)
                height: Style.space(70)
              }
              Pair {
                anchors.fill: undefined
                anchors.left: parent.left
                anchors.right: spotGrid.left
                anchors.rightMargin: Style.spacing.lg
                y: Style.space(40)
                height: Style.space(28)
                separator: " "
                first: CenterButton { axis: 0 }
                second: CenterButton { axis: 1 }
              }
              Pair {
                anchors.fill: undefined
                anchors.left: parent.left
                anchors.right: spotGrid.left
                anchors.rightMargin: Style.spacing.lg
                height: Style.space(38)
                separator: ","
                first: Input { id: xField; width: parent.width; anchors.verticalCenter: parent.verticalCenter; onTextEdited: root.moveOn = true }
                second: Input { id: yField; width: parent.width; anchors.verticalCenter: parent.verticalCenter; onTextEdited: root.moveOn = true }
              }
            }

            Label {
              width: parent.width
              visible: (root.sizeOn || root.moveOn) && !(root.modeOn && root.mode === "float")
              text: strings.t("hint.floating")
              font.pixelSize: Style.font.bodySmall
              opacity: 0.6
            }
            Label {
              readonly property var kept: root.info ? root.info.otherMatches.concat(root.info.others) : []
              width: parent.width
              visible: kept.length > 0
              text: strings.t("others").arg(kept.join(", "))
              font.pixelSize: Style.font.bodySmall
              opacity: 0.6
            }
          }

          // --------------------------------------------- preview and actions
          Column {
            anchors.bottom: parent.bottom
            width: parent.width
            spacing: Style.spacing.lg

            Rectangle {
              visible: root.editing
              width: parent.width
              height: preview.height + Style.spacing.lg * 2
              radius: Style.cornerRadius
              color: root.tint(0.06)
              Label {
                id: preview
                anchors.centerIn: parent
                width: parent.width - Style.spacing.lg * 2
                text: root.problem !== "" ? strings.t(root.problem) : root.result ? root.result.rule : ""
                opacity: root.problem !== "" ? 0.6 : 1
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.Wrap
                maximumLineCount: 5
              }
            }
            Label {
              width: parent.width
              visible: root.status !== ""
              text: root.status
              color: root.statusIsError ? Commons.Color.urgent : root.foreground
              wrapMode: Text.Wrap
              maximumLineCount: 3
              font.pixelSize: Style.font.bodySmall
            }
            Item {
              visible: root.editing
              width: parent.width
              height: saveButton.height

              Row {
                spacing: Style.spacing.md
                Button {
                  text: strings.t("openFile")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  bordered: true
                  onClicked: root.openFile()
                }
                Button {
                  readonly property var ruleRow: root.ruleIndex >= 0 ? root.ruleRow(root.filePath, root.ruleIndex) : null
                  visible: !!ruleRow && ruleRow.removable
                  text: strings.t(root.confirmDelete ? "delete.confirm" : "delete")
                  foreground: root.confirmDelete ? Commons.Color.urgent : root.foreground
                  fontFamily: root.fontFamily
                  bordered: true
                  enabled: !root.busy
                  onClicked: root.removeRule()
                }
              }
              Row {
                anchors.right: parent.right
                spacing: Style.spacing.md
                Button {
                  text: strings.t("copy")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  bordered: true
                  enabled: !!root.result
                  opacity: enabled ? 1 : 0.4
                  onClicked: root.copy()
                }
                Button {
                  id: saveButton
                  text: strings.t(root.ruleIndex < 0 ? "add" : "save")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  bordered: true
                  selected: enabled
                  enabled: root.dirty && !root.busy
                  opacity: enabled ? 1 : 0.4
                  onClicked: root.save()
                }
              }
            }
          }
        }
      }
    }
  }
}
