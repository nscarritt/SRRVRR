// T128-21 and T128-22: the machine view's URL helper and its state (web/app.js), run under Node. Loaded as ranges.test.js
// does: app.js runs its page code on load in a sandbox of harmless stand-ins, and the functions under test come from its
// module.exports.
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
const arr = a => Array.from(a);

// #region T128-21 viewUrl
test('T128-21 viewUrl with an empty base gives today\'s paths unchanged', () => {
  const viewUrl = fn('viewUrl');
  for (const p of ['/stats', '/stats?since=5', '/history', '/history?range=1h', '/events?days=2']) assert.strictEqual(viewUrl('', p), p);
});

test('T128-21 viewUrl with a peer base gives the full address, never a doubled slash', () => {
  const viewUrl = fn('viewUrl'), base = 'https://dev.tail1234.ts.net';
  assert.strictEqual(viewUrl(base, '/stats'), base + '/stats');
  assert.strictEqual(viewUrl(base, '/stats?since=5'), 'https://dev.tail1234.ts.net/stats?since=5');
  assert.strictEqual(viewUrl(base, '/history?range=1h'), base + '/history?range=1h');
  assert.strictEqual(viewUrl(base, '/events?days=2'), base + '/events?days=2');
  for (const p of ['/stats', '/stats?since=5', '/history?range=1h', '/events?days=2']) {
    const u = viewUrl(base + '/', p);
    assert.strictEqual(u, base + p, 'a base with a trailing slash gives one slash');
    assert.ok(!/[^:]\/\//.test(u), 'no doubled slash in ' + u);
  }
});
// #endregion

// #region T128-22 newViewState
test('T128-22 newViewState: a fresh state has a buffer per line, no cursor and no range data', () => {
  const vs = fn('newViewState')();
  const lines = vm.runInContext('LINES', sandbox);
  for (const n of lines) assert.ok(Array.isArray(vs.hist[n]), 'a buffer for ' + n);
  assert.strictEqual(vs.eventSince, null);
  assert.strictEqual(vs.rangeData, null);
  assert.strictEqual(vs.lastSecMs, 0);
  assert.strictEqual(vs.lastTs, 0);
  assert.strictEqual(vs.wasDown, false);
  assert.ok(Array.isArray(vs.serverLines));
});

test('T128-22 two view states share nothing: a reading, a cursor and range data in one leave the other as it was', () => {
  const make = fn('newViewState'), push = fn('pushReading');
  const a = make(), b = make();
  const lines = vm.runInContext('LINES', sandbox);
  for (const n of lines) assert.notStrictEqual(a.hist[n], b.hist[n], n + ' is not one shared array');
  assert.notStrictEqual(a.hist, b.hist);
  assert.notStrictEqual(a.serverLines, b.serverLines);
  const before = {};
  for (const n of lines) before[n] = arr(b.hist[n]);
  push({ ts: 1793900000000, cpu: 12, memUsed: 1, memTotal: 2, gpu: 3, rx: 4, tx: 5, ready: true }, a);
  push({ ts: 1793900001000, cpu: 14, memUsed: 1, memTotal: 2, gpu: 3, rx: 4, tx: 5, ready: true }, a);
  a.eventSince = 42;
  a.rangeData = { view: { fromMs: 0, toMs: 60000, bucketMs: 1000 }, series: { cpu: [1, 2] }, count: 2, loading: false };
  assert.deepStrictEqual(arr(a.hist.cpu), [12, 14], 'the readings went into the first view');
  assert.strictEqual(a.lastSecMs, 1793900001000);
  for (const n of lines) assert.deepStrictEqual(arr(b.hist[n]), before[n], 'the other view\'s ' + n + ' is unchanged');
  assert.strictEqual(b.lastSecMs, 0);
  assert.strictEqual(b.eventSince, null, 'the other view\'s events cursor is unchanged');
  assert.strictEqual(b.rangeData, null, 'the other view\'s range data is unchanged');
});

test('T128-22 viewRangeState reads one view\'s range data with the page\'s range and zoom', () => {
  const make = fn('newViewState'), rs = fn('viewRangeState');
  const a = make(), b = make();
  a.rangeData = { view: { fromMs: 0, toMs: 60000, bucketMs: 1000 }, serverToMs: 60000, series: {}, count: 0, loading: false };
  a.rangeFetchMs = 1000;
  const time = { range: '1h', zoom: null };
  const sa = rs(time, a), sb = rs(time, b);
  assert.strictEqual(sa.range, '1h'); assert.strictEqual(sb.range, '1h');
  assert.strictEqual(sa.hasData, true); assert.strictEqual(sb.hasData, false);
  assert.strictEqual(sa.lastFetchMs, 1000); assert.strictEqual(sb.lastFetchMs, null);
  assert.strictEqual(sa.view.toMs, 60000);
});
// #endregion
