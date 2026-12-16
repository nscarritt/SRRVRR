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
    // The HTML stays as one raw child; each svg.spark in it also becomes a small element tree (title, path) for querySelectorAll.
    set innerHTML(v) {
      const s = String(v);
      this.children = [{tag: 'raw', outerHTML: s, parent: this}];
      this._svgs = [];
      const re = /<svg class="spark ([^"]*)"[^>]*>([\s\S]*?)<\/svg>/g;
      let m;
      while ((m = re.exec(s))) {
        const svg = fakeEl('svg');
        svg.attrs['class'] = 'spark ' + m[1];
        const tm = /<title>([\s\S]*?)<\/title>/.exec(m[2]), pm = /<path d="([^"]*)"\/>/.exec(m[2]);
        if (tm) { const t = fakeEl('title'); t.textContent = tm[1]; svg.appendChild(t); }
        if (pm) { const p = fakeEl('path'); p.attrs.d = pm[1]; svg.appendChild(p); }
        this._svgs.push(svg);
      }
    },
    get firstChild() { return this.children[0] || null; },
    querySelector(sel) { return this.children.find(c => c.tag === sel) || null; },
    querySelectorAll() { return this._svgs || []; },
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
  // All-equal negative values are a flat line in the middle, never NaN.
  const flatNeg = page.gameSpark([-5, -5, -5], 'fps');
  assert.deepStrictEqual(ys(dOf(flatNeg)), [6, 6, 6]);
  assert.ok(!flatNeg.includes('NaN'));
  assert.ok(!page.gameSpark([-1e308, 1e308], 'mem').includes('NaN'));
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
  // RivaTuner off or waiting: the text stays as before and the sparkline follows it, while fps has 2 or more readings.
  const fpsOf = (state, fps) => {
    const h = page.gameBodyHtml(Object.assign({}, withTrend(Object.assign(trendOf(5), {fps})), {fpsState: state}), fixture.ts);
    return h.slice(h.indexOf('FPS: '), h.indexOf('</div>', h.indexOf('FPS: ')));
  };
  const offLine = fpsOf('off', [80, null, 90, 70]);
  assert.ok(/^FPS: RivaTuner isn't running<svg class="spark spark-fps"[\s\S]*?<\/svg><\/span>$/.test(offLine));
  assert.strictEqual(dOf(offLine).split('M').length - 1, 2);
  assert.ok(/^FPS: waiting for RivaTuner<svg class="spark spark-fps"/.test(fpsOf('waiting', [60, 70])));
  assert.ok(!fpsOf('off', [null, 80, null]).includes('<svg'));
  assert.ok(!fpsOf('off', []).includes('<svg'));
});

test('T150-14 a reused row keeps its img element; the use line holds 4 svgs', () => {
  const el = fakeCard();
  page.renderGameCard(el, Object.assign({}, fixture, {games: [withTrend(trendOf(1))]}), 'http://pc:8091');
  const img = el.children[0].children[0];
  page.renderGameCard(el, Object.assign({}, fixture, {games: [withTrend(trendOf(2))]}), 'http://pc:8091');
  assert.strictEqual(el.children.length, 1);
  assert.strictEqual(el.children[0].children[0], img);
  const html = el.innerHTML;
  const use = html.slice(html.lastIndexOf('<div class="sub">'));
  assert.strictEqual(use.split('<svg').length - 1, 4);
});

test('T150-14 b only the trend moved: the same svg elements stay, with a new path d and title text', () => {
  const el = fakeCard();
  const render = tr => page.renderGameCard(el, Object.assign({}, fixture, {games: [withTrend(tr)]}), 'http://pc:8091');
  render(trendOf(5));
  const body = el.children[0].children[1];
  const first = body.querySelectorAll('svg.spark').slice();
  assert.strictEqual(first.length, 5);
  const cpu = first[1];
  assert.strictEqual(cpu.attrs['class'], 'spark spark-cpu');
  assert.strictEqual(cpu.querySelector('title').textContent, 'Last 60 s: low 4%, high 4%');
  const d1 = cpu.querySelector('path').attrs.d;
  render(Object.assign(trendOf(5), {cpu: [1, 2, 3, 4, 5]}));
  const second = body.querySelectorAll('svg.spark');
  assert.strictEqual(el.children[0].children[1], body);
  assert.strictEqual(second.length, 5);
  second.forEach((s, i) => assert.strictEqual(s, first[i]));
  assert.strictEqual(cpu.querySelector('title').textContent, 'Last 60 s: low 1%, high 5%');
  assert.notStrictEqual(cpu.querySelector('path').attrs.d, d1);
  assert.strictEqual(cpu.querySelector('path').attrs.d, dOf(page.gameSpark([1, 2, 3, 4, 5], 'cpu')));
  // The line going away (all null) removes its path and title but keeps the element.
  render(Object.assign(trendOf(5), {cpu: [null, null, null]}));
  assert.strictEqual(body.querySelectorAll('svg.spark')[1], cpu);
  assert.strictEqual(cpu.querySelector('path'), null);
  assert.strictEqual(cpu.querySelector('title'), null);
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
  const oldPath = tnode('path', [], {d: 'M0,11 L48,1'});
  const oldTitle = tnode('title', [tnode('Last 60 s: low 1%, high 5%')]);
  const oldSvg = tnode('svg', [oldTitle, oldPath], {'class': 'spark spark-cpu'});
  const oldText = tnode('CPU 4%');
  const dst = tnode('#frag', [tnode('span', [oldText, oldSvg], {'class': 'gpart'}), tnode('div', [tnode('a')])]);
  const src = tnode('#frag', [
    tnode('span', [tnode('CPU 9%'), tnode('svg', [tnode('title', [tnode('Last 60 s: low 2%, high 9%')]), tnode('path', [], {d: 'M0,10 L48,2'})], {'class': 'spark spark-cpu'})], {'class': 'gpart'}),
    tnode('div', [tnode('b', [tnode('x')]), tnode('c')]),
  ]);
  assert.strictEqual(page.gameMorph(dst, src, doc), true);
  assert.strictEqual(dst.childNodes[0].childNodes[0], oldText);
  assert.strictEqual(oldText.nodeValue, 'CPU 9%');
  assert.strictEqual(dst.childNodes[0].childNodes[1], oldSvg);
  assert.strictEqual(oldSvg.childNodes[1], oldPath);
  assert.strictEqual(oldPath.attrs.d, 'M0,10 L48,2');
  assert.strictEqual(oldTitle.childNodes[0].nodeValue, 'Last 60 s: low 2%, high 9%');
  // The div's children differed in number: they are copies of the new ones.
  assert.deepStrictEqual(dst.childNodes[1].childNodes.map(c => c.nodeName), ['b', '#text']);
  // A different number of top-level children is not merged: the caller rebuilds.
  assert.strictEqual(page.gameMorph(tnode('#frag', [tnode('p')]), tnode('#frag', [tnode('p'), tnode('p')]), doc), false);
  // An attribute the new node lacks is removed.
  const x = tnode('#frag', [tnode('span', [], {'class': 'a', title: 't'})]);
  page.gameMorph(x, tnode('#frag', [tnode('span', [], {'class': 'b'})]), doc);
  assert.deepStrictEqual(x.childNodes[0].attrs, {'class': 'b'});
});
