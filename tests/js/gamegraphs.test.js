// T150-08 to T150-14: the sparklines on the Game card in web/app.js, run under Node (node --test tests/js).
// Loaded as game.test.js does: app.js runs its page code on load in a sandbox of harmless stand-ins.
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
// A small DOM stand-in, as game.test.js has it.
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
      return '<' + this.tag + at + '>' + this.innerHTML + '</' + this.tag + '>';
    },
    set outerHTML(v) { this._outer = String(v); },
  };
  return el;
}
const fakeDoc = { createElement: fakeEl };
function fakeCard() { const el = fakeEl('div'); el.hidden = true; el.ownerDocument = fakeDoc; return el; }

const dOf = svg => { const m = /<path d="([^"]*)"/.exec(svg); return m ? m[1] : null; };
const ys = d => (d.match(/[ML][0-9.]+,([0-9.]+)/g) || []).map(p => Number(p.split(',')[1]));
const withTrend = (trend) => Object.assign({}, fixture.games[0], {trend});
const trendOf = n => ({fps: new Array(n).fill(80), cpu: new Array(n).fill(4), gpu: new Array(n).fill(34), mem: new Array(n).fill(1e10), vram: new Array(n).fill(2e10)});

test('T150-08 gameSpark of 60 values on cpu: M0,11 to 48,1, and 150 is drawn as 100', () => {
  const v = []; for (let i = 0; i < 60; i++) v.push(i * 100 / 59);
  const d = dOf(page.gameSpark(v, 'cpu'));
  assert.ok(d.startsWith('M0,11'));
  assert.ok(/48,1$/.test(d));
  const d2 = dOf(page.gameSpark([0, 150], 'cpu'));
  assert.deepStrictEqual(ys(d2), [11, 1]);
});

test('T150-09 a short history fills from the right; 1 value or all null draws no path and keeps the width', () => {
  const svg = page.gameSpark([10, 20, 30], 'cpu');
  const d = dOf(svg);
  const x0 = String(Math.round((57 * 48 / 59) * 10) / 10);
  assert.ok(d.startsWith('M' + x0 + ','));
  assert.ok(/48,[0-9.]+$/.test(d));
  [[5], [null, null, null], []].forEach(v => {
    const s = page.gameSpark(v, 'cpu');
    assert.ok(!s.includes('<path'));
    assert.ok(!s.includes('<title'));
    assert.ok(s.includes('width="48"'));
  });
});

test('T150-10 a null breaks the line: [5, 6, null, 7, 8] has exactly 2 M', () => {
  const d = dOf(page.gameSpark([5, 6, null, 7, 8], 'fps'));
  assert.strictEqual(d.split('M').length - 1, 2);
});

test('T150-11 the scales, the flat line and the title text', () => {
  assert.deepStrictEqual(ys(dOf(page.gameSpark([60, 90], 'fps'))), [11, 1]);
  assert.deepStrictEqual(ys(dOf(page.gameSpark([10e9, 10.1e9], 'vram'))), [6, 6]);
  assert.deepStrictEqual(ys(dOf(page.gameSpark([0, 0, 0], 'mem'))), [6, 6, 6]);
  assert.ok(page.gameSpark([68, 91], 'fps').includes('<title>Last 60 s: low 68, high 91</title>'));
  assert.ok(page.gameSpark([3.2, 9.4], 'cpu').includes('<title>Last 60 s: low 3%, high 9%</title>'));
  assert.ok(page.gameSpark([1073741824, 2147483648], 'mem').includes('<title>Last 60 s: low 1.0 GB, high 2.0 GB</title>'));
  assert.ok(page.gameSpark([20, 150], 'gpu').includes('<title>Last 60 s: low 20%, high 100%</title>'));
  const svg = page.gameSpark([1, 2], 'gpu');
  assert.ok(svg.startsWith('<svg class="spark spark-gpu" viewBox="0 0 48 12" width="48" height="12" aria-hidden="true">'));
});

test('T150-12 hostile trend data never throws, becomes gaps, keeps the last 60 and puts no markup in the page', () => {
  const many = []; for (let i = 0; i < 500; i++) many.push(i);
  const cases = ['x', [], {fps: 'abc'}, {fps: [1, '2', null, NaN, Infinity, {}, true]}, many, {cpu: ['<b>']}];
  cases.forEach(t => {
    const g = withTrend(t);
    assert.doesNotThrow(() => page.gameTrendOf(g));
    const r = page.gameTrendOf(g);
    ['fps', 'cpu', 'gpu', 'mem', 'vram'].forEach(k => {
      assert.ok(Array.isArray(r[k]) && r[k].length <= 60);
      r[k].forEach(v => assert.ok(v === null || (typeof v === 'number' && isFinite(v))));
    });
    const el = fakeCard();
    assert.doesNotThrow(() => page.renderGameCard(el, Object.assign({}, fixture, {games: [g]}), ''));
    assert.ok(!el.innerHTML.includes('<b>'));
  });
  assert.deepStrictEqual(page.gameTrendOf(withTrend({fps: [1, '2', null, NaN, Infinity, {}, true]})).fps, [1, null, null, null, null, null, null]);
  assert.deepStrictEqual(page.gameTrendOf(withTrend({fps: many})).fps, many.slice(-60));
  assert.deepStrictEqual(page.gameTrendOf(withTrend('x')).cpu, []);
  assert.deepStrictEqual(page.gameTrendOf(withTrend({fps: 'abc'})).fps, []);
  assert.doesNotThrow(() => page.gameTrendOf(null));
  assert.doesNotThrow(() => page.gameSpark('nope', 'cpu'));
});

test('T150-13 without trend the body has no svg; with trend its text equals gameUseText', () => {
  const g = fixture.games[0];
  assert.ok(!('trend' in g));
  const body = page.gameBodyHtml(g, fixture.ts);
  assert.ok(!body.includes('<svg'));
  assert.ok(!body.includes('gpart'));
  const t = withTrend(trendOf(5));
  const html = page.gameBodyHtml(t, fixture.ts);
  assert.ok(html.includes('<svg'));
  const use = html.slice(html.lastIndexOf('<div class="sub">'));
  const text = use.replace(/<svg[\s\S]*?<\/svg>/g, '').replace(/<[^>]*>/g, '');
  assert.strictEqual(text, page.gameUseText(g));
  // The FPS line reads the same too, with the sparkline straight after "N FPS".
  const fpsLine = html.slice(html.indexOf('82 FPS'), html.indexOf('</div>', html.indexOf('82 FPS')));
  assert.ok(/^82 FPS<svg class="spark spark-fps"[\s\S]*?<\/svg><\/span>/.test(fpsLine));
  const fpsText = fpsLine.replace(/<svg[\s\S]*?<\/svg>/g, '').replace(/<[^>]*>/g, '');
  assert.ok(fpsText.startsWith('82 FPS'));
});

test('T150-14 a reused row keeps its img element; the use line holds 4 svgs', () => {
  const el = fakeCard();
  page.renderGameCard(el, Object.assign({}, fixture, {games: [withTrend(trendOf(1))]}), 'http://pc:8099');
  const img = el.children[0].children[0];
  page.renderGameCard(el, Object.assign({}, fixture, {games: [withTrend(trendOf(2))]}), 'http://pc:8099');
  assert.strictEqual(el.children.length, 1);
  assert.strictEqual(el.children[0].children[0], img);
  const html = el.innerHTML;
  const use = html.slice(html.lastIndexOf('<div class="sub">'));
  assert.strictEqual(use.split('<svg').length - 1, 4);
});
