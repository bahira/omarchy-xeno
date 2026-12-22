import QtQuick
import qs.Commons
import qs.Ui

// Compact Omarchy bar pill for local XENO BF16, XPv4 MCP, XENO-OS VFS
// (XNT1/Lazarus), XVM v4/v5, XL, and local OpenAI / llama.cpp endpoint telemetry.
//
// Left click toggles the detail panel, right click refreshes telemetry,
// and middle click runs an on-demand xeno-xpv4-mcp health probe.
BarWidget {
  id: root
  moduleName: "dev.bahira.xeno"

  readonly property bool compactLabel: setting("compactLabel", true)
  readonly property bool showEndpointCount: setting("showEndpointCount", true)
  readonly property bool anyHealthy: panelLoader.item ? panelLoader.item.anyHealthy === true : false
  readonly property string pillText: {
    var item = panelLoader.item
    if (!item) return "XENO"
    if (!root.compactLabel) return "󰘚"
    return item.barPillLabel(root.showEndpointCount)
  }
  readonly property var verticalLines: {
    var item = panelLoader.item
    if (!item) return ["XN"]
    return item.barVerticalLines()
  }

  // Shape contract for shell.summon/hide/toggle routing.
  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false

  function open() {
    if (panelLoader.item && panelLoader.item.open) panelLoader.item.open()
  }

  function close() {
    if (panelLoader.item && panelLoader.item.close) panelLoader.item.close()
  }

  function togglePanel() {
    if (panelLoader.item && panelLoader.item.toggle) panelLoader.item.toggle()
  }

  function refresh() {
    if (panelLoader.item && panelLoader.item.refresh) panelLoader.item.refresh()
  }

  readonly property real openPanelIndicatorWidth: root.compactLabel
    ? button.labelWidth
    : Math.max(Style.space(10), Math.round(Style.bar.iconSlot * 0.55))
  readonly property real openPanelIndicatorHeight: Math.max(Style.space(10), Math.round(Style.bar.iconSlot * 0.55))

  readonly property bool popoutSwitchClosing: panelLoader.item
    ? panelLoader.item.popoutSwitchClosing === true
    : false

  function closeForPopoutSwitch() {
    if (panelLoader.item && panelLoader.item.closeForPopoutSwitch)
      panelLoader.item.closeForPopoutSwitch()
  }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
    if ("hostWidget" in target) target.hostWidget = root
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  ShellIpc {
    id: xenoIpc
    target: "dev.bahira.xeno"

    function refresh(): void { root.broadcast("refresh") }
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.vertical ? "" : root.pillText
    labelVisible: !root.vertical
    hasVisualContent: root.vertical ? root.verticalLines.length > 0 : text !== ""
    fixedHeight: root.vertical ? root.verticalLines.length * Style.bar.iconSlot : -1
    horizontalMargin: 8.5
    verticalPadding: 6
    active: root.opened
    dimmed: !root.anyHealthy
    tooltipText: panelLoader.item ? panelLoader.item.tooltipSummary : "XENO telemetry"
    pressFeedbackButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton

    onPressed: function(b) {
      if (b === Qt.RightButton) root.refresh()
      else if (b === Qt.MiddleButton) {
        if (panelLoader.item && panelLoader.item.testMcpHealth)
          panelLoader.item.testMcpHealth()
      } else {
        root.togglePanel()
      }
    }

    Column {
      visible: root.vertical
      anchors.fill: parent

      Repeater {
        model: root.verticalLines

        OpticalGlyph {
          required property string modelData
          width: button.width
          height: Style.bar.iconSlot
          text: modelData
          fontFamily: button.fontFamily
          fontSize: modelData.length > 3
            ? button.fontSize * 0.85
            : button.fontSize
          color: button.foreground
        }
      }
    }
  }
}
