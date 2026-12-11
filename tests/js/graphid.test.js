// T124-01 to T124-03: the Graph ID functions in web/app.js (the values in the hover box and where the box sits), run under
// Node. Loaded as ranges.test.js does: app.js runs its page code on load in a sandbox of harmless stand-ins, and the
// functions under test come from its module.exports.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

function anything() {
  const fn = function () { return proxy; };
  const proxy = new Proxy(fn, {
    get: (t, k) => (k === Symbol.toPrimitive ? () => 0 : k === 'then' ? undefined : proxy),
    set: () => true,
    apply: () => proxy,
    construct: () => proxy,
  });
  return proxy;
}

const source = fs.readFileSync(path.join(__dirname, '..', '..', 'web', 'app.js'), 'utf8');
const sandbox = {
  module: { exports: {} }, document: anything(), window: anything(), navigator: anything(), localStorage: anything(),
  Audio: anything(), AudioContext: anything(), fetch: () => new Promise(() => {}), setInterval: () => 0,
  setTimeout: () => 0, clearInterval: () => {}, requestAnimationFrame: () => 0, console,
};
vm.runInNewContext(source, sandbox);
const app = sandbox.module.exports;

// The exported function, or a failure that names it (rather than "is not a function" from inside a test).
function fn(name) {
  assert.strictEqual(typeof app[name], 'function', name + ' is a function exported from app.js (module.exports)');
  return app[name];
}

// Arrays made inside the sandbox have its own prototypes, which deepStrictEqual rejects: copy them into this realm first.
const texts = list => Array.from(list, e => e.text);
const names = list => Array.from(list, e => e.line);
const DEG = String.fromCharCode(176);
// Point 1 holds the Server example from readoutText's tests; point 2 has other counts.
const serverLines = () => ({
  cpu: [10, 93, 50], mem: [40, 41, 42], gpu: [1, 12, 3], gpuTemp: [60, 71, 62], rx: [100, 1500000, 300],
  tx: [10, 375000, 30], plexStreams: [0, 3, 1], plexTranscodes: [0, 1, 2], valheimPlayers: [2, 4, 1],
});
const workstationLines = () => ({
  cpu: [22, 93], mem: [25, 41], gpu: [91, 12], gpuTemp: [70, 71], rx: [2000, 1500000], tx: [300, 375000],
  vram: [2.35, 17.8], vramShared: [0.5, 1.2], gpuPower: [180, 312],
});

// #region T124-01 graphValues
test('T124-01 graphValues: each graph lists only its own lines, formatted as the top readout', () => {
  const values = fn('graphValues');
  const s = serverLines(), w = workstationLines();
  assert.deepStrictEqual(texts(values('cpuC', s, 1)), ['93%']);
  assert.deepStrictEqual(names(values('cpuC', s, 1)), ['cpu']);
  assert.deepStrictEqual(texts(values('memC', s, 1)), ['41%']);
  assert.deepStrictEqual(texts(values('gpuC', s, 1)), ['12%', '71 ' + DEG + 'C'], 'a Server has no power line');
  assert.deepStrictEqual(names(values('gpuC', s, 1)), ['gpu', 'gpuTemp']);
  assert.deepStrictEqual(texts(values('gpuC', w, 1)), ['12%', '71 ' + DEG + 'C', '312 W']);
  assert.deepStrictEqual(names(values('gpuC', w, 1)), ['gpu', 'gpuTemp', 'gpuPower']);
  assert.deepStrictEqual(texts(values('netC', s, 1)), [app.bits(1500000), app.bits(375000)], "the page's bits()");
  assert.deepStrictEqual(names(values('netC', s, 1)), ['rx', 'tx']);
  assert.deepStrictEqual(texts(values('vramC', w, 1)), ['17.8 GB', '1.2 GB']);
  assert.deepStrictEqual(names(values('vramC', w, 1)), ['vram', 'vramShared']);
  assert.deepStrictEqual(texts(values('actC', s, 1)), ['3', '1', '4']);
  assert.deepStrictEqual(names(values('actC', s, 1)), ['plexStreams', 'plexTranscodes', 'valheimPlayers']);
  assert.deepStrictEqual(texts(values('actC', w, 1)), [], 'a Workstation has no counts');
});
// #endregion

// #region T124-02 graphValues, missing values
test('T124-02 graphValues: a missing value is left out, a zero is kept, nothing left is an empty list', () => {
  const values = fn('graphValues');
  assert.deepStrictEqual(texts(values('cpuC', { cpu: [10, null, 50] }, 1)), [], 'null: nothing left, no box');
  assert.deepStrictEqual(texts(values('cpuC', { cpu: [10, NaN, 50] }, 1)), [], 'NaN is missing too');
  assert.deepStrictEqual(texts(values('gpuC', Object.assign(serverLines(), { gpuTemp: [60, null, 62] }), 1)), ['12%'],
    'the line with no value is left out, the other stays');
  assert.deepStrictEqual(texts(values('actC', { plexStreams: [0], plexTranscodes: [0], valheimPlayers: [0] }, 0)),
    ['0', '0', '0'], 'zero is a value');
  assert.deepStrictEqual(texts(values('cpuC', { cpu: [0] }, 0)), ['0%']);
  assert.deepStrictEqual(texts(values('cpuC', {}, 0)), [], 'a line that is not there');
  assert.deepStrictEqual(texts(values('nope', serverLines(), 1)), [], 'an unknown graph');
  assert.deepStrictEqual(texts(values('cpuC', serverLines(), 99)), [], 'an index past the end');
  assert.deepStrictEqual(texts(values('cpuC', serverLines(), -1)), [], 'an index before the start');
});
// #endregion

// #region T124-03 boxLeft
test('T124-03 boxLeft: right of the line, flipped near the right edge, clamped at the left', () => {
  const left = fn('boxLeft');
  assert.strictEqual(left(100, 40, 900, 8), 108, 'room on the right: beside the line');
  assert.strictEqual(left(880, 40, 900, 8), 832, 'no room on the right: flipped to the left of the line');
  assert.strictEqual(left(852, 40, 900, 8), 860, 'exactly fits on the right');
  assert.strictEqual(left(853, 40, 900, 8), 805, 'one px too far: flipped');
  assert.strictEqual(left(10, 40, 30, 8), 0, 'too narrow for either side: never left of the canvas');
});
// #endregion
