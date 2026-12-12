#!/usr/bin/env node
// fx.test.mjs — the effects block's own logic (v0.6.0).
//
// The panel's QML functions are plain JavaScript. They are extracted from
// Panel.qml and run against a stub root, the way the QML engine calls them:
// no shell, no PipeWire, no effects engine, nothing that touches the live
// audio stack. What is under test is the contract the panel has with the
// engine — which command runs, with which arguments, and what the panel
// shows afterwards.
//
// Run: node --test tests/fx.test.mjs
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const root = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const require = createRequire(import.meta.url);
const Model = require("../Model.js");
const panel = readFileSync(path.join(root, "Panel.qml"), "utf8");

// The source of one `function name(...) { ... }` from Panel.qml. Braces are
// counted so a nested block does not cut the function short.
const fnSource = (name) => {
  const start = panel.indexOf(`function ${name}(`);
  assert.ok(start > 0, `${name}: not found in Panel.qml`);
  let depth = 0;
  for (let i = panel.indexOf("{", start); i < panel.length; i++) {
    if (panel[i] === "{") depth++;
    else if (panel[i] === "}") {
      depth--;
      if (depth === 0) return panel.slice(start, i + 1);
    }
  }
  throw new Error(`${name}: no end`);
};

// A panel state: what the effects engine last reported, plus the process the
// panel launches. The sandbox's globals read and write the same object, so a
// function that assigns `fxStatus = ...` is seen by the test.
const panelState = (over = {}) => ({
  fxStatus: {
    active: true,
    preset: { spatial: 40, bass: 45, night: 35, loud: 0 },
    target: "alsa_output.speakers",
    mode: "apps",
    excluded: ["Steam", "Discord"],
  },
  fxEngine: "ok",
  fxApplying: false,
  fxRulesBusy: false,
  fxChosenDimension: "",
  fxRulesProc: { modeArg: "", excludedJson: "", running: false },
  ...over,
});

// Load the named functions into a sandbox around the given state.
const load = (names, state) => {
  const sandbox = { Model, root: state };
  // Unqualified names inside the QML (fxStatus, fxRulesBusy, ...) are the
  // panel's own properties: they must read and write the state object.
  for (const key of Object.keys(state)) {
    Object.defineProperty(sandbox, key, {
      get: () => state[key],
      set: (value) => { state[key] = value; },
      enumerable: true,
      configurable: true,
    });
  }
  const context = vm.createContext(sandbox);
  for (const name of names) vm.runInContext(fnSource(name), context, { filename: `${name}.js` });
  return context;
};

// --- the bypass list -------------------------------------------------------------
test("fxSetExcluded sends the given list to the engine in apps mode", () => {
  const state = panelState();
  load(["fxSetExcluded"], state).fxSetExcluded(["Discord"]);
  assert.equal(state.fxRulesProc.modeArg, "apps");
  assert.equal(state.fxRulesProc.excludedJson, '["Discord"]');
  assert.equal(state.fxRulesProc.running, true);
  assert.equal(state.fxRulesBusy, true, "the panel is busy until the engine answers");
  assert.deepEqual(state.fxStatus.excluded, ["Discord"]);
  assert.equal(state.fxStatus.mode, "apps");
});

test("fxSetExcluded never prefills the list: the last chip can go", () => {
  const state = panelState({ fxStatus: { active: true, preset: { spatial: 40, bass: 0, night: 0, loud: 0 }, mode: "apps", excluded: [] } });
  load(["fxSetExcluded"], state).fxSetExcluded([]);
  assert.equal(state.fxRulesProc.excludedJson, "[]");
  assert.deepEqual(state.fxStatus.excluded, []);
});

test("fxSetExcluded does nothing while a rules change is in flight", () => {
  const state = panelState({ fxRulesBusy: true });
  load(["fxSetExcluded"], state).fxSetExcluded(["Discord"]);
  assert.equal(state.fxRulesProc.running, false, "no second command while one is running");
  assert.deepEqual(state.fxStatus.excluded, ["Steam", "Discord"]);
});

test("fxSetExcluded does nothing while the effects are off", () => {
  const state = panelState({ fxStatus: { active: false, preset: { spatial: 0, bass: 0, night: 0, loud: 0 }, mode: "system", excluded: [] } });
  load(["fxSetExcluded"], state).fxSetExcluded(["Discord"]);
  assert.equal(state.fxRulesProc.running, false);
});

test("fxRemoveExcluded takes one app out of the bypass list", () => {
  const state = panelState();
  load(["fxSetExcluded", "fxRemoveExcluded"], state).fxRemoveExcluded("Steam");
  assert.equal(state.fxRulesProc.modeArg, "apps");
  assert.equal(state.fxRulesProc.excludedJson, '["Discord"]');
  assert.deepEqual(state.fxStatus.excluded, ["Discord"]);
});

test("fxRemoveExcluded leaves an app that is not on the list alone", () => {
  const state = panelState();
  load(["fxSetExcluded", "fxRemoveExcluded"], state).fxRemoveExcluded("Brave");
  assert.deepEqual(state.fxStatus.excluded, ["Steam", "Discord"]);
});

// --- the slider's dimension ------------------------------------------------------
test("fxDimension never falls back to loudness", () => {
  const state = panelState({ fxStatus: { active: true, preset: { spatial: 0, bass: 0, night: 0, loud: 100 }, mode: "system", excluded: [] } });
  assert.equal(load(["fxDimension"], state).fxDimension(), "");
});

test("fxDimension follows the mix until the chooser picks one", () => {
  const state = panelState();
  const context = load(["fxDimension"], state);
  assert.equal(context.fxDimension(), "spatial");
  state.fxChosenDimension = "night";
  assert.equal(context.fxDimension(), "night");
});

test("fxDimension is empty while the effects are off", () => {
  const state = panelState({ fxStatus: { active: false, preset: { spatial: 40, bass: 0, night: 0, loud: 0 }, mode: "system", excluded: [] } });
  assert.equal(load(["fxDimension"], state).fxDimension(), "");
});
