import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// SoftEther VPN in the Omarchy bar: a shield showing the state of the sevpn
// connections and a panel to connect, disconnect and see the active session.
// Everything goes through the `sevpnctl` CLI (see Service.qml).
Panel {
  id: root
  moduleName: "io.github.mfabijanic.sevpn"
  ipcTarget: "io.github.mfabijanic.sevpn"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // Keyboard cursor over one flat list: the switch, the internet bypass or the
  // setup button (never both: the bypass needs a connected connection), each
  // connection, then "Open sevpn".
  property int cursorIndex: 0
  property bool cursorActive: false
  readonly property var connections: vpn.connections
  readonly property int bypassIndex: 1
  readonly property int setupIndex: 1
  readonly property bool setupVisible: vpn.setupStep !== ""
  readonly property int connectionBase: bypassVisible || setupVisible ? 2 : 1
  readonly property int openIndex: connectionBase + (vpn.usable ? connections.length : 0)
  readonly property int cursorCount: openIndex + 1

  readonly property color foreground: bar && bar.foreground !== undefined ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar && bar.urgent !== undefined ? bar.urgent : Commons.Color.urgent
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property string fontFamily: bar && bar.fontFamily ? bar.fontFamily : Style.font.family
  readonly property string barState: vpn.barState
  readonly property bool problem: barState === "failed" || barState === "missing" || barState === "outdated"

  // Internet bypass of the primary connection (sevpn 0.5.0+): offered while it is
  // connected and allows it; not with the kill switch, except to switch it off.
  readonly property bool bypassVisible: vpn.usable && Model.bypassAvailable(vpn.primaryConnection)
  readonly property bool bypassOn: bypassVisible && vpn.primaryConnection.bypass
  readonly property bool bypassEnabled: bypassVisible && (bypassOn || !vpn.primaryKillswitch)

  // Translated templates for the service's status line (%1 = connection name).
  readonly property var actionLabels: ({ connect: strings.t("status.connecting"), disconnect: strings.t("status.disconnecting") })

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onOpenedChanged: if (opened) {
    cursorActive = false
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  onCursorCountChanged: cursorIndex = Math.min(cursorIndex, cursorCount - 1)

  function moveCursor(dy) {
    cursorIndex = Math.max(0, Math.min(cursorCount - 1, cursorIndex + dy))
  }

  function activateCursor() {
    if (cursorIndex === 0) togglePrimary()
    else if (bypassVisible && cursorIndex === bypassIndex) toggleBypass()
    else if (setupVisible && cursorIndex === setupIndex) runSetup()
    else if (cursorIndex < openIndex) vpn.toggle(connections[cursorIndex - connectionBase].name, actionLabels)
    else openApp()
  }

  function togglePrimary() {
    if (vpn.primary !== "") vpn.toggle(vpn.primary, actionLabels)
    else if (!opened) open()
  }

  function toggleBypass() {
    if (!bypassEnabled || vpn.busy) return
    var on = !bypassOn
    vpn.setBypass(vpn.primary, on, Model.format(strings.t(on ? "status.bypassOn" : "status.bypassOff"), [vpn.primary]))
  }

  function openApp() {
    vpn.openApp()
    root.close()
  }

  function runSetup() {
    vpn.runSetup()
    root.close()
  }

  // The setup checklist: sevpn installed, the service running, a connection.
  // done: in place; current: the step the button runs.
  readonly property var setupItems: {
    var step = vpn.setupStep
    var order = ["install", "service", "connection"]
    var at = order.indexOf(step === "update" ? "install" : step)
    var keys = [step === "update" ? "setup.item.update" : "setup.item.install", "setup.item.service", "setup.item.connection"]
    return keys.map(function(key, i) { return { label: strings.t(key), done: i < at, current: i === at } })
  }

  function hover(index) {
    cursorActive = true
    cursorIndex = index
  }

  function stateText(state) {
    return strings.t(Model.stateKey(state))
  }

  // Second line of a connection row: state and server, or the error of a failed one.
  function rowDetail(c) {
    if (c.state === "failed" && c.error !== "") return c.error
    var state = stateText(c.state)
    if (c.bypass && c.state === "connected") state = Model.format(strings.t("row.bypass"), [state])
    return c.server !== "" ? Model.format(strings.t("row.detail"), [state, c.server]) : state
  }

  function heroMeta() {
    var s = root.barState
    if (s === "connected" || s === "connecting" || s === "failed") {
      var c = vpn.primaryConnection
      return c ? Model.format(strings.t("hero.meta"), [stateText(c.state), c.name]) : strings.t("state." + s)
    }
    if (s === "disconnected") return strings.t("state.disconnected")
    if (s === "unavailable" && vpn.daemonError !== "") return vpn.daemonError
    return strings.t("bar." + s)
  }

  readonly property var detailRows: {
    var d = vpn.details
    if (!d) return []
    var fmt = function(v, dec) { return Commons.I18n.formatNumber(v, dec) }
    var rows = []
    if (d.server !== "") rows.push({ label: strings.t("detail.server"), value: d.server })
    if (d.addresses.length > 0) rows.push({ label: strings.t("detail.address"), value: d.addresses.join(", ") })
    if (d.interface !== "") rows.push({ label: strings.t("detail.interface"), value: d.interface })
    if (d.protocol !== "") rows.push({ label: strings.t("detail.protocol"), value: d.protocol })
    if (d.connectedSince > 0 && d.state === "connected")
      rows.push({ label: strings.t("detail.duration"), value: Model.formatDuration(vpn.now - d.connectedSince) })
    if (isFinite(d.bytesSent)) rows.push({ label: strings.t("detail.sent"), value: Model.formatBytes(d.bytesSent, fmt) })
    if (isFinite(d.bytesReceived)) rows.push({ label: strings.t("detail.received"), value: Model.formatBytes(d.bytesReceived, fmt) })
    if (d.ipv6LeakBlocked) rows.push({ label: strings.t("detail.ipv6"), value: strings.t("value.blocked") })
    if (d.killswitch) rows.push({ label: strings.t("detail.killswitch"), value: strings.t("value.on") })
    if (d.bypass) rows.push({ label: strings.t("detail.bypass"), value: strings.t("value.bypass") })
    return rows
  }

  Service {
    id: vpn
    settings: root.settings
    watchDetails: root.opened
    timeoutMessage: strings.t("error.timeout")
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: Model.barGlyph(root.barState)
    dimmed: root.barState === "disconnected" || root.barState === "none" || root.barState === "unavailable" || root.barState === "starting"
    active: root.problem
    tooltipText: Model.tooltip(vpn.view, function(key) { return strings.t(key) }) + "\n" + strings.t("tooltip.hint")
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.MiddleButton) vpn.openApp()
      else if (buttonCode === Qt.RightButton) root.togglePrimary()
      else root.toggle()
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(360))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(720))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) { root.cursorActive = true; return }
        root.moveCursor(dy)
      }
      onActivateRequested: if (root.cursorActive) root.activateCursor()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "o" || t === "O") root.openApp()
        else if (t === "b" || t === "B") root.toggleBypass()
        else if (t === " ") root.togglePrimary()
      }

      Flickable {
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: parent.width
          spacing: Style.space(12)

          Item {
            id: header
            width: parent.width
            implicitHeight: hero.implicitHeight
            readonly property bool ringVisible: root.cursorActive && root.cursorIndex === 0

            PanelHero {
              id: hero
              width: parent.width
              title: strings.t("title")
              meta: root.heroMeta()
              foreground: root.foreground
              fontFamily: root.fontFamily
              iconOpacity: root.barState === "connected" ? 1.0 : 0.5
              iconComponent: Component {
                Text {
                  textFormat: Text.PlainText
                  text: Model.barGlyph(root.barState)
                  color: root.problem ? root.urgent : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.display
                }
              }
              // On = the primary connection is up or on its way.
              trailingControl: Component {
                ToggleSwitch {
                  id: vpnSwitch
                  visible: vpn.usable && vpn.primaryConnection !== null
                  checked: vpn.primaryConnection !== null && Model.isActive(vpn.primaryConnection.state)
                  busy: vpn.busy || (vpn.primaryConnection !== null && Model.isBusy(vpn.primaryConnection.state))
                  hasCursor: header.ringVisible
                  foreground: hero.foreground
                  onHovered: function(on) { if (on) root.hover(0) }
                  onToggled: root.togglePrimary()

                  PanelToolTip {
                    visible: vpnSwitch.containsMouse
                    text: Model.format(strings.t(vpnSwitch.checked ? "action.disconnect" : "action.connect"), [vpn.primary])
                    fontFamily: hero.fontFamily
                  }
                }
              }
            }
          }

          // Internet bypass: internet and DNS outside the VPN for now, while the
          // VPN stays connected for the company networks.
          Toggle {
            visible: root.bypassVisible
            width: parent.width
            label: strings.t("bypass.title")
            description: vpn.primaryKillswitch && !root.bypassOn ? strings.t("bypass.killswitchHint") : strings.t("bypass.hint")
            checked: root.bypassOn
            enabled: root.bypassEnabled && !vpn.busy
            opacity: root.bypassEnabled ? 1.0 : 0.5
            hasCursor: root.cursorActive && root.cursorIndex === root.bypassIndex
            foreground: root.foreground
            fontFamily: root.fontFamily
            onHovered: function(on) { if (on) root.hover(root.bypassIndex) }
            onClicked: root.toggleBypass()
          }

          // Setup: what is in place, and one button for the next step.
          Column {
            visible: root.setupVisible
            width: parent.width
            spacing: Style.space(6)

            PanelSectionHeader {
              text: strings.t("setup.title")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Repeater {
              model: root.setupVisible ? root.setupItems : []
              RowLayout {
                required property var modelData
                width: parent.width
                spacing: Style.space(8)

                Text {
                  textFormat: Text.PlainText
                  text: modelData.done ? Model.GLYPH_DONE : Model.GLYPH_TODO
                  color: modelData.current ? root.foreground : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.icon
                  Layout.leftMargin: Style.space(10)
                  Layout.preferredWidth: Style.font.icon * 1.4
                }

                Text {
                  textFormat: Text.PlainText
                  Layout.fillWidth: true
                  text: modelData.label
                  color: modelData.current ? root.foreground : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  font.bold: modelData.current
                  elide: Text.ElideRight
                }
              }
            }

            ActionRow {
              width: parent.width
              cursorIndex: root.setupIndex
              glyph: Model.GLYPH_SETUP
              label: strings.t("setup.action." + (vpn.setupStep || "install"))
              detail: strings.t(vpn.setupStep === "connection" ? "setup.detail.connection" : "setup.detail.terminal")
              onActivated: root.runSetup()
            }
          }

          Text {
            textFormat: Text.PlainText
            visible: text !== ""
            width: parent.width
            text: vpn.lastError !== "" ? vpn.lastError
                : vpn.actionStatus !== "" ? vpn.actionStatus
                : ""
            color: vpn.lastError !== "" ? root.urgent : root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.bodySmall
            wrapMode: Text.WordWrap
          }

          Column {
            visible: vpn.usable && root.connections.length > 0
            width: parent.width
            spacing: Style.space(6)

            PanelSectionHeader {
              text: strings.t("section.connections")
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Repeater {
              model: vpn.usable ? root.connections : []
              ActionRow {
                required property var modelData
                required property int index
                width: parent.width
                cursorIndex: root.connectionBase + index
                glyph: Model.stateGlyph(modelData.state)
                glyphColor: modelData.state === "failed" ? root.urgent : root.foreground
                label: modelData.name
                detail: root.rowDetail(modelData)
                current: Model.isActive(modelData.state)
                trailingGlyph: Model.isActive(modelData.state) ? Model.GLYPH_DISCONNECTED : Model.GLYPH_CONNECTED
                trailingTooltip: Model.format(strings.t(Model.isActive(modelData.state) ? "action.disconnect" : "action.connect"), [modelData.name])
                onActivated: vpn.toggle(modelData.name, root.actionLabels)
                onTrailingActivated: vpn.toggle(modelData.name, root.actionLabels)
              }
            }
          }

          Column {
            visible: root.detailRows.length > 0
            width: parent.width
            spacing: Style.space(4)

            PanelSectionHeader {
              text: Model.format(strings.t("section.details"), [vpn.detailName])
              foreground: root.foreground
              fontFamily: root.fontFamily
            }

            Repeater {
              model: root.detailRows
              RowLayout {
                required property var modelData
                width: parent.width
                spacing: Style.space(12)

                Text {
                  textFormat: Text.PlainText
                  text: modelData.label
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  Layout.alignment: Qt.AlignTop
                }

                Text {
                  textFormat: Text.PlainText
                  Layout.fillWidth: true
                  text: modelData.value
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  horizontalAlignment: Text.AlignRight
                  wrapMode: Text.WrapAnywhere
                  maximumLineCount: 3
                  elide: Text.ElideRight
                }
              }
            }
          }

          PanelSeparator {
            foreground: root.foreground
          }

          ActionRow {
            width: parent.width
            cursorIndex: root.openIndex
            glyph: Model.GLYPH_OPEN
            label: strings.t("action.open")
            detail: strings.t("action.openDetail")
            onActivated: root.openApp()
          }
        }
      }
    }
  }

  // A clickable panel row with a leading glyph, a label, a detail line and an
  // optional small button at the end.
  component ActionRow: CursorSurface {
    id: row
    property int cursorIndex: 0
    property string glyph: ""
    property color glyphColor: root.foreground
    property string label: ""
    property string detail: ""
    property string trailingGlyph: ""
    property string trailingTooltip: ""
    signal activated()
    signal trailingActivated()

    hasCursor: root.cursorActive && root.cursorIndex === cursorIndex
    foreground: root.foreground
    opacity: enabled ? 1.0 : 0.5
    implicitHeight: rowContent.implicitHeight + Style.spacing.rowPaddingX

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      enabled: row.enabled && !vpn.busy
      cursorShape: Qt.PointingHandCursor
      onEntered: root.hover(row.cursorIndex)
      onClicked: row.activated()
    }

    RowLayout {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(10)
      anchors.rightMargin: Style.space(10)
      spacing: Style.space(8)

      Text {
        textFormat: Text.PlainText
        text: row.glyph
        color: row.glyphColor
        font.family: root.fontFamily
        font.pixelSize: Style.font.icon
        Layout.preferredWidth: Style.font.icon * 1.4
        Layout.alignment: Qt.AlignVCenter
      }

      ColumnLayout {
        id: rowContent
        Layout.fillWidth: true
        spacing: Style.space(1)

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: row.label
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          elide: Text.ElideRight
        }

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          visible: row.detail !== ""
          text: row.detail
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }

      PanelActionButton {
        visible: row.trailingGlyph !== ""
        iconText: row.trailingGlyph
        tooltipText: row.trailingTooltip
        foreground: root.foreground
        fontFamily: root.fontFamily
        enabled: !vpn.busy
        Layout.alignment: Qt.AlignVCenter
        onClicked: row.trailingActivated()
      }
    }
  }
}
