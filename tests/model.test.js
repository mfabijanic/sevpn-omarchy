const test = require("node:test")
const assert = require("node:assert/strict")
const M = require("../Model.js")

const line = (connections) => JSON.stringify({ available: true, connections })
const conn = (name, state, extra) => Object.assign({ name, state, server: "vpn.example.com", hub: "HUB", interface: "vpn_" + name, error: null }, extra || {})

test("parses monitor lines", () => {
  const v = M.parseMonitorLine(line([conn("office", "connected"), conn("home", "disconnected")]))
  assert.equal(v.available, true)
  assert.equal(v.connections.length, 2)
  assert.deepEqual(v.connections[0], { name: "office", state: "connected", server: "vpn.example.com", hub: "HUB", interface: "vpn_office", error: "", bypass: false, bypassAllowed: false })
})

test("daemon unavailable", () => {
  const v = M.parseMonitorLine('{"available":false,"error":"The sevpn service is not running"}')
  assert.deepEqual(v, { available: false, error: "The sevpn service is not running", connections: [] })
  assert.equal(M.barState(Object.assign({ tool: "ok" }, v)), "unavailable")
})

test("rejects garbage and oversized input", () => {
  for (const bad of ["", "nope", "[]", "{}", '{"available":"yes"}', '{"available":true}', "x".repeat(M.MAX_LINE + 1)]) {
    assert.equal(M.parseMonitorLine(bad), null, bad.slice(0, 20))
  }
})

test("drops connections with invalid names and limits the count", () => {
  const many = Array.from({ length: 50 }, (_, i) => conn("c" + i, "disconnected"))
  assert.equal(M.parseMonitorLine(line(many)).connections.length, M.MAX_CONNECTIONS)
  const v = M.parseMonitorLine(line([conn("../etc", "connected"), conn("-x y", "connected"), conn("", "connected"), { name: 5 }, conn("ok", "weird")]))
  assert.deepEqual(v.connections.map((c) => [c.name, c.state]), [["ok", "disconnected"]])
})

test("markup-shaped and control characters stay inert text", () => {
  const evil = '<img src="https://example.invalid/tracker">'
  const v = M.parseMonitorLine(line([conn("a", "failed", { server: evil, error: { code: "x", message: "bad\n<b>x</b>\u0007" } })]))
  assert.equal(v.connections[0].server, evil)
  assert.equal(v.connections[0].error, "bad <b>x</b>")
  assert.equal(M.validName(evil), false)
  const tip = M.tooltip(Object.assign({ tool: "ok" }, M.parseMonitorLine('{"available":false,"error":"' + "y".repeat(500) + '"}')), (k) => k)
  assert.ok(tip.length < M.MAX_TEXT + 20)
})

test("overall state priority", () => {
  const c = (...states) => states.map((s, i) => ({ name: "c" + i, state: s }))
  assert.equal(M.overallState(c("disconnected", "failed", "connected")), "connected")
  assert.equal(M.overallState(c("failed", "reconnecting")), "connecting")
  assert.equal(M.overallState(c("disconnected", "failed")), "failed")
  assert.equal(M.overallState(c("disconnected")), "disconnected")
  assert.equal(M.overallState([]), "none")
})

test("bar state and glyphs", () => {
  assert.equal(M.barState({ tool: "starting" }), "starting")
  assert.equal(M.barState({ tool: "missing" }), "missing")
  assert.equal(M.barState({ tool: "outdated" }), "outdated")
  assert.equal(M.barState({ tool: "ok", available: true, connections: [{ name: "a", state: "configuring" }] }), "connecting")
  assert.equal(M.barGlyph("connected"), M.GLYPH_CONNECTED)
  assert.equal(M.barGlyph("connecting"), M.GLYPH_CONNECTING)
  assert.equal(M.barGlyph("failed"), M.GLYPH_FAILED)
  assert.equal(M.barGlyph("missing"), M.GLYPH_FAILED)
  assert.equal(M.barGlyph("unavailable"), M.GLYPH_DISCONNECTED)
  assert.equal(M.GLYPH_CONNECTED.codePointAt(0), 0xF099D)
  assert.equal(M.GLYPH_CONNECTED.length, 2)
})

test("primary connection", () => {
  const list = [{ name: "a", state: "disconnected" }, { name: "b", state: "failed" }, { name: "c", state: "disconnected" }]
  assert.equal(M.primaryConnection(list, ""), "b")
  assert.equal(M.primaryConnection(list, "c"), "c")
  assert.equal(M.primaryConnection(list, "gone"), "b")
  assert.equal(M.primaryConnection([{ name: "x", state: "disconnected" }], ""), "x")
  assert.equal(M.primaryConnection([{ name: "x", state: "disconnected" }, { name: "y", state: "disconnected" }], ""), "")
  assert.equal(M.primaryConnection(list.concat([{ name: "d", state: "connecting" }]), "c"), "d")
  assert.equal(M.primaryConnection([{ name: "d", state: "connecting" }, { name: "e", state: "connected" }], ""), "e")
})

test("parses status json", () => {
  const s = M.parseStatus(JSON.stringify({
    name: "office", state: "connected", error: null, interface: "vpn_office", connected_since: 1700000000,
    session: { server: "vpn.example.com", protocol: "Standard TCP/IP (IPv4)", bytes_sent: "42,877,170 bytes", bytes_received: "1,024 bytes" },
    net: { addresses: ["10.0.0.2/24", "2001:db8::2/64", "<i>x</i>"] }, killswitch: false, ipv6_leak_blocked: true
  }))
  assert.equal(s.bytesSent, 42877170)
  assert.equal(s.bytesReceived, 1024)
  assert.equal(s.connectedSince, 1700000000)
  assert.deepEqual(s.addresses, ["10.0.0.2/24", "2001:db8::2/64", "<i>x</i>"])
  assert.equal(s.ipv6LeakBlocked, true)
  assert.equal(s.killswitch, false)
  assert.equal(M.parseStatus("{}"), null)
  assert.equal(M.parseStatus("garbage"), null)
  assert.equal(M.parseStatus(JSON.stringify({ name: "a" })).connectedSince, 0)
})

test("formatting", () => {
  assert.equal(M.formatDuration(0), "0:00:00")
  assert.equal(M.formatDuration(3725), "1:02:05")
  assert.equal(M.formatDuration(93784), "1d 2:03:04")
  assert.equal(M.formatDuration(-5), "0:00:00")
  assert.equal(M.formatBytes(512), "512 B")
  assert.equal(M.formatBytes(42877170), "40.9 MiB")
  assert.equal(M.formatBytes(42877170, (v, d) => v.toFixed(d).replace(".", ",")), "40,9 MiB")
  assert.equal(M.formatBytes(NaN), "")
  assert.ok(Number.isNaN(M.parseByteCount("n/a")))
})

test("tooltip", () => {
  const tr = (k) => ({ "title": "SoftEther VPN", "tooltip.connection": "%1: %2", "state.connected": "Connected", "state.failed": "Failed", "bar.missing": "missing" })[k] || k
  const view = { tool: "ok", available: true, connections: [{ name: "office", state: "connected" }, { name: "home", state: "failed" }] }
  assert.equal(M.tooltip(view, tr), "SoftEther VPN\noffice: Connected\nhome: Failed")
  assert.equal(M.tooltip({ tool: "missing" }, tr), "SoftEther VPN\nmissing")
  // A "%2" inside a name is not substituted again.
  const odd = { tool: "ok", available: true, connections: [{ name: "a%2b", state: "connected" }] }
  assert.equal(M.tooltip(odd, tr), "SoftEther VPN\na%2b: Connected")
})

test("catalogs cover the keys the model and panel use", () => {
  const fs = require("node:fs")
  const path = require("node:path")
  const dir = path.join(__dirname, "..", "i18n")
  const en = JSON.parse(fs.readFileSync(path.join(dir, "en.json"), "utf8"))
  const qml = fs.readFileSync(path.join(__dirname, "..", "Panel.qml"), "utf8")
  const used = new Set([...qml.matchAll(/strings\.t\("([^"]+)"\)/g)].map((m) => m[1]))
  for (const s of ["disconnected", "connecting", "configuring", "connected", "reconnecting", "disconnecting", "failed"]) used.add(M.stateKey(s))
  for (const s of ["starting", "missing", "outdated", "unavailable", "none"]) used.add("bar." + s)
  used.add("tooltip.connection")
  used.add("tooltip.bypass")
  for (const key of used) assert.ok(key in en, "missing in en.json: " + key)
  for (const file of fs.readdirSync(dir)) {
    const cat = JSON.parse(fs.readFileSync(path.join(dir, file), "utf8"))
    assert.deepEqual(Object.keys(cat).sort(), Object.keys(en).sort(), file)
  }
})

test("collects chunked output up to a limit", () => {
  let r = M.appendBounded("", "abc", 5)
  assert.deepEqual(r, { text: "abc", overflow: false })
  r = M.appendBounded(r.text, "def", 5)
  assert.deepEqual(r, { text: "abcde", overflow: true })
  assert.deepEqual(M.appendBounded(null, undefined, 5), { text: "", overflow: false })
  assert.equal(M.appendBounded("", "x".repeat(10 * M.MAX_ACTION_OUTPUT), M.MAX_ACTION_OUTPUT).text.length, M.MAX_ACTION_OUTPUT)
})

test("splits chunked lines and drops oversized ones", () => {
  const feed = (chunks, max) => {
    let state = null
    const out = []
    for (const c of chunks) {
      const r = M.splitBounded(state, c, max)
      state = r.state
      out.push(...r.lines)
    }
    return { out, state }
  }
  assert.deepEqual(feed(["a", "b\nc", "d\n", "\n"], 10).out, ["ab", "cd", ""])
  // A line that grows past the limit over several chunks is dropped up to its
  // newline, and nothing of it is kept meanwhile.
  const long = feed(["ok\n12345", "67890", "abc", "def\nnext\n"], 8)
  assert.deepEqual(long.out, ["ok", "next"])
  const mid = feed(["x".repeat(20), "y".repeat(20)], 8)
  assert.deepEqual(mid.out, [])
  assert.deepEqual(mid.state, { buffer: "", discarding: true })
  assert.deepEqual(feed(["123456789\nshort\n"], 8).out, ["short"])
  assert.deepEqual(feed(["12345678\n"], 8).out, ["12345678"])
  // An unfinished line stays buffered for the next chunk.
  assert.deepEqual(feed(["par"], 8).state, { buffer: "par", discarding: false })
})

test("internet bypass fields", () => {
  const v = M.parseMonitorLine(line([
    conn("office", "connected", { bypass_allowed: true, bypass: true }),
    conn("home", "connected", { bypass_allowed: "yes", bypass: 1 }),
    conn("old", "connected")
  ]))
  assert.deepEqual(v.connections.map((c) => [c.bypassAllowed, c.bypass]), [[true, true], [false, false], [false, false]])
  const s = M.parseStatus(JSON.stringify({ name: "office", killswitch: true, bypass: true }))
  assert.equal(s.bypass, true)
  assert.equal(s.killswitch, true)
  assert.equal(M.parseStatus(JSON.stringify({ name: "office" })).bypass, false)
})

test("internet bypass availability", () => {
  const c = (state, bypassAllowed, bypass) => ({ name: "a", state, bypassAllowed, bypass })
  assert.equal(M.bypassAvailable(c("connected", true, false)), true)
  assert.equal(M.bypassAvailable(c("connected", false, true)), true)
  assert.equal(M.bypassAvailable(c("connected", false, false)), false)
  assert.equal(M.bypassAvailable(c("connecting", true, false)), false)
  assert.equal(M.bypassAvailable(c("disconnected", true, true)), false)
  assert.equal(M.bypassAvailable(null), false)
})

test("tooltip marks the internet bypass", () => {
  const tr = (k) => ({ "title": "T", "tooltip.connection": "%1: %2", "tooltip.bypass": "%1: %2 · bypass", "state.connected": "Connected", "state.disconnected": "Off" })[k] || k
  const view = { tool: "ok", available: true, connections: [
    { name: "office", state: "connected", bypass: true }, { name: "home", state: "disconnected", bypass: true }] }
  assert.equal(M.tooltip(view, tr), "T\noffice: Connected · bypass\nhome: Off")
})

test("setup step follows the first missing piece", () => {
  const view = (tool, available, connections) => ({ tool, available, connections })
  assert.equal(M.setupStep(null), "")
  assert.equal(M.setupStep(view("starting", false, [])), "")
  assert.equal(M.setupStep(view("missing", false, [])), "install")
  assert.equal(M.setupStep(view("outdated", false, [])), "update")
  assert.equal(M.setupStep(view("ok", false, [])), "service")
  assert.equal(M.setupStep(view("ok", true, [])), "connection")
  assert.equal(M.setupStep(view("ok", true, [{ name: "a", state: "disconnected" }])), "")
})

test("the setup command survives any path in bash -c", () => {
  const { execFileSync } = require("node:child_process")
  for (const path of ["/home/u/.config/omarchy/plugins/x/bin/sevpn-setup", "/tmp/a b/it's $(id) `x` \"q\";&|<>*?"]) {
    const quoted = M.shellQuote(path)
    // printf receives exactly one argument, unchanged.
    assert.equal(execFileSync("bash", ["-c", "printf '%s|' " + quoted]).toString(), path + "|")
  }
  assert.equal(M.setupCommand("/p/q"), "bash '/p/q' --step all")
})
