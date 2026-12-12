// Run with: npm test (node --test test/*.test.js)
// Pins the Loud stage wiring in Panel.qml: the dimension must survive the
// full round trip (chip -> fxSetAmount -> fxApplyPreset JSON -> slider).
const test = require("node:test")
const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")

const panel = fs.readFileSync(path.join(__dirname, "..", "Panel.qml"), "utf8")

test("default fxStatus preset carries loud: 0", () => {
  assert.match(panel, /preset:\s*\{spatial: 0, bass: 0, night: 0, loud: 0\}/)
})

test("input list hides unplugged devices: source availability is probed and applied", () => {
  // Probe: the stock verb with the "sources" argument, under the availability deadline.
  assert.match(panel, /id:\s*sourceAvailabilityProc/)
  assert.match(panel, /Probe\.wrap\(Probe\.DEADLINE_MS\.availability,\s*\["omarchy-audio-sink-availability",\s*"sources"\]\)/)
  assert.match(panel, /onStreamFinished:\s*root\.sourceAvailability\s*=\s*Model\.parseSinkAvailability\(text\)/)
  // Applied to the input list, with the current source kept first by the model.
  assert.match(panel, /readonly property var rawAudioSources:\s*Model\.availableDevices\(candidateSources,\s*sourceAvailability,\s*source\)/)
  // Refreshed on the same 5 s open-panel timer as the sink probe.
  assert.match(panel, /if \(!sinkAvailabilityProc\.running\) sinkAvailabilityProc\.running = true\s*\n\s*if \(!sourceAvailabilityProc\.running\) sourceAvailabilityProc\.running = true/)
  assert.match(panel, /property var sourceAvailability:\s*\(\{\}\)/)
})

test("fxSetAmount composes loud with the other dimensions", () => {
  assert.match(panel, /night: fxStatus\.preset\.night \|\| 0,\s*\n\s*loud: fxStatus\.preset\.loud \|\| 0/)
})

test("fxApplyPreset serializes loud into the engine JSON — not dropped", () => {
  assert.match(panel, /JSON\.stringify\(\{spatial: p\.spatial \|\| 0, bass: p\.bass \|\| 0, night: p\.night \|\| 0, loud: p\.loud \|\| 0\}\)/)
  assert.match(panel, /\(p\.spatial \|\| p\.bass \|\| p\.night \|\| p\.loud\)/)
})

test("fxToggleLoud exists and delegates through fxSetAmount", () => {
  assert.match(panel, /function fxToggleLoud\(\)\s*\{/)
  assert.match(panel, /fxSetAmount\("loud", cur > 0 \? 0 : root\.fxLoudDefault\)/)
})

test("loud is a selectable strength dimension with a dB display", () => {
  assert.match(panel, /if \(\(p\.loud \|\| 0\) > 0\) return "loud"/)
  assert.match(panel, /if \(d === "loud"\) return "LOUDNESS"/)
  assert.match(panel, /function fxDimensionValueText\(\)/)
})

test("the LOUD chip is clickable and wired to fxToggleLoud", () => {
  assert.match(panel, /id: loudChip/)
  assert.match(panel, /onClicked: root\.fxToggleLoud\(\)/)
})

// v0.5.2 — the engine is a system component the plugin does not install. The
// panel used to render the EFFECTS section on a machine without it, with pills
// that could only fail, and to log a helper failure on every status tick.
test("the panel tracks engine presence, unknown until the first status tick", () => {
  assert.match(panel, /property string fxEngine: "unknown"/)
})

test("fx-status carries the engine marker into fxEngine, never into fxStatus", () => {
  const i = panel.indexOf("var s = root.fxParseStatus(text)")
  assert.ok(i > 0)
  const after = panel.slice(i, i + 400)
  assert.match(after, /if \(s && s\.engine\) \{\s*root\.fxEngine = String\(s\.engine\)/)
  assert.match(after, /else if \(s\) \{\s*root\.fxEngine = "ok"; root\.fxStatus = s/)
})

test("without the engine the EFFECTS section is a notice, not pills", () => {
  assert.match(panel, /visible: root\.showFxSection && root\.fxEngine !== "missing"/)
  assert.match(panel, /visible: root\.showFxSection && root\.fxEngine === "missing"/)
  assert.match(panel, /Effects engine not installed/)
})

test("a preset cannot be applied while the engine is missing", () => {
  const i = panel.indexOf("function fxApplyPreset(p) {")
  assert.match(panel.slice(i, i + 120), /if \(fxApplying \|\| fxEngine === "missing"\) return/)
})

test("the help view offers the install steps as soon as the engine is known missing", () => {
  assert.match(panel, /visible: root\.fxEngine === "missing" \|\| \(root\.doctor && root\.doctor\.engine === "missing"\)/)
})
