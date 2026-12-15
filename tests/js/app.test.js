// T47-31: the page's pure functions in web/app.js, run under Node (node --test tests/js).
// app.js runs its page code on load, so it's loaded into a sandbox where every browser object is a harmless stand-in.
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

test('T47-31 bits turns bytes per second into bits with a unit', () => {
  assert.strictEqual(typeof app.bits(125000), 'string');
  assert.match(app.bits(125000), /1(\.0)?\s*M/);
  assert.match(app.bits(0), /^0/);
});

test('T47-31 niceMax rounds the scale up to 1, 2 or 5 times a power of ten in bits, at least 100 kbit', () => {
  // It takes and returns bytes per second; the round number is in bits (bytes x 8).
  assert.strictEqual(app.niceMax(1000), 12500);      // 8 kbit -> the 100 kbit floor
  assert.strictEqual(app.niceMax(20000), 25000);     // 160 kbit -> 200 kbit
  assert.strictEqual(app.niceMax(70000), 125000);    // 560 kbit -> 1 Mbit
  for (const v of [3, 70, 1234, 99999, 3e6]) {
    const bits = app.niceMax(v) * 8;
    assert.ok(bits >= v * 8, `${bits} >= ${v * 8}`);
    const lead = bits / Math.pow(10, Math.floor(Math.log10(bits)));
    assert.ok([1, 2, 5].some(x => Math.abs(lead - x) < 1e-9), `${bits} bits starts with 1, 2 or 5`);
  }
});

test('T47-31 since reads seconds as days and hours', () => {
  assert.strictEqual(app.since(273600), '3 days, 4 hours');
});

test('T47-31 size counts in 1024s like Windows', () => {
  assert.match(app.size(1024 ** 3 * 931), /^931 GB$/);
  assert.match(app.size(1024 ** 4 * 7.3), /^7\.3 TB$/);
});

test('T47-31 speed shows bytes per second', () => {
  assert.strictEqual(app.speed(0), '0 B/s');
  assert.match(app.speed(812 * 1024), /^812 KB\/s$/);
});

test('T62-06 showVersion shows the text as given, amber with a title unless it is a release', () => {
  for (const v of ['v0.8.0', 'v0.8.0-uat+abc1234', 'test-x+abc1234', 'dev', 'unknown']) {
    const el = {};
    app.showVersion(v, el);
    assert.strictEqual(el.textContent, v);
    if (v === 'v0.8.0') {
      assert.doesNotMatch(el.className, /\bwarn\b/, v);
      assert.strictEqual(el.title, '');
    } else {
      assert.match(el.className, /\bwarn\b/, v);
      assert.strictEqual(el.title, 'Not a release build');
    }
  }
});

// T65-08: the Storage bar takes its color from the server's drive level, not from numbers in the page.
// renderDrives draws into one machine view (#128): q finds its elements by name, ioPeak is that view's fastest speeds.
function drivesPage() {
  const els = { drives: { innerHTML: '' }, driveCard: { hidden: true } };
  const doc = new Proxy(anything(), { get: (t, k) => (k === 'getElementById' ? id => els[id] || anything() : t[k]) });
  const sb = {
    module: { exports: {} }, document: doc, window: anything(), navigator: anything(), localStorage: anything(),
    Audio: anything(), AudioContext: anything(), fetch: () => new Promise(() => {}), setInterval: () => 0,
    setTimeout: () => 0, clearInterval: () => {}, requestAnimationFrame: () => 0, console,
  };
  vm.runInNewContext(source, sb);
  const q = name => els[name] || anything();
  return { render: s => sb.module.exports.renderDrives(s, q, {}), els, fn: sb.module.exports.renderDrives };
}
const GB = 1024 ** 3;
const driveRow = (letter, used, level) => Object.assign({ letter, label: 'Disk', size: 100 * GB, free: (100 - used) * GB, health: 'Healthy' }, level === undefined ? {} : { level });

test('T65-08 renderDrives colors each bar from the drive level: none, warn, crit, none', () => {
  const { render, els } = drivesPage();
  render({ drives: [driveRow('C:', 50, 'ok'), driveRow('D:', 90, 'filling'), driveRow('E:', 97, 'full'), driveRow('F:', 99)], diskIO: {} });
  const bars = els.drives.innerHTML.match(/<div class="bar[^"]*">/g);
  assert.deepStrictEqual(bars, ['<div class="bar ">', '<div class="bar warn">', '<div class="bar crit">', '<div class="bar ">']);
});

test('T65-08 the page does not decide: 99% used with level ok stays plain, 10% used with level full is red', () => {
  const { render, els } = drivesPage();
  render({ drives: [driveRow('C:', 99, 'ok'), driveRow('D:', 10, 'full')], diskIO: {} });
  assert.deepStrictEqual(els.drives.innerHTML.match(/<div class="bar[^"]*">/g), ['<div class="bar ">', '<div class="bar crit">']);
});

test('T65-08 renderDrives has no 85 or 95 left in it', () => {
  const { fn } = drivesPage();
  assert.ok(!/\b(85|95)\b/.test(fn.toString()), 'no hard-coded thresholds');
});
