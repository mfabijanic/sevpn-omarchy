// Pure helpers for the sevpn bar widget: parsing `sevpnctl` output, deciding
// the bar state, glyphs and formatting. No QML types, so node can test them.

var MAX_LINE = 65536
var MAX_CONNECTIONS = 32
var MAX_TEXT = 200
var MAX_STATUS = 4 * MAX_LINE
var MAX_ACTION_OUTPUT = 8192

// Deadlines for the one-shot sevpnctl calls (all of them are single D-Bus calls).
var STATUS_TIMEOUT_MS = 10000
var ACTION_TIMEOUT_MS = 30000

// Exit codes of the monitor wrapper in Service.qml.
var EXIT_MISSING = 127
var EXIT_USAGE = 2

// Nerd Font Material Design glyphs.
var GLYPH_CONNECTED = "\u{F099D}"     // md-shield_lock
var GLYPH_CONNECTING = "\u{F11A3}"    // md-shield_sync_outline
var GLYPH_FAILED = "\u{F0ECD}"        // md-shield_alert_outline
var GLYPH_DISCONNECTED = "\u{F099C}"  // md-shield_off_outline
var GLYPH_VPN = "\u{F0582}"           // md-vpn
var GLYPH_OPEN = "\u{F03CC}"          // md-open_in_new
var GLYPH_SETUP = "\u{F0493}"         // md-cog
var GLYPH_DONE = "\u{F05E0}"          // md-check_circle
var GLYPH_TODO = "\u{F0130}"          // md-checkbox_blank_circle_outline

var STATES = ["disconnected", "connecting", "configuring", "connected", "reconnecting", "disconnecting", "failed"]
var NAME_RE = /^[A-Za-z0-9._-]{1,64}$/

// Plain, single-line, bounded text from untrusted output.
function cleanText(value, max) {
  if (value === undefined || value === null) return ""
  var s = String(value).replace(/[\u0000-\u001f\u007f]+/g, " ").trim()
  var limit = max || MAX_TEXT
  return s.length > limit ? s.slice(0, limit - 1) + "…" : s
}

function validName(name) {
  return typeof name === "string" && NAME_RE.test(name)
}

function normalizeState(state) {
  return STATES.indexOf(state) >= 0 ? state : "disconnected"
}

function errorText(error) {
  if (!error) return ""
  if (typeof error === "string") return cleanText(error)
  return cleanText(error.message || error.code || "")
}

function parseConnection(c) {
  if (!c || typeof c !== "object" || !validName(c.name)) return null
  return {
    name: c.name,
    state: normalizeState(c.state),
    server: cleanText(c.server, 120),
    hub: cleanText(c.hub, 120),
    interface: cleanText(c.interface, 32),
    error: errorText(c.error),
    // sevpn 0.5.0+; older versions leave them out, which hides the bypass switch.
    bypass: c.bypass === true,
    bypassAllowed: c.bypass_allowed === true
  }
}

// Output arrives in chunks (SplitParser with an empty marker) and is collected
// here, so nothing beyond max is ever kept. overflow: the output was cut.
function appendBounded(buffer, chunk, max) {
  var text = String(buffer || "") + String(chunk || "")
  return text.length > max ? { text: text.slice(0, max), overflow: true } : { text: text, overflow: false }
}

// Splits chunked output into lines without holding more than max characters:
// a longer line is dropped up to its newline, and the lines after it go on.
// state: { buffer, discarding } from the previous call (or null to start).
function splitBounded(state, chunk, max) {
  var buffer = state ? state.buffer : ""
  var discarding = state ? state.discarding : false
  var parts = String(chunk || "").split("\n")
  var lines = []
  for (var i = 0; i < parts.length; i++) {
    var last = i === parts.length - 1
    if (discarding) {
      if (!last) discarding = false
      continue
    }
    buffer += parts[i]
    if (buffer.length > max) {
      buffer = ""
      discarding = last
      continue
    }
    if (!last) {
      lines.push(buffer)
      buffer = ""
    }
  }
  return { state: { buffer: buffer, discarding: discarding }, lines: lines }
}

// One line of `sevpnctl monitor`: {"available":true,"connections":[...]} or
// {"available":false,"error":"..."}. Returns null for anything else.
function parseMonitorLine(line) {
  var text = String(line || "")
  if (text.length === 0 || text.length > MAX_LINE) return null
  var data
  try { data = JSON.parse(text) } catch (e) { return null }
  if (!data || typeof data !== "object" || typeof data.available !== "boolean") return null
  if (!data.available) return { available: false, error: errorText(data.error), connections: [] }
  if (!Array.isArray(data.connections)) return null
  var out = []
  for (var i = 0; i < data.connections.length && out.length < MAX_CONNECTIONS; i++) {
    var c = parseConnection(data.connections[i])
    if (c) out.push(c)
  }
  return { available: true, error: "", connections: out }
}

// "42,877,170 bytes" -> 42877170; NaN when there is no number.
function parseByteCount(value) {
  var digits = String(value || "").replace(/[^0-9]/g, "")
  if (digits.length === 0 || digits.length > 18) return NaN
  return Number(digits)
}

// `sevpnctl status --json` for one connection.
function parseStatus(text) {
  var raw = String(text || "")
  if (raw.length === 0 || raw.length > MAX_STATUS) return null
  var data
  try { data = JSON.parse(raw) } catch (e) { return null }
  if (!data || typeof data !== "object" || !validName(data.name)) return null
  var session = data.session && typeof data.session === "object" ? data.session : {}
  var net = data.net && typeof data.net === "object" ? data.net : {}
  var addresses = Array.isArray(net.addresses) ? net.addresses.slice(0, 8).map(function(a) { return cleanText(a, 64) }) : []
  var since = Number(data.connected_since)
  return {
    name: data.name,
    state: normalizeState(data.state),
    error: errorText(data.error),
    interface: cleanText(data.interface, 32),
    connectedSince: isFinite(since) && since > 0 ? since : 0,
    server: cleanText(session.server, 120),
    protocol: cleanText(session.protocol, 80),
    bytesSent: parseByteCount(session.bytes_sent),
    bytesReceived: parseByteCount(session.bytes_received),
    addresses: addresses.filter(function(a) { return a !== "" }),
    killswitch: data.killswitch === true,
    ipv6LeakBlocked: data.ipv6_leak_blocked === true,
    bypass: data.bypass === true
  }
}

function isBusy(state) {
  return state === "connecting" || state === "configuring" || state === "reconnecting" || state === "disconnecting"
}

// The connection is up or on its way: the toggle shows "on".
function isActive(state) {
  return state === "connected" || isBusy(state)
}

// Same order as the sevpn tray: connected > in progress > failed > disconnected.
function overallState(connections) {
  var list = connections || []
  var has = function(pred) { return list.some(function(c) { return pred(c.state) }) }
  if (has(function(s) { return s === "connected" })) return "connected"
  if (has(isBusy)) return "connecting"
  if (has(function(s) { return s === "failed" })) return "failed"
  return list.length === 0 ? "none" : "disconnected"
}

// view: { tool: "starting"|"ok"|"missing"|"outdated", available, connections }
function barState(view) {
  if (!view || view.tool === "starting") return "starting"
  if (view.tool === "missing" || view.tool === "outdated") return view.tool
  if (!view.available) return "unavailable"
  return overallState(view.connections)
}

// The setup step the panel offers, from the same view as barState:
// install | update | service | connection, or "" when everything is in place.
function setupStep(view) {
  if (!view || view.tool === "starting") return ""
  if (view.tool === "missing") return "install"
  if (view.tool === "outdated") return "update"
  if (!view.available) return "service"
  return (view.connections || []).length === 0 ? "connection" : ""
}

// One argument for a shell command line, in single quotes.
function shellQuote(value) {
  return "'" + String(value).replace(/'/g, "'\\''") + "'"
}

// The command line for omarchy-launch-floating-terminal-with-presentation, which
// runs its arguments joined into a `bash -c` string: the path is quoted there.
function setupCommand(scriptPath) {
  return "bash " + shellQuote(scriptPath) + " --step all"
}

function barGlyph(state) {
  if (state === "connected") return GLYPH_CONNECTED
  if (state === "connecting") return GLYPH_CONNECTING
  if (state === "failed" || state === "missing" || state === "outdated") return GLYPH_FAILED
  return GLYPH_DISCONNECTED
}

function stateGlyph(state) {
  if (state === "connected") return GLYPH_CONNECTED
  if (isBusy(state)) return GLYPH_CONNECTING
  if (state === "failed") return GLYPH_FAILED
  return GLYPH_DISCONNECTED
}

function findConnection(connections, name) {
  var list = connections || []
  for (var i = 0; i < list.length; i++) if (list[i].name === name) return list[i]
  return null
}

// The connection that the bar's right click and the panel switch act on: an
// active one, else the last one used, else a failed one, else the only one.
function primaryConnection(connections, lastUsed) {
  var list = connections || []
  var pick = function(pred) {
    for (var i = 0; i < list.length; i++) if (pred(list[i].state)) return list[i].name
    return ""
  }
  return pick(function(s) { return s === "connected" })
    || pick(isBusy)
    || (findConnection(list, lastUsed) ? lastUsed : "")
    || pick(function(s) { return s === "failed" })
    || (list.length === 1 ? list[0].name : "")
}

// The internet bypass switch is offered for a connected connection that allows
// it, and while it is on (so it can always be switched off), as in sevpn-gui.
function bypassAvailable(c) {
  return !!c && c.state === "connected" && (c.bypassAllowed === true || c.bypass === true)
}

function stateKey(state) {
  return "state." + normalizeState(state)
}

// 3725 -> "1:02:05", 93784 -> "1d 2:03:04"
function formatDuration(seconds) {
  var s = Math.max(0, Math.floor(Number(seconds) || 0))
  var d = Math.floor(s / 86400)
  var h = Math.floor(s % 86400 / 3600)
  var m = Math.floor(s % 3600 / 60)
  var sec = s % 60
  var pad = function(n) { return n < 10 ? "0" + n : String(n) }
  var clock = h + ":" + pad(m) + ":" + pad(sec)
  return d > 0 ? d + "d " + clock : clock
}

// formatNumber(value, decimals) localizes the number (Commons.I18n.formatNumber).
function formatBytes(bytes, formatNumber) {
  var n = Number(bytes)
  if (!isFinite(n) || n < 0) return ""
  var units = ["B", "KiB", "MiB", "GiB", "TiB"]
  var i = 0
  while (n >= 1024 && i < units.length - 1) { n /= 1024; i++ }
  var decimals = i === 0 ? 0 : 1
  var fmt = formatNumber || function(v, dec) { return v.toFixed(dec) }
  return fmt(n, decimals) + " " + units[i]
}

// "%1: %2" with args in one pass, so a "%2" inside an argument stays as it is.
function format(template, args) {
  return String(template).replace(/%(\d)/g, function(m, d) {
    var i = Number(d) - 1
    return i >= 0 && i < args.length ? String(args[i]) : m
  })
}

// Tooltip text; tr(key) translates, the result goes to a plain-text sink.
function tooltip(view, tr) {
  var state = barState(view)
  var lines = [tr("title")]
  if (state === "starting" || state === "missing" || state === "outdated" || state === "unavailable" || state === "none") {
    lines.push(state === "unavailable" && view.error ? view.error : tr("bar." + state))
    return lines.join("\n")
  }
  var list = view.connections.slice(0, 8)
  for (var i = 0; i < list.length; i++) {
    var c = list[i]
    var key = c.bypass && c.state === "connected" ? "tooltip.bypass" : "tooltip.connection"
    lines.push(format(tr(key), [c.name, tr(stateKey(c.state))]))
  }
  if (view.connections.length > list.length) lines.push("…")
  return lines.join("\n")
}

if (typeof module !== "undefined") {
  module.exports = {
    MAX_LINE: MAX_LINE, MAX_CONNECTIONS: MAX_CONNECTIONS, MAX_TEXT: MAX_TEXT,
    MAX_STATUS: MAX_STATUS, MAX_ACTION_OUTPUT: MAX_ACTION_OUTPUT,
    STATUS_TIMEOUT_MS: STATUS_TIMEOUT_MS, ACTION_TIMEOUT_MS: ACTION_TIMEOUT_MS,
    EXIT_MISSING: EXIT_MISSING, EXIT_USAGE: EXIT_USAGE,
    GLYPH_CONNECTED: GLYPH_CONNECTED, GLYPH_CONNECTING: GLYPH_CONNECTING,
    GLYPH_FAILED: GLYPH_FAILED, GLYPH_DISCONNECTED: GLYPH_DISCONNECTED,
    GLYPH_VPN: GLYPH_VPN, GLYPH_OPEN: GLYPH_OPEN,
    GLYPH_SETUP: GLYPH_SETUP, GLYPH_DONE: GLYPH_DONE, GLYPH_TODO: GLYPH_TODO,
    cleanText: cleanText, validName: validName, parseMonitorLine: parseMonitorLine,
    appendBounded: appendBounded, splitBounded: splitBounded, bypassAvailable: bypassAvailable,
    parseByteCount: parseByteCount, parseStatus: parseStatus, isBusy: isBusy, isActive: isActive,
    overallState: overallState, barState: barState, setupStep: setupStep,
    shellQuote: shellQuote, setupCommand: setupCommand, barGlyph: barGlyph, stateGlyph: stateGlyph,
    findConnection: findConnection, primaryConnection: primaryConnection, stateKey: stateKey,
    formatDuration: formatDuration, formatBytes: formatBytes, format: format, tooltip: tooltip
  }
}
