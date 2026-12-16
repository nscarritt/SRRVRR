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

// An element stand-in: only innerHTML and hidden are set. Rows are copied by JSON, so they carry no sandbox prototypes.
const fakeElement = () => ({ innerHTML: '', hidden: true });
const GiB = 2 ** 30;
const aiRow = o => Object.assign({ name: 'Main', state: 'idle', queue: 0, workingSec: null, holds: Math.round(15.2 * GiB),
  vramTotal: null, vramFree: null, version: null, lastDoneTs: null, lastDoneSec: null }, o);
const offRow = o => aiRow(Object.assign({ state: 'off', queue: null, holds: null }, o));

test('T143-06 aiCardShown for all off, starting, not-answering, an empty list and a missing list', () => {
  assert.strictEqual(typeof page.aiCardShown, 'function', 'aiCardShown is a top-level function in app.js');
  assert.strictEqual(page.aiCardShown([offRow({ name: 'Main' }), offRow({ name: 'Second' })]), false, 'all off');
  assert.strictEqual(page.aiCardShown([offRow({ name: 'Main' }), aiRow({ name: 'Second', state: 'starting' })]), true, 'one starting');
  assert.strictEqual(page.aiCardShown([aiRow({ state: 'not-answering' })]), true, 'not answering');
  assert.strictEqual(page.aiCardShown([aiRow({ state: 'working' })]), true, 'working');
  assert.strictEqual(page.aiCardShown([aiRow({ state: 'unknown' })]), true, 'unknown reply');
  assert.strictEqual(page.aiCardShown([]), false, 'an empty list');
  assert.strictEqual(page.aiCardShown(undefined), false, 'a missing list');
  assert.strictEqual(page.aiCardShown(null), false, 'a null list');
});

test('T143-07 renderAiCard with every entry off is hidden', () => {
  const wsl = { running: true, mem: Math.round(31.2 * GiB), cap: 48 * GiB, capSource: 'config' };
  const off = fakeElement();
  off.innerHTML = 'stale';
  page.renderAiCard(off, { role: 'workstation', ai: [offRow({ name: 'Main' }), offRow({ name: 'Second' })], wsl });
  assert.strictEqual(off.hidden, true);
  assert.strictEqual(off.innerHTML, '');
  const on = fakeElement();
  page.renderAiCard(on, { role: 'workstation', ai: [offRow({ name: 'Main' }), aiRow({ name: 'Second', state: 'starting' })], wsl });
  assert.strictEqual(on.hidden, false);
  assert.match(on.innerHTML, /Main/);
  assert.match(on.innerHTML, /Second/);
  assert.match(on.innerHTML, /WSL VM/);
});

test('T143-08 memLine with every entry off and the WSL VM amber puts the WSL text on the Memory line', () => {
  const dot = ' ' + String.fromCharCode(183) + ' ';
  const hot = { running: true, mem: 9 * GiB, cap: 10 * GiB, capSource: 'config' };
  const commit = { memCommit: 31 * GiB, memCommitLimit: 96 * GiB, memPageIn: 0 };
  const allOff = [offRow({ name: 'Main' }), offRow({ name: 'Second' })];
  let m = page.memLine(Object.assign({ wsl: hot, ai: allOff }, commit));
  assert.strictEqual(m.text, 'Committed 31 of 96 GB' + dot + 'paging 0 MB/s' + dot + 'WSL VM 9 of 10 GB');
  assert.strictEqual(m.warn, true);
  assert.match(m.title, /WSL VM 9 of 10 GB/);
  // An AI card that shows carries the WSL VM itself: the line stays the commit text.
  m = page.memLine(Object.assign({ wsl: hot, ai: [offRow({ name: 'Main' }), aiRow({ name: 'Second' })] }, commit));
  assert.strictEqual(m.text, 'Committed 31 of 96 GB' + dot + 'paging 0 MB/s');
  assert.strictEqual(m.title, '');
});
