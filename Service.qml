import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons as Commons
import "Model.js" as Model

// VPN state from `sevpnctl monitor` (one JSON line per change, pushed by the
// sevpn daemon over D-Bus, so nothing polls while the bar sits idle), details
// from `sevpnctl status --json` while the panel is open, and the connect and
// disconnect actions. Commands run as argv lists, never through a shell string
// with values pasted in. Output is read in chunks and kept only up to a limit,
// and the one-shot commands have a deadline, so a misbehaving sevpnctl can
// neither grow the shell's memory nor leave the controls busy.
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
  // Set by the panel (translated): shown when a command misses its deadline.
  property string timeoutMessage: "sevpnctl did not respond in time"

  readonly property var view: ({ tool: tool, available: available, error: daemonError, connections: connections })
  readonly property string barState: Model.barState(view)
  // install | update | service | connection, or "" (see Model.setupStep).
  readonly property string setupStep: Model.setupStep(view)
  readonly property string primary: Model.primaryConnection(connections, lastUsed)
  readonly property var primaryConnection: Model.findConnection(connections, primary)
  readonly property bool busy: actionProcess.running
  readonly property bool usable: tool === "ok" && available
  // The kill switch of the primary connection is on: no internet bypass then.
  readonly property bool primaryKillswitch: details !== null && details.name === primary && details.killswitch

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
  property var _monitorLines: null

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
      root._monitorLines = null
      monitorProcess.running = true
    }
  }

  Process {
    id: monitorProcess
    running: true
    command: ["sh", "-c", "command -v \"$1\" >/dev/null 2>&1 || exit " + Model.EXIT_MISSING + "; exec \"$@\"",
              "sh", root.sevpnctl, "--lang", root.lang, "monitor"]
    // Chunks, split here: a line longer than MAX_LINE is dropped as it arrives.
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(data) {
        var r = Model.splitBounded(root._monitorLines, data, Model.MAX_LINE)
        root._monitorLines = r.state
        for (var i = 0; i < r.lines.length; i++) root.applyLine(r.lines[i])
      }
    }
    // Read and dropped, so a chatty stderr neither blocks it nor piles up.
    stderr: SplitParser { splitMarker: ""; onRead: function(data) {} }
    onExited: function(exitCode) {
      if (exitCode === Model.EXIT_MISSING) {
        root.tool = "missing"
      } else if (!root._gotLine && exitCode === Model.EXIT_USAGE) {
        // clap's usage error: this sevpnctl has no `monitor` (sevpn < 0.2.0).
        root.tool = "outdated"
      }
      root.available = false
      // Back off 1, 2, 4 ... 30 s; a missing tool is checked every 30 s, and
      // every 3 s while a setup the panel started may still be running.
      var delay = root._restarting ? 200
        : root.tool === "missing" || root.tool === "outdated" ? 30000
        : Math.min(30000, 1000 * Math.pow(2, root._failures))
      if (Date.now() < root._setupUntil) delay = Math.min(delay, 3000)
      root._restarting = false
      root._failures++
      monitorRestart.interval = delay
      monitorRestart.restart()
    }
  }

  // ---- details ----

  readonly property string detailName: primaryConnection && Model.isActive(primaryConnection.state) ? primary : ""

  property string _statusText: ""
  property bool _statusOverflow: false
  property bool _statusTimedOut: false

  function refreshDetails() {
    if (detailName === "" || !Model.validName(detailName) || statusProcess.running) return
    _statusText = ""
    _statusOverflow = false
    _statusTimedOut = false
    statusProcess.command = [root.sevpnctl, "--lang", root.lang, "-c", detailName, "status", "--json"]
    statusProcess.running = true
    statusDeadline.restart()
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

  // A stalled status call is stopped; the next refresh tries again.
  Timer {
    id: statusDeadline
    interval: Model.STATUS_TIMEOUT_MS
    onTriggered: {
      root._statusTimedOut = true
      statusProcess.running = false
    }
  }

  Process {
    id: statusProcess
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(data) {
        if (root._statusOverflow) return
        var r = Model.appendBounded(root._statusText, data, Model.MAX_STATUS)
        root._statusText = r.text
        if (r.overflow) {
          // Too big to be a status: stop reading and drop it.
          root._statusOverflow = true
          statusProcess.running = false
        }
      }
    }
    onExited: function(exitCode) {
      statusDeadline.stop()
      if (exitCode === 0 && !root._statusTimedOut && !root._statusOverflow) {
        var parsed = Model.parseStatus(root._statusText)
        if (parsed && parsed.name === root.detailName) root.details = parsed
      }
      root._statusText = ""
    }
  }

  // ---- actions ----

  property string _actionOut: ""
  property string _actionErr: ""
  property bool _actionTimedOut: false

  function run(command, label) {
    if (actionProcess.running) return
    lastError = ""
    actionStatus = label
    _actionOut = ""
    _actionErr = ""
    _actionTimedOut = false
    actionProcess.command = command
    actionProcess.running = true
    actionDeadline.restart()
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

  function setBypass(name, enabled, label) {
    if (!usable || !Model.validName(name)) return
    run([root.sevpnctl, "--lang", root.lang, "-c", name, "bypass", enabled ? "on" : "off"], label)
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

  // ---- setup ----

  // bin/sevpn-setup of this plugin, as a file path.
  readonly property string setupScript: decodeURIComponent(String(Qt.resolvedUrl("bin/sevpn-setup")).replace(/^file:\/\//, ""))
  property double _setupUntil: 0

  // Runs the setup in Omarchy's floating terminal, where sudo can ask for the
  // password; a connection is added in sevpn-gui instead.
  function runSetup() {
    if (setupStep === "connection") {
      openApp()
      return
    }
    if (setupStep === "") return
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation", Model.setupCommand(setupScript)])
    _setupUntil = Date.now() + 15 * 60 * 1000
  }

  Timer {
    id: actionStatusTimer
    interval: 2500
    onTriggered: root.actionStatus = ""
  }

  // A stalled action is stopped, so the controls never stay busy.
  Timer {
    id: actionDeadline
    interval: Model.ACTION_TIMEOUT_MS
    onTriggered: {
      root._actionTimedOut = true
      actionProcess.running = false
    }
  }

  // Its messages are a line or two: the first MAX_ACTION_OUTPUT characters are kept.
  Process {
    id: actionProcess
    stdout: SplitParser {
      splitMarker: ""
      onRead: function(data) { root._actionOut = Model.appendBounded(root._actionOut, data, Model.MAX_ACTION_OUTPUT).text }
    }
    stderr: SplitParser {
      splitMarker: ""
      onRead: function(data) { root._actionErr = Model.appendBounded(root._actionErr, data, Model.MAX_ACTION_OUTPUT).text }
    }
    onExited: function(exitCode) {
      actionDeadline.stop()
      if (root._actionTimedOut) {
        root.lastError = root.timeoutMessage
        root.actionStatus = ""
      } else if (exitCode !== 0) {
        var message = String(root._actionErr || root._actionOut || "").trim()
        root.lastError = Model.cleanText(message.split("\n").pop()) || "sevpnctl: exit " + exitCode
        root.actionStatus = ""
      } else {
        actionStatusTimer.restart()
      }
      if (root.watchDetails) root.refreshDetails()
    }
  }
}
