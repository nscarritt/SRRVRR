// T143-06 to T143-08: the AI card on demand in web/app.js, run under Node (node --test tests/js). Task 11 fills these in.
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

test.skip('T143-06 aiCardShown for all off, starting, not-answering, an empty list and a missing list', () => {});
test.skip('T143-07 renderAiCard with every entry off is hidden', () => {});
test.skip('T143-08 memLine with every entry off and the WSL VM amber puts the WSL text on the Memory line', () => {});
