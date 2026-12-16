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

const fixture = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'fixtures', 'games', 'stats-games.json'), 'utf8'));
const DOT = ' ' + String.fromCharCode(183) + ' ';
// A stand-in for the card's element: the page sets innerHTML and hidden, and wires the icons' error listeners.
function fakeCard() {
  const imgs = [{listeners: {}, outerHTML: '<img>', addEventListener(n, f) { this.listeners[n] = f; }}];
  return {innerHTML: '', hidden: true, imgs, querySelectorAll: () => imgs};
}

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
  assert.strictEqual(typeof el.imgs[0].listeners.error, 'function');
  el.imgs[0].listeners.error();
  assert.ok(el.imgs[0].outerHTML.startsWith('<svg'));
  assert.ok(el.imgs[0].outerHTML.includes('class="gicon"'));
});
