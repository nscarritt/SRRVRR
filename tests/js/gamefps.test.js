// T141-11 and T141-12: the FPS line of the Game card in web/app.js, run under Node (node --test tests/js).
// Loaded as workstation.test.js does: app.js runs its page code on load in a sandbox of harmless stand-ins. Top-level
// `function` declarations of app.js are properties of the sandbox.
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
const page = sandbox;

// The middle dot, built at run time as in app.js (the separator in the brief is U+00B7).
const DOT = ' ' + String.fromCharCode(183) + ' ';
const okRow = { appId: 892970, fpsState: 'ok', fps: 82.0, frameMs: 12.07, low1: 68.0, resX: 3440, resY: 1440, api: 'D3D11' };

test('T141-11 gameFpsText for ok, with and without the 1% low and the resolution', () => {
  // Plain objects from the sandbox are compared through Object.assign, as the other JS tests do.
  const full = Object.assign({}, page.gameFpsText(okRow));
  assert.deepStrictEqual(full, { text: ['82 FPS', '1% low 68', '12.1 ms a frame', '3440 x 1440'].join(DOT), dim: false });

  const noLow = Object.assign({}, page.gameFpsText(Object.assign({}, okRow, { low1: null })));
  assert.deepStrictEqual(noLow, { text: ['82 FPS', '12.1 ms a frame', '3440 x 1440'].join(DOT), dim: false });

  const noRes = Object.assign({}, page.gameFpsText(Object.assign({}, okRow, { resX: null, resY: null })));
  assert.deepStrictEqual(noRes, { text: ['82 FPS', '1% low 68', '12.1 ms a frame'].join(DOT), dim: false });
});

test('T141-12 gameFpsText for off and waiting is dim', () => {
  const off = Object.assign({}, page.gameFpsText({ appId: 892970, fpsState: 'off', fps: null }));
  assert.deepStrictEqual(off, { text: "FPS: RivaTuner isn't running", dim: true });

  const waiting = Object.assign({}, page.gameFpsText({ appId: 892970, fpsState: 'waiting', fps: null }));
  assert.deepStrictEqual(waiting, { text: 'FPS: waiting for RivaTuner', dim: true });
});

test('T141-12 gameFpsText for ok with no fps, text fields from a peer, an unknown state and one-sided resolution', () => {
  const waiting = { text: 'FPS: waiting for RivaTuner', dim: true };
  assert.deepStrictEqual(Object.assign({}, page.gameFpsText({ fpsState: 'ok', fps: null })), waiting);
  assert.deepStrictEqual(Object.assign({}, page.gameFpsText({ fpsState: 'ok' })), waiting);
  assert.deepStrictEqual(Object.assign({}, page.gameFpsText({ fpsState: 'ok', fps: 'fast' })), waiting);
  let text;
  assert.doesNotThrow(() => { text = page.gameFpsText({ fpsState: 'ok', fps: 60, frameMs: '12', low1: 'x', resX: 1920 }).text; });
  assert.strictEqual(text, ['60 FPS', '12.0 ms a frame'].join(DOT));
  assert.deepStrictEqual(Object.assign({}, page.gameFpsText({ fpsState: 'bogus', fps: 60 })), { text: '', dim: false });
  assert.deepStrictEqual(Object.assign({}, page.gameFpsText({ fps: 60 })), { text: '', dim: false });
});
