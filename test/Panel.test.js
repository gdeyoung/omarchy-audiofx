// Run with: npm test (node --test test/*.test.js)
// Pins the effects block in Panel.qml. The loud stage still has to survive the
// full round trip (switch -> fxSetAmount -> fxApplyPreset JSON -> the engine),
// and since v0.6.0 the block has one on/off idiom: the pills. Loudness is a
// switch on its own row, the slider's dimension is always named, and the mute
// scopes and the bypass list say what they are.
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

// v0.6.0 — the slider drives 3D, Bass or Night. Loudness has its own switch,
// so it is never the dimension and nothing sticky remembers it.
test("loudness is never the slider's dimension, and nothing sticky remembers one", () => {
  assert.doesNotMatch(panel, /return "loud"/)
  assert.doesNotMatch(panel, /LOUDNESS/)
  assert.doesNotMatch(panel, /fxLastDimension/)
  assert.match(panel, /property string fxChosenDimension: ""/)
  assert.match(panel, /function fxDimension\(\)/)
  assert.match(panel, /return Model\.fxDimension\(fxStatus\.preset, fxChosenDimension\)/)
  assert.doesNotMatch(panel, /dB"\s*\n\s*return v \+ "%"/)   // no dB branch left in the value text
})

test("the EFFECTS header has no ON badge: the pills are the on/off", () => {
  assert.doesNotMatch(panel, /id: fxBadge/)
  assert.doesNotMatch(panel, /text: "ON"\n/)
  assert.match(panel, /text: "Applying…"/)
})

test("loudness is an AccentSwitch row, not a chip in the header", () => {
  assert.doesNotMatch(panel, /id: loudChip/)
  assert.doesNotMatch(panel, /LOUD \+/)
  assert.match(panel, /id: fxLoudRow/)
  assert.match(panel, /visible: root\.fxStatus\.active\s*\n\s*width: parent\.width\s*\n\s*implicitHeight: Math\.max\(fxLoudLabel\.implicitHeight, fxLoudSwitch\.implicitHeight\)/)
  assert.match(panel, /text: "Loudness"/)
  assert.match(panel, /text: Model\.fxLoudText\(root\.fxLoudAmount\(\)\)/)
  assert.match(panel, /color: root\.fxLoudAmount\(\) > 0 \? root\.accent : Qt\.darker\(root\.barForeground, 1\.4\)/)
  assert.match(panel, /id: fxLoudSwitch/)
  assert.match(panel, /checked: root\.fxLoudAmount\(\) > 0/)
  assert.match(panel, /onToggled: root\.fxToggleLoud\(\)/)
})

test("the strength slider has an explicit dimension chooser", () => {
  assert.match(panel, /id: fxDimensionChooser/)
  assert.match(panel, /visible: root\.fxDimensionChoices\(\)\.length >= 2/)
  assert.match(panel, /choices: root\.fxDimensionChoices\(\)\.map\(function\(d\) \{ return \{ value: d\.id, label: d\.label \} \}\)/)
  assert.match(panel, /selected: root\.fxDimension\(\)/)
  assert.match(panel, /onPicked: function\(value\) \{ root\.fxChosenDimension = value \}/)
  // A preset pick starts over: the new mix leads with its own dimension.
  const pills = panel.slice(panel.indexOf("selected: root.fxActivePresetId()"), panel.indexOf("id: fxLoudRow"))
  assert.match(pills, /root\.fxChosenDimension = ""/)
  // While a preset applies, the strength stays put and is disabled, not hidden.
  assert.match(panel, /visible: root\.fxStatus\.active && root\.fxDimension\(\) !== ""\s*\n\s*width: parent\.width\s*\n\s*spacing: root\.sp\(4\)\s*\n\s*enabled: !root\.fxApplying/)
})

// v0.6.0 — the mute scopes say what they mute.
test("the header names its switch's scope: MUTE, or MUTED", () => {
  assert.match(panel, /id: muteCaption/)
  assert.match(panel, /text: root\.anyAudible \? "MUTE" : "MUTED"/)
  assert.match(panel, /color: root\.anyAudible \? Qt\.darker\(root\.barForeground, 1\.4\) : root\.accent/)
  assert.match(panel, /id: powerSwitch/)
})

test("OUTPUT and INPUT mute with a speaker glyph, not a second switch", () => {
  assert.doesNotMatch(panel, /id: outputMuteSwitch/)
  assert.doesNotMatch(panel, /id: inputMuteSwitch/)
  assert.match(panel, /id: outputMuteGlyph/)
  assert.match(panel, /text: root\.outputMuted \? "󰝟" : "󰕾"/)
  assert.match(panel, /color: root\.outputMuted \? root\.accent : root\.barForeground/)
  assert.match(panel, /id: inputMuteGlyph/)
  assert.match(panel, /text: root\.inputMuted \? "󰝟" : "󰕾"/)
  assert.match(panel, /color: root\.inputMuted \? root\.accent : root\.barForeground/)
  // The tooltips still name the side.
  assert.match(panel, /text: \(root\.outputMuted \? "Unmute " : "Mute "\) \+ "output"/)
  assert.match(panel, /text: \(root\.inputMuted \? "Unmute " : "Mute "\) \+ "input"/)
  // The glyph is small; the target is padded out to 22 units.
  const glyph = panel.slice(panel.indexOf("id: outputMuteGlyph"), panel.indexOf("id: inputMuteGlyph"))
  assert.match(glyph, /width: Math\.max\(parent\.width, Style\.space\(22\)\)/)
  assert.match(glyph, /height: Math\.max\(parent\.height, Style\.space\(22\)\)/)
  assert.match(glyph, /onClicked: root\.toggleOutputMute\(\)/)
  // The settings switch for them says the same.
  assert.match(panel, /label: "Output & input mute glyphs"/)
  assert.doesNotMatch(panel, /mute switches/)
})

test("the input level meter lives in the INPUT header, and only there", () => {
  const peaks = panel.match(/inputPeakMonitor\.peak/g) || []
  assert.equal(peaks.length, 1, "one meter, not a second one under the slider")
  assert.match(panel, /id: inputLevelMeter/)
  assert.match(panel, /width: root\.sp\(48\)\s*\n\s*height: root\.sp\(4\)/)
  assert.match(panel, /color: Util\.alpha\(root\.barForeground, 0\.18\)/)
  assert.match(panel, /opacity: root\.inputMuted \? 0\.35 : 1\.0/)
  assert.match(panel, /Behavior on width \{ NumberAnimation \{ duration: 70 \} \}/)
  assert.match(panel, /text: "Input level"/)
})

test("the bypass list is a set of removable chips with a hint", () => {
  assert.match(panel, /id: fxBypassFlow/)
  assert.match(panel, /model: root\.fxStatus\.excluded \|\| \[\]/)
  assert.match(panel, /text: bypassChip\.modelData \+ "  󰅖"/)
  assert.match(panel, /color: bypassMouse\.containsMouse \? root\.hoverFill : Util\.alpha\(root\.barForeground, 0\.08\)/)
  assert.match(panel, /border\.color: Util\.alpha\(root\.barForeground, 0\.25\)/)
  assert.match(panel, /onClicked: root\.fxRemoveExcluded\(bypassChip\.modelData\)/)
  assert.match(panel, /text: "Tap a chip to let that app through effects again\."/)
  assert.match(panel, /text: "Nothing bypassed — tap a stream's FX chip below"/)
  assert.doesNotMatch(panel, /Bypassed: /)
})

test("fxSetExcluded sends a given list to the engine in apps mode", () => {
  const i = panel.indexOf("function fxSetExcluded(list) {")
  assert.ok(i > 0)
  const body = panel.slice(i, panel.indexOf("function fxRemoveExcluded", i))
  assert.match(body, /fxRulesProc\.modeArg = "apps"/)
  assert.match(body, /fxRulesProc\.excludedJson = JSON\.stringify\(list\)/)
  assert.doesNotMatch(body, /Steam/, "the list goes out as given: no prefill")
})

test("the step hint says what it steps, at AA contrast", () => {
  assert.doesNotMatch(panel, /text: "scroll · keys"/)
  assert.match(panel, /text: "per scroll notch · key press"/)
  const hint = panel.slice(panel.indexOf('id: footerStepLabel'), panel.indexOf("columns: 4"))
  assert.match(hint, /color: Qt\.darker\(root\.barForeground, 1\.4\)/)
  assert.doesNotMatch(hint, /opacity: 0\.4/)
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
