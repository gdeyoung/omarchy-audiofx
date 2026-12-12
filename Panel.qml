import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import qs.Ui
import qs.Commons
import "Model.js" as Model
import "Copy.js" as Copy
import "Probe.js" as Probe

Panel {
  id: root
  moduleName: "gdeyoung.audiofx"
  ipcTarget: "gdeyoung.audiofx"

  readonly property var sink: Pipewire.defaultAudioSink
  readonly property var source: Pipewire.defaultAudioSource
  readonly property var nodes: Pipewire.nodes ? Pipewire.nodes.values : []
  readonly property var mprisPlayers: Mpris.players ? Mpris.players.values : []
  readonly property var mediaService: bar?.shell?.firstPartyServiceFor("omarchy.media")
  readonly property var activeMediaPlayer: mediaService ? mediaService.activePlayer : null

  // `bar` (the live bar config the stock Panel base injects) is null until
  // the bar attaches and again during style refreshes; the panel's color and
  // font bindings go through these guards and fall back to the theme then.
  readonly property color barForeground: bar ? bar.foreground : Color.foreground
  readonly property string barFontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property var candidateSinks: {
    var list = []
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i]
      if (n && n.isSink && !n.isStream) list.push(n)
    }
    return list
  }

  readonly property var candidateSources: {
    var list = []
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i]
      if (n && !n.isSink && !n.isStream && isAudioSource(n)) {
        var name = n.name || ""
        if (name === "quickshell") continue
        list.push(n)
      }
    }
    return list
  }

  readonly property var candidateStreams: {
    var list = []
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i]
      if (!n || !n.isStream || !isPlaybackStream(n)) continue
      // A tuning's output is a playback stream too, but it is the processing
      // itself rather than an application, so it does not belong in the list.
      if (String(n.name || "").indexOf("omarchy_speaker_tuning") === 0) continue
      // Same for the audiofx chain's own playback stream.
      if (String(n.name || "").indexOf("gdy_audiofx") === 0) continue
      list.push(n)
    }
    return list
  }

  property var sinkAvailability: ({})
  property bool sinkAvailabilityLoaded: false
  // Port availability for inputs: a headset microphone reports its port
  // unavailable while nothing is plugged in (stock 4.6 behavior).
  property var sourceAvailability: ({})

  // Identify true playback streams without reading node.properties here:
  // PwNode.properties is invalid until the node is bound, and reading it while
  // capture streams are appearing (for example, when Voxtype starts recording)
  // can destabilize Quickshell's Pipewire service. Quickshell versions differ
  // in how `type` is exposed (media.class, enum name, or numeric enum), but
  // playback streams consistently accept audio input from clients and publish
  // `isSink: true`; capture streams publish as stream sources.
  function isPlaybackStream(node) {
    return Model.isPlaybackStream(node)
  }

  function isAudioSource(node) {
    return Model.isAudioSource(node)
  }

  property var cachedAudioSinks: []
  property var cachedAudioSources: []

  readonly property var rawAudioSinks: {
    var list = []
    for (var i = 0; i < candidateSinks.length; i++)
      if (sinkAvailable(candidateSinks[i])) list.push(candidateSinks[i])
    if (sink && list.indexOf(sink) < 0) list.unshift(sink)
    return list
  }

  readonly property var rawAudioSources: Model.availableDevices(candidateSources, sourceAvailability, source)

  readonly property var audioSinks: rawAudioSinks.length > 0 ? rawAudioSinks : cachedAudioSinks
  readonly property var audioSources: rawAudioSources.length > 0 ? rawAudioSources : cachedAudioSources

  readonly property var audioStreams: {
    var list = []
    for (var i = 0; i < candidateStreams.length; i++)
      if (candidateStreams[i].audio) list.push(candidateStreams[i])
    return list
  }

  // Feed Repeaters with panel-local snapshots instead of the live PipeWire
  // model. PipeWire can remove nodes while Quickshell is dispatching the
  // removal signal; rebuilding a Repeater from that signal path has crashed
  // in Quickshell's PipeWire service. The snapshot timer lets that mutation
  // settle first, and closed panels keep their repeaters detached entirely.
  property var displayAudioSinks: []
  property var displayAudioSources: []
  property var displayAudioStreams: []

  // A DSP sink -- a speaker tuning, or EasyEffects -- can be the selected output
  // without being where loudness lives: changing its volume alters the level going
  // *into* the processing, so the slider would move while the speakers did not,
  // and on a chain with a limiter it would change the tone as well.
  //
  // omarchy-audio-output-sink resolves the *current* default output through any
  // such sink to the physical one, which is the same definition the volume keys
  // and the output switcher use. Resolving the default (rather than "whatever a
  // tuning fronts") is what keeps this correct when headphones or HDMI are
  // selected while a tuning still exists.
  property string volumeSinkName: ""

  // ---- Display settings (shell.json, set from the gear view) ----
  readonly property string density: String(setting("density", "normal"))
  readonly property real densityScale: Model.densityScale(density)
  readonly property string fontSize: String(setting("fontSize", "normal"))
  readonly property string accentChoice: String(setting("accent", "theme"))
  readonly property string repoUrl: "https://github.com/gdeyoung/omarchy-audiofx"
  property string version: ""

  // The version shown in the header comes from this plugin's manifest, so it
  // cannot drift from the release.
  FileView {
    path: Qt.resolvedUrl("manifest.json")
    printErrors: false
    onLoaded: root.version = Model.manifestVersion(text())
  }

  AccentSource {
    id: accentSource
    choice: root.accentChoice
  }

  // The colour the panel highlights with (sliders, switches, bars, stripes and
  // chosen options): the theme's accent unless one is picked in settings.
  readonly property color accent: accentSource.value
  // Text shrinks half as fast as spacing so compact stays readable, then the
  // font size setting scales it on top.
  readonly property real fontScale: (0.5 + 0.5 * densityScale) * Model.fontSizeScale(fontSize)
  readonly property real fontTitle: Math.round(Style.font.title * fontScale)
  readonly property real fontBody: Math.round(Style.font.body * fontScale)
  readonly property real fontCaption: Math.max(9, Math.round(Style.font.caption * fontScale))
  readonly property real fontDisplay: Math.round(Style.font.display * fontScale)
  readonly property bool showPlayingBars: Model.settingBool(setting("showPlayingBars", true), true)
  readonly property bool showRouting: Model.settingBool(setting("showRouting", true), true)
  readonly property bool showDisabled: Model.settingBool(setting("showDisabled", true), true)
  readonly property bool showSectionMutes: Model.settingBool(setting("showSectionMutes", true), true)
  readonly property bool showStepFooter: Model.settingBool(setting("showStepFooter", true), true)
  readonly property bool showHeaderInfo: Model.settingBool(setting("showHeaderInfo", true), true)
  readonly property bool showFxSection: Model.settingBool(setting("showFxSection", true), true)
  property bool settingsOpen: false
  property bool helpOpen: false
  property var doctor: null        // parsed fx-doctor JSON, or null before a run
  property bool doctorRunning: false

  // Style.space scaled by the chosen density.
  function sp(px) {
    return Style.space(px * densityScale)
  }

  function setSetting(key, value) {
    Quickshell.execDetached(["omarchy", "bar", "set", "gdeyoung.audiofx", key, JSON.stringify(value), "--json"])
  }

  // Carry sub-notch touchpad deltas between wheel events.
  property real wheelAccumulator: 0

  // Percent one volume step changes: the bar icon's scroll wheel, the panel
  // sliders, h/l in the panel, and (through `audiofx volume`) the volume keys. Set with
  // `omarchy bar set gdeyoung.audiofx scrollStep 2 --json` or from the panel footer.
  readonly property var scrollStepChoices: [1, 2, 5, 10]
  readonly property int scrollStep: Math.max(1, Math.min(25, parseInt(setting("scrollStep", 5), 10) || 5))

  function setScrollStep(percent) {
    Quickshell.execDetached(["omarchy", "bar", "set", "gdeyoung.audiofx", "scrollStep", String(percent), "--json"])
  }

  readonly property var volumeSink: {
    if (volumeSinkName === "" || !sink) return sink
    if (volumeSinkName === String(sink.name)) return sink
    for (var i = 0; i < nodes.length; i++) {
      var n = nodes[i]
      if (n && n.isSink && !n.isStream && String(n.name) === volumeSinkName && n.audio)
        return n
    }
    return sink
  }

  // Re-resolve whenever the selected output changes; the timer below is only a
  // safety net for the tuning being applied or removed underneath us.
  onSinkChanged: resolveVolumeSink()

  function resolveVolumeSink() {
    if (!volumeSinkProc.running) volumeSinkProc.running = true
  }

  readonly property real outputVolume: volumeSink && volumeSink.audio ? volumeSink.audio.volume : 0
  readonly property bool outputMuted: volumeSink && volumeSink.audio ? volumeSink.audio.muted : false
  readonly property real inputVolume: source && source.audio ? source.audio.volume : 0
  readonly property bool inputMuted: source && source.audio ? source.audio.muted : false

  onRawAudioSinksChanged: if (rawAudioSinks.length > 0) cachedAudioSinks = rawAudioSinks
  onRawAudioSourcesChanged: if (rawAudioSources.length > 0) cachedAudioSources = rawAudioSources

  // Single cursor model shared by keyboard and mouse. Sections:
  //   "output"  — output slider + sink device list
  //   "input"   — input slider + source device list
  //   "streams" — per-app playback streams
  //   "disabled" — devices disabled from this panel; -1 is the Show/Hide
  //                field, rows appear once it is open (Enter re-enables)
  // selectedIndex semantics within a section:
  //   -1            → on the slider row (h/l adjusts volume, m/Enter mute)
  //   0..N-1        → on the Nth device/stream row
  // Visuals derive from hasCursor/current via CursorSurface, never
  // from containsMouse — that's what keeps the highlight unique across
  // keyboard + mouse like wifi does.
  property string focusSection: "output"
  property int selectedIndex: -1
  property bool cursorActive: false

  // "header" is a virtual section for the hero output mute toggle; it sits
  // above the output section so the speaker can be muted from the keyboard.
  readonly property bool headerHasCursor: cursorActive && focusSection === "header"
  // Only channels that actually exist get a vote. A box with no default source
  // would otherwise report "input unmuted" forever, leaving the hero switch
  // able to mute but never to unmute.
  readonly property bool hasOutput: !!(volumeSink && volumeSink.audio)
  readonly property bool hasInput: !!(source && source.audio)
  readonly property bool anyAudible: (hasOutput && !outputMuted) || (hasInput && !inputMuted)
  readonly property string toggleHint: anyAudible ? "Mute" : "Unmute"

  readonly property color hoverFill: bar
    ? Style.hoverFillFor(bar.foreground, Color.accent)
    : "transparent"
  readonly property color selectedFill: bar
    ? Style.selectedFillFor(bar.foreground, Color.accent)
    : "transparent"

  function sectionCount(section) {
    if (section === "output") return displayAudioSinks.length
    if (section === "input") return displayAudioSources.length
    if (section === "streams") return displayAudioStreams.length
    if (section === "disabled") return disabledExpanded ? disabledDevices.length : 0
    return 0
  }

  function sectionVisible(section) {
    if (section === "output") return true
    if (section === "input") return displayAudioSources.length > 0 || !!source
    if (section === "streams") return displayAudioStreams.length > 0
    if (section === "disabled") return disabledDevices.length > 0
    return false
  }

  function sectionHasSlider(section) {
    if (section === "output") return true
    if (section === "input") return !!source
    if (section === "disabled") return true  // index -1 is the Show/Hide field
    return false  // stream rows carry their own sliders inline; not a section-level slider
  }

  // Order of visible sections, recomputed reactively so dropping a section
  // (e.g. no input devices) doesn't leave the cursor pointing at it.
  readonly property var visibleSections: {
    var list = []
    if (sectionVisible("output")) list.push("output")
    if (sectionVisible("input")) list.push("input")
    if (sectionVisible("streams")) list.push("streams")
    if (sectionVisible("disabled")) list.push("disabled")
    return list
  }

  function moveCursor(delta) {
    var sections = visibleSections
    if (sections.length === 0) return
    if (focusSection === "header") {
      if (delta > 0) { focusSection = sections[0]; selectedIndex = sectionHasSlider(sections[0]) ? -1 : 0 }
      return
    }
    var sIdx = sections.indexOf(focusSection)
    if (sIdx < 0) { focusSection = sections[0]; selectedIndex = sectionHasSlider(focusSection) ? -1 : 0; return }

    var idx = selectedIndex
    var max = sectionCount(focusSection) - 1  // last device index
    var hasSlider = sectionHasSlider(focusSection)
    var floor = hasSlider ? -1 : 0  // -1 = slider row

    if (delta > 0) {
      if (idx < max) { selectedIndex = idx + 1; return }
      // Fall through to next section.
      if (sIdx < sections.length - 1) {
        focusSection = sections[sIdx + 1]
        selectedIndex = sectionHasSlider(focusSection) ? -1 : 0
      }
    } else {
      if (idx > floor) { selectedIndex = idx - 1; return }
      // Escape upward.
      if (sIdx > 0) {
        focusSection = sections[sIdx - 1]
        var prevMax = sectionCount(focusSection) - 1
        selectedIndex = prevMax >= 0 ? prevMax : (sectionHasSlider(focusSection) ? -1 : 0)
      } else {
        focusSection = "header"
      }
    }
  }

  // Adjust the slider associated with the focused section. Output and
  // input sliders are real volume controls; on stream rows h/l adjusts
  // that stream's volume (so keyboard parity with the inline slider).
  // For device rows (selectedIndex >= 0 in output/input) h/l is a no-op
  // — the cursor is on a discrete row, not on the slider, and silently
  // moving the global slider would surprise the user.
  function adjustVolume(delta) {
    if (focusSection === "output" && selectedIndex === -1) {
      setOutputVolume(outputVolume + delta)
      return
    }
    if (focusSection === "input" && selectedIndex === -1) {
      setInputVolume(inputVolume + delta)
      return
    }
    if (focusSection === "streams" && selectedIndex >= 0 && selectedIndex < displayAudioStreams.length) {
      var s = displayAudioStreams[selectedIndex]
      if (s && s.audio) s.audio.volume = Math.max(0, Math.min(1.5, s.audio.volume + delta))
    }
  }

  // Enter/Space: activate whatever the cursor is on.
  function activateCursor() {
    if (focusSection === "header") { toggleAllMuted(); return }
    if (focusSection === "output") {
      if (selectedIndex === -1) { toggleOutputMute(); return }
      var sink = displayAudioSinks[selectedIndex]
      if (sink) setDefaultSink(sink)
      return
    }
    if (focusSection === "input") {
      if (selectedIndex === -1) { toggleInputMute(); return }
      var src = displayAudioSources[selectedIndex]
      if (src) setDefaultSource(src)
      return
    }
    if (focusSection === "streams" && selectedIndex >= 0) {
      var st = displayAudioStreams[selectedIndex]
      if (st && st.audio) st.audio.muted = !st.audio.muted
      return
    }
    if (focusSection === "disabled" && selectedIndex === -1) disabledExpanded = !disabledExpanded
    else if (focusSection === "disabled" && selectedIndex >= 0 && selectedIndex < disabledDevices.length)
      enableDevice(disabledDevices[selectedIndex])
  }

  onOpenedChanged: {
    if (opened) {
      refreshDisplayAudioModels()
      refreshHelperState()
      expandedStreamId = -1
      disabledExpanded = false
      settingsOpen = false
      focusSection = "output"
      selectedIndex = -1  // first keyboard cursor reveal starts on the output slider
      cursorActive = false
      Qt.callLater(resetScroll)
    } else {
      clearDisplayAudioModels()
    }
  }

  // Clamp / repair the cursor whenever any list refreshes underneath us.
  onAudioSinksChanged: scheduleDisplayAudioModelRefresh()
  onAudioSourcesChanged: scheduleDisplayAudioModelRefresh()
  onAudioStreamsChanged: {
    scheduleDisplayAudioModelRefresh()
    if (hasPins) pinApplyTimer.restart()
  }

  function listSnapshot(list) {
    return Model.listSnapshot(list)
  }

  function refreshDisplayAudioModels() {
    if (!opened) return
    displayAudioSinks = listSnapshot(audioSinks)
    displayAudioSources = listSnapshot(audioSources)
    displayAudioStreams = listSnapshot(audioStreams)
    streamsRefreshTimer.restart()
    clampCursor()
  }

  function scheduleDisplayAudioModelRefresh() {
    if (!opened) return
    audioModelRefreshTimer.restart()
  }

  function clearDisplayAudioModels() {
    audioModelRefreshTimer.stop()
    displayAudioSinks = []
    displayAudioSources = []
    displayAudioStreams = []
  }

  // Keep the keyboard-focused row inside the visible viewport of the
  // ScrollView. Each cursor target (slider rows, SinkRow, SourceRow,
  // StreamRow) calls this when it gains hasCursor. Without it, j/k can
  // walk the selection off-screen — wifi uses ListView.positionViewAtIndex
  // for this; we don't have that affordance with a multi-section Column.
  function resetScroll() {
    if (!scrollArea) return
    var flick = scrollArea.contentItem
    if (flick && flick.contentY !== undefined) flick.contentY = 0
  }

  function ensureCursorVisible(item) {
    if (!item || !scrollArea) return
    var flick = scrollArea.contentItem
    if (!flick || flick.contentY === undefined) return
    // Stock snapped to the top whenever the overflow was under
    // root.sp(24), or whenever the cursor touched the output slider.
    // Hover handlers pass through the output slider on their way to a row,
    // and this panel's extra sections overflow only a little, so both made
    // the footer unreachable. Only move when the row is out of view.
    var pt = item.mapToItem(flick.contentItem || flick, 0, 0)
    var target = Model.scrollTargetFor({
      top: pt.y,
      bottom: pt.y + (item.height || 0),
      viewTop: flick.contentY,
      viewHeight: flick.height,
      maxY: Math.max(0, (flick.contentHeight || 0) - flick.height),
      margin: 6
    })
    // Revealing the output slider shows the header above it too.
    if (target !== flick.contentY && root.focusSection === "output" && root.selectedIndex === -1) target = 0
    flick.contentY = target
  }


  function clampCursor() {
    var sections = visibleSections
    if (!sections || !sections.length) return
    // "header" is virtual and never appears in visibleSections, so it has to
    // be let through: muting republishes the PipeWire snapshot, and clamping
    // would knock the cursor off the hero switch on every toggle.
    if (focusSection === "header") return
    if (sections.indexOf(focusSection) < 0) {
      focusSection = visibleSections[0]
      selectedIndex = sectionHasSlider(focusSection) ? -1 : 0
      return
    }
    var count = sectionCount(focusSection)
    var hasSlider = sectionHasSlider(focusSection)
    var floor = hasSlider ? -1 : 0
    if (selectedIndex > count - 1) selectedIndex = Math.max(floor, count - 1)
    if (selectedIndex < floor) selectedIndex = floor
  }

  function outputIcon(volume) {
    // Match the old Waybar pulseaudio glyph set. The Material Design speaker
    // icons render visually smaller in JetBrainsMono Nerd Font.
    if (!sink || !sink.audio) return ""
    if (isHeadphones(sink)) return "󰋋"
    if (outputMuted) return ""
    var v = volume === undefined ? outputVolume : volume
    if (v >= 0.67) return ""
    if (v >= 0.34) return ""
    if (v > 0) return ""
    return ""
  }

  function setOutputVolume(v) {
    if (!volumeSink || !volumeSink.audio) return outputVolume
    var volume = Math.max(0, Math.min(1, v))
    volumeSink.audio.volume = volume
    return volume
  }

  // Mute writes must land on every link between the apps and the speakers.
  // With the FX engine active, volumeSink resolves to the *physical* sink the
  // chain feeds — but a stale node list can drop that resolution back to the
  // virtual one, in which case an unmute flips the virtual sink and a muted
  // physical sink keeps the machine silent with no visible state to fix.
  // Writing both ends makes mute/unmute unambiguous; volume still moves only
  // the resolved sink so DSP levels stay untouched.
  function applyOutputMute(muted) {
    if (volumeSink && volumeSink.audio) volumeSink.audio.muted = muted
    var resolved = volumeSink ? String(volumeSink.name) : ""
    if (sink && sink.audio && String(sink.name) !== resolved) sink.audio.muted = muted
  }

  function showVolumeOsd(volume) {
    if (!bar || !bar.shell) return
    bar.shell.summon("omarchy.osd", JSON.stringify({
      icon: outputIcon(volume),
      value: Math.round(volume * 100)
    }))
  }

  function setInputVolume(v) {
    if (!source || !source.audio) return
    source.audio.volume = Math.max(0, Math.min(1, v))
  }

  function toggleOutputMute() {
    applyOutputMute(!outputMuted)
  }

  function toggleInputMute() {
    if (source && source.audio) source.audio.muted = !source.audio.muted
  }

  // The hero switch is the whole panel's on/off, so it carries both channels
  // at once. It reads as on while anything is still audible, which keeps
  // muting a single channel from the row below flipping the master switch.
  function toggleAllMuted() {
    var mute = anyAudible
    if (hasOutput) applyOutputMute(mute)
    if (hasInput && source && source.audio) source.audio.muted = mute
  }

  function setDefaultSink(node) {
    if (!node) return
    Pipewire.preferredDefaultAudioSink = node
    // Unlike omarchy-audio-output-set-default, the helper leaves streams that
    // were routed to a specific output where they are.
    if (node.id !== undefined && node.name)
      runHelper(["set-default-sink", String(node.id), String(node.name)])
  }

  // ---- Device disabling and per-app routing ----
  // Both go through bin/audiofx: disabling switches the device's card
  // profile; routing sets target.object in the default metadata.
  readonly property string helperPath: decodeURIComponent(
    String(Qt.resolvedUrl("bin/audiofx")).replace(/^file:\/\//, ""))

  property var disabledDevices: []  // [{ name, kind, label }]
  property bool disabledExpanded: false
  property var streamInfo: ({})     // stream node id -> { current, routed } sink names
  property int expandedStreamId: -1

  // Route and pin commands run one at a time, in click order, through this
  // queue: nothing is dropped, and pins and routes are re-read once each
  // command has finished rather than after a guessed delay. The helper's lock
  // still keeps the two panel instances (one per monitor) apart. Its per-tool
  // limits use timeout --foreground, so the outer deadline is the only process
  // group owner and no route child outlives the queued run that started it.
  property var helperQueue: []

  // Set for a few seconds when a helper command exits non-zero, so a pin,
  // route or disable that did not take does not look as if it did.
  property bool helperFailed: false

  function noteHelperExit(exitCode) {
    if (exitCode === 0) return
    helperFailed = true
    helperFailedTimer.restart()
  }

  Timer {
    id: helperFailedTimer
    interval: 5000
    repeat: false
    onTriggered: root.helperFailed = false
  }

  function runHelper(args) {
    helperQueue = helperQueue.concat([args])
    runNextHelper()
  }

  function runNextHelper() {
    if (helperQueueProc.running || helperQueue.length === 0) return
    helperQueueProc.command = Probe.wrap(Probe.DEADLINE_MS.helper, [helperPath].concat(helperQueue[0]))
    helperQueue = helperQueue.slice(1)
    helperQueueProc.running = true
  }

  // A read already in flight may have started before the latest change, so
  // it is marked stale and run once more when it finishes.
  property bool streamsStale: false
  property bool pinsStale: false

  function refreshHelperState() {
    if (!disabledListProc.running) disabledListProc.running = true
    if (streamsProc.running) streamsStale = true
    else streamsProc.running = true
    if (pinsProc.running) pinsStale = true
    else pinsProc.running = true
  }

  // ---- Pins: always play an app on one output ----
  // app name -> { sink, label }. Loaded at startup, since pins are applied to
  // new streams whether or not the panel is open.
  property var pins: ({})
  readonly property bool hasPins: Object.keys(pins).length > 0

  // ---- Audio FX: system-wide effects on a PipeWire filter-chain ----
  // State mirrors ~/.local/share/audiofx/state.json, read through the
  // engine's status command; the fx-* subcommands of bin/audiofx delegate
  // to the engine, so this file never references its install path.
  property var fxStatus: ({active: false, preset: {spatial: 0, bass: 0, night: 0, loud: 0}, target: "", mode: "system", excluded: []})
  // "unknown" until the first status tick; "ok", or the helper's marker
  // ("missing" / "unreachable") when the engine is not usable (v0.5.2).
  property string fxEngine: "unknown"
  property bool fxApplying: false
  // The dimension the strength slider drives, chosen explicitly in the
  // dimension chooser. Empty means "whatever the running mix leads with".
  property string fxChosenDimension: ""
  property bool fxRulesBusy: false

  readonly property var fxPresets: [
    {id: "off", label: "Off", spatial: 0, bass: 0, night: 0},
    {id: "3d", label: "3D", spatial: 60, bass: 0, night: 0},
    {id: "bass", label: "Bass", spatial: 0, bass: 60, night: 0},
    {id: "night", label: "Night", spatial: 0, bass: 0, night: 50},
    {id: "movie", label: "Movie", spatial: 40, bass: 45, night: 35}
  ]

  // While FX are active the physical target sink is fronted by the virtual
  // sink (selecting it would defeat the effects), so sinkAvailable below
  // filters both it and the virtual sink itself from the device list.
  readonly property string fxTargetSink: fxStatus.active ? String(fxStatus.target || "") : ""

  function fxRefresh() {
    if (!fxStatusProc.running) fxStatusProc.running = true
  }

  function fxApplyPreset(p) {
    if (fxApplying || fxEngine === "missing") return
    fxApplying = true
    fxApplyProc.presetJson = (p.spatial || p.bass || p.night || p.loud)
      ? JSON.stringify({spatial: p.spatial || 0, bass: p.bass || 0, night: p.night || 0, loud: p.loud || 0})
      : "off"
    fxApplyProc.running = true
  }

  // Loud is orthogonal to the preset pills: 0-100 maps to 0..+6 dB at the
  // limiter's input gain (engine contract). Toggle default is MAX — at +6 dB
  // the difference is clearly audible on these speakers (validated 2026-10-18).
  readonly property int fxLoudDefault: 100

  // How loud the loud stage is set: 0-100 maps to 0..+6 dB (engine contract).
  function fxLoudAmount() {
    return (fxStatus.preset && fxStatus.preset.loud) || 0
  }

  function fxToggleLoud() {
    if (fxApplying || !fxStatus.active) return
    var cur = fxLoudAmount()
    fxSetAmount("loud", cur > 0 ? 0 : root.fxLoudDefault)
  }

  function fxSetMode(mode) {
    if (fxRulesBusy || !fxStatus.active) return
    var excluded = fxStatus.excluded || []
    // First entry into apps mode: prefill the game launcher so the
    // bypass list is never empty.
    if (mode === "apps" && excluded.length === 0) excluded = ["Steam"]
    fxRulesBusy = true
    var cur = fxStatus
    cur.mode = mode
    cur.excluded = excluded
    fxStatus = cur
    fxRulesProc.modeArg = mode
    fxRulesProc.excludedJson = JSON.stringify(excluded)
    fxRulesProc.running = true
  }

  // Per-app FX toggle on a stream row: opt the app out (apps mode) or back
  // in. No-op when FX are off. The engine reconciles streams immediately.
  function fxToggleApp(appLabel) {
    if (fxRulesBusy || !fxStatus.active || !appLabel) return
    var key = streamLabelKey(appLabel)
    var wasBypassed = false
    var excluded = []
    var ex = fxStatus.excluded || []
    for (var i = 0; i < ex.length; i++) {
      var e = String(ex[i]).toLowerCase()
      if (e === key || e.indexOf(key) !== -1 || key.indexOf(e) !== -1) { wasBypassed = true; continue }
      excluded.push(ex[i])
    }
    if (!wasBypassed) excluded.push(appLabel)
    fxRulesBusy = true
    var cur = fxStatus
    cur.mode = "apps"
    cur.excluded = excluded
    fxStatus = cur
    fxRulesProc.modeArg = "apps"
    fxRulesProc.excludedJson = JSON.stringify(excluded)
    fxRulesProc.running = true
  }

  // Sends a bypass list to the engine in apps mode: the launch fxSetMode
  // does, with the given list and no prefill (v0.6.0). The bypass chips use
  // it, so the last app on the list can be taken off it.
  function fxSetExcluded(list) {
    if (fxRulesBusy || !fxStatus.active) return
    fxRulesBusy = true
    // A fresh object: QML compares var properties by identity, so an
    // in-place edit would not tell the panel what changed.
    var next = Object.assign({}, fxStatus)
    next.mode = "apps"
    next.excluded = list
    fxStatus = next
    fxRulesProc.modeArg = "apps"
    fxRulesProc.excludedJson = JSON.stringify(list)
    fxRulesProc.running = true
  }

  // Takes one app out of the bypass list: that app plays through the
  // effects again.
  function fxRemoveExcluded(name) {
    if (fxRulesBusy || !fxStatus.active || !name) return
    fxSetExcluded(Model.withoutExcluded(fxStatus.excluded || [], name))
  }

  // Compose from current state: change one effect's amount, keep the rest.
  function fxSetAmount(key, amount) {
    var next = {
      spatial: fxStatus.preset.spatial || 0,
      bass: fxStatus.preset.bass || 0,
      night: fxStatus.preset.night || 0,
      loud: fxStatus.preset.loud || 0
    }
    next[key] = amount
    fxApplyPreset(next)
  }

  function fxParseStatus(raw) {
    try {
      return JSON.parse(String(raw))
    } catch (e) {
      return null
    }
  }

  // Which strength dimension the slider drives. An explicit choice from the
  // dimension chooser wins while it is still part of the mix; otherwise the
  // first non-zero effect of the active preset drives it. Loudness is never
  // one of them: it has its own switch (v0.6.0).
  function fxDimension() {
    if (!fxStatus.active) return ""
    return Model.fxDimension(fxStatus.preset, fxChosenDimension)
  }

  // The dimensions the chooser offers: every non-zero effect of the mix.
  function fxDimensionChoices() {
    return Model.fxDimensions(fxStatus.preset)
  }

  function fxDimensionLabel() {
    var d = fxDimension()
    if (d === "spatial") return "3D STRENGTH"
    if (d === "bass") return "BASS"
    if (d === "night") return "NIGHT MODE"
    return ""
  }

  // The strength of the chosen dimension, in percent.
  function fxDimensionValueText() {
    return fxDimensionValue() + "%"
  }

  function fxDimensionValue() {
    var d = fxDimension()
    if (d === "" || !fxStatus.preset) return 0
    return fxStatus.preset[d] || 0
  }

  // The pill that matches the running amounts, "off" when inactive, or ""
  // for a custom mix no pill matches (the slider moved past a preset).
  function fxActivePresetId() {
    if (!fxStatus.active) return "off"
    var p = fxStatus.preset
    for (var i = 0; i < fxPresets.length; i++) {
      var q = fxPresets[i]
      if (q.id !== "off"
          && (q.spatial || 0) === (p.spatial || 0)
          && (q.bass || 0) === (p.bass || 0)
          && (q.night || 0) === (p.night || 0)) return q.id
    }
    return ""
  }

  // ---- Probe lifecycle (v0.5.1) ------------------------------------------------
  // Every one-shot command runs under a hard deadline (Probe.js). Last exit
  // code per command: 0 = clean, 124/137 = the run hit its deadline. A run
  // that did not exit cleanly leaves the previous state in place (its JSON
  // is incomplete and rejected by the parsers), and `running` clears on
  // process death, so the timer or queue that started it simply runs again.
  property int availabilityProbeExit: -1
  property int volumeSinkProbeExit: -1
  property int disabledProbeExit: -1
  property int deviceProbeExit: -1
  property int pinsProbeExit: -1
  property int streamsProbeExit: -1
  property int queueProbeExit: -1
  property int fxStatusProbeExit: -1
  property int fxApplyProbeExit: -1
  property int fxRulesProbeExit: -1
  property int doctorProbeExit: -1
  property bool doctorProbeKilled: false
  property int docsProbeExit: -1
  // The deadline behind the help view's "hit its limit" line, and the two
  // strings that view shows for a run: the Run button's label, and the line
  // under it when the last audit was killed ("" when there is nothing to say).
  readonly property int doctorProbeDeadlineMs: Probe.DEADLINE_MS.doctor
  readonly property string doctorRunLabel: doctorRunning ? "Running…" : (doctor ? "Run again" : "Run diagnostics")
  readonly property string doctorDeadlineNotice: (doctorProbeExit === 124 || doctorProbeExit === 137 || doctorProbeKilled)
    ? "Diagnostics hit their " + (doctorProbeDeadlineMs / 1000) + " s limit — the audio tree is not answering. Run again."
    : ""
  property int probeFailures: 0      // non-zero exits since load
  property int probeDeadlines: 0     // of those, runs killed at their deadline

  function noteProbeExit(which: string, code: int, status) {
    if (which === "availability") root.availabilityProbeExit = code
    else if (which === "sourceAvailability") root.availabilityProbeExit = code
    else if (which === "volumeSink") root.volumeSinkProbeExit = code
    else if (which === "disabled") root.disabledProbeExit = code
    else if (which === "device") root.deviceProbeExit = code
    else if (which === "pins") root.pinsProbeExit = code
    else if (which === "streams") root.streamsProbeExit = code
    else if (which === "queue") root.queueProbeExit = code
    else if (which === "fxStatus") root.fxStatusProbeExit = code
    else if (which === "fxApply") root.fxApplyProbeExit = code
    else if (which === "fxRules") root.fxRulesProbeExit = code
    else if (which === "doctor") root.doctorProbeExit = code
    else if (which === "docs") root.docsProbeExit = code
    if (code !== 0) root.probeFailures++
    if (code === 124 || code === 137 || (code === 9 && status === 1)) root.probeDeadlines++
    if (which === "doctor") root.doctorProbeKilled = code === 9 && status === 1
  }

  // Every command starts under Probe.js's deadline: a stalled helper is
  // terminated — with all of its descendants — and the next tick retries.
  Process {
    id: fxStatusProc
    command: Probe.wrap(Probe.DEADLINE_MS.fxStatus, [root.helperPath, "fx-status"])
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var s = root.fxParseStatus(text)
        // An engine marker is presence, not status: never let it become fxStatus.
        if (s && s.engine) {
          root.fxEngine = String(s.engine)
        } else if (s) {
          root.fxEngine = "ok"; root.fxStatus = s
        }
        root.fxApplying = false
      }
    }
    // fxApplying also clears here: a status run killed at its deadline still
    // closes its stream, but the exit is the one event that always fires.
    onExited: function(code, status) {
      root.fxApplying = false
      if (code !== 0) root.noteHelperExit(code)
      root.noteProbeExit("fxStatus", code, status)
    }
  }

  Process {
    id: fxApplyProc
    property string presetJson: ""
    command: Probe.wrap(Probe.DEADLINE_MS.fxApply, [root.helperPath, "fx-apply", presetJson])
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(code, status) {
      if (code !== 0) root.noteHelperExit(code)
      root.noteProbeExit("fxApply", code, status)
      root.fxRefresh()
      root.resolveVolumeSink()
    }
  }

  Process {
    id: fxRulesProc
    property string modeArg: "system"
    property string excludedJson: "[]"
    command: Probe.wrap(Probe.DEADLINE_MS.fxRules, [root.helperPath, "fx-rules", modeArg, excludedJson])
    stdout: StdioCollector { waitForEnd: true }
    onExited: function(code, status) {
      root.fxRulesBusy = false
      if (code !== 0) root.noteHelperExit(code)
      root.noteProbeExit("fxRules", code, status)
      root.fxRefresh()
      root.resolveVolumeSink()
    }
  }

  Timer {
    interval: 5000
    running: root.opened
    repeat: true
    triggeredOnStart: true
    onTriggered: root.fxRefresh()
  }

  Component.onCompleted: {
    pinsProc.running = true
    fxRefresh()
  }

  // New streams, and outputs coming or going, can each need a pin applied.
  // Both instances of the panel (one per monitor) may do this; it is idempotent.
  onCandidateSinksChanged: if (hasPins) pinApplyTimer.restart()

  function streamApp(stream) {
    var info = stream ? streamInfo[stream.id] : null
    return info ? info.app : ""
  }

  function streamPin(stream) {
    var app = streamApp(stream)
    return app && pins[app] ? pins[app] : null
  }

  function sinkPresent(name) {
    for (var i = 0; i < candidateSinks.length; i++)
      if (String(candidateSinks[i].name) === name) return true
    return false
  }

  function pinStream(stream, sinkName, label) {
    var app = streamApp(stream)
    if (!app || !sinkName) return
    var next = Object.assign({}, pins)
    next[app] = { sink: sinkName, label: label }
    pins = next
    // The stream on screen joins the pin, even if it was routed by hand.
    pinsCommand(["pin", app, sinkName, label, String(stream.id)])
  }

  function unpinStream(stream) {
    var app = streamApp(stream)
    if (!app || !pins[app]) return
    var next = Object.assign({}, pins)
    delete next[app]
    pins = next
    pinsCommand(["unpin", app])
  }

  function pinsCommand(args) {
    runHelper(args)
  }

  // Tab titles for browser streams; see Model.streamTitles.
  readonly property var streamTitleInfo: {
    var list = []
    for (var i = 0; i < displayAudioStreams.length; i++) {
      var id = displayAudioStreams[i].id
      var info = streamInfo[id]
      list.push({ id: id, app: info ? info.app : streamLabel(displayAudioStreams[i]), paused: info ? info.paused : false })
    }
    return Model.streamTitles(list, mprisPlayers)
  }

  function streamDisplayName(stream) {
    return stream ? Model.streamDisplayName(streamLabel(stream), streamTitleInfo[stream.id]) : "Stream"
  }

  function streamRouteSummary(stream) {
    var pin = streamPin(stream)
    return Model.routeSummary({
      currentLabel: streamCurrentSinkLabel(stream),
      routed: streamRouteName(stream) !== "",
      app: streamApp(stream) || streamLabel(stream),
      pin: pin,
      pinAvailable: !!pin && sinkPresent(pin.sink)
    })
  }

  // Disabling switches only that device's card profile, so the node goes
  // away the same way an unplugged device does and everything else keeps
  // playing. The list is updated right away and re-read when the helper exits.
  function disableDevice(node, kind) {
    if (!node || !node.name || deviceProc.running) return
    var label = nodeLabel(node)
    disabledDevices = disabledDevices.concat([{ name: String(node.name), kind: kind, label: label }])
    deviceProc.command = Probe.wrap(Probe.DEADLINE_MS.device, [helperPath, "disable", String(node.name), kind, label])
    deviceProc.running = true
  }

  function enableDevice(entry) {
    if (!entry || !entry.name || deviceProc.running) return
    disabledDevices = disabledDevices.filter(function(d) { return d.name !== entry.name })
    deviceProc.command = Probe.wrap(Probe.DEADLINE_MS.device, [helperPath, "enable", entry.name])
    deviceProc.running = true
  }

  function streamRouteName(stream) {
    var info = stream ? streamInfo[stream.id] : null
    return info ? info.routed : ""
  }

  function sinkLabelFor(name) {
    for (var i = 0; i < displayAudioSinks.length; i++)
      if (String(displayAudioSinks[i].name) === name) return nodeLabel(displayAudioSinks[i])
    return name
  }

  function streamCurrentSinkLabel(stream) {
    var info = stream ? streamInfo[stream.id] : null
    if (!info || !info.current) return "Default output"
    return sinkLabelFor(info.current)
  }

  // sinkNode null means follow the default output again.
  function routeStream(stream, sinkNode) {
    if (!stream) return
    var next = Object.assign({}, streamInfo)
    var name = sinkNode ? String(sinkNode.name) : ""
    var old = next[stream.id] || { current: "", app: "", paused: false }
    next[stream.id] = { current: name || old.current, routed: name, app: old.app, paused: old.paused }
    streamInfo = next

    // For a pinned app the pin follows the chosen output, and "pin" routes this
    // stream itself, so only one helper command runs; a separate "route" would
    // mark this stream as set by hand. Going back to the default ends the pin.
    if (streamPin(stream)) {
      if (sinkNode) {
        pinStream(stream, name, nodeLabel(sinkNode))
        return
      }
      unpinStream(stream)
    }
    if (sinkNode) runHelper(["route", String(stream.id), name])
    else runHelper(["unroute", String(stream.id)])
  }

  // Keyboard: step default -> each output -> default.
  function cycleStreamRoute(stream) {
    var sinks = displayAudioSinks
    var current = streamRouteName(stream)
    var idx = -1
    for (var i = 0; i < sinks.length; i++)
      if (String(sinks[i].name) === current) idx = i
    routeStream(stream, idx + 1 < sinks.length ? sinks[idx + 1] : null)
  }

  function setDefaultSource(node) {
    if (!node) return
    Pipewire.preferredDefaultAudioSource = node
    if (node.id !== undefined && node.name) {
      Quickshell.execDetached([
        "omarchy-audio-input-set-default",
        String(node.id),
        String(node.name)
      ])
    }
  }

  function sinkAvailable(node) {
    if (!node || !node.name || !sinkAvailabilityLoaded) return true
    var name = String(node.name)
    if (name === fxTargetSink) return false
    // The FX virtual sink itself is not a user-selectable output either —
    // picking it would bypass the routing rules (and double-process).
    if (name === "gdy_audiofx") return false
    return sinkAvailability[name] !== false
  }

  function updateSinkAvailability(raw) {
    sinkAvailability = Model.parseSinkAvailability(raw)
    sinkAvailabilityLoaded = true
  }

  function friendlyDeviceLabel(text) {
    return Model.friendlyDeviceLabel(text)
  }

  function nodeLabel(node) {
    return Model.nodeLabel(node)
  }

  function nodeProps(node) {
    return Model.nodeProps(node)
  }

  function isHeadphones(node) {
    return Model.isHeadphones(node)
  }

  function sinkGlyph(node) {
    return Model.sinkGlyph(node)
  }

  function sourceGlyph(node) {
    return Model.sourceGlyph(node)
  }

  function friendlyStreamLabel(label) {
    return Model.friendlyStreamLabel(label)
  }

  function streamLabelKey(label) {
    return Model.streamLabelKey(label)
  }

  function streamLabelIsGeneric(label) {
    return Model.streamLabelIsGeneric(label)
  }

  function rawStreamLabel(node) {
    return Model.rawStreamLabel(node)
  }

  function mprisPlayerLabel(player) {
    return Model.mprisPlayerLabel(player)
  }

  function mprisPlayerIsProxy(player) {
    return Model.mprisPlayerIsProxy(player)
  }

  function streamRepresentsMprisPlayer(streamLabel, playerLabel) {
    return Model.streamRepresentsMprisPlayer(streamLabel, playerLabel)
  }

  function mprisLabelsFor(predicate) {
    return Model.mprisLabelsFor(mprisPlayers, predicate)
  }

  function matchingMprisStreamLabel(label) {
    return Model.matchingMprisStreamLabel(label, mprisPlayers)
  }

  function unmatchedMprisStreamLabel(label) {
    // Spotify exposes its PipeWire stream as "audio-src". For generic stream
    // names, use the one MPRIS player not already represented by another audio
    // stream (e.g. Chromium, or ALSA apps like cliamp).
    return Model.unmatchedMprisStreamLabel(label, mprisPlayers, displayAudioStreams)
  }

  function streamLabel(node) {
    return Model.streamLabel(node, mprisPlayers, displayAudioStreams)
  }

  function streamRepresentsPlayer(node, player) {
    return Model.streamRepresentsPlayer(node, player, mprisPlayers, displayAudioStreams)
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  PwObjectTracker { objects: root.candidateSinks }
  PwObjectTracker { objects: root.candidateSources }
  PwObjectTracker { objects: root.audioStreams }

  PwNodePeakMonitor {
    id: inputPeakMonitor
    node: root.source
    enabled: root.opened && !!root.source
  }

  // Drives the "playing" bars next to OUTPUT; the per-app bars have their own.
  PwNodePeakMonitor {
    id: outputPeakMonitor
    node: root.volumeSink
    enabled: root.opened && root.showPlayingBars && !!root.volumeSink
  }

  // Animation phase shared by every EqBars, advanced only while open.
  property real eqPhase: 0
  Timer {
    interval: 90
    running: root.opened && root.showPlayingBars
    repeat: true
    onTriggered: root.eqPhase = (root.eqPhase + 0.55) % (Math.PI * 2)
  }

  Process {
    id: sinkAvailabilityProc
    command: Probe.wrap(Probe.DEADLINE_MS.availability, ["omarchy-audio-sink-availability"])
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.updateSinkAvailability(text)
    }
    onExited: function(code, status) { root.noteProbeExit("availability", code, status) }
  }

  Process {
    id: sourceAvailabilityProc
    command: Probe.wrap(Probe.DEADLINE_MS.availability, ["omarchy-audio-sink-availability", "sources"])
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.sourceAvailability = Model.parseSinkAvailability(text)
    }
    onExited: function(code, status) { root.noteProbeExit("sourceAvailability", code, status) }
  }

  Process {
    id: volumeSinkProc
    command: Probe.wrap(Probe.DEADLINE_MS.volumeSink, ["omarchy-audio-output-sink"])
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.volumeSinkName = String(text).trim()
    }
    onExited: function(code, status) { root.noteProbeExit("volumeSink", code, status) }
  }

  Timer {
    interval: 5000
    running: root.opened
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      if (!sinkAvailabilityProc.running) sinkAvailabilityProc.running = true
      if (!sourceAvailabilityProc.running) sourceAvailabilityProc.running = true
      if (!streamsProc.running) streamsProc.running = true
    }
  }

  // Runs whether or not the panel is open: the bar shows and scrolls the output
  // volume too, so an unresolved sink there would read and change the virtual
  // tuning sink instead of the speakers.
  Timer {
    interval: 15000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.resolveVolumeSink()
  }

  Process {
    id: doctorProc
    command: Probe.wrap(Probe.DEADLINE_MS.doctor, [root.helperPath, "fx-doctor"])
    stdout: StdioCollector {
      onStreamFinished: {
        root.doctor = Model.parseDoctor(text)
        root.doctorRunning = false
      }
    }
    // doctorRunning also clears here; see fxStatusProc.
    onExited: function(code, status) {
      root.doctorRunning = false
      root.noteProbeExit("doctor", code, status)
    }
  }

  function runDoctor() {
    root.doctor = null
    root.doctorRunning = true
    root.doctorProbeExit = -1
    root.doctorProbeKilled = false
    doctorProc.running = true
  }

  Process {
    id: openDocsProc
    command: Probe.wrap(Probe.DEADLINE_MS.docs, ["sh", "-c", "exec xdg-open \"$1\"", "sh", "https://github.com/gdeyoung/audiofx-engine#troubleshooting"])
    onExited: function(code, status) { root.noteProbeExit("docs", code, status) }
  }

  readonly property var doctorResult: doctor

  Process {
    id: disabledListProc
    command: Probe.wrap(Probe.DEADLINE_MS.helper, [root.helperPath, "list-disabled"])
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.disabledDevices = Model.parseDisabledDevices(text)
    }
    onExited: function(code, status) { root.noteProbeExit("disabled", code, status) }
  }

  Process {
    id: deviceProc
    onExited: function(exitCode, exitStatus) {
      root.noteHelperExit(exitCode)
      root.noteProbeExit("device", exitCode, exitStatus)
      root.refreshHelperState()
    }
  }

  Process {
    id: pinsProc
    command: Probe.wrap(Probe.DEADLINE_MS.helper, [root.helperPath, "list-pins"])
    onRunningChanged: if (!running && root.pinsStale) {
      root.pinsStale = false
      Qt.callLater(function() { pinsProc.running = true })
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.pins = Model.parsePins(text)
    }
    onExited: function(code, status) { root.noteProbeExit("pins", code, status) }
  }

  Process {
    id: helperQueueProc
    onExited: function(exitCode, exitStatus) {
      root.noteHelperExit(exitCode)
      root.noteProbeExit("queue", exitCode, exitStatus)
    }
    // runningChanged fires both when a command exits and when it fails to
    // start (exited does not fire then), so the queue never stalls.
    onRunningChanged: if (!running) {
      if (root.helperQueue.length > 0) Qt.callLater(root.runNextHelper)
      else root.refreshHelperState()
    }
  }


  Timer {
    id: pinApplyTimer
    interval: 600
    repeat: false
    onTriggered: {
      root.runHelper(["apply-pins"])
    }
  }

  Process {
    id: streamsProc
    command: Probe.wrap(Probe.DEADLINE_MS.helper, [root.helperPath, "list-streams"])
    onRunningChanged: if (!running && root.streamsStale) {
      root.streamsStale = false
      Qt.callLater(function() { streamsProc.running = true })
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.streamInfo = Model.parseStreams(text)
    }
    onExited: function(code, status) { root.noteProbeExit("streams", code, status) }
  }

  // Re-read the metadata shortly after routing so the panel reflects what
  // WirePlumber actually kept.
  Timer {
    id: streamsRefreshTimer
    interval: 400
    repeat: false
    onTriggered: if (!streamsProc.running) streamsProc.running = true
  }

  Timer {
    id: audioModelRefreshTimer
    interval: 75
    repeat: false
    onTriggered: root.refreshDisplayAudioModels()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.outputIcon()
    onPressed: function(b) {
      if (b === Qt.RightButton) root.toggleAllMuted()
      else root.toggle()
    }

    onWheelMoved: function(delta) {
      if (!root.hasOutput) return
      var wheel = Util.wheelSteps(root.wheelAccumulator, delta)
      root.wheelAccumulator = wheel.remainder
      if (wheel.steps === 0) return
      // Snap to the step grid so 2% steps land on 60, 62, 64 rather than drifting.
      var step = root.scrollStep / 100
      var target = Math.round((root.outputVolume + wheel.steps * step) / step) * step
      var volume = root.setOutputVolume(target)
      root.showVolumeOsd(volume)
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    // Less padding than the shell's popups (8, from the default 14), to save
    // space; the width gives up the same amount so the content area keeps its
    // size.
    padding: Style.space(8)
    readonly property int savedPadding: Math.max(0, Style.spacing.popupPadding - panel.padding)
    contentWidth: panel.fittedContentWidth(root.sp(430) - 2 * savedPadding)
    // No explicit height cap: fit the whole content up to the screen's
    // available height, and only scroll when the screen itself is too small.
    contentHeight: panel.fittedContentHeight(panelColumn.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) { root.cursorActive = true; return }
        if (dy !== 0) root.moveCursor(dy)
        else if (dx !== 0) root.adjustVolume(dx * root.scrollStep / 100)
      }
      onActivateRequested: if (root.cursorActive) root.activateCursor()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        // 'm' mutes whatever the cursor is on: focused section's slider
        // for output/input, the focused stream for streams.
        if (t === "m" || t === "M") {
          if (!root.cursorActive) return
          if (root.focusSection === "streams" && root.selectedIndex >= 0
              && root.selectedIndex < root.displayAudioStreams.length) {
            var s = root.displayAudioStreams[root.selectedIndex]
            if (s && s.audio) s.audio.muted = !s.audio.muted
          } else if (root.focusSection === "input") {
            root.toggleInputMute()
          } else {
            root.toggleOutputMute()
          }
        }
        // 'd' disables the focused output/input device.
        if (t === "d" || t === "D") {
          if (!root.cursorActive || root.selectedIndex < 0) return
          if (root.focusSection === "output")
            root.disableDevice(root.displayAudioSinks[root.selectedIndex], "sink")
          else if (root.focusSection === "input")
            root.disableDevice(root.displayAudioSources[root.selectedIndex], "source")
        }
        // 'r' steps the focused stream through the outputs.
        if (t === "r" || t === "R") {
          if (!root.cursorActive || root.focusSection !== "streams") return
          if (root.selectedIndex >= 0 && root.selectedIndex < root.displayAudioStreams.length)
            root.cycleStreamRoute(root.displayAudioStreams[root.selectedIndex])
        }
      }

      ScrollView {
        id: scrollArea
        anchors.fill: parent
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        // No visible scroll bar: it sat on top of the row controls. The panel
        // still scrolls with the wheel or touchpad when it overflows.
        ScrollBar.vertical.policy: ScrollBar.AlwaysOff
        Binding {
          target: scrollArea.contentItem
          property: "interactive"
          value: panelColumn.implicitHeight > scrollArea.height
        }

        Column {
          id: panelColumn
          width: scrollArea.availableWidth
          spacing: root.sp(14)

          // ---------- Hero: speaker icon · title/status ----------
          Item {
            width: parent.width
            implicitHeight: Math.max(heroIcon.implicitHeight, heroLabels.implicitHeight, powerSwitch.implicitHeight)

            // Status only — the switch owns muting, mouse and keyboard alike.
            Text {
              id: heroIcon
              textFormat: Text.PlainText
              text: root.outputIcon()
              color: root.barForeground
              font.family: root.barFontFamily
              font.pixelSize: root.fontDisplay
              opacity: root.outputMuted ? 0.5 : 1.0
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
            }

            // Compact on/off switch on the trailing edge of the hero, and the
            // header's only cursor target. Checked means something is still
            // audible, so muting everything reads as switching audio off.
            AccentSwitch {
              id: powerSwitch
              checked: root.anyAudible
              // Keyboard focus only; hovering no longer moves the cursor here,
              // so the pointer never triggers the focus look.
              focused: root.headerHasCursor
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              onToggled: root.toggleAllMuted()

              PanelToolTip {
                visible: powerSwitch.containsMouse
                text: root.toggleHint
                fontFamily: root.barFontFamily
              }
            }

            // Names what the switch beside it does, so it no longer reads as
            // "audiofx on/off": MUTE while something is audible, MUTED once
            // the switch is off. The three other mute controls each say
            // which side they own.
            Text {
              id: muteCaption
              anchors.right: powerSwitch.left
              anchors.rightMargin: root.sp(8)
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: root.anyAudible ? "MUTE" : "MUTED"
              color: root.anyAudible ? Qt.darker(root.barForeground, 1.4) : root.accent
              font.family: root.barFontFamily
              font.pixelSize: root.fontCaption
              font.bold: true
            }

            // Opens the help view in place of the panel content.
            Text {
              id: helpButton
              anchors.right: gearButton.left
              anchors.rightMargin: root.sp(12)
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: root.helpOpen ? "󰅖" : "󰋖"
              color: helpMouse.containsMouse || root.helpOpen ? root.accent : root.barForeground
              font.family: root.barFontFamily
              font.pixelSize: Math.round(root.fontTitle * 1.45)
              opacity: helpMouse.containsMouse || root.helpOpen ? 1.0 : 0.85

              MouseArea {
                id: helpMouse
                anchors.fill: parent
                anchors.margins: -root.sp(4)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.helpOpen = !root.helpOpen
                  if (root.helpOpen) root.settingsOpen = false
                  root.cursorActive = false
                }
              }

              PanelToolTip {
                visible: helpMouse.containsMouse
                text: root.helpOpen ? "Close help" : "Troubleshooting"
                fontFamily: root.barFontFamily
              }
            }

            // Opens the settings view in place of the panel content.
            Text {
              id: gearButton
              anchors.right: muteCaption.left
              anchors.rightMargin: root.sp(12)
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: root.settingsOpen ? "󰅖" : "󰒓"
              // Larger than the header text and accent on hover, so it reads
              // as a control rather than decoration.
              color: gearMouse.containsMouse || root.settingsOpen ? root.accent : root.barForeground
              font.family: root.barFontFamily
              font.pixelSize: Math.round(root.fontTitle * 1.45)
              opacity: gearMouse.containsMouse || root.settingsOpen ? 1.0 : 0.85

              MouseArea {
                id: gearMouse
                anchors.fill: parent
                anchors.margins: -root.sp(4)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  root.settingsOpen = !root.settingsOpen
                  if (root.settingsOpen) root.helpOpen = false
                  root.cursorActive = false
                }
              }

              PanelToolTip {
                visible: gearMouse.containsMouse
                text: root.settingsOpen ? "Close settings" : "Panel settings"
                fontFamily: root.barFontFamily
              }
            }

            Column {
              id: heroLabels
              anchors.left: heroIcon.right
              anchors.leftMargin: root.sp(14)
              anchors.right: parent.right
              // The trailing controls and their gaps: labels→help 6, help→gear 12,
              // gear→caption 12, caption→switch 8, switch→edge 6.
              anchors.rightMargin: powerSwitch.width + muteCaption.width + gearButton.width + helpButton.width + root.sp(44)
              anchors.verticalCenter: parent.verticalCenter
              spacing: root.sp(2)

              // The name on the left; the version and a link to the repository on
              // the right of the same line, next to the gear.
              Item {
                width: parent.width
                implicitHeight: Math.max(titleText.implicitHeight, infoRow.implicitHeight)

                Text {
                  id: titleText
                  anchors.left: parent.left
                  anchors.right: infoRow.visible ? infoRow.left : parent.right
                  anchors.rightMargin: root.sp(8)
                  anchors.verticalCenter: parent.verticalCenter
                  text: "audiofx"
                  color: root.barForeground
                  font.family: root.barFontFamily
                  font.pixelSize: root.fontTitle
                  font.bold: true
                  elide: Text.ElideRight
                }

                Row {
                  id: infoRow
                  visible: root.showHeaderInfo
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: root.sp(8)

                  Rectangle {
                    visible: root.showHeaderInfo && root.version !== ""
                    anchors.verticalCenter: parent.verticalCenter
                    width: versionText.implicitWidth + root.sp(10)
                    height: versionText.implicitHeight + root.sp(4)
                    radius: height / 2
                    color: Util.alpha(root.accent, 0.15)
                    border.width: 1
                    border.color: Util.alpha(root.accent, 0.45)

                    Text {
                      id: versionText
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: "v" + root.version
                      color: root.accent
                      font.family: root.barFontFamily
                      font.pixelSize: root.fontCaption
                      font.bold: true
                    }
                  }

                  // Opens the repository in the browser.
                  Text {
                    visible: root.showHeaderInfo
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: "\uf09b"
                    color: repoMouse.containsMouse ? root.accent : root.barForeground
                    opacity: repoMouse.containsMouse ? 1.0 : 0.6
                    font.family: root.barFontFamily
                    font.pixelSize: root.fontBody

                    MouseArea {
                      id: repoMouse
                      anchors.fill: parent
                      anchors.margins: -root.sp(4)
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: if (root.bar) root.bar.run("xdg-open " + root.bar.shellQuote(root.repoUrl))
                    }

                    PanelToolTip {
                      visible: repoMouse.containsMouse
                      text: "Open on GitHub"
                      fontFamily: root.barFontFamily
                    }
                  }
                }
              }
            }
          }

          // Everything below the header; the gear swaps it for the settings view.
          Column {
            width: parent.width
            spacing: root.sp(14)
            visible: !root.settingsOpen && !root.helpOpen

            // ---- Output devices ----
            PanelSeparator {
              foreground: root.barForeground
            }

            Column {
              width: parent.width
              spacing: root.sp(6)

              Item {
                width: parent.width
                implicitHeight: Math.max(outputHeader.implicitHeight, outputPercent.implicitHeight,
                                          outputMuteGlyph.visible ? outputMuteGlyph.implicitHeight : 0)

                SectionLabel {
                  id: outputHeader
                  icon: "\uf028"
                  text: "OUTPUT"
                  foreground: root.barForeground
                  fontFamily: root.barFontFamily
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                EqBars {
                  peak: outputPeakMonitor.peak
                  anchors.left: outputHeader.right
                  anchors.leftMargin: root.sp(8)
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  id: outputPercent
                  textFormat: Text.PlainText
                  text: Math.round((outputSlider.dragging ? outputSlider.liveValue : root.outputVolume) * 100) + "%"
                  color: Qt.darker(root.barForeground, 1.4)
                  font.family: root.barFontFamily
                  font.pixelSize: root.fontCaption
                  font.bold: true
                  anchors.right: outputMuteGlyph.visible ? outputMuteGlyph.left : parent.right
                  anchors.rightMargin: root.sp(outputMuteGlyph.visible ? 8 : 6)
                  anchors.verticalCenter: parent.verticalCenter
                  opacity: root.outputMuted ? 0.5 : 1.0
                }

                // Mutes just this side; the header switch mutes both. A speaker
                // glyph, not a third switch: it reads as the same control as
                // the stream rows' icons, and the accent marks "muted".
                Text {
                  id: outputMuteGlyph
                  visible: root.showSectionMutes && root.hasOutput
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.sp(22)
                  horizontalAlignment: Text.AlignHCenter
                  textFormat: Text.PlainText
                  text: root.outputMuted ? "󰝟" : "󰕾"
                  color: root.outputMuted ? root.accent : root.barForeground
                  opacity: root.outputMuted ? 1.0 : 0.85
                  font.family: root.barFontFamily
                  font.pixelSize: root.fontTitle

                  MouseArea {
                    id: outputMuteMouse
                    // The glyph is small; the target is padded to 22 units.
                    anchors.centerIn: parent
                    width: Math.max(parent.width, Style.space(22))
                    height: Math.max(parent.height, Style.space(22))
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.toggleOutputMute()
                  }

                  PanelToolTip {
                    visible: outputMuteMouse.containsMouse
                    text: (root.outputMuted ? "Unmute " : "Mute ") + "output"
                    fontFamily: root.barFontFamily
                  }
                }
              }

              CursorSurface {
                id: outputSliderRow
                width: parent.width
                height: outputSlider.implicitHeight + (Style.spacing.controlGap * root.densityScale)
                hasCursor: root.cursorActive && root.focusSection === "output" && root.selectedIndex === -1
                onHasCursorChanged: if (hasCursor) root.ensureCursorVisible(outputSliderRow)
                foreground: root.barForeground
                outline: true

                PanelSlider {
                  id: outputSlider
                  bar: root.bar
                  fillColor: root.accent
                  knobColor: root.accent
                  anchors.fill: parent
                  anchors.leftMargin: root.sp(6)
                  anchors.rightMargin: root.sp(6)
                  minimum: 0
                  maximum: 1
                  step: root.scrollStep / 100
                  value: root.outputVolume
                  opacity: root.outputMuted ? 0.5 : 1.0
                  enabled: !!root.sink

                  onMoved: function(v) { root.setOutputVolume(v) }
                  onRightClicked: root.toggleOutputMute()
                }

                HoverHandler {
                  onHoveredChanged: if (hovered) {
                    root.cursorActive = true
                    root.focusSection = "output"
                    root.selectedIndex = -1
                  }
                }
              }

              Repeater {
                model: root.displayAudioSinks

                SinkRow {
                  required property var modelData
                  required property int index
                  width: panelColumn.width
                  node: modelData
                  rowIndex: index
                }
              }
            }

            // ---- Input ----
            PanelSeparator {
              visible: root.displayAudioSources.length > 0 || !!root.source
              foreground: root.barForeground
            }

            Column {
              width: parent.width
              spacing: root.sp(6)
              visible: root.displayAudioSources.length > 0 || !!root.source

              Item {
                width: parent.width
                implicitHeight: Math.max(microphoneHeader.implicitHeight, microphonePercent.implicitHeight,
                                          inputMuteGlyph.visible ? inputMuteGlyph.implicitHeight : 0)

                SectionLabel {
                  id: microphoneHeader
                  icon: "\uf130"
                  text: "INPUT"
                  foreground: root.barForeground
                  fontFamily: root.barFontFamily
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                // The input level, in the header beside the percent. It was a
                // second accent bar under the slider, which read as another
                // slider; here it is labelled and next to the number it
                // belongs to.
                Rectangle {
                  id: inputLevelMeter
                  visible: root.hasInput
                  anchors.right: microphonePercent.left
                  anchors.rightMargin: root.sp(8)
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.sp(48)
                  height: root.sp(4)
                  radius: height / 2
                  color: Util.alpha(root.barForeground, 0.18)
                  opacity: root.inputMuted ? 0.35 : 1.0

                  Rectangle {
                    height: parent.height
                    width: parent.width * Math.max(0, Math.min(1, inputPeakMonitor.peak))
                    radius: height / 2
                    color: root.accent
                    Behavior on width { NumberAnimation { duration: 70 } }
                  }

                  MouseArea {
                    id: inputLevelMouse
                    anchors.fill: parent
                    anchors.margins: -root.sp(4)
                    hoverEnabled: true
                  }

                  PanelToolTip {
                    visible: inputLevelMouse.containsMouse
                    text: "Input level"
                    fontFamily: root.barFontFamily
                  }
                }

                Text {
                  id: microphonePercent
                  textFormat: Text.PlainText
                  text: Math.round((inputSlider.dragging ? inputSlider.liveValue : root.inputVolume) * 100) + "%"
                  color: Qt.darker(root.barForeground, 1.4)
                  font.family: root.barFontFamily
                  font.pixelSize: root.fontCaption
                  font.bold: true
                  anchors.right: inputMuteGlyph.visible ? inputMuteGlyph.left : parent.right
                  anchors.rightMargin: root.sp(inputMuteGlyph.visible ? 8 : 6)
                  anchors.verticalCenter: parent.verticalCenter
                  opacity: root.inputMuted ? 0.5 : 1.0
                }

                // Mutes just this side; the header switch mutes both.
                Text {
                  id: inputMuteGlyph
                  visible: root.showSectionMutes && root.hasInput
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  width: root.sp(22)
                  horizontalAlignment: Text.AlignHCenter
                  textFormat: Text.PlainText
                  text: root.inputMuted ? "󰝟" : "󰕾"
                  color: root.inputMuted ? root.accent : root.barForeground
                  opacity: root.inputMuted ? 1.0 : 0.85
                  font.family: root.barFontFamily
                  font.pixelSize: root.fontTitle

                  MouseArea {
                    id: inputMuteMouse
                    // The glyph is small; the target is padded to 22 units.
                    anchors.centerIn: parent
                    width: Math.max(parent.width, Style.space(22))
                    height: Math.max(parent.height, Style.space(22))
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.toggleInputMute()
                  }

                  PanelToolTip {
                    visible: inputMuteMouse.containsMouse
                    text: (root.inputMuted ? "Unmute " : "Mute ") + "input"
                    fontFamily: root.barFontFamily
                  }
                }
              }

              CursorSurface {
                id: inputSliderRow
                visible: !!root.source
                width: parent.width
                height: inputSlider.implicitHeight + (Style.spacing.controlGap * root.densityScale)
                hasCursor: root.cursorActive && root.focusSection === "input" && root.selectedIndex === -1
                onHasCursorChanged: if (hasCursor) root.ensureCursorVisible(inputSliderRow)
                foreground: root.barForeground
                outline: true

                PanelSlider {
                  id: inputSlider
                  bar: root.bar
                  fillColor: root.accent
                  knobColor: root.accent
                  anchors.fill: parent
                  anchors.leftMargin: root.sp(6)
                  anchors.rightMargin: root.sp(6)
                  minimum: 0
                  maximum: 1
                  step: root.scrollStep / 100
                  value: root.inputVolume
                  opacity: root.inputMuted ? 0.5 : 1.0
                  enabled: !!root.source

                  onMoved: function(v) { root.setInputVolume(v) }
                  onRightClicked: root.toggleInputMute()
                }

                HoverHandler {
                  onHoveredChanged: if (hovered) {
                    root.cursorActive = true
                    root.focusSection = "input"
                    root.selectedIndex = -1
                  }
                }
              }

              Repeater {
                model: root.displayAudioSources

                SourceRow {
                  required property var modelData
                  required property int index
                  width: panelColumn.width
                  node: modelData
                  rowIndex: index
                }
              }
            }

            // ---- Per-app streams ----
            PanelSeparator {
              visible: root.displayAudioStreams.length > 0
              foreground: root.barForeground
            }

            Column {
              width: parent.width
              spacing: root.sp(10)
              visible: root.displayAudioStreams.length > 0

              SectionLabel {
                icon: "\uf001"
                text: "SOURCES"
                foreground: root.barForeground
                fontFamily: root.barFontFamily
              }

              Repeater {
                model: root.displayAudioStreams

                StreamRow {
                  required property var modelData
                  required property int index
                  width: panelColumn.width
                  node: modelData
                  rowIndex: index
                }
              }
            }

            // ---- Audio FX: effect pills + strength (gdeyoung.audiofx) ----
            PanelSeparator {
              visible: root.showFxSection
              foreground: root.barForeground
            }

            Column {
              visible: root.showFxSection && root.fxEngine !== "missing"
              width: parent.width
              spacing: root.sp(10)

              Item {
                width: parent.width
                implicitHeight: Math.max(fxSectionLabel.implicitHeight, fxStatusText.implicitHeight)

                SectionLabel {
                  id: fxSectionLabel
                  icon: "\uf0d0"
                  text: "EFFECTS"
                  foreground: root.barForeground
                  fontFamily: root.barFontFamily
                }

                // One on/off idiom for the effects: the pills below. The
                // header only says what the panel is doing — "Applying…"
                // while a preset goes in.
                Text {
                  id: fxStatusText
                  visible: root.fxApplying
                  anchors.right: parent.right
                  anchors.rightMargin: root.sp(6)
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: "Applying…"
                  color: root.barForeground
                  font.family: root.barFontFamily
                  font.pixelSize: root.fontCaption
                }
              }

              Segmented {
                width: parent.width
                columns: root.fxPresets.length
                opacity: root.fxApplying ? 0.5 : 1.0
                enabled: !root.fxApplying
                choices: root.fxPresets.map(function(p) { return { value: p.id, label: p.label } })
                selected: root.fxActivePresetId()
                onPicked: function(value) {
                  if (root.fxApplying) return
                  // A new mix leads with its own dimension again.
                  root.fxChosenDimension = ""
                  for (var i = 0; i < root.fxPresets.length; i++)
                    if (root.fxPresets[i].id === value) { root.fxApplyPreset(root.fxPresets[i]); break }
                }
              }

              // Loudness: orthogonal to the presets — 120 Hz high-pass +
              // limiter gain in the engine. It has its own row and its own
              // switch, so it is never mixed up with a preset or with the
              // slider's dimension.
              Item {
                id: fxLoudRow
                visible: root.fxStatus.active
                width: parent.width
                implicitHeight: Math.max(fxLoudLabel.implicitHeight, fxLoudSwitch.implicitHeight)
                enabled: !root.fxApplying
                opacity: root.fxApplying ? 0.5 : 1.0

                Text {
                  id: fxLoudLabel
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: "Loudness"
                  color: root.barForeground
                  font.family: root.barFontFamily
                  font.pixelSize: root.fontBody
                }

                Text {
                  id: fxLoudValue
                  anchors.right: fxLoudSwitch.left
                  anchors.rightMargin: root.sp(8)
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: Model.fxLoudText(root.fxLoudAmount())
                  color: root.fxLoudAmount() > 0 ? root.accent : Qt.darker(root.barForeground, 1.4)
                  font.family: root.barFontFamily
                  font.pixelSize: root.fontCaption
                  font.bold: true
                }

                AccentSwitch {
                  id: fxLoudSwitch
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  checked: root.fxLoudAmount() > 0
                  onToggled: root.fxToggleLoud()
                }
              }

              // Strength of the chosen effect. The dimension is always named:
              // the chooser picks one when the mix has more than one, and the
              // label says which one the slider drives.
              Column {
                visible: root.fxStatus.active && root.fxDimension() !== ""
                width: parent.width
                spacing: root.sp(4)
                enabled: !root.fxApplying
                opacity: root.fxApplying ? 0.5 : 1.0

                Item {
                  width: parent.width
                  implicitHeight: Math.max(fxStrengthLabel.implicitHeight, fxStrengthValue.implicitHeight,
                                            fxDimensionChooser.visible ? fxDimensionChooser.implicitHeight : 0)

                  // The dimension chooser: only when the mix has more than
                  // one effect in it, so the slider always has a subject.
                  Segmented {
                    id: fxDimensionChooser
                    visible: root.fxDimensionChoices().length >= 2
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.min(parent.width * 0.55,
                                    root.sp(60) * Math.max(1, root.fxDimensionChoices().length) + root.sp(16))
                    columns: Math.max(1, root.fxDimensionChoices().length)
                    choices: root.fxDimensionChoices().map(function(d) { return { value: d.id, label: d.label } })
                    selected: root.fxDimension()
                    onPicked: function(value) { root.fxChosenDimension = value }
                  }

                  Text {
                    id: fxStrengthLabel
                    anchors.left: fxDimensionChooser.visible ? fxDimensionChooser.right : parent.left
                    anchors.leftMargin: root.sp(8)
                    anchors.right: fxStrengthValue.left
                    anchors.rightMargin: root.sp(8)
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: root.fxDimensionLabel()
                    color: root.barForeground
                    opacity: 0.6
                    elide: Text.ElideRight
                    font.family: root.barFontFamily
                    font.pixelSize: root.fontCaption
                    font.bold: true
                    font.letterSpacing: 1.2
                  }

                  Text {
                    id: fxStrengthValue
                    anchors.right: parent.right
                    anchors.rightMargin: root.sp(6)
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: root.fxDimensionValueText()
                    color: root.barForeground
                    opacity: 0.6
                    font.family: root.barFontFamily
                    font.pixelSize: root.fontCaption
                    font.bold: true
                  }
                }

                PanelSlider {
                  bar: root.bar
                  width: parent.width
                  minimum: 0
                  maximum: 100
                  step: root.scrollStep
                  value: root.fxDimensionValue()
                  fillColor: root.accent
                  knobColor: root.accent
                  onMoved: function(v) { root.fxSetAmount(root.fxDimension(), Math.round(v)) }
                }
              }

              // Routing: system-wide FX vs all-except-listed (games direct).
              // apps mode excludes the listed apps; per-stream chips below
              // add to / remove from that list.
              Column {
                visible: root.fxStatus.active && !root.fxApplying
                width: parent.width
                spacing: root.sp(4)

                SectionLabel {
                  icon: "\uf074"
                  text: "APPLY TO"
                  foreground: root.barForeground
                  fontFamily: root.barFontFamily
                }

                Segmented {
                  width: parent.width
                  columns: 2
                  opacity: root.fxRulesBusy ? 0.5 : 1.0
                  enabled: !root.fxRulesBusy
                  choices: [
                    { value: "system", label: "Everything" },
                    { value: "apps", label: "All except…" }
                  ]
                  selected: root.fxStatus.mode
                  onPicked: function(value) { root.fxSetMode(value) }
                }

                // The bypassed apps, as chips you can take off again. The old
                // one-line list was hidden behind a comma join, so removing
                // one meant reading it and counting.
                Column {
                  visible: root.fxStatus.mode === "apps"
                  width: parent.width
                  spacing: root.sp(4)

                  Flow {
                    id: fxBypassFlow
                    width: parent.width
                    spacing: root.sp(6)

                    Repeater {
                      model: root.fxStatus.excluded || []

                      Rectangle {
                        id: bypassChip
                        required property var modelData
                        width: bypassChipText.implicitWidth + root.sp(16)
                        height: bypassChipText.implicitHeight + root.sp(8)
                        radius: root.sp(7)
                        color: bypassMouse.containsMouse ? root.hoverFill : Util.alpha(root.barForeground, 0.08)
                        border.width: 1
                        border.color: Util.alpha(root.barForeground, 0.25)
                        opacity: root.fxRulesBusy ? 0.5 : 1.0

                        Text {
                          id: bypassChipText
                          anchors.centerIn: parent
                          textFormat: Text.PlainText
                          text: bypassChip.modelData + "  󰅖"
                          color: root.barForeground
                          font.family: root.barFontFamily
                          font.pixelSize: root.fontCaption
                          font.bold: true
                        }

                        MouseArea {
                          id: bypassMouse
                          anchors.fill: parent
                          hoverEnabled: true
                          cursorShape: Qt.PointingHandCursor
                          onClicked: root.fxRemoveExcluded(bypassChip.modelData)
                        }
                      }
                    }
                  }

                  Text {
                    visible: root.fxStatus.excluded && root.fxStatus.excluded.length === 0
                    width: parent.width
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: "Nothing bypassed — tap a stream's FX chip below"
                    color: root.barForeground
                    opacity: 0.6
                    font.family: root.barFontFamily
                    font.pixelSize: root.fontCaption
                  }

                  Text {
                    visible: root.fxStatus.excluded && root.fxStatus.excluded.length > 0
                    width: parent.width
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: "Tap a chip to let that app through effects again."
                    color: root.barForeground
                    opacity: 0.6
                    font.family: root.barFontFamily
                    font.pixelSize: root.fontCaption
                  }
                }
              }
            }

            // ---- Audio FX without the engine: one line instead of dead pills ----
            Column {
              visible: root.showFxSection && root.fxEngine === "missing"
              width: parent.width
              spacing: root.sp(6)

              SectionLabel {
                icon: "\uf0d0"
                text: "EFFECTS"
                foreground: root.barForeground
                fontFamily: root.barFontFamily
              }

              Text {
                width: parent.width
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
                text: "Effects engine not installed — presets would do nothing. Install steps: Help → Run diagnostics, or the README."
                color: root.barForeground
                opacity: 0.65
                font.family: root.barFontFamily
                font.pixelSize: root.fontCaption
              }
            }

            // ---- Disabled devices ----
            PanelSeparator {
              visible: root.showDisabled && root.disabledDevices.length > 0
              foreground: root.barForeground
            }

            Column {
              width: parent.width
              spacing: root.sp(6)
              visible: root.showDisabled && root.disabledDevices.length > 0

              SectionLabel {
                icon: "\uf011"
                text: "DISABLED"
                foreground: root.barForeground
                fontFamily: root.barFontFamily
              }

              // Collapsed by default: the devices matter only when turning one
              // back on.
              DropdownField {
                id: disabledField
                width: parent.width
                glyph: "󰐥"
                summary: root.disabledDevices.length === 1
                  ? "1 device turned off"
                  : root.disabledDevices.length + " devices turned off"
                actionText: root.disabledExpanded ? "Hide" : "Show"
                expanded: root.disabledExpanded
                hasCursor: root.cursorActive && root.focusSection === "disabled" && root.selectedIndex === -1
                onHasCursorChanged: if (hasCursor) root.ensureCursorVisible(disabledField)
                onToggled: root.disabledExpanded = !root.disabledExpanded
                onHeaderHovered: {
                  root.cursorActive = true
                  root.focusSection = "disabled"
                  root.selectedIndex = -1
                }

                Repeater {
                  model: root.disabledExpanded ? root.disabledDevices : []

                  DisabledRow {
                    required property var modelData
                    required property int index
                    width: disabledField.bodyWidth
                    entry: modelData
                    rowIndex: index
                  }
                }
              }
            }

            Text {
              visible: root.helperFailed
              width: parent.width
              wrapMode: Text.WordWrap
              textFormat: Text.PlainText
              text: "That change did not apply. The list shows what is set now."
              color: root.accent
              font.pixelSize: root.fontCaption
            }

            // ---- Scroll step ----
            PanelSeparator {
              visible: root.showStepFooter
              foreground: root.barForeground
            }

            // Same boxes as the settings view; the hint says what the step drives.
            Column {
              visible: root.showStepFooter
              width: parent.width
              spacing: root.sp(9)

              Item {
                width: parent.width
                implicitHeight: footerStepLabel.implicitHeight

                SectionLabel {
                  id: footerStepLabel
                  icon: "\uf1de"
                  text: "VOLUME STEP"
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: "per scroll notch · key press"
                  // Dimmed, but at AA: the old 40% opacity came out at
                  // 2.4:1 on the panel background.
                  color: Qt.darker(root.barForeground, 1.4)
                  font.family: root.barFontFamily
                  font.pixelSize: root.fontCaption
                  font.letterSpacing: 0.8
                }
              }

              Segmented {
                width: parent.width
                columns: 4
                choices: root.scrollStepChoices.map(function(v) { return { value: v, label: v + "%" } })
                selected: root.scrollStep
                onPicked: function(value) { root.setScrollStep(value) }
              }
            }
          }

          SettingsView {
            width: parent.width
            visible: root.settingsOpen
          }

          HelpView {
            width: parent.width
            visible: root.helpOpen
          }
        }
      }
    }
  }

  // ---- Reusable inline components ----

  // Output device row — cursor target inside the "output" section. Mouse
  // hover updates the panel cursor at the root; visuals come entirely
  // from hasCursor/current via CursorSurface, never from containsMouse.
  component SinkRow: CursorSurface {
    id: sinkRow
    required property var node
    required property int rowIndex

    readonly property bool isActive: root.sink && node && root.sink.id === node.id

    // Accent stripe marking the device in use.
    Rectangle {
      visible: sinkRow.isActive
      anchors.left: parent.left
      anchors.leftMargin: root.sp(2)
      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(2, root.sp(3))
      height: parent.height * 0.55
      radius: width / 2
      color: root.accent
    }
    hasCursor: root.cursorActive && root.focusSection === "output" && root.selectedIndex === rowIndex
    onHasCursorChanged: if (hasCursor) root.ensureCursorVisible(sinkRow)
    current: isActive
    foreground: root.barForeground
    fill: root.hoverFill
    currentFill: root.selectedFill
    implicitHeight: sinkInner.implicitHeight + (Style.spacing.xl * root.densityScale)

    Row {
      id: sinkInner
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: root.sp(6)
      anchors.rightMargin: root.sp(6)
      spacing: root.sp(8)

      Text {
        textFormat: Text.PlainText
        text: root.sinkGlyph(sinkRow.node)
        color: root.barForeground
        font.family: root.barFontFamily
        font.pixelSize: root.fontTitle
        width: root.sp(22)
        horizontalAlignment: Text.AlignHCenter
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        textFormat: Text.PlainText
        text: root.nodeLabel(sinkRow.node)
        color: root.barForeground
        font.family: root.barFontFamily
        font.pixelSize: root.fontBody
        font.bold: sinkRow.isActive
        elide: Text.ElideRight
        width: parent.width - 2 * (root.sp(22) + root.sp(8))
          - (Model.isBluetooth(sinkRow.node) ? root.sp(22) : 0)
        anchors.verticalCenter: parent.verticalCenter
      }
      // Marks Bluetooth devices; the device glyph still shows its kind.
      Text {
        visible: Model.isBluetooth(sinkRow.node)
        textFormat: Text.PlainText
        text: "󰂯"
        color: root.accent
        font.family: root.barFontFamily
        font.pixelSize: root.fontBody
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onContainsMouseChanged: if (containsMouse) {
        root.cursorActive = true
        root.focusSection = "output"
        root.selectedIndex = sinkRow.rowIndex
      }
      onClicked: root.setDefaultSink(sinkRow.node)
    }

    DisableButton {
      node: sinkRow.node
      kind: "sink"
      shown: sinkRow.hasCursor
      anchors.right: parent.right
      anchors.rightMargin: root.sp(6)
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  // Input device row — sibling of SinkRow for the "input" section.
  component SourceRow: CursorSurface {
    id: sourceRow
    required property var node
    required property int rowIndex

    readonly property bool isActive: root.source && node && root.source.id === node.id

    // Accent stripe marking the device in use.
    Rectangle {
      visible: sourceRow.isActive
      anchors.left: parent.left
      anchors.leftMargin: root.sp(2)
      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(2, root.sp(3))
      height: parent.height * 0.55
      radius: width / 2
      color: root.accent
    }
    hasCursor: root.cursorActive && root.focusSection === "input" && root.selectedIndex === rowIndex
    onHasCursorChanged: if (hasCursor) root.ensureCursorVisible(sourceRow)
    current: isActive
    foreground: root.barForeground
    fill: root.hoverFill
    currentFill: root.selectedFill
    implicitHeight: sourceInner.implicitHeight + (Style.spacing.xl * root.densityScale)

    Row {
      id: sourceInner
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: root.sp(6)
      anchors.rightMargin: root.sp(6)
      spacing: root.sp(8)

      Text {
        textFormat: Text.PlainText
        text: root.sourceGlyph(sourceRow.node)
        color: root.barForeground
        font.family: root.barFontFamily
        font.pixelSize: root.fontTitle
        width: root.sp(22)
        horizontalAlignment: Text.AlignHCenter
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        textFormat: Text.PlainText
        text: root.nodeLabel(sourceRow.node)
        color: root.barForeground
        font.family: root.barFontFamily
        font.pixelSize: root.fontBody
        font.bold: sourceRow.isActive
        elide: Text.ElideRight
        width: parent.width - 2 * (root.sp(22) + root.sp(8))
          - (Model.isBluetooth(sourceRow.node) ? root.sp(22) : 0)
        anchors.verticalCenter: parent.verticalCenter
      }
      // Marks Bluetooth devices; the device glyph still shows its kind.
      Text {
        visible: Model.isBluetooth(sourceRow.node)
        textFormat: Text.PlainText
        text: "󰂯"
        color: root.accent
        font.family: root.barFontFamily
        font.pixelSize: root.fontBody
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onContainsMouseChanged: if (containsMouse) {
        root.cursorActive = true
        root.focusSection = "input"
        root.selectedIndex = sourceRow.rowIndex
      }
      onClicked: root.setDefaultSource(sourceRow.node)
    }

    DisableButton {
      node: sourceRow.node
      kind: "source"
      shown: sourceRow.hasCursor
      anchors.right: parent.right
      anchors.rightMargin: root.sp(6)
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  // Per-app stream row — cursor target inside the "streams" section.
  // The stream has its own slider inline, so h/l from the keyboard
  // adjusts THIS stream's volume (not the global output) when the cursor
  // sits on this row. Enter/Space mutes the stream.
  component StreamRow: CursorSurface {
    id: streamRow
    required property var node
    required property int rowIndex

    readonly property real streamVolume: node && node.audio ? node.audio.volume : 0

    PwNodePeakMonitor {
      id: streamPeak
      node: streamRow.node
      enabled: root.opened && root.showPlayingBars && !!streamRow.node
    }
    readonly property bool streamMuted: node && node.audio ? node.audio.muted : false
    readonly property bool isActive: root.streamRepresentsPlayer(node, root.activeMediaPlayer)

    readonly property bool routed: root.streamRouteName(node) !== ""
    readonly property bool routeExpanded: !!node && root.expandedStreamId === node.id
    readonly property var routeChoices: {
      if (!routeExpanded) return []
      var list = [{ sink: null }]
      for (var i = 0; i < root.displayAudioSinks.length; i++)
        list.push({ sink: root.displayAudioSinks[i] })
      return list
    }

    hasCursor: root.cursorActive && root.focusSection === "streams" && root.selectedIndex === rowIndex
    onHasCursorChanged: if (hasCursor) root.ensureCursorVisible(streamRow)
    current: isActive
    foreground: root.barForeground
    fill: root.hoverFill
    currentFill: root.selectedFill
    implicitHeight: streamColumn.implicitHeight + (Style.spacing.xl * root.densityScale)

    Column {
      id: streamColumn
      // Apps play into the output, so they fade with it when it is muted,
      // like the output and input rows do.
      opacity: root.outputMuted ? 0.5 : 1.0
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: root.sp(6)
      anchors.rightMargin: root.sp(6)
      spacing: root.sp(2)

      Row {
        width: parent.width
        spacing: root.sp(8)

        Text {
          id: streamMuteIcon
          textFormat: Text.PlainText
          text: streamRow.streamMuted ? "󰝟" : "󰕾"
          color: root.barForeground
          font.family: root.barFontFamily
          font.pixelSize: root.fontTitle
          width: root.sp(22)
          horizontalAlignment: Text.AlignHCenter
          anchors.verticalCenter: parent.verticalCenter
          opacity: streamRow.streamMuted ? 0.5 : 1.0

          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              if (streamRow.node && streamRow.node.audio)
                streamRow.node.audio.muted = !streamRow.node.audio.muted
            }
          }
        }

        Text {
          textFormat: Text.PlainText
          text: root.streamDisplayName(streamRow.node)
          color: root.barForeground
          font.family: root.barFontFamily
          font.pixelSize: root.fontBody
          font.bold: streamRow.isActive
          elide: Text.ElideRight
          width: parent.width - streamMuteIcon.width - streamPct.width - root.sp(16)
            - (streamEq.visible ? streamEq.width + root.sp(8) : 0)
          anchors.verticalCenter: parent.verticalCenter
        }

        EqBars {
          id: streamEq
          peak: streamPeak.peak
          anchors.verticalCenter: parent.verticalCenter
        }

        Text {
          id: streamPct
          textFormat: Text.PlainText
          text: Math.round(streamRow.streamVolume * 100) + "%"
          color: Qt.darker(root.barForeground, 1.5)
          font.family: root.barFontFamily
          font.pixelSize: root.fontCaption
          font.bold: true
          width: root.sp(36)
          horizontalAlignment: Text.AlignRight
          anchors.verticalCenter: parent.verticalCenter
          opacity: streamRow.streamMuted ? 0.5 : 1.0
        }
      }

      PanelSlider {
        bar: root.bar
        width: parent.width
        minimum: 0
        maximum: 1.5
        step: root.scrollStep / 100
        value: streamRow.streamVolume
        fillColor: root.accent
        knobColor: root.accent
        opacity: streamRow.streamMuted ? 0.5 : 1.0

        onMoved: function(v) {
          if (streamRow.node && streamRow.node.audio) streamRow.node.audio.volume = v
        }
        onRightClicked: {
          if (streamRow.node && streamRow.node.audio)
            streamRow.node.audio.muted = !streamRow.node.audio.muted
        }
      }

      // Where this app plays, as a field that opens to the output choices,
      // with a mute switch beside it (on = playing).
      Item {
        width: parent.width
        implicitHeight: Math.max(streamField.visible ? streamField.implicitHeight : 0, streamMuteSwitch.implicitHeight)

        AccentSwitch {
          id: streamMuteSwitch
          anchors.right: parent.right
          y: streamField.visible ? streamField.headerCenterY - height / 2 : 0
          checked: !streamRow.streamMuted
          onToggled: {
            if (streamRow.node && streamRow.node.audio)
              streamRow.node.audio.muted = !streamRow.node.audio.muted
          }

          PanelToolTip {
            visible: streamMuteSwitch.containsMouse
            text: (streamRow.streamMuted ? "Unmute " : "Mute ") + (root.streamApp(streamRow.node) || root.streamLabel(streamRow.node))
            fontFamily: root.barFontFamily
          }
        }

        DropdownField {
          id: streamField
          visible: root.showRouting
          anchors.left: parent.left
          anchors.right: streamMuteSwitch.left
          anchors.rightMargin: root.sp(8)
          glyph: "󰓃"
          summary: root.streamRouteSummary(streamRow.node)
          expanded: streamRow.routeExpanded
          onToggled: root.expandedStreamId = streamRow.routeExpanded ? -1 : streamRow.node.id

          Column {
            width: parent.width
            spacing: root.sp(3)

            Text {
              textFormat: Text.PlainText
              text: "Where should " + (root.streamApp(streamRow.node) || root.streamLabel(streamRow.node)) + " play?"
              color: root.barForeground
              font.family: root.barFontFamily
              font.pixelSize: root.fontCaption
              font.bold: true
              elide: Text.ElideRight
              width: parent.width
            }

            Repeater {
              model: streamRow.routeChoices

              Text {
                required property var modelData
                readonly property bool chosen: modelData.sink
                  ? root.streamRouteName(streamRow.node) === String(modelData.sink.name)
                  : !streamRow.routed
                textFormat: Text.PlainText
                text: (chosen ? "󰐾  " : "󰄰  ")
                  + (modelData.sink
                    ? root.nodeLabel(modelData.sink)
                    : "Default output (" + root.nodeLabel(root.sink) + ")")
                color: chosen ? root.accent : (choiceMouse.containsMouse ? root.barForeground : Qt.darker(root.barForeground, 1.25))
                font.family: root.barFontFamily
                font.pixelSize: root.fontCaption
                font.bold: chosen
                elide: Text.ElideRight
                width: parent.width
                leftPadding: root.sp(6)

                MouseArea {
                  id: choiceMouse
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  // The picker stays open so the pin checkbox below can follow.
                  onClicked: root.routeStream(streamRow.node, parent.modelData.sink)
                }
              }
            }

            // Pins the app to the output chosen above, or to the one it is on now.
            Text {
              id: pinToggle
              readonly property var pin: root.streamPin(streamRow.node)
              readonly property string targetName: Model.pinTarget(root.streamInfo[streamRow.node ? streamRow.node.id : -1])
              readonly property bool checked: !!pin && pin.sink === targetName
              visible: targetName !== ""
              textFormat: Text.PlainText
              text: (checked ? "󰄲  " : "󰄱  ") + "Always play " + (root.streamApp(streamRow.node) || root.streamLabel(streamRow.node))
                + " on " + root.sinkLabelFor(targetName)
              color: checked ? root.accent : (pinMouse.containsMouse ? root.barForeground : Qt.darker(root.barForeground, 1.25))
              font.family: root.barFontFamily
              font.pixelSize: root.fontCaption
              font.bold: checked
              elide: Text.ElideRight
              width: parent.width
              leftPadding: root.sp(6)
              topPadding: root.sp(4)

              MouseArea {
                id: pinMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (pinToggle.checked) {
                    root.unpinStream(streamRow.node)
                    return
                  }
                  root.pinStream(streamRow.node, pinToggle.targetName, root.sinkLabelFor(pinToggle.targetName))
                }
              }
            }
          }
        }
      }

      // FX chip: which way this app is routed. Hidden when FX are off or
      // the panel is busy applying. system mode = all FX on; apps mode =
      // only non-excluded apps get FX.
      Rectangle {
        id: fxBypassChip
        visible: root.showFxSection && root.fxStatus.active && !root.fxRulesBusy && !root.fxApplying
        readonly property bool bypassed: {
          var ex = root.fxStatus.excluded || []
          var key = root.streamLabelKey(root.streamLabel(streamRow.node))
          for (var i = 0; i < ex.length; i++) {
            var e = String(ex[i]).toLowerCase()
            if (e === key || e.indexOf(key) !== -1 || key.indexOf(e) !== -1) return true
          }
          return false
        }
        width: fxBypassLabel.implicitWidth + root.sp(12)
        height: fxBypassLabel.implicitHeight + root.sp(6)
        radius: height / 2
        color: bypassed ? Util.alpha(root.barForeground, 0.08) : Util.alpha(root.barForeground, 0.22)
        border.width: bypassed ? 0 : 1
        border.color: root.barForeground

        Text {
          id: fxBypassLabel
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: fxBypassChip.bypassed ? "FX OFF" : "FX ON"
          color: root.barForeground
          font.family: root.barFontFamily
          font.pixelSize: root.fontCaption
          font.bold: true
        }

        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          hoverEnabled: true
          onClicked: root.fxToggleApp(root.streamLabel(streamRow.node))
        }
      }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      acceptedButtons: Qt.NoButton
      propagateComposedEvents: true
      onContainsMouseChanged: if (containsMouse) {
        root.cursorActive = true
        root.focusSection = "streams"
        root.selectedIndex = streamRow.rowIndex
      }
    }
  }

  // Trailing power glyph on a device row; appears with the row's cursor.
  component DisableButton: Text {
    id: disableButton
    required property var node
    required property string kind
    property bool shown: false

    textFormat: Text.PlainText
    text: "󰐥"
    color: root.barForeground
    font.family: root.barFontFamily
    font.pixelSize: root.fontBody
    width: root.sp(22)
    horizontalAlignment: Text.AlignHCenter
    opacity: shown ? (disableMouse.containsMouse ? 1.0 : 0.55) : 0

    MouseArea {
      id: disableMouse
      anchors.fill: parent
      enabled: disableButton.shown
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: root.disableDevice(disableButton.node, disableButton.kind)
    }

    PanelToolTip {
      visible: disableMouse.containsMouse && disableButton.shown
      text: "Disable device (d)"
      fontFamily: root.barFontFamily
    }
  }

  // Row in the "disabled" section. The device no longer exists in PipeWire,
  // so this works from the saved name and label; clicking re-enables it.
  component DisabledRow: CursorSurface {
    id: disabledRow
    required property var entry
    required property int rowIndex

    hasCursor: root.cursorActive && root.focusSection === "disabled" && root.selectedIndex === rowIndex
    onHasCursorChanged: if (hasCursor) root.ensureCursorVisible(disabledRow)
    foreground: root.barForeground
    fill: root.hoverFill
    currentFill: root.selectedFill
    implicitHeight: disabledInner.implicitHeight + (Style.spacing.xl * root.densityScale)

    Row {
      id: disabledInner
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: root.sp(6)
      anchors.rightMargin: root.sp(6)
      spacing: root.sp(8)
      opacity: 0.55

      Text {
        textFormat: Text.PlainText
        text: disabledRow.entry.kind === "source" ? "󰍭" : "󰓄"
        color: root.barForeground
        font.family: root.barFontFamily
        font.pixelSize: root.fontTitle
        width: root.sp(22)
        horizontalAlignment: Text.AlignHCenter
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        textFormat: Text.PlainText
        text: disabledRow.entry.label
        color: root.barForeground
        font.family: root.barFontFamily
        font.pixelSize: root.fontBody
        elide: Text.ElideRight
        width: parent.width - root.sp(22) - root.sp(8) - enableHint.width - root.sp(8)
          - (Model.isBluetooth({ name: disabledRow.entry.name }) ? root.sp(22) : 0)
        anchors.verticalCenter: parent.verticalCenter
      }
      // Marks Bluetooth devices; the device glyph still shows its kind.
      Text {
        visible: Model.isBluetooth({ name: disabledRow.entry.name })
        textFormat: Text.PlainText
        text: "󰂯"
        color: root.accent
        font.family: root.barFontFamily
        font.pixelSize: root.fontBody
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        id: enableHint
        textFormat: Text.PlainText
        text: "ENABLE"
        color: root.barForeground
        font.family: root.barFontFamily
        font.pixelSize: root.fontCaption
        font.bold: true
        opacity: disabledRow.hasCursor ? 1.0 : 0
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onContainsMouseChanged: if (containsMouse) {
        root.cursorActive = true
        root.focusSection = "disabled"
        root.selectedIndex = disabledRow.rowIndex
      }
      onClicked: root.enableDevice(disabledRow.entry)
    }
  }

  // An outlined field that reads as "click to choose": an icon, a summary and
  // a chevron. Its content (options) opens inside the same outline.
  component DropdownField: CursorSurface {
    id: field
    property bool expanded: false
    property string summary: ""
    property string glyph: ""
    property string actionText: ""
    readonly property real bodyWidth: width - 2 * root.sp(8)
    // Vertical middle of the summary line, for aligning controls beside it.
    readonly property real headerCenterY: fieldColumn.y + fieldHeader.y + fieldHeader.height / 2
    default property alias content: fieldBody.data
    signal toggled()
    signal headerHovered()

    bordered: true
    foreground: root.barForeground
    fill: root.hoverFill
    implicitHeight: fieldColumn.implicitHeight + 2 * root.sp(6)

    Column {
      id: fieldColumn
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: root.sp(8)
      anchors.topMargin: root.sp(6)
      spacing: root.sp(6)

      Item {
        id: fieldHeader
        width: parent.width
        implicitHeight: Math.max(fieldSummary.implicitHeight, fieldAction.implicitHeight)
        opacity: fieldMouse.containsMouse || field.expanded || field.hasCursor ? 1.0 : 0.8

        Text {
          id: fieldGlyph
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: field.glyph
          color: root.barForeground
          font.family: root.barFontFamily
          font.pixelSize: root.fontCaption
          width: text ? root.sp(18) : 0
        }

        Text {
          id: fieldSummary
          anchors.left: fieldGlyph.right
          anchors.right: fieldAction.left
          anchors.rightMargin: root.sp(8)
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: field.summary
          color: root.barForeground
          font.family: root.barFontFamily
          font.pixelSize: root.fontCaption
          elide: Text.ElideRight
        }

        Text {
          id: fieldAction
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: (field.actionText ? field.actionText + " " : "") + (field.expanded ? "󰅃" : "󰅀")
          color: root.barForeground
          font.family: root.barFontFamily
          font.pixelSize: root.fontCaption
          font.bold: true
        }

        MouseArea {
          id: fieldMouse
          anchors.fill: parent
          anchors.margins: -root.sp(6)
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onContainsMouseChanged: if (containsMouse) field.headerHovered()
          onClicked: field.toggled()
        }
      }

      Rectangle {
        visible: field.expanded
        width: parent.width
        height: 1
        color: Util.alpha(root.barForeground, 0.15)
      }

      Column {
        id: fieldBody
        visible: field.expanded
        width: parent.width
        spacing: root.sp(3)
      }
    }
  }

  // Three accent bars that move with a PipeWire peak level, in the spirit of
  // a "now playing" equalizer. Hidden while silent.
  component EqBars: Row {
    id: eq
    property real peak: 0
    readonly property var levels: Model.eqBarLevels(peak, root.eqPhase)
    readonly property real barHeight: Math.round(root.fontBody * 0.85)

    visible: root.showPlayingBars && levels[0] > 0
    spacing: Math.max(1, root.sp(2))
    height: barHeight

    Repeater {
      model: 3

      Rectangle {
        required property int index
        anchors.bottom: parent.bottom
        width: Math.max(2, root.sp(3))
        height: Math.max(2, eq.barHeight * eq.levels[index])
        radius: width / 2
        color: root.accent
        Behavior on height { NumberAnimation { duration: 90 } }
      }
    }
  }

  // A row of text choices; the selected one is accent, bold and underlined.
  // choices: [{ value, label }].
  component ChoiceChips: Row {
    id: chips
    property var choices: []
    property var selected
    signal picked(var value)

    spacing: root.sp(8)

    Repeater {
      model: chips.choices

      Text {
        required property var modelData
        readonly property bool chosen: chips.selected === modelData.value
        textFormat: Text.PlainText
        text: modelData.label
        color: chosen ? root.accent : root.barForeground
        font.family: root.barFontFamily
        font.pixelSize: root.fontCaption
        font.bold: chosen
        font.underline: chosen
        opacity: chosen || chipMouse.containsMouse ? 1.0 : 0.55

        MouseArea {
          id: chipMouse
          anchors.fill: parent
          anchors.margins: -root.sp(3)
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: chips.picked(parent.modelData.value)
        }
      }
    }
  }

  // A labelled on/off switch row for the settings view.
  component SettingSwitch: Item {
    id: settingRow
    property string label: ""
    property bool checked: false
    signal toggled()

    implicitHeight: Math.max(settingLabel.implicitHeight, settingToggle.implicitHeight)

    Text {
      id: settingLabel
      anchors.left: parent.left
      anchors.right: settingToggle.left
      anchors.rightMargin: root.sp(8)
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: settingRow.label
      color: root.barForeground
      font.family: root.barFontFamily
      font.pixelSize: Math.round(root.fontBody * 0.92)
      elide: Text.ElideRight
    }

    AccentSwitch {
      id: settingToggle
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      checked: settingRow.checked
      onToggled: settingRow.toggled()
    }
  }

  // Replaces the panel content while the ? is on. Runs the engine's doctor
  // audit in place and, when the engine is missing, shows the install helper.
  component HelpView: Column {
    id: helpView
    spacing: root.sp(12)

    function shortSink(name) {
      if (!name) return "—"
      var parts = String(name).split(".")
      var tail = parts[parts.length - 1]
      return tail.replace(/__/g, " ").replace(/_/g, " ") || String(name)
    }

    PanelSeparator {
      foreground: root.barForeground
    }

    Item {
      width: parent.width
      implicitHeight: helpBack.implicitHeight

      Text {
        id: helpBack
        textFormat: Text.PlainText
        text: "󰁍 Back"
        color: root.barForeground
        font.family: root.barFontFamily
        font.pixelSize: root.fontCaption
        font.bold: true
        opacity: helpBackMouse.containsMouse ? 1.0 : 0.75

        MouseArea {
          id: helpBackMouse
          anchors.fill: parent
          anchors.margins: -root.sp(4)
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.helpOpen = false
        }
      }
    }

    SectionLabel {
      icon: "\uf05a"
      text: "TROUBLESHOOTING"
      foreground: root.barForeground
      fontFamily: root.barFontFamily
    }

    Text {
      width: parent.width
      wrapMode: Text.WordWrap
      textFormat: Text.PlainText
      text: "No sound or no microphone? Run the diagnostics — it checks the whole audio tree and names the exact fault."
      color: root.barForeground
      opacity: 0.8
      font.family: root.barFontFamily
      font.pixelSize: root.fontCaption
    }

    // Run button — same visual weight as a settings row.
    Rectangle {
      width: parent.width
      height: root.sp(34)
      radius: root.sp(8)
      color: doctorRunMouse.containsMouse ? root.selectedFill : root.hoverFill

      Text {
        id: doctorRunLabel
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: root.doctorRunLabel
        color: root.accent
        font.family: root.barFontFamily
        font.pixelSize: root.fontBody
        font.bold: true
      }

      MouseArea {
        id: doctorRunMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.runDoctor()
      }
    }

    // probe-died state: the audit was killed at its deadline (124, or 137
    // after a KILL) and printed no result. The button is back, but say why
    // there is nothing under it. Styled after the button's own label.
    Text {
      visible: text !== ""
      width: parent.width
      wrapMode: Text.WordWrap
      textFormat: Text.PlainText
      text: root.doctorDeadlineNotice
      color: doctorRunLabel.color
      font: doctorRunLabel.font
    }

    // ---- Results ----
    Column {
      width: parent.width
      visible: root.doctor !== null && root.doctorRunning === false
      spacing: root.sp(6)

      Repeater {
        model: {
          var d = root.doctor
          if (!d) return []
          var rows = []
          var engine = d.engine === "missing" ? "not installed"
            : d.engine === "unreachable" ? "installed but not answering"
            : d.engine
          rows.push({ label: "Engine", value: engine, warn: d.engine !== "active" })
          if (d.target) {
            rows.push({ label: "Output", value: helpView.shortSink(d.target) +
              (d.targetMuted ? " — muted" : " — " + Math.round((d.targetVolume || 0) * 100) + "%"),
              warn: d.targetMuted === true })
          }
          if (d.defaultSource) {
            rows.push({ label: "Microphone", value: d.sourceMuted ? "muted" : "live",
              warn: d.sourceMuted === true })
          }
          return rows
        }
        delegate: Row {
          width: parent.width
          spacing: root.sp(8)

          Text {
            textFormat: Text.PlainText
            text: modelData.label
            color: root.barForeground
            opacity: 0.65
            font.family: root.barFontFamily
            font.pixelSize: root.fontCaption
            font.bold: true
            width: root.sp(84)
          }
          Text {
            textFormat: Text.PlainText
            text: modelData.value
            color: modelData.warn ? root.accent : root.barForeground
            font.bold: modelData.warn
            font.family: root.barFontFamily
            font.pixelSize: root.fontCaption
            elide: Text.ElideRight
            width: parent.width - root.sp(92)
          }
        }
      }

      Repeater {
        model: root.doctor && root.doctor.faults ? root.doctor.faults : []
        delegate: Column {
          width: parent.width
          spacing: root.sp(2)

          Text {
            width: parent.width
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            text: "⚠ " + modelData
            color: root.accent
            font.bold: true
            font.family: root.barFontFamily
            font.pixelSize: root.fontCaption
          }
          Text {
            width: parent.width
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            text: Model.doctorFaultHint(modelData)
            color: root.barForeground
            opacity: 0.7
            font.family: root.barFontFamily
            font.pixelSize: root.fontCaption
          }
        }
      }

      Text {
        visible: root.doctor && root.doctor.ok === true
        width: parent.width
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        text: "Everything checks out — no faults found."
        color: root.barForeground
        opacity: 0.65
        font.family: root.barFontFamily
        font.pixelSize: root.fontCaption
      }
    }

    // ---- Engine install helper (only when missing) ----
    Column {
      width: parent.width
      visible: root.fxEngine === "missing" || (root.doctor && root.doctor.engine === "missing")
      spacing: root.sp(6)

      SectionLabel {
        icon: "\uf019"
        text: "INSTALL THE EFFECTS ENGINE"
        foreground: root.barForeground
        fontFamily: root.barFontFamily
      }

      Repeater {
        model: [
          "git clone https://github.com/gdeyoung/audiofx-engine ~/omarchy-audiofx",
          "cp ~/omarchy-audiofx/audiofx.py ~/omarchy-audiofx/irgen.py ~/.local/bin/",
          "sudo pacman -S --needed swh-plugins",
          "audiofx apply '{\"spatial\":60,\"bass\":50,\"night\":0,\"loud\":100}'",
        ]
        delegate: Row {
          width: parent.width
          spacing: root.sp(8)

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - copyBtn.width - root.sp(8)
            height: installCmd.implicitHeight + root.sp(10)
            radius: root.sp(6)
            color: root.hoverFill

            Text {
              id: installCmd
              anchors.fill: parent
              anchors.margins: root.sp(6)
              textFormat: Text.PlainText
              text: modelData
              color: root.barForeground
              font.family: "monospace"
              font.pixelSize: root.fontCaption
              elide: Text.ElideMiddle
              verticalAlignment: Text.AlignVCenter
            }
          }

          Text {
            id: copyBtn
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: copyMouse.copied ? "✓ Copied" : "Copy"
            color: copyMouse.containsMouse || copyMouse.copied ? root.accent : root.barForeground
            opacity: copyMouse.containsMouse || copyMouse.copied ? 1.0 : 0.7
            font.family: root.barFontFamily
            font.pixelSize: root.fontCaption
            font.bold: true

            MouseArea {
              id: copyMouse
              property bool copied: false
              anchors.fill: parent
              anchors.margins: -root.sp(4)
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                helpCopier.run(modelData)
                copied = true
                copyReset.restart()
              }
              Timer {
                id: copyReset
                interval: 1500
                onTriggered: copyMouse.copied = false
              }
            }
          }
        }
      }

      Text {
        width: parent.width
        wrapMode: Text.WordWrap
        textFormat: Text.PlainText
        text: "Then reload this panel. Effects are system-wide; this panel drives them."
        color: root.barForeground
        opacity: 0.65
        font.family: root.barFontFamily
        font.pixelSize: root.fontCaption
      }
    }

    CopyRunner { id: helpCopier }

    Text {
      width: parent.width
      textFormat: Text.PlainText
      text: "Open the troubleshooting guide 󰁔"
      color: docsMouse.containsMouse ? root.accent : root.barForeground
      opacity: docsMouse.containsMouse ? 1.0 : 0.75
      font.family: root.barFontFamily
      font.pixelSize: root.fontCaption
      font.bold: true

      MouseArea {
        id: docsMouse
        anchors.fill: parent
        anchors.margins: -root.sp(4)
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: openDocsProc.running = true
      }
    }
  }

  component SettingsView: Column {
    spacing: root.sp(12)

    PanelSeparator {
      foreground: root.barForeground
    }

    Item {
      width: parent.width
      implicitHeight: settingsBack.implicitHeight

      Text {
        id: settingsBack
        textFormat: Text.PlainText
        text: "󰁍 Back"
        color: root.barForeground
        font.family: root.barFontFamily
        font.pixelSize: root.fontCaption
        font.bold: true
        opacity: backMouse.containsMouse ? 1.0 : 0.75

        MouseArea {
          id: backMouse
          anchors.fill: parent
          anchors.margins: -root.sp(4)
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.settingsOpen = false
        }
      }
    }

    SectionLabel {
      icon: "\uf1fc"
      text: "DENSITY"
      foreground: root.barForeground
      fontFamily: root.barFontFamily
    }

    Segmented {
      width: parent.width
      columns: 3
      choices: [
        { value: "compact", label: "Compact" },
        { value: "normal", label: "Normal" },
        { value: "comfortable", label: "Comfortable" }
      ]
      selected: root.density
      onPicked: function(value) { root.setSetting("density", value) }
    }

    SectionLabel {
      icon: "\uf031"
      text: "FONT SIZE"
      foreground: root.barForeground
      fontFamily: root.barFontFamily
    }

    Segmented {
      width: parent.width
      columns: 3
      choices: [
        { value: "small", label: "Small" },
        { value: "normal", label: "Normal" },
        { value: "large", label: "Large" }
      ]
      selected: root.fontSize
      onPicked: function(value) { root.setSetting("fontSize", value) }
    }

    SectionLabel {
      icon: "\uf1fb"
      text: "ACCENT"
      foreground: root.barForeground
      fontFamily: root.barFontFamily
    }

    AccentPicker { width: parent.width }

    PanelSeparator {
      foreground: root.barForeground
    }

    SectionLabel {
      icon: "\uf06e"
      text: "SHOW"
      foreground: root.barForeground
      fontFamily: root.barFontFamily
    }

    // The switches sit closer together than the view's sections.
    Column {
      width: parent.width
      spacing: root.sp(6)

      SettingSwitch {
        width: parent.width
        label: "Playing bars"
        checked: root.showPlayingBars
        onToggled: root.setSetting("showPlayingBars", !root.showPlayingBars)
      }

      SettingSwitch {
        width: parent.width
        label: "Output & input mute glyphs"
        checked: root.showSectionMutes
        onToggled: root.setSetting("showSectionMutes", !root.showSectionMutes)
      }

      SettingSwitch {
        width: parent.width
        label: "Output field under each app"
        checked: root.showRouting
        onToggled: root.setSetting("showRouting", !root.showRouting)
      }

      SettingSwitch {
        width: parent.width
        label: "Disabled devices section"
        checked: root.showDisabled
        onToggled: root.setSetting("showDisabled", !root.showDisabled)
      }

      SettingSwitch {
        width: parent.width
        label: "Effects section"
        checked: root.showFxSection
        onToggled: root.setSetting("showFxSection", !root.showFxSection)
      }

      SettingSwitch {
        width: parent.width
        label: "Version & GitHub link"
        checked: root.showHeaderInfo
        onToggled: root.setSetting("showHeaderInfo", !root.showHeaderInfo)
      }

      SettingSwitch {
        width: parent.width
        label: "Volume step footer"
        checked: root.showStepFooter
        onToggled: root.setSetting("showStepFooter", !root.showStepFooter)
      }
    }

    PanelSeparator {
      foreground: root.barForeground
    }

    SectionLabel {
      icon: "\uf1de"
      text: "VOLUME STEP"
      foreground: root.barForeground
      fontFamily: root.barFontFamily
    }

    Segmented {
      width: parent.width
      columns: 4
      choices: root.scrollStepChoices.map(function(v) { return { value: v, label: v + "%" } })
      selected: root.scrollStep
      onPicked: function(value) { root.setScrollStep(value) }
    }
  }

  // On/off switch in the theme accent: accent track and knob when on, a dim
  // neutral track when off. No outline on hover. `focused` marks the keyboard
  // cursor with a brighter track and a larger knob instead of a ring.
  component AccentSwitch: Item {
    id: sw
    property bool checked: false
    property bool focused: false
    readonly property bool containsMouse: swMouse.containsMouse
    signal toggled()
    signal hovered(bool on)

    implicitWidth: root.sp(34)
    implicitHeight: root.sp(18)

    Rectangle {
      anchors.fill: parent
      radius: height / 2
      color: sw.checked
        ? Util.alpha(root.accent, sw.focused ? 0.55 : 0.3)
        : Util.alpha(root.barForeground, sw.focused ? 0.25 : 0.1)
      border.width: 1
      border.color: sw.checked ? root.accent : Util.alpha(root.barForeground, sw.focused ? 0.6 : 0.25)
      Behavior on color { ColorAnimation { duration: 120 } }

      Rectangle {
        width: parent.height - root.sp(sw.focused ? 3 : 6)
        height: width
        radius: width / 2
        anchors.verticalCenter: parent.verticalCenter
        x: sw.checked ? parent.width - width - (parent.height - height) / 2 : (parent.height - height) / 2
        color: sw.checked ? root.accent : Qt.darker(root.barForeground, 1.4)
        Behavior on x { NumberAnimation { duration: 120 } }
        Behavior on color { ColorAnimation { duration: 120 } }
      }
    }

    MouseArea {
      id: swMouse
      anchors.fill: parent
      anchors.margins: -root.sp(3)
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onContainsMouseChanged: sw.hovered(containsMouse)
      onClicked: sw.toggled()
    }
  }

  // Section title in the tandem style: a dim icon, then the bold title.
  // foreground/fontFamily match the stock header's properties so call sites
  // keep their bindings.
  component SectionLabel: Row {
    id: section
    property string icon: ""
    property string text: ""
    property color foreground: root.barForeground
    property string fontFamily: root.barFontFamily

    spacing: root.sp(7)

    Text {
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: section.icon
      color: section.foreground
      opacity: 0.65
      font.family: section.fontFamily
      font.pixelSize: Math.round(root.fontCaption * 1.2)
    }

    Text {
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      text: section.text
      color: Qt.darker(section.foreground, 1.4)
      font.family: section.fontFamily
      font.pixelSize: root.fontCaption
      font.bold: true
      font.letterSpacing: 1.2
    }
  }

  // Equal-width choice boxes in a grid (tandem's style); the chosen one is
  // tinted and outlined in the accent.
  component Segmented: Grid {
    id: segmented
    property var choices: []
    property var selected
    signal picked(var value)

    spacing: root.sp(6)
    readonly property real cellWidth: (width - (columns - 1) * spacing) / columns

    Repeater {
      model: segmented.choices

      Rectangle {
        id: choice
        required property var modelData
        readonly property bool chosen: segmented.selected === modelData.value
        width: segmented.cellWidth
        implicitHeight: choiceText.implicitHeight + root.sp(12)
        radius: root.sp(7)
        color: chosen
          ? Util.alpha(root.accent, 0.12)
          : Util.alpha(root.barForeground, choiceMouse.containsMouse ? 0.09 : 0.05)
        border.width: chosen ? 2 : 1
        border.color: chosen ? root.accent : Util.alpha(root.barForeground, 0.12)

        Text {
          id: choiceText
          anchors.centerIn: parent
          textFormat: Text.PlainText
          text: choice.modelData.label
          color: choice.chosen ? root.accent : root.barForeground
          font.family: root.barFontFamily
          font.pixelSize: root.fontCaption
          font.bold: choice.chosen
        }

        MouseArea {
          id: choiceMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: segmented.picked(choice.modelData.value)
        }
      }
    }
  }

  // The theme's own accent, then the other colours of its palette, each drawn
  // in its real colour. The chosen one is ringed.
  component AccentPicker: Flow {
    id: picker
    spacing: root.sp(5)

    Repeater {
      model: accentSource.available

      Rectangle {
        id: swatch
        required property string modelData
        readonly property bool chosen: root.accentChoice === modelData
        readonly property bool isTheme: modelData === "theme"
        width: isTheme ? themeLabel.implicitWidth + root.sp(30) : root.sp(23)
        height: root.sp(23)
        radius: height / 2
        color: isTheme ? Util.alpha(root.barForeground, 0.06) : accentSource.colorOf(modelData)
        border.width: chosen ? 2 : 1
        border.color: chosen ? root.barForeground : Util.alpha(root.barForeground, isTheme ? 0.25 : 0.15)

        // The theme entry is a pill with a dot in the theme's own accent.
        Rectangle {
          visible: swatch.isTheme
          anchors.left: parent.left
          anchors.leftMargin: root.sp(7)
          anchors.verticalCenter: parent.verticalCenter
          width: root.sp(11)
          height: width
          radius: width / 2
          color: Color.accent
        }

        Text {
          id: themeLabel
          visible: swatch.isTheme
          anchors.right: parent.right
          anchors.rightMargin: root.sp(8)
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: "Theme"
          color: root.barForeground
          font.family: root.barFontFamily
          font.pixelSize: root.fontCaption
          font.bold: swatch.chosen
        }

        MouseArea {
          id: swatchMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.setSetting("accent", swatch.modelData)
        }

        PanelToolTip {
          visible: swatchMouse.containsMouse
          text: swatch.isTheme ? "Theme accent" : swatch.modelData.charAt(0).toUpperCase() + swatch.modelData.slice(1)
          fontFamily: root.barFontFamily
        }
      }
    }
  }
}
