.pragma library
// Probe.js — how the panel starts a one-shot command. Pure JS so the command
// shape and the deadlines are unit-tested without QML (tests/deadline.test.mjs).
//
// v0.5.1, marketplace review #16029 (on a sibling plugin): collectors had no
// hard deadline, so a stalled helper kept its Process "running" forever and
// the `if (!proc.running)` refresh guards never let it recover. Every
// one-shot command now goes through timeout(1):
//
//   timeout -k 1 <deadline> <command> [args...]
//
// timeout puts itself and the command in one process group; at the deadline
// the whole group gets SIGTERM, a second later SIGKILL — a stalled helper
// takes its children with it. The run then exits non-zero (124, or 137 after
// a KILL), its output is incomplete (JSON.parse rejects it, so nothing
// partial is applied) and `running` clears on process death, which re-arms
// the timer or queue that started it.
//
// Deadlines are per command, whole seconds, at least 5x the runtime measured
// on the reference machine (every command answerable there is 2–25 ms warm)
// and never below what a slow-but-recovering run needs: the engine's apply
// waits 10 s for its sink before it rolls back, so it gets 20 s. bin/audiofx
// bounds each of its own pactl / pw-metadata calls to 2 s, with --foreground:
// the inner limit does not create a second process group, so this outer
// deadline owns the run and every process it spawns.

var TIMEOUT = "/usr/bin/timeout"
var KILL_AFTER_S = 1

// Milliseconds a run may take before it is terminated.
var DEADLINE_MS = {
  availability: 2000,   // omarchy-audio-sink-availability — every 5 s while open; one unbounded pactl list
  volumeSink: 2000,     // omarchy-audio-output-sink — every 15 s, open or closed; up to three unbounded pactl calls
  helper: 5000,         // bin/audiofx list-* reads, pin / route writes, set-default-sink (moves each stream)
  device: 8000,         // bin/audiofx disable / enable — a card profile switch; three calls bounded to 2 s inside
  fxStatus: 3000,       // bin/audiofx fx-status — every 5 s while open; engine: Python + pactl + systemctl
  fxApply: 20000,       // bin/audiofx fx-apply — the engine's own transaction waits 10 s for the sink, then rolls back
  fxRules: 5000,        // bin/audiofx fx-rules — reconcile moves each stream
  doctor: 10000,        // bin/audiofx fx-doctor — manual; ~8 unbounded calls on a possibly wedged tree
  docs: 5000,           // xdg-open of the troubleshooting guide (a handoff to the running browser)
  copy: 5000            // wl-copy of an install command
}

// [timeout, -k, 1, <seconds>, argv…]. The deadline rounds UP to whole seconds.
function wrap(deadlineMs, argv) {
  var out = [TIMEOUT, "-k", String(KILL_AFTER_S), String(Math.ceil(deadlineMs / 1000))]
  for (var i = 0; i < argv.length; i++) out.push(argv[i])
  return out
}

// A bash script, its own arguments after the path.
function script(deadlineMs, scriptPath, args) {
  var argv = ["/bin/bash", scriptPath]
  if (args) {
    for (var i = 0; i < args.length; i++) argv.push(args[i])
  }
  return wrap(deadlineMs, argv)
}
