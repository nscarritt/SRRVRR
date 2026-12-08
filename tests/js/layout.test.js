// T113: arranging the page: the pure layout functions in web/app.js (run under Node: node --test tests/js).
// app.js runs its page code on load, so it is loaded into a sandbox where every browser object is a harmless stand-in.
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


const IDS = ['cpu', 'mem', 'gpu', 'vram', 'net', 'activity', 'ai', 'top', 'procs', 'storage', 'flagged'];
const ids = l => l.tiles.map(t => t.id);
const base = () => app.normalizeLayout(undefined);

test('T113-01 no saved layout gives the default: 11 tiles in order, default sizes, none hidden', () => {
  const l = base();
  assert.deepStrictEqual(ids(l), IDS);
  assert.deepStrictEqual(l.tiles.map(t => t.size), ['half', 'half', 'half', 'half', 'half', 'wide', 'wide', 'wide', 'wide', 'wide', 'wide']);
  assert.ok(l.tiles.every(t => t.hidden === false));
  assert.strictEqual(l.v, 1);
});

test('T113-02 corrupt, wrong-shaped, too big or newer-version layouts give the default, never a throw', () => {
  for (const bad of ['{bad', '[]', 'null', '5', '"x"', { v: 2, tiles: [] }, { v: 1, tiles: 'no' }, 'x'.repeat(100000), 42, true]) {
    assert.deepStrictEqual(app.normalizeLayout(bad), base(), String(bad).slice(0, 20));
  }
});

test('T113-03 a layout is repaired: unknown and repeated ids dropped, bad values defaulted, missing tiles appended', () => {
  const raw = JSON.stringify({ v: 1, tiles: [
    { id: 'procs', size: 'half', hidden: true }, { id: 'zzz', size: 'wide' }, { id: 'cpu', size: 'tall', hidden: 'yes' },
    { id: 'procs', size: 'wide' }, null, 7 ] });
  const l = app.normalizeLayout(raw);
  assert.deepStrictEqual(ids(l), ['procs', 'cpu', 'mem', 'gpu', 'vram', 'net', 'activity', 'ai', 'top', 'storage', 'flagged']);
  assert.deepStrictEqual(l.tiles[0], { id: 'procs', size: 'half', hidden: true });
  assert.deepStrictEqual(l.tiles[1], { id: 'cpu', size: 'half', hidden: false });
  assert.strictEqual(l.tiles.find(t => t.id === 'storage').size, 'wide');
});

test('T113-04 shiftTile moves by places, stops at the ends, and never changes its input', () => {
  const l = base(), before = JSON.stringify(l);
  assert.strictEqual(app.shiftTile(l, 'cpu', -1), l);
  assert.deepStrictEqual(ids(app.shiftTile(l, 'cpu', 2)).slice(0, 3), ['mem', 'gpu', 'cpu']);
  assert.strictEqual(app.shiftTile(l, 'flagged', 5), l);
  assert.deepStrictEqual(ids(app.shiftTile(l, 'flagged', -100))[0], 'flagged');
  assert.strictEqual(app.shiftTile(l, 'nope', 1), l);
  assert.strictEqual(JSON.stringify(l), before);
});

test('T113-05 moveTileBefore puts a tile before another or at the end; an unknown id changes nothing', () => {
  const l = base();
  assert.strictEqual(ids(app.moveTileBefore(l, 'flagged', 'cpu'))[0], 'flagged');
  assert.strictEqual(ids(app.moveTileBefore(l, 'cpu', null)).pop(), 'cpu');
  assert.strictEqual(app.moveTileBefore(l, 'nope', 'cpu'), l);
  assert.strictEqual(app.moveTileBefore(l, 'cpu', 'nope'), l);
  assert.strictEqual(app.moveTileBefore(l, 'cpu', 'cpu'), l);
  assert.deepStrictEqual(ids(app.moveTileBefore(l, 'net', 'mem')).slice(0, 3), ['cpu', 'net', 'mem']);
});

test('T113-06 setTileSize and setTileHidden change one tile and reject bad values', () => {
  const l = base();
  assert.strictEqual(app.setTileSize(l, 'cpu', 'wide').tiles[0].size, 'wide');
  assert.strictEqual(app.setTileSize(l, 'cpu', 'tall'), l);
  assert.strictEqual(app.setTileHidden(l, 'mem', true).tiles[1].hidden, true);
  assert.strictEqual(app.setTileHidden(l, 'mem', 'yes'), l);
  assert.strictEqual(app.setTileHidden(l, 'nope', true).tiles.filter(t => t.hidden).length, 0);
  assert.strictEqual(l.tiles[0].size, 'half');
});

test('T113-07 saving and loading round-trip; blocked storage gives the default and false, never a throw', () => {
  const data = {};
  const fake = { getItem: k => (k in data ? data[k] : null), setItem: (k, v) => { data[k] = String(v); } };
  const l = app.setTileHidden(app.shiftTile(base(), 'cpu', 3), 'net', true);
  assert.strictEqual(app.saveLayout(fake, l), true);
  assert.deepStrictEqual(app.loadLayout(fake), l);
  const blocked = { getItem() { throw new Error('blocked'); }, setItem() { throw new Error('full'); } };
  assert.deepStrictEqual(app.loadLayout(blocked), base());
  assert.strictEqual(app.saveLayout(blocked, l), false);
  assert.deepStrictEqual(app.loadLayout(null), base());
});

test('T113-10 trayItems lists only tiles the user hid and the page would show, in layout order', () => {
  let l = app.setTileHidden(app.setTileHidden(app.setTileHidden(base(), 'net', true), 'vram', true), 'cpu', true);
  const items = app.trayItems(l, id => id !== 'vram');
  assert.deepStrictEqual(items.map(i => i.id), ['cpu', 'net']);
  assert.deepStrictEqual(items[1], { id: 'net', label: 'Network' });
  assert.deepStrictEqual(app.trayItems(base(), () => true), []);
});
