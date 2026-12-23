// T140-14 to T140-18: the Game card in web/app.js, run under Node (node --test tests/js).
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

const fixture = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'fixtures', 'games', 'stats-games.json'), 'utf8'));
const DOT = ' ' + String.fromCharCode(183) + ' ';
// A small DOM stand-in: elements with children, attributes and innerHTML/outerHTML, enough for the card's own calls.
function fakeEl(tag) {
  const el = {
    tag, children: [], attrs: {}, listeners: {}, className: '', _outer: null,
    appendChild(c) { this.children.push(c); c.parent = this; return c; },
    removeChild(c) { this.children.splice(this.children.indexOf(c), 1); c.parent = null; return c; },
    insertBefore(c, ref) {
      if (c.parent) c.parent.removeChild(c);
      const i = ref ? this.children.indexOf(ref) : this.children.length;
      this.children.splice(i, 0, c); c.parent = this; return c;
    },
    setAttribute(n, v) { this.attrs[n] = String(v); },
    addEventListener(n, f) { this.listeners[n] = f; },
    get innerHTML() { return this.children.map(c => c.outerHTML).join(''); },
    set innerHTML(v) { this.children = [{tag: 'raw', outerHTML: String(v), parent: this}]; },
    get outerHTML() {
      if (this._outer !== null) return this._outer;
      const at = Object.keys(this.attrs).map(k => ' ' + k + '="' + this.attrs[k] + '"').join('');
      return '<' + this.tag + (this.className ? ' class="' + this.className + '"' : '') + at + (this.src ? ' src="' + this.src + '"' : '') + '>' + this.innerHTML + '</' + this.tag + '>';
    },
    set outerHTML(v) { this._outer = String(v); },
  };
  return el;
}
const fakeDoc = { createElement: fakeEl };
// The card's element: the page keeps one child per game row and sets hidden.
function fakeCard() { const el = fakeEl('div'); el.hidden = true; el.ownerDocument = fakeDoc; return el; }
// The icons of the card's rows, by row: the <img> element, or null when the row shows the gamepad.
const iconOf = el => el.children.map(r => r.children[0].tag === 'img' ? r.children[0] : null);

test('T140-14 renderGameCard with stats-games.json draws one row: icon URL, name, playing time and the use line', () => {
  const el = fakeCard();
  page.renderGameCard(el, fixture, 'http://pc:8099');
  assert.strictEqual(el.hidden, false);
  assert.strictEqual(el.innerHTML.split('class="gamerow"').length - 1, 1);
  assert.ok(el.innerHTML.includes('src="http://pc:8099/game-art?app=892970"'));
  assert.ok(el.innerHTML.includes('Valheim'));
  assert.ok(el.innerHTML.includes('playing 1 h 12 min'));
  assert.ok(el.innerHTML.includes('CPU 4% (0.9 cores)' + DOT + 'RAM 11.0 GB' + DOT + 'GPU 34%' + DOT + 'Video memory 20.4 GB'));
  assert.ok(el.innerHTML.includes('Steam app 892970'));
  assert.ok(el.innerHTML.includes('valheim'));
  assert.strictEqual(page.gameUseText(fixture.games[0]), 'CPU 4% (0.9 cores)' + DOT + 'RAM 11.0 GB' + DOT + 'GPU 34%' + DOT + 'Video memory 20.4 GB');
});

test('T140-15 gamePlayingText at 30 s, 59 min, 72 min and 25 h', () => {
  const t0 = 1000000000000;
  assert.strictEqual(page.gamePlayingText(t0, t0 + 30000), 'playing under 1 min');
  assert.strictEqual(page.gamePlayingText(t0, t0 + 59 * 60000), 'playing 59 min');
  assert.strictEqual(page.gamePlayingText(t0, t0 + 72 * 60000), 'playing 1 h 12 min');
  assert.strictEqual(page.gamePlayingText(t0, t0 + 25 * 3600000), 'playing 25 h 0 min');
});

test('T140-16 a game name holding <b> is escaped', () => {
  const g = Object.assign({}, fixture.games[0], {name: 'Evil <b>Game</b>', procs: [{name: '<i>x</i>', count: 2}]});
  const html = page.gameRowHtml(g, 'http://pc:8099', fixture.ts);
  assert.ok(!html.includes('<b>'));
  assert.ok(!html.includes('<i>x'));
  assert.ok(html.includes('Evil &lt;b&gt;Game&lt;/b&gt;'));
  assert.ok(html.includes('&lt;i&gt;x&lt;/i&gt; (2)'));
});

test('T140-17 a /stats with no games, and with an empty games, hides the card and does not throw', () => {
  const el = fakeCard();
  assert.doesNotThrow(() => page.renderGameCard(el, {role: 'workstation'}, ''));
  assert.strictEqual(el.hidden, true);
  assert.strictEqual(el.innerHTML, '');
  el.hidden = false;
  assert.doesNotThrow(() => page.renderGameCard(el, {role: 'workstation', games: []}, ''));
  assert.strictEqual(el.hidden, true);
  assert.doesNotThrow(() => page.renderGameCard(el, null, ''));
  assert.strictEqual(el.hidden, true);
  assert.doesNotThrow(() => page.renderGameCard(null, fixture, ''));
});

test('T140-18 gameArtUrl uses the base address of its host, and an icon that fails to load is replaced by the gamepad SVG', () => {
  assert.strictEqual(page.gameArtUrl('http://other:8099/', 892970), 'http://other:8099/game-art?app=892970');
  assert.strictEqual(page.gameArtUrl('', 892970), '/game-art?app=892970');
  const el = fakeCard();
  page.renderGameCard(el, fixture, 'http://other:8099');
  assert.ok(el.innerHTML.includes('http://other:8099/game-art?app=892970'));
  const img = iconOf(el)[0];
  assert.strictEqual(typeof img.listeners.error, 'function');
  img.listeners.error();
  assert.ok(img.outerHTML.startsWith('<svg'));
  assert.ok(img.outerHTML.includes('class="gicon"'));
});

const stamp = fixture.ts;
const withState = (g, o) => Object.assign({}, g, o);

test('T140-18 a second render with new FPS text keeps the same row and the same icon element, and a failed icon is not asked for again', () => {
  const el = fakeCard();
  const g = withState(fixture.games[0], {fpsState: 'ok', fps: 80, low1: null, frameMs: null, resX: null, resY: null});
  page.renderGameCard(el, {ts: stamp, games: [g]}, 'http://pc:8099');
  const row = el.children[0], img = iconOf(el)[0];
  assert.ok(el.innerHTML.includes('80 FPS'));
  page.renderGameCard(el, {ts: stamp, games: [withState(g, {fps: 61})]}, 'http://pc:8099');
  assert.ok(el.innerHTML.includes('61 FPS'));
  assert.ok(!el.innerHTML.includes('80 FPS'));
  assert.strictEqual(el.children.length, 1);
  assert.strictEqual(el.children[0], row);
  assert.strictEqual(iconOf(el)[0], img);
  // The icon fails once; later renders leave it alone and a rebuilt row (the game returns) shows the gamepad at once.
  img.listeners.error();
  page.renderGameCard(el, {ts: stamp, games: [withState(g, {fps: 55})]}, 'http://pc:8099');
  assert.strictEqual(el.children[0], row);
  assert.ok(img.outerHTML.startsWith('<svg'));
  const again = fakeCard();
  page.renderGameCard(again, {ts: stamp, games: [g]}, 'http://pc:8099');
  assert.strictEqual(iconOf(again)[0], null);
  assert.ok(again.innerHTML.includes('<svg'));
});

test('T140-14 two games at once draw two rows, each with its own icon URL, name and badge', () => {
  const el = fakeCard();
  const a = withState(fixture.games[0], {heldBack: 'vram'});
  const b = withState(fixture.games[0], {appId: 1245620, name: 'Elden Ring', heldBack: 'cpu', procs: [{name: 'eldenring', count: 1}]});
  // Its own host: the test above marked pc's icon for 892970 as failed, and the page remembers that for its life.
  page.renderGameCard(el, {ts: stamp, games: [a, b]}, 'http://pc2:8099');
  assert.strictEqual(el.children.length, 2);
  assert.ok(el.children[0].innerHTML.includes('game-art?app=892970'));
  assert.ok(el.children[0].innerHTML.includes('Held back by: Video memory'));
  assert.ok(el.children[1].innerHTML.includes('game-art?app=1245620'));
  assert.ok(el.children[1].innerHTML.includes('Elden Ring'));
  assert.ok(el.children[1].innerHTML.includes('Held back by: CPU'));
  assert.ok(!el.children[1].innerHTML.includes('Held back by: Video memory'));  // its use line still says Video memory
  // One game stops: the other keeps its element and comes first; the stopped one stays 75 s (#171), then its row goes.
  const keep = el.children[1];
  page.renderGameCard(el, {ts: stamp + 1000, games: [b]}, 'http://pc2:8099');
  assert.strictEqual(el.children.length, 2);
  assert.strictEqual(el.children[0], keep);
  assert.ok(el.children[1].innerHTML.includes('stopped after'));
  page.renderGameCard(el, {ts: stamp + 75000, games: [b]}, 'http://pc2:8099');
  assert.strictEqual(el.children.length, 1);
  assert.strictEqual(el.children[0], keep);
});

test('T142-07 each held-back value shows as a badge in the row, and none shows no badge', () => {
  const badge = {vram: 'Video memory', throttled: 'GPU throttled', gpu: 'GPU', cpu: 'CPU'};
  Object.keys(badge).forEach(k => {
    const html = page.gameRowHtml(withState(fixture.games[0], {heldBack: k}), '', stamp);
    assert.ok(html.includes('<span class="badge">Held back by: ' + badge[k] + '</span>'), k);
  });
  ['', null, 'bogus'].forEach(v => assert.ok(!page.gameRowHtml(withState(fixture.games[0], {heldBack: v}), '', stamp).includes('badge'), String(v)));
});

test('T140-18 a game with no usable app number, or no art, shows the gamepad and never builds an art URL', () => {
  const el = fakeCard();
  const bad = withState(fixture.games[0], {appId: 'x&y'});
  page.renderGameCard(el, {ts: stamp, games: [bad, withState(fixture.games[0], {appId: null}), withState(fixture.games[0], {appId: '../..'})]}, 'http://pc:8099');
  assert.strictEqual(el.children.length, 3);
  assert.deepStrictEqual(iconOf(el), [null, null, null]);
  assert.ok(!el.innerHTML.includes('game-art'));
  assert.ok(el.innerHTML.includes('<svg'));
});

test('T140-17 a peer row with a null start time, a null entry, a null procs entry or procs that is not a list does not throw', () => {
  const el = fakeCard();
  const g = withState(fixture.games[0], {startedTs: null, procs: [null, {name: 'valheim', count: 1}]});
  assert.doesNotThrow(() => page.renderGameCard(el, {ts: stamp, games: [null, g, withState(fixture.games[0], {procs: 'x'})]}, ''));
  assert.strictEqual(el.children.length, 2);
  assert.ok(!el.children[0].innerHTML.includes('playing'));
  assert.ok(el.children[0].attrs.title.includes('valheim'));
  assert.strictEqual(page.gamePlayingText(undefined, stamp), '');
  assert.strictEqual(page.gamePlayingText(NaN, stamp), '');
});

test('T140-17 games: null hides the card and clears its rows', () => {
  const el = fakeCard();
  page.renderGameCard(el, fixture, '');
  assert.strictEqual(el.hidden, false);
  assert.doesNotThrow(() => page.renderGameCard(el, {games: null}, ''));
  assert.strictEqual(el.hidden, true);
  assert.strictEqual(el.children.length, 0);
});
