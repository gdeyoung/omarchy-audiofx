#!/usr/bin/env node
// deadline.test.mjs — every one-shot command has a hard deadline (v0.5.1).
//
// Marketplace review (#16029), on a sibling plugin: "recurring probe processes
// have no hard deadline, output cap, or timeout cleanup. A stalled local
// helper leaves that probe permanently running; the refresh guards then
// prevent recovery." The same shape was here: every collector was started
// bare and re-armed only through `if (!proc.running)`. These tests pin the
// contract that fixes it:
//   1. the panel starts no one-shot command without timeout(1) in front of it,
//   2. a stalled helper is TERM'd at its deadline and KILL'd a second later,
//      together with every descendant it spawned — including one parked in
//      the routing lock's 30 s wait,
//   3. a run that hit its deadline never looks like a success (non-zero exit),
//   4. the real commands finish far inside their deadlines, unchanged,
//   5. a killed run never leaves a busy flag set.
// Run: node --test tests/deadline.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const root = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const TIMEOUT = "/usr/bin/timeout";
const helper = path.join(root, "bin", "audiofx");
const qml = (name) => readFileSync(path.join(root, name), "utf8");

// Probe.js is a QML JS library (`.pragma library`), not an ES module: evaluate
// it the way the QML engine does — one shared, stateless scope.
const loadProbe = () => {
  const scope = vm.createContext({});
  vm.runInContext(
    qml("Probe.js").replace(/^\.pragma library\s*$/m, ""),
    scope, { filename: "Probe.js" });
  return scope;
};

// Probe.js is evaluated in its own realm, so its arrays carry another
// Array.prototype; copy them into this one before a strict deepEqual.
const argv = (a) => [...a];
const run = (argv_, opts = {}) =>
  spawnSync(argv_[0], argv_.slice(1), { encoding: "utf8", timeout: 20_000, ...opts });

// Count a planted process by its own argv[0], never with pgrep -f: the latter
// also matches shells whose command text mentions the marker. Returns PIDs so
// a failing assertion cannot leave the stub behind.
const markerPids = (marker) => {
  const ps = spawnSync("/usr/bin/ps", ["-eo", "pid=,args="], { encoding: "utf8" });
  return ps.stdout.split("\n").map((line) => line.trim().match(/^(\d+)\s+(\S+)/))
    .filter((fields) => fields && fields[2] === marker)
    .map((fields) => Number(fields[1]));
};

const withScript = (source, fn) => {
  const dir = mkdtempSync(path.join(tmpdir(), "audiofx-deadline-"));
  const file = path.join(dir, "probe.sh");
  writeFileSync(file, source);
  try {
    return fn(file);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
};

// --- the commands the panel starts ---------------------------------------------
test("Probe.wrap: timeout(1) with --kill-after goes in front of the argv", () => {
  const Probe = loadProbe();
  assert.deepEqual(argv(Probe.wrap(3000, ["/p/bin/audiofx", "fx-status"])),
    [TIMEOUT, "-k", "1", "3", "/p/bin/audiofx", "fx-status"]);
  // a system command by name resolves through PATH exactly as before
  assert.deepEqual(argv(Probe.wrap(2000, ["omarchy-audio-output-sink"])),
    [TIMEOUT, "-k", "1", "2", "omarchy-audio-output-sink"]);
  // whole seconds, rounded up: a 2.5 s deadline must not shorten to 2
  assert.deepEqual(argv(Probe.wrap(2500, ["sh", "-c", "exec xdg-open \"$1\"", "sh", "https://x"])),
    [TIMEOUT, "-k", "1", "3", "sh", "-c", "exec xdg-open \"$1\"", "sh", "https://x"]);
});

test("Probe.script: /bin/bash, the script path, then the probe's own arguments", () => {
  const Probe = loadProbe();
  assert.deepEqual(argv(Probe.script(3000, "/p/probe.sh", ["--verbose"])),
    [TIMEOUT, "-k", "1", "3", "/bin/bash", "/p/probe.sh", "--verbose"]);
  assert.deepEqual(argv(Probe.script(3000, "/p/probe.sh")),
    [TIMEOUT, "-k", "1", "3", "/bin/bash", "/p/probe.sh"]);
});

test("every deadline is a whole number of seconds of at least 2 s, one per probe", () => {
  const { DEADLINE_MS } = loadProbe();
  const want = ["availability", "volumeSink", "helper", "device", "fxStatus",
    "fxApply", "fxRules", "doctor", "docs", "copy"];
  assert.deepEqual(Object.keys(DEADLINE_MS).sort(), want.sort());
  for (const [probe, ms] of Object.entries(DEADLINE_MS)) {
    assert.ok(Number.isInteger(ms) && ms >= 2000 && ms % 1000 === 0, `${probe}: ${ms} ms`);
  }
});

// --- the deadline itself --------------------------------------------------------
test("a stalled helper is terminated at its deadline, with every descendant, and reports failure", () => {
  const Probe = loadProbe();
  const marker = `audiofx-deadline-test-${process.pid}`;
  withScript(
    `#!/bin/bash
# a helper that hangs, with a child of its own hanging alongside
exec -a ${marker} /usr/bin/sleep 30 &
wait
`, (file) => {
    const t0 = Date.now();
    const r = run(Probe.script(1000, file));
    const ms = Date.now() - t0;
    assert.equal(r.status, 124, `exit ${r.status} signal ${r.signal}: a stalled run must not look like a success`);
    assert.ok(ms >= 900 && ms < 5000, `deadline 1 s + 1 s grace, the run took ${ms} ms`);
    // The TERM lands on the whole process group. Allow a moment for the reap.
    let left = "";
    for (let i = 0; i < 20; i++) {
      left = spawnSync("/usr/bin/pgrep", ["-f", marker], { encoding: "utf8" }).stdout.trim();
      if (left === "") break;
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 100);
    }
    assert.equal(left, "", `a descendant of the stalled helper survived: pid(s) ${left}`);
  });
});

test("the real helper, parked in the routing lock's 30 s wait, is terminated at its deadline instead", () => {
  const Probe = loadProbe();
  withStubs(({ env, fix }) => {
    const lock = path.join(env.XDG_RUNTIME_DIR, "audiofx.lock");
    // A peer holds the lock the way the other panel instance would — and
    // never lets go, the way a dead helper's lock would not either.
    const peer = spawn("/usr/bin/flock", [lock, "sleep", "30"], { stdio: "ignore" });
    try {
      let held = false;
      for (let i = 0; i < 50 && !held; i++) {
        held = spawnSync("/usr/bin/flock", ["-n", lock, "true"]).status !== 0;
        if (!held) Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 100);
      }
      assert.ok(held, "the peer never took the lock");
      const t0 = Date.now();
      const r = run(Probe.wrap(1000, [helper, "route", "60", "speakers"]), { env });
      const ms = Date.now() - t0;
      assert.ok(r.status === 124 || r.signal === "SIGKILL",
        `exit ${r.status} signal ${r.signal}`);
      assert.ok(ms < 5000, `flock -w 30 would have waited 30 s; the run took ${ms} ms`);
      // The route never ran: the lock was never granted.
      assert.doesNotMatch(readFileSync(path.join(fix, "calls.log"), "utf8"), /pw-metadata 60 /);
    } finally {
      peer.kill("SIGKILL");
    }
  });
});

test("the helper keeps its 2 s per-tool limit without waiting for the outer deadline", () => {
  const Probe = loadProbe();
  withStubs(({ env, fix }) => {
    const marker = `audiofx-inner-limit-${process.pid}`;
    env.AUDIOFX_TEST_STALL_MARKER = marker;
    try {
      const t0 = Date.now();
      const r = run(Probe.wrap(5000, [helper, "route", "60", "speakers"]), { env, stdio: "ignore" });
      const ms = Date.now() - t0;
      assert.equal(r.status, 124, `exit ${r.status} signal ${r.signal}`);
      assert.ok(ms >= 1900 && ms < 4000, `the inner limit is 2 s; the run took ${ms} ms`);
      assert.match(readFileSync(path.join(fix, "stall-pid"), "utf8"), /^\d+\s+\d+\n?$/);
      assert.deepEqual(markerPids(marker), [], "the TERM-responsive stub survived its inner limit");
    } finally {
      for (const pid of markerPids(marker)) {
        try { process.kill(pid, "SIGKILL"); } catch (error) { if (error.code !== "ESRCH") throw error; }
      }
    }
  });
});

test("the outer deadline owns every process a stalled route spawns", () => {
  const Probe = loadProbe();
  withStubs(({ env, fix }) => {
    const marker = `audiofx-outer-owner-${process.pid}`;
    env.AUDIOFX_TEST_STALL_MARKER = marker;
    writeFileSync(path.join(fix, "stall-ignore-term"), "");
    try {
      const t0 = Date.now();
      const r = run(Probe.wrap(1000, [helper, "route", "60", "speakers"]), { env, stdio: "ignore" });
      const ms = Date.now() - t0;
      assert.ok(r.status === 124 || r.status === 137 || r.signal === "SIGKILL",
        `exit ${r.status} signal ${r.signal}: the deadline must report failure`);
      assert.ok(ms < 5000, `deadline 1 s + 1 s grace, the run took ${ms} ms`);
      const started = readFileSync(path.join(fix, "stall-pid"), "utf8");
      assert.match(started, /^\d+\s+\d+\n?$/,
        "the route never reached the stalled stub");
      // A nested timeout(1) without --foreground calls setpgid(0, 0). Its
      // TERM-ignoring child then survives the outer wrapper's group KILL. On
      // v0.5.2 this assertion fails with one live marker; the fix leaves none.
      let left = markerPids(marker);
      for (let i = 0; i < 20 && left.length > 0; i++) {
        Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 100);
        left = markerPids(marker);
      }
      assert.deepEqual(left, [], `a route child outlived the outer deadline: pid(s) ${left.join(", ")}`);
      assert.equal(Number(started.trim().split(/\s+/)[1]), r.pid,
        "the route child must stay in the outer timeout's process group");
    } finally {
      for (const pid of markerPids(marker)) {
        try { process.kill(pid, "SIGKILL"); } catch (error) { if (error.code !== "ESRCH") throw error; }
      }
    }
  });
});

test("every per-tool timeout in bin/audiofx leaves the outer wrapper as the only group owner", () => {
  const code = readFileSync(helper, "utf8").split("\n")
    .filter((line) => !line.trimStart().startsWith("#")).join("\n");
  assert.doesNotMatch(code, /\btimeout\s+(?!--foreground\b)[^\s&|)]/,
    "a nested timeout without --foreground creates a second process group");
  assert.match(code, /bounded\(\)\s*\{\s*timeout --foreground 2 "\$@"\s*\}/);
});

test("a healthy command passes through untouched: same output, same stderr, exit 0", () => {
  const Probe = loadProbe();
  const r = run(Probe.wrap(3000, ["/bin/bash", "-c", "echo '{\"active\":true}'; printf 'a note' >&2"]));
  assert.equal(r.status, 0, `exit ${r.status} signal ${r.signal}`);
  assert.equal(r.stdout, "{\"active\":true}\n");
  assert.equal(r.stderr, "a note");
  // The clipboard command's shape: stdin reaches the wrapped command.
  // Copy.js sends the base64 as one line, so `read` needs the newline.
  const c = run(Probe.wrap(3000, ["sh", "-c", 'IFS= read -r b64; printf "%s" "$b64" | base64 -d', "sh"]),
    { input: "aGVsbG8K\n" });
  assert.equal(c.status, 0, `exit ${c.status} signal ${c.signal}`);
  assert.equal(c.stdout, "hello\n");
});

// --- the real commands, through the wrapper -------------------------------------
// The commands that change routing, card profiles or the engine run against
// stubs (as in test/audiofx.test.sh) so the test never touches the machine.
// Run one wrapped command and check it came back well inside its deadline.
const check = (Probe) => (label, deadlineMs, argv_, opts) => {
  assert.ok(Number.isInteger(deadlineMs) && deadlineMs > 0, `${label}: no deadline`);
  const t0 = Date.now();
  const r = run(Probe.wrap(deadlineMs, argv_), opts);
  const ms = Date.now() - t0;
  assert.notEqual(r.status, 124, `${label}: hit its ${deadlineMs} ms deadline`);
  assert.notEqual(r.status, 137, `${label}: had to be KILLed`);
  assert.equal(r.signal, null, `${label}: died on ${r.signal}`);
  assert.ok(ms * 5 < deadlineMs, `${label}: ${ms} ms against a ${deadlineMs} ms deadline (want >= 5x headroom)`);
  return r;
};

const omarchy = "/usr/bin/omarchy-audio-output-sink";

test("the read-only commands finish well inside their deadlines, for real",
  { skip: !existsSync(omarchy) && "Omarchy's audio scripts are not installed here" }, () => {
    const Probe = loadProbe();
    const D = Probe.DEADLINE_MS;
    const within = check(Probe);
    for (const [cmd, key] of [["omarchy-audio-sink-availability", "availability"],
      ["omarchy-audio-output-sink", "volumeSink"]]) {
      const r = within(cmd, D[key], [cmd]);
      assert.equal(r.status, 0, `${cmd}: exit ${r.status}`);
    }
    for (const [args, key] of [["list-disabled", "helper"], ["list-pins", "helper"], ["list-streams", "helper"]]) {
      const r = within("audiofx " + args, D[key], [helper, args]);
      assert.equal(r.status, 0, `audiofx ${args}: exit ${r.status}`);
    }
    // The engine is optional: without it fx-status fails fast and fx-doctor
    // reports "missing"; with it either may run. Neither may be slow about it.
    const s = within("audiofx fx-status", D.fxStatus, [helper, "fx-status"]);
    assert.ok(s.status === 0 || s.status === 1, `audiofx fx-status: exit ${s.status}`);
    if (s.status === 0) assert.doesNotThrow(() => JSON.parse(s.stdout), "fx-status: JSON");
    const d = within("audiofx fx-doctor", D.doctor, [helper, "fx-doctor"]);
    assert.ok(d.status === 0 || d.status === 1, `audiofx fx-doctor: exit ${d.status}`);
    assert.doesNotThrow(() => JSON.parse(d.stdout), "fx-doctor: JSON");
  });

test("the commands that change routing, profiles or the engine finish inside their deadlines, unchanged", () => {
  const Probe = loadProbe();
  const D = Probe.DEADLINE_MS;
  const within = check(Probe);
  withStubs(({ env, fix }) => {
    const stubbed = (label, key, args) => {
      const r = within(label, D[key], [helper, ...args], { env });
      assert.equal(r.status, 0, `${label}: exit ${r.status}: ${r.stderr}`);
    };
    stubbed("audiofx route", "helper", ["route", "60", "speakers"]);
    stubbed("audiofx unroute", "helper", ["unroute", "60"]);
    stubbed("audiofx pin", "helper", ["pin", "Brave", "speakers", "Speakers", "60"]);
    stubbed("audiofx unpin", "helper", ["unpin", "Brave"]);
    stubbed("audiofx pin (kept for apply-pins)", "helper", ["pin", "Brave", "speakers", "Speakers"]);
    stubbed("audiofx apply-pins", "helper", ["apply-pins"]);
    stubbed("audiofx set-default-sink", "helper", ["set-default-sink", "1", "speakers"]);
    stubbed("audiofx disable", "device", ["disable", "bluez_output.AA_BB.1", "sink", "Pebble V3"]);
    stubbed("audiofx enable", "device", ["enable", "bluez_output.AA_BB.1"]);
    stubbed("audiofx fx-apply", "fxApply", ["fx-apply", '{"spatial":60,"bass":0,"night":0,"loud":0}']);
    stubbed("audiofx fx-rules", "fxRules", ["fx-rules", "apps", '["Steam"]']);
    // The wrapper changed nothing about what reaches the tools.
    const calls = readFileSync(path.join(fix, "calls.log"), "utf8");
    assert.match(calls, /^pactl set-card-profile bluez_card\.AA_BB off$/m);
    assert.match(calls, /^pactl set-card-profile bluez_card\.AA_BB a2dp-sink$/m);
    assert.match(calls, /^pactl move-sink-input 10 speakers$/m);
    assert.match(calls, /^engine apply \{"spatial":60,"bass":0,"night":0,"loud":0\}$/m);
    assert.match(calls, /^engine rules apps \["Steam"\]$/m);
  });
});

// --- stubs for the system tools bin/audiofx drives ------------------------------
// Each stub answers the reads with a fixture and logs every other call, so a
// wrapped command can be checked for what reached the tool. The routing lock
// and all state live under a temp dir.
function withStubs(fn) {
  const dir = mkdtempSync(path.join(tmpdir(), "audiofx-deadline-stubs-"));
  const bin = path.join(dir, "bin");
  const fix = path.join(dir, "fix");
  const env = {
    ...process.env,
    PATH: `${bin}:${process.env.PATH}`,
    STUB: fix,
    XDG_STATE_HOME: path.join(dir, "state"),
    XDG_CONFIG_HOME: path.join(dir, "config"),
    XDG_RUNTIME_DIR: path.join(dir, "run"),
    AUDIOFX_ENGINE: path.join(bin, "audiofx-engine"),
  };
  mkdirSync(bin);
  mkdirSync(fix);
  mkdirSync(env.XDG_RUNTIME_DIR);
  writeFileSync(path.join(fix, "sinks.json"), JSON.stringify([
    { index: 1, name: "speakers" }, { index: 2, name: "headset" },
    { index: 7, name: "bluez_output.AA_BB.1", properties: { "device.name": "bluez_card.AA_BB" } },
  ]));
  writeFileSync(path.join(fix, "inputs.json"), JSON.stringify([
    { index: 10, sink: 2, corked: false, properties: { "object.id": "60", "application.name": "Brave" } },
  ]));
  writeFileSync(path.join(fix, "cards.json"), JSON.stringify([{
    name: "bluez_card.AA_BB", active_profile: "a2dp-sink",
    profiles: {
      off: { sinks: 0, sources: 0, priority: 0, available: true },
      "a2dp-sink": { sinks: 1, sources: 0, priority: 10, available: true },
    },
  }]));
  writeFileSync(path.join(fix, "metadata.txt"), "");
  writeFileSync(path.join(fix, "calls.log"), "");
  const stub = (name, body) => {
    const file = path.join(bin, name);
    writeFileSync(file, `#!/bin/bash\n${body}\n`);
    chmodSync(file, 0o755);
  };
  stub("pactl", `case "$*" in
  "-f json list sinks") cat "$STUB/sinks.json" ;;
  "-f json list sink-inputs") cat "$STUB/inputs.json" ;;
  "-f json list cards") cat "$STUB/cards.json" ;;
  *) echo "pactl $*" >>"$STUB/calls.log" ;;
esac`);
  stub("pw-metadata", `if [[ $# -eq 0 ]]; then cat "$STUB/metadata.txt"; exit 0; fi
if [[ -n \${AUDIOFX_TEST_STALL_MARKER:-} && $1 == 60 ]]; then
  pgid=$(ps -o pgid= -p $$)
  echo "$$ $pgid" >>"$STUB/stall-pid"
  [[ ! -e $STUB/stall-ignore-term ]] || trap '' TERM
  exec -a "$AUDIOFX_TEST_STALL_MARKER" /usr/bin/sleep 30
fi
echo "pw-metadata $*" >>"$STUB/calls.log"`);
  stub("wpctl", `echo "wpctl $*" >>"$STUB/calls.log"`);
  stub("audiofx-engine", `echo "engine $*" >>"$STUB/calls.log"
echo '{"ok":true}'`);
  try {
    return fn({ env, fix });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

// --- the panel side -------------------------------------------------------------
test("no QML file starts a one-shot Process command without the deadline wrapper", () => {
  const bare = [];
  for (const file of readdirSync(root).filter((f) => f.endsWith(".qml"))) {
    qml(file).split("\n").forEach((line, i) => {
      if (!/\bcommand\s*[:=]\s*\[\s*/.test(line)) return;
      if (/\/\/\s*(long-lived|unwrapped):/.test(line)) return;
      bare.push(`${file}:${i + 1}: ${line.trim()}`);
    });
  }
  assert.deepEqual(bare, [], "build every Process command through Probe.js; bare:\n  " + bare.join("\n  "));
});

test("Panel.qml and CopyRunner.qml import Probe.js the way Qt 6.12 accepts", () => {
  for (const file of ["Panel.qml", "CopyRunner.qml"]) {
    const text = qml(file);
    // plain `import`, the form every stock plugin uses; Qt 6.12 rejects `.import`
    assert.match(text, /^import "Probe\.js" as Probe$/m, `${file}: Probe import`);
    assert.doesNotMatch(text, /^\.import /m, `${file}: .import is rejected by Qt 6.12`);
  }
  // CopyRunner builds its clipboard command through the wrapper, not bare.
  assert.match(qml("CopyRunner.qml"),
    /Copy\.run\(proc, text, Probe\.wrap\(Probe\.DEADLINE_MS\.copy, Copy\.argv\(\)\)\)/);
});

// The body of the `Process { id: <id> ... }` block in Panel.qml.
const processBlock = (panel, id) => {
  const lines = panel.split("\n");
  const start = lines.findIndex((l) => l === `    id: ${id}` || l.trim() === `id: ${id}`);
  assert.ok(start > 0, `${id}: Process not found`);
  let end = start;
  while (end < lines.length && lines[end] !== "  }") end++;
  return lines.slice(start, end).join("\n");
};

test("every Process in Panel.qml runs through Probe and records its exit code and status", () => {
  const panel = qml("Panel.qml");
  const ids = ["fxStatusProc", "fxApplyProc", "fxRulesProc", "sinkAvailabilityProc",
    "sourceAvailabilityProc",
    "volumeSinkProc", "doctorProc", "openDocsProc", "disabledListProc", "deviceProc",
    "pinsProc", "helperQueueProc", "streamsProc"];
  assert.equal((panel.match(/^\s*Process \{$/gm) || []).length, ids.length, "one entry per Process block");
  // The two whose command is assigned where they are started.
  const assigned = {
    deviceProc: "deviceProc.command = Probe.wrap(Probe.DEADLINE_MS.device, [",
    helperQueueProc: "helperQueueProc.command = Probe.wrap(Probe.DEADLINE_MS.helper, [",
  };
  for (const id of ids) {
    const block = processBlock(panel, id);
    if (assigned[id]) assert.ok(panel.includes(assigned[id]), `${id}: not wrapped where it is started`);
    else assert.match(block, /Probe\.(wrap|script)\(Probe\.DEADLINE_MS\.\w+/, `${id}: not wrapped`);
    // the formal-parameter form (`function(code, status)`, in this file's
    // spacing); the implicit `exitCode` injection is deprecated and warns
    assert.match(block, /onExited: function\s*\(\w+/, `${id}: no onExited with a formal exit code`);
  }
  // Each exit code and QML exit status lands in the probe ledger.
  assert.equal((panel.match(/root\.noteProbeExit\("[^"]+",\s*\w+,\s*\w+\)/g) || []).length, ids.length,
    "every Process reports its exit code and status");
  assert.match(panel, /function noteProbeExit\(which: string, code: int, status\)/);
});

test("the probe ledger counts timeout's KILL shape as a deadline", () => {
  const panel = qml("Panel.qml");
  const start = panel.indexOf("function noteProbeExit(");
  assert.ok(start > 0, "noteProbeExit not found");
  const source = panel.slice(start, panel.indexOf("\n  }", start) + 4)
    .replace("which: string, code: int, status", "which, code, status");
  const root = { probeFailures: 0, probeDeadlines: 0 };
  const context = vm.createContext({ root });
  vm.runInContext(source, context);
  context.noteProbeExit("queue", 9, 1);
  assert.equal(root.probeFailures, 1);
  assert.equal(root.probeDeadlines, 1, "9 + CrashExit is a deadline, not a plain failure");
  context.noteProbeExit("queue", 9, 0);
  assert.equal(root.probeFailures, 2);
  assert.equal(root.probeDeadlines, 1, "a non-crash exit 9 is not the timeout KILL shape");
  context.noteProbeExit("queue", 124, 1);
  assert.equal(root.probeDeadlines, 2);
  context.noteProbeExit("doctor", 9, 1);
  assert.equal(root.doctorProbeKilled, true, "the help view must retain the KILL shape too");
});

test("a run killed at its deadline never leaves the panel in a busy state", () => {
  const panel = qml("Panel.qml");
  // fxApplying gates the EFFECTS pills; clear it where fxStatusProc exits,
  // not only where its output parses.
  assert.match(processBlock(panel, "fxStatusProc"),
    /onExited: function\s*\(\w+[^)]*\)\s*\{\s*root\.fxApplying = false/);
  // doctorRunning is the help view's "Running…"; same rule.
  assert.match(processBlock(panel, "doctorProc"),
    /onExited: function\s*\(\w+[^)]*\)\s*\{\s*root\.doctorRunning = false/);
  assert.match(panel, /function runDoctor\(\) \{[^}]*root\.doctorProbeExit = -1[^}]*root\.doctorProbeKilled = false/);
  // fxRulesBusy and the helper queue already re-arm on process death.
  assert.match(processBlock(panel, "fxRulesProc"), /onExited: function\s*\(\w+[^)]*\)\s*\{\s*root\.fxRulesBusy = false/);
  assert.match(processBlock(panel, "helperQueueProc"), /onRunningChanged: if \(!running\)/);
  // The help view says so when the audit was killed, instead of showing nothing:
  // the deadline, both ways timeout(1) reports a kill, and a way forward.
  assert.match(panel, /readonly property int doctorProbeDeadlineMs: Probe\.DEADLINE_MS\.doctor/);
  const at = panel.indexOf("readonly property string doctorDeadlineNotice:");
  assert.ok(at > 0, "no doctorDeadlineNotice on the panel");
  const notice = panel.slice(at, panel.indexOf("property int probeFailures"));
  assert.match(notice, /doctorProbeExit === 124 \|\| doctorProbeExit === 137 \|\| doctorProbeKilled/);
  assert.match(notice, /doctorProbeDeadlineMs \/ 1000/);
  assert.match(notice, /Run again/);
  const view = panel.slice(panel.indexOf("// probe-died state"), panel.indexOf("CopyRunner { id: helpCopier }"));
  assert.match(view, /text: root\.doctorDeadlineNotice/);
  assert.match(view, /visible: text !== ""/);
});
