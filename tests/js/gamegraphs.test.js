// T150-08 to T150-14, T157-01 to T157-03 and T171-01 to T171-02: the Game card's tiles and graphs in web/app.js, run under Node (node --test tests/js).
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
// A small DOM stand-in, as game.test.js has it. innerHTML is kept as one raw child.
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
const fakeDoc = { createElement: fakeEl, createElementNS: (ns, tag) => fakeEl(tag) };
function fakeCard() { const el = fakeEl('div'); el.hidden = true; el.ownerDocument = fakeDoc; return el; }

// The line's d (the path with class "ln"), its y values, and the dot.
const dOf = svg => { const m = /<path class="ln" d="([^"]*)"/.exec(svg); return m ? m[1] : null; };
const ys = d => (d.match(/[ML][0-9.]+,([0-9.]+)/g) || []).map(p => Number(p.split(',')[1]));
const dotOf = svg => { const m = /<circle cx="([^"]*)" cy="([^"]*)"/.exec(svg); return m ? [Number(m[1]), Number(m[2])] : null; };
const withTrend = (trend) => Object.assign({}, fixture.games[0], {trend});
const trendOf = n => ({fps: new Array(n).fill(80), cpu: new Array(n).fill(4), gpu: new Array(n).fill(34), mem: new Array(n).fill(1e10), vram: new Array(n).fill(2e10)});
const DOT = ' ' + String.fromCharCode(183) + ' ';

test('T150-08 gameSpark of 60 values on cpu: M0,30 to 96,2, and 150 is drawn as 100', () => {
  const v = []; for (let i = 0; i < 60; i++) v.push(i * 100 / 59);
  const svg = page.gameSpark(v, 'cpu');
  const d = dOf(svg);
  assert.ok(d.startsWith('M0,30'));
  assert.ok(/96,2$/.test(d));
  assert.deepStrictEqual(dotOf(svg), [96, 2]);
  assert.deepStrictEqual(ys(dOf(page.gameSpark([0, 150], 'cpu'))), [30, 2]);
  assert.ok(svg.startsWith('<svg class="spark spark-cpu" viewBox="0 0 96 32" width="96" height="32" aria-hidden="true">'));
  assert.ok(svg.includes('<path class="ar" d="M0,32L'));
  assert.ok(svg.includes('<line class="mk" x1="0" x2="0" y1="0" y2="32"/>'));
});

test('T150-09 a short history fills from the right; 1 value or all null draws no line and keeps the size', () => {
  const d = dOf(page.gameSpark([10, 20, 30], 'cpu'));
  const x0 = String(Math.round((57 * 96 / 59) * 10) / 10);
  assert.ok(d.startsWith('M' + x0 + ','));
  assert.ok(/96,[0-9.]+$/.test(d));
  [[5], [null, null, null], [], 'nope'].forEach(v => {
    const s = page.gameSpark(v, 'cpu');
    assert.ok(!s.includes('<path'));
    assert.ok(!s.includes('<circle'));
    assert.ok(s.includes('width="96"'));
    assert.ok(s.includes('class="mk"'));
  });
});

test('T150-10 a null breaks the line and the fill: [5, 6, null, 7, 8] has exactly 2 M in each', () => {
  const svg = page.gameSpark([5, 6, null, 7, 8], 'gpu');
  assert.strictEqual(dOf(svg).split('M').length - 1, 2);
  const area = /<path class="ar" d="([^"]*)"/.exec(svg)[1];
  assert.strictEqual(area.split('Z').length - 1, 2);
});

test('T150-11 the scales follow the data with a minimum span; the hover box text', () => {
  // A range wider than the minimum fills the graph.
  assert.deepStrictEqual(ys(dOf(page.gameSpark([60, 90], 'fps'))), [30, 2]);
  // CPU 3.2 to 9.4 spans 10 points around its middle (1.3 to 11.3): y 30 - 28 * 0.19 and 30 - 28 * 0.81.
  assert.deepStrictEqual(ys(dOf(page.gameSpark([3.2, 9.4], 'cpu'))), [24.7, 7.3]);
  // Idle CPU stays at the bottom, a busy GPU at the top (the 10 points kept inside 0 to 100).
  assert.deepStrictEqual(ys(dOf(page.gameSpark([0, 0, 0], 'cpu'))), [30, 30, 30]);
  assert.deepStrictEqual(ys(dOf(page.gameSpark([100, 100], 'gpu'))), [2, 2]);
  // A steady memory reading is a steady line in the middle; a 0.1 GB change inside 0.5 GB moves it only a little.
  assert.deepStrictEqual(ys(dOf(page.gameSpark([1e10, 1e10], 'mem'))), [16, 16]);
  const v = ys(dOf(page.gameSpark([10e9, 10.1e9], 'vram')));
  assert.ok(v[0] > v[1] && v[0] < 19.5 && v[1] > 12.5);
  // The hover box: the newest reading by default, one under the pointer otherwise, with the low and high of the last 60 s.
  const g = withTrend(Object.assign(trendOf(2), {cpu: [3.2, 9.4]}));
  const now = page.gameTipAt(g, 'cpu', null);
  assert.strictEqual(now.html, '<b>CPU</b> 9% <span class="sub">now</span><br><span class="sub">Last 60 s: low</span> 3% <span class="sub">high</span> 9%');
  assert.strictEqual(now.x, 96);
  const first = page.gameTipAt(g, 'cpu', 0);
  assert.ok(first.html.startsWith('<b>CPU</b> 3% <span class="sub">1 s ago</span>'));
  assert.strictEqual(first.x, Math.round(58 * 96 / 59 * 10) / 10);
  assert.ok(page.gameTipAt(withTrend(Object.assign(trendOf(2), {mem: [1073741824, 2147483648]})), 'mem', 1).html.includes('<b>RAM</b> 2.0 GB'));
  // The middle of 3 readings (x 58 of 59) is a gap.
  assert.ok(page.gameTipAt(withTrend(Object.assign(trendOf(3), {vram: [1073741824, null, 1073741824]})), 'vram', 58 / 59).html.startsWith('<b>Video memory</b> no reading <span class="sub">1 s ago</span>'));
  assert.strictEqual(page.gameTipAt(withTrend(Object.assign(trendOf(2), {gpu: [null, null]})), 'gpu', null), null);
  assert.strictEqual(page.gameTipAt(withTrend('x'), 'cpu', null), null);
});

test('T150-12 hostile trend data never throws, becomes gaps, keeps the last 60 and puts no markup in the page', () => {
  const many = []; for (let i = 0; i < 500; i++) many.push(i);
  const cases = ['x', [], {fps: [-5, -5, -5], mem: [-7, -7], vram: [-1e308, 1e308]}, {fps: 'abc'}, {fps: [1, '2', null, NaN, Infinity, {}, true]}, many, {cpu: ['<b>']}];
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
    assert.ok(!el.innerHTML.includes('NaN'));
  });
  // Hostile numbers on the row itself: no markup, no NaN.
  const bad = fakeCard();
  page.renderGameCard(bad, Object.assign({}, fixture, {games: [Object.assign(withTrend(trendOf(3)), {cpu: '<b>', cores: 'x', gpu: {}})]}), '');
  assert.ok(!bad.innerHTML.includes('<b>'));
  assert.ok(!bad.innerHTML.includes('NaN'));
  // All-equal negative values are a flat line in the middle; a range too large to compute is flat too. Never NaN.
  const flatNeg = page.gameSpark([-5, -5, -5], 'fps');
  assert.deepStrictEqual(ys(dOf(flatNeg)), [16, 16, 16]);
  assert.ok(!flatNeg.includes('NaN'));
  const huge = page.gameSpark([-1e308, 1e308], 'mem');
  assert.ok(!huge.includes('NaN'));
  assert.deepStrictEqual(ys(dOf(huge)), [16, 16]);
  assert.deepStrictEqual(page.gameTrendOf(withTrend({fps: [1, '2', null, NaN, Infinity, {}, true]})).fps, [1, null, null, null, null, null, null]);
  assert.deepStrictEqual(page.gameTrendOf(withTrend({fps: many})).fps, many.slice(-60));
  // Array.from: an array app.js makes itself belongs to the sandbox's realm, which deepStrictEqual tells apart from [].
  assert.deepStrictEqual(Array.from(page.gameTrendOf(withTrend('x')).cpu), []);
  assert.deepStrictEqual(Array.from(page.gameTrendOf(withTrend({fps: 'abc'})).fps), []);
  assert.doesNotThrow(() => page.gameTrendOf(null));
  assert.doesNotThrow(() => page.gameSpark('nope', 'cpu'));
});

test('T150-13 without trend the body is v1.4.0; with it, tiles then the FPS line with the 60 s high and low', () => {
  const g = fixture.games[0];
  assert.ok(!('trend' in g));
  const body = page.gameBodyHtml(g, fixture.ts);
  assert.ok(!body.includes('<svg'));
  assert.ok(!body.includes('gtile'));
  assert.ok(body.includes(page.gameUseText(g)));
  const html = page.gameBodyHtml(withTrend(trendOf(5)), fixture.ts);
  // One tile per number, in the use line's order, each with its label, value and graph; no FPS graph.
  const tiles = html.match(/<div class="gtile" data-k="([a-z]+)" title=""><div class="gl">([^<]*)<\/div><div class="gv">([\s\S]*?)<\/div><svg class="spark spark-\1"/g);
  assert.strictEqual(tiles.length, 4);
  assert.deepStrictEqual(tiles.map(t => /data-k="([a-z]+)"/.exec(t)[1]), ['cpu', 'mem', 'gpu', 'vram']);
  assert.ok(html.includes('<div class="gl">CPU</div><div class="gv">4% <span class="sub">0.9 cores</span></div>'));
  assert.ok(html.includes('<div class="gl">RAM</div><div class="gv">' + (g.mem / 1073741824).toFixed(1) + ' GB</div>'));
  assert.ok(!html.includes('spark-fps'));
  // The FPS line comes after the tiles and reads as before, with the high and low straight after "N FPS".
  const fpsText = page.gameFpsText(g).text;
  const line = html.slice(html.indexOf('<div class="gfps">'));
  assert.ok(html.indexOf('gtiles') < html.indexOf('gfps'));
  assert.strictEqual(line, '<div class="gfps">' + fpsText.replace(/^(\d+ FPS)/, '$1 (60 s high 80, low 80)') + '</div>');
  // RivaTuner off or waiting: its message, then the high and low while the last 60 s hold a reading; none: the message alone.
  const fpsOf = (state, fps) => {
    const h = page.gameBodyHtml(Object.assign({}, withTrend(Object.assign(trendOf(5), {fps})), {fpsState: state}), fixture.ts);
    return h.slice(h.indexOf('<div class="gfps'));
  };
  assert.strictEqual(fpsOf('off', [80, null, 90, 70]), '<div class="gfps sub">FPS: RivaTuner isn\'t running (60 s high 90, low 70)</div>');
  assert.strictEqual(fpsOf('waiting', [60.4, 70.6]), '<div class="gfps sub">FPS: waiting for RivaTuner (60 s high 71, low 60)</div>');
  assert.strictEqual(fpsOf('off', [null, null]), '<div class="gfps sub">FPS: RivaTuner isn\'t running</div>');
  assert.strictEqual(fpsOf('off', []), '<div class="gfps sub">FPS: RivaTuner isn\'t running</div>');
});

test('T150-14 a reused row keeps its img element; the body holds 4 graphs', () => {
  const el = fakeCard();
  page.renderGameCard(el, Object.assign({}, fixture, {games: [withTrend(trendOf(1))]}), 'http://pc:8091');
  const img = el.children[0].children[0];
  page.renderGameCard(el, Object.assign({}, fixture, {games: [withTrend(trendOf(2))]}), 'http://pc:8091');
  assert.strictEqual(el.children.length, 1);
  assert.strictEqual(el.children[0].children[0], img);
  assert.strictEqual(el.innerHTML.split('<svg class="spark').length - 1, 4);
});

// A plain node tree for gameMorph (the browser path of renderGameCard, where the new body is parsed in a template).
function tnode(name, kids, attrs) {
  if (typeof name === 'string' && kids === undefined) return {nodeType: 3, nodeName: '#text', nodeValue: name};
  const n = {nodeType: 1, nodeName: name, childNodes: [], attrs: Object.assign({}, attrs || {})};
  Object.defineProperty(n, 'attributes', {get() { return Object.keys(n.attrs).map(k => ({name: k, value: n.attrs[k]})); }});
  n.getAttribute = k => (k in n.attrs ? n.attrs[k] : null);
  n.setAttribute = (k, v) => { n.attrs[k] = String(v); };
  n.removeAttribute = k => { delete n.attrs[k]; };
  n.hasAttribute = k => k in n.attrs;
  n.appendChild = c => { n.childNodes.push(c); return c; };
  n.removeChild = c => { n.childNodes.splice(n.childNodes.indexOf(c), 1); return c; };
  Object.defineProperty(n, 'firstChild', {get() { return n.childNodes[0] || null; }});
  (kids || []).forEach(c => n.childNodes.push(c));
  return n;
}
function tclone(c) { return c.nodeType === 3 ? tnode(c.nodeValue) : tnode(c.nodeName, c.childNodes.map(tclone), c.attrs); }

test('T150-14 c gameMorph keeps every element: text, attributes and path d change in place; changed children are replaced', () => {
  const doc = {importNode: c => tclone(c)};
  const oldPath = tnode('path', [], {'class': 'ln', d: 'M0,20 L96,2'});
  const oldDot = tnode('circle', [], {cx: '96', cy: '2', r: '2'});
  const oldSvg = tnode('svg', [oldPath, oldDot], {'class': 'spark spark-cpu'});
  const oldText = tnode('4%');
  const dst = tnode('#frag', [tnode('div', [tnode('div', [oldText], {'class': 'gv'}), oldSvg], {'class': 'gtile'}), tnode('div', [tnode('a')])]);
  const src = tnode('#frag', [
    tnode('div', [tnode('div', [tnode('9%')], {'class': 'gv'}), tnode('svg', [tnode('path', [], {'class': 'ln', d: 'M0,18 L96,4'}), tnode('circle', [], {cx: '96', cy: '4', r: '2'})], {'class': 'spark spark-cpu'})], {'class': 'gtile'}),
    tnode('div', [tnode('b', [tnode('x')]), tnode('c')]),
  ]);
  assert.strictEqual(page.gameMorph(dst, src, doc), true);
  assert.strictEqual(dst.childNodes[0].childNodes[0].childNodes[0], oldText);
  assert.strictEqual(oldText.nodeValue, '9%');
  assert.strictEqual(dst.childNodes[0].childNodes[1], oldSvg);
  assert.strictEqual(oldSvg.childNodes[0], oldPath);
  assert.strictEqual(oldPath.attrs.d, 'M0,18 L96,4');
  assert.strictEqual(oldDot.attrs.cy, '4');
  // The div's children differed in number: they are copies of the new ones.
  assert.deepStrictEqual(dst.childNodes[1].childNodes.map(c => c.nodeName), ['b', '#text']);
  // A different number of top-level children is not merged: the caller rebuilds.
  assert.strictEqual(page.gameMorph(tnode('#frag', [tnode('p')]), tnode('#frag', [tnode('p'), tnode('p')]), doc), false);
  // An attribute the new node lacks is removed (the hover marker's "on" class goes with the next reading).
  const x = tnode('#frag', [tnode('line', [], {'class': 'mk on', x1: '40'})]);
  page.gameMorph(x, tnode('#frag', [tnode('line', [], {'class': 'mk'})]), doc);
  assert.deepStrictEqual(x.childNodes[0].attrs, {'class': 'mk'});
});

// T157: graphs as wide as their tiles. The helpers are called without a width as before (96), or with the tile's measured width.
test('T157-01 gameW clamps and rounds; gameSpark draws at the given width and falls back to 96', () => {
  assert.strictEqual(page.gameW(240), 240);
  assert.strictEqual(page.gameW(47.4), 96);
  assert.strictEqual(page.gameW(2000.4), 2000);
  [0, -5, NaN, Infinity, '300', undefined].forEach(x => assert.strictEqual(page.gameW(x), 96));
  const v = []; for (let i = 0; i < 60; i++) v.push(i * 100 / 59);
  const svg = page.gameSpark(v, 'cpu', 240);
  assert.ok(svg.includes('width="240"'));
  assert.ok(svg.includes('viewBox="0 0 240 32"'));
  assert.ok(/240,2$/.test(dOf(svg)));
  const dot = dotOf(svg);
  assert.strictEqual(dot[0], 240);
  assert.ok(dot[1] >= 2 && dot[1] <= 30);
  ys(dOf(svg)).forEach(y => assert.ok(y >= 2 && y <= 30));
  const zero = page.gameSpark(v, 'cpu', 0);
  assert.ok(zero.includes('width="96"'));
  assert.ok(zero.includes('viewBox="0 0 96 32"'));
});

test('T157-02 gameTipAt follows the drawn width; gameTilesHtml takes a width per graph', () => {
  const g = withTrend(trendOf(60));
  assert.strictEqual(page.gameTipAt(g, 'cpu', null, 240).x, 240);
  assert.strictEqual(page.gameTipAt(g, 'cpu', 0, 240).x, 0);
  assert.strictEqual(page.gameTipAt(g, 'cpu', null).x, 96);
  const html = page.gameTilesHtml(g, {cpu: 300, mem: 0});
  const widthOfKind = k => new RegExp('<svg class="spark spark-' + k + '" viewBox="0 0 [0-9]+ 32" width="([0-9]+)"').exec(html)[1];
  assert.strictEqual(widthOfKind('cpu'), '300');
  assert.strictEqual(widthOfKind('mem'), '96');
  assert.strictEqual(widthOfKind('gpu'), '96');
  assert.strictEqual(widthOfKind('vram'), '96');
});

// A card whose rows' graphs report the width widthOf(kind). Writes of a body that holds graphs are counted in sets.n and the
// last body is kept; the body's querySelectorAll answers with one stand-in per graph found in its html.
function measuredCard(widthOf) {
  const sets = {n: 0};
  const doc = {createElement(tag) {
    const el = fakeEl(tag);
    if (tag === 'div') {
      const d = Object.getOwnPropertyDescriptor(el, 'innerHTML');
      Object.defineProperty(el, 'innerHTML', {configurable: true, get: d.get, set(v) { if (String(v).indexOf('<svg class="spark') >= 0) sets.n++; d.set.call(this, v); }});
      el.querySelectorAll = function () {
        const out = [], re = /<svg class="spark spark-([a-z]+)"/g;
        let m;
        while ((m = re.exec(this.innerHTML)) !== null) {
          const k = m[1];
          out.push({getAttribute: n => (n === 'class' ? 'spark spark-' + k : null), getBoundingClientRect: () => ({width: widthOf(k), left: 0, right: widthOf(k)})});
        }
        return out;
      };
    }
    return el;
  }};
  const el = fakeEl('div'); el.hidden = true; el.ownerDocument = doc;
  return {el, sets};
}
const widthsIn = html => (html.match(/<svg class="spark [^"]*" viewBox="0 0 \d+ 32" width="\d+"/g) || []).map(x => /width="(\d+)"/.exec(x)[1]);

test('T157-03 a row is redrawn once at its measured width, not for a change under 2 px, and a width of 0 stays at 96', () => {
  const stats = Object.assign({}, fixture, {games: [withTrend(trendOf(5))]});
  // Tiles 250 wide: drawn at 96, measured, redrawn once at 250; the same row again changes nothing.
  let w = 250;
  const a = measuredCard(() => w);
  page.renderGameCard(a.el, stats, '');
  assert.strictEqual(a.sets.n, 2);
  assert.deepStrictEqual(widthsIn(a.el.innerHTML), ['250', '250', '250', '250']);
  page.renderGameCard(a.el, stats, '');
  assert.strictEqual(a.sets.n, 2);
  // 251 is 1 px from the drawn 250: no redraw. 253 is 3 px: one redraw, then it is steady.
  w = 251;
  page.renderGameCard(a.el, stats, '');
  assert.strictEqual(a.sets.n, 2);
  assert.deepStrictEqual(widthsIn(a.el.innerHTML), ['250', '250', '250', '250']);
  w = 253;
  page.renderGameCard(a.el, stats, '');
  assert.strictEqual(a.sets.n, 3);
  page.renderGameCard(a.el, stats, '');
  assert.strictEqual(a.sets.n, 3);
  assert.deepStrictEqual(widthsIn(a.el.innerHTML), ['253', '253', '253', '253']);
  // A tile with no width (hidden, not laid out) draws at 96 and is not redrawn.
  const z = measuredCard(() => 0);
  page.renderGameCard(z.el, stats, '');
  page.renderGameCard(z.el, stats, '');
  assert.strictEqual(z.sets.n, 1);
  assert.deepStrictEqual(widthsIn(z.el.innerHTML), ['96', '96', '96', '96']);
  // A tile that later reports 0 keeps the width it had.
  w = 250;
  const b = measuredCard(() => w);
  page.renderGameCard(b.el, stats, '');
  w = 0;
  page.renderGameCard(b.el, stats, '');
  assert.strictEqual(b.sets.n, 2);
  assert.deepStrictEqual(widthsIn(b.el.innerHTML), ['250', '250', '250', '250']);
});

test('T157-03 the resize watcher redraws a card on show at its new width, and leaves a card hidden from outside hidden', () => {
  const watchers = [];
  const sb = Object.assign({}, sandbox, {module: {exports: {}}, ResizeObserver: class { constructor(cb) { watchers.push(cb); } observe() {} }});
  vm.runInNewContext(source, sb);
  const stats = Object.assign({}, fixture, {games: [withTrend(trendOf(5))]});
  let w = 250;
  const c = measuredCard(() => w);
  c.el.getBoundingClientRect = () => ({width: 1000});
  sb.renderGameCard(c.el, stats, '');
  assert.strictEqual(c.el.hidden, false);
  assert.strictEqual(watchers.length, 1, 'one watcher per card');
  // The window is resized: the card on show is redrawn at its new width.
  w = 300; watchers[0]();
  assert.deepStrictEqual(widthsIn(c.el.innerHTML), ['300', '300', '300', '300']);
  // The page hides the card (the copy now reports another role): the watcher fires as the card shrinks, and it stays hidden.
  c.el.hidden = true; const before = c.sets.n; watchers[0]();
  assert.strictEqual(c.el.hidden, true);
  assert.strictEqual(c.sets.n, before, 'nothing redrawn');
});

// --- #171: a stopped game stays on the card for 75 s of the host's clock.
const T0 = fixture.ts;
const at = (ms, games) => Object.assign({}, fixture, {ts: T0 + ms, games});
const valheim = withTrend(trendOf(5));

test('T171-01 a stopped row: its numbers at 0, a 0 per whole second on each graph (null on FPS), at most 60, and its text', () => {
  const r = page.gameStoppedRow(valheim, T0, T0 + 3500);
  assert.strictEqual(r.stopped, true);
  assert.strictEqual(r.endTs, T0);
  ['cpu', 'cores', 'gpu', 'mem', 'vram'].forEach(k => assert.strictEqual(r[k], 0, k));
  assert.strictEqual(r.fps, null); assert.strictEqual(r.fpsState, 'stopped'); assert.strictEqual(r.heldBack, null);
  assert.deepStrictEqual(Array.from(r.trend.cpu), [4, 4, 4, 4, 4, 0, 0, 0]);
  assert.deepStrictEqual(Array.from(r.trend.fps), [80, 80, 80, 80, 80, null, null, null]);
  assert.deepStrictEqual(Array.from(r.trend.mem).slice(-3), [0, 0, 0]);
  // The reading it came from is not changed.
  assert.strictEqual(valheim.cpu, 4); assert.strictEqual(valheim.trend.cpu.length, 5);
  // Under a second adds nothing; a long time keeps 60, all 0; a clock behind the last reading adds nothing.
  assert.strictEqual(page.gameStoppedRow(valheim, T0, T0 + 999).trend.cpu.length, 5);
  const late = page.gameStoppedRow(valheim, T0, T0 + 200000).trend.cpu;
  assert.strictEqual(late.length, 60); assert.ok(late.every(v => v === 0));
  assert.strictEqual(page.gameStoppedRow(valheim, T0, T0 - 5000).trend.cpu.length, 5);
  // A row without a trend (an older host) stays without one.
  assert.strictEqual(page.gameStoppedRow(fixture.games[0], T0, T0 + 3000).trend, undefined);
  assert.strictEqual(page.gameStoppedText(T0, T0 + 72 * 60000), 'stopped after 1 h 12 min');
  assert.strictEqual(page.gameStoppedText(T0, T0 + 30000), 'stopped after under 1 min');
  assert.strictEqual(page.gameStoppedText(undefined, T0), 'stopped');
  assert.deepStrictEqual(Object.assign({}, page.gameFpsText({fpsState: 'stopped'})), {text: 'Stopped', dim: true});
  const body = page.gameBodyHtml(r, T0 + 3500);
  assert.ok(body.includes('stopped after 1 h 12 min'), body);
  assert.ok(body.includes('Stopped (60 s high 80, low 80)'), body);
  assert.ok(!body.includes('Held back'), body);
  assert.ok(body.includes('>0%<') || body.includes('>0%'), body);
});

test('T171-02 the card keeps a stopped game 75 s, then hides; the same app again, another host or an older reading drops it', () => {
  const el = fakeCard();
  page.renderGameCard(el, at(0, [valheim]), '');
  assert.strictEqual(el.hidden, false);
  page.renderGameCard(el, at(1000, []), '');
  assert.strictEqual(el.hidden, false, 'still shown after the game stops');
  assert.strictEqual(el.children.length, 1);
  assert.ok(el.innerHTML.includes('stopped after 1 h 12 min'), el.innerHTML);
  page.renderGameCard(el, at(74999, []), '');
  assert.strictEqual(el.hidden, false, 'shown at 74.999 s');
  assert.ok(el.innerHTML.includes('Stopped'));
  page.renderGameCard(el, at(75000, []), '');
  assert.strictEqual(el.hidden, true, 'gone at 75 s');
  assert.strictEqual(el.children.length, 0);
  page.renderGameCard(el, at(76000, []), '');
  assert.strictEqual(el.hidden, true, 'and does not come back');

  // The same game started again: only the new row, playing.
  const b = fakeCard();
  page.renderGameCard(b, at(0, [valheim]), '');
  page.renderGameCard(b, at(1000, []), '');
  const again = Object.assign({}, valheim, {startedTs: T0 + 5000});
  page.renderGameCard(b, at(6000, [again]), '');
  assert.strictEqual(b.children.length, 1);
  assert.ok(!b.innerHTML.includes('stopped'), b.innerHTML);
  assert.ok(b.innerHTML.includes('playing under 1 min'), b.innerHTML);

  // Two games, one stops: both rows, the running one first.
  const c = fakeCard();
  const other = Object.assign({}, valheim, {appId: 1091500, name: 'Other', startedTs: T0 - 60000});
  page.renderGameCard(c, at(0, [valheim, other]), '');
  page.renderGameCard(c, at(2000, [other]), '');
  assert.strictEqual(c.children.length, 2);
  const html = c.innerHTML;
  assert.ok(html.indexOf('Other') < html.indexOf('Valheim'), 'the running game first');
  assert.ok(html.includes('stopped after 1 h 12 min'));

  // A redraw of the same reading (a resize) adds no more zeros.
  const d = fakeCard();
  page.renderGameCard(d, at(0, [valheim]), '');
  page.renderGameCard(d, at(3000, []), '');
  const once = d.innerHTML;
  page.renderGameCard(d, at(3000, []), '');
  assert.strictEqual(d.innerHTML, once);

  // Another host in the same card, or a reading older than the last: no stopped row.
  const e = fakeCard();
  page.renderGameCard(e, at(0, [valheim]), '');
  page.renderGameCard(e, at(1000, []), 'http://other:8099');
  assert.strictEqual(e.hidden, true);
  const f = fakeCard();
  page.renderGameCard(f, at(5000, [valheim]), '');
  page.renderGameCard(f, at(4000, []), '');
  assert.strictEqual(f.hidden, true);
});