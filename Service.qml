import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "Model.js" as Model

// VPN state from `sevpnctl monitor` (one JSON line per change, pushed by the
// sevpn daemon over D-Bus, so nothing polls while the bar sits idle), details
// from `sevpnctl status --json` while the panel is open, and the connect and
// disconnect actions. Commands run as argv lists, never through a shell string
// with values pasted in.
Item {
  id: root

  property var settings: ({})
  // Set by the panel while it is open: refresh the details of the primary connection.
  property bool watchDetails: false

  // starting | ok | missing | outdated
  property string tool: "starting"
  property bool available: false
  property string daemonError: ""
  property var connections: []
  property string lastUsed: ""

  property var details: null
  property double now: Date.now() / 1000
  property string actionStatus: ""
  property string lastError: ""

  readonly property var view: ({ tool: tool, available: available, error: daemonError, connections: connections })
  readonly property string barState: Model.barState(view)
  readonly property string primary: Model.primaryConnection(connections, lastUsed)
  readonly property var primaryConnection: Model.findConnection(connections, primary)
  readonly property bool busy: actionProcess.running
  readonly property bool usable: tool === "ok" && available

  readonly property string sevpnctl: String(setting("sevpnctlPath", "sevpnctl")).trim() || "sevpnctl"
  readonly property int refreshIntervalSec: intSetting("refreshIntervalSec", 2, 1, 60)
  // sevpnctl writes its messages (daemon errors) in the shell's language when it knows it.
  readonly property string lang: String(Commons.I18n.language).split("-")[0] === "hr" ? "hr" : "en"

  function setting(name, fallback) {
    var value = settings ? settings[name] : undefined
    return value === undefined || value === null ? fallback : value
  }

  function intSetting(name, fallback, min, max) {
    var n = parseInt(String(setting(name, fallback)), 10)
    if (!isFinite(n)) n = fallback
    return Math.max(min, Math.min(max, n))
  }

  // ---- monitor ----

  property int _failures: 0
  property bool _gotLine: false

  function applyLine(line) {
    var parsed = Model.parseMonitorLine(line)
    if (!parsed) return
    _gotLine = true
    _failures = 0
    tool = "ok"
    available = parsed.available
    daemonError = parsed.error
    connections = parsed.connections
    if (details && !Model.findConnection(connections, details.name)) details = null
  }

  // A new command (setting or language): start it soon, also from a long backoff.
  property bool _restarting: false

  function restartMonitor() {
    _failures = 0
    if (monitorProcess.running) {
      _restarting = true
      monitorProcess.running = false
    } else {
      monitorRestart.interval = 200
      monitorRestart.restart()
    }
  }

  onSevpnctlChanged: restartMonitor()
  onLangChanged: restartMonitor()

  Timer {
    id: monitorRestart
    interval: 200
    onTriggered: {
      root._gotLine = false
      monitorProcess.running = true
    }
  }

  Process {
    id: monitorProcess
    running: true
    command: ["sh", "-c", "command -v \"$1\" >/dev/null 2>&1 || exit " + Model.EXIT_MISSING + "; exec \"$@\"",
              "sh", root.sevpnctl, "--lang", root.lang, "monitor"]
    stdout: SplitParser { onRead: function(line) { root.applyLine(line) } }
    stderr: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode === Model.EXIT_MISSING) {
        root.tool = "missing"
      } else if (!root._gotLine && exitCode === Model.EXIT_USAGE) {
        // clap's usage error: this sevpnctl has no `monitor` (sevpn < 0.2.0).
        root.tool = "outdated"
      }
      root.available = false
      // Back off 1, 2, 4 ... 30 s; a missing tool is checked every 30 s.
      var delay = root._restarting ? 200
        : root.tool === "missing" || root.tool === "outdated" ? 30000
        : Math.min(30000, 1000 * Math.pow(2, root._failures))
      root._restarting = false
      root._failures++
      monitorRestart.interval = delay
      monitorRestart.restart()
    }
  }

  // ---- details ----

  readonly property string detailName: primaryConnection && Model.isActive(primaryConnection.state) ? primary : ""

  function refreshDetails() {
    if (detailName === "" || !Model.validName(detailName) || statusProcess.running) return
    statusProcess.command = [root.sevpnctl, "--lang", root.lang, "-c", detailName, "status", "--json"]
    statusProcess.running = true
  }

  onDetailNameChanged: { details = null; if (watchDetails) refreshDetails() }
  onWatchDetailsChanged: if (watchDetails) { now = Date.now() / 1000; refreshDetails() }

  Timer {
    interval: root.refreshIntervalSec * 1000
    repeat: true
    running: root.watchDetails && root.detailName !== "" && root.usable
    onTriggered: root.refreshDetails()
  }

  // Ticks the connected-for clock while it is on screen.
  Timer {
    interval: 1000
    repeat: true
    running: root.watchDetails && root.details !== null && root.details.connectedSince > 0
    onTriggered: root.now = Date.now() / 1000
  }

  Process {
    id: statusProcess
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseStatus(text)
        if (parsed && parsed.name === root.detailName) root.details = parsed
      }
    }
  }

  // ---- actions ----

  function run(command, label) {
    if (actionProcess.running) return
    lastError = ""
    actionStatus = label
    actionProcess.command = command
    actionProcess.running = true
  }

  function connect(name, label) {
    if (!usable || !Model.validName(name)) return
    lastUsed = name
    run([root.sevpnctl, "--lang", root.lang, "-c", name, "up", "--no-wait"], label)
  }

  function disconnect(name, label) {
    if (!usable || !Model.validName(name)) return
    lastUsed = name
    run([root.sevpnctl, "--lang", root.lang, "-c", name, "down"], label)
  }

  // labels: { connect: "...", disconnect: "..." } already translated, %1 = name.
  function toggle(name, labels) {
    var c = Model.findConnection(connections, name)
    if (!c) return
    if (Model.isActive(c.state)) disconnect(name, Model.format(labels.disconnect, [name]))
    else connect(name, Model.format(labels.connect, [name]))
  }

  function openApp() {
    Quickshell.execDetached(["uwsm-app", "--", "sevpn-gui"])
  }

  Timer {
    id: actionStatusTimer
    interval: 2500
    onTriggered: root.actionStatus = ""
  }

  Process {
    id: actionProcess
    stdout: StdioCollector { id: actionStdout; waitForEnd: true }
    stderr: StdioCollector { id: actionStderr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        var message = String(actionStderr.text || actionStdout.text || "").trim()
        root.lastError = Model.cleanText(message.split("\n").pop()) || "sevpnctl: exit " + exitCode
        root.actionStatus = ""
      } else {
        actionStatusTimer.restart()
      }
      if (root.watchDetails) root.refreshDetails()
    }
  }
}
