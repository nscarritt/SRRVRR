// T140-14 to T140-18: the Game card in web/app.js, run under Node (node --test tests/js). Task 4 fills these in.
// Loaded as workstation.test.js does: app.js runs its page code on load in a sandbox of harmless stand-ins. Top-level
// `function` declarations of app.js are properties of the sandbox. Replace `test.skip` with `test` on your own ids only.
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

test.skip('T140-14 renderGameCard with stats-games.json draws one row: icon URL, name, playing time and the use line', () => {});
test.skip('T140-15 gamePlayingText at 30 s, 59 min, 72 min and 25 h', () => {});
test.skip('T140-16 a game name holding <b> is escaped', () => {});
test.skip('T140-17 a /stats with no games, and with an empty games, hides the card and does not throw', () => {});
test.skip('T140-18 gameArtUrl uses the base address of its host, and an icon that fails to load is replaced by the gamepad SVG', () => {});
