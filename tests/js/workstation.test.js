// T90 to T93: the Workstation's page functions in web/app.js, run under Node (node --test tests/js).
// Loaded as app.test.js does: app.js runs its page code on load in a sandbox of harmless stand-ins. Top-level
// `function` declarations of app.js are properties of the sandbox (`const` ones aren't), so declare the new page
// functions with `function name(...)`. One region per story; add tests only inside your own.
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
// A stand-in for the element a card renders into: only innerHTML and hidden are set (spec section 8).
const fakeElement = () => ({ innerHTML: '', hidden: true });

// #region 90 Roles and the host name (#90)
// In a block, so these names can't clash with another region's when the stories are stacked.
{
// An object made inside the sandbox has the sandbox's own Object.prototype, and deepStrictEqual compares
// prototypes, so a result is copied into a plain object of this realm before it's compared.
const plain = o => Object.assign({}, o);
const SERVER_CARDS = { proc: true, vram: false, ai: false, top: false, game: false };

test('T90-11 cardsFor(\'server\'): the Processes card and none of the Workstation cards', () => {
  assert.strictEqual(typeof page.cardsFor, 'function', 'cardsFor is a top-level function in app.js');
  assert.deepStrictEqual(plain(page.cardsFor('server')), SERVER_CARDS);
});

test('T90-11 cardsFor(\'workstation\'): Video memory, AI server, Top programs and the Game card, and no Processes card', () => {
  assert.strictEqual(typeof page.cardsFor, 'function', 'cardsFor is a top-level function in app.js');
  assert.deepStrictEqual(plain(page.cardsFor('workstation')), { proc: false, vram: true, ai: true, top: true, game: true });
});

test('T90-11 cardsFor with no role (an older SRRVRR\'s /stats) or any other role gives the server\'s cards', () => {
  assert.strictEqual(typeof page.cardsFor, 'function', 'cardsFor is a top-level function in app.js');
  assert.deepStrictEqual(plain(page.cardsFor(undefined)), SERVER_CARDS);
  assert.deepStrictEqual(plain(page.cardsFor('desktop')), SERVER_CARDS);
});

test('T90-12 hostTitle is the host name from /stats, or SRRVRR when there is none', () => {
  assert.strictEqual(typeof page.hostTitle, 'function', 'hostTitle is a top-level function in app.js');
  assert.strictEqual(page.hostTitle({ hostName: 'DEV-PC' }), 'DEV-PC');
  assert.strictEqual(page.hostTitle({}), 'SRRVRR');
});

// A machine view's render() (#128) on a page where only the header's host ([data-k="host"]), the Processes card
// ([data-k="procCard"]) and document.title are real; every other element is a harmless stand-in. The view's graphs and
// Storage card are stubbed out: they are tested elsewhere and aren't under test here.
function renderPage() {
  const els = { host: { textContent: '' }, procCard: { hidden: true } };    // the Processes card starts hidden in index.html
  const doc = { title: 'SRRVRR' };
  const document = new Proxy(anything(), {
    get: (t, k) => (k === 'title' ? doc.title : t[k]),
    set: (t, k, v) => { if (k === 'title') doc.title = v; return true; },
  });
  const sb = {
    module: { exports: {} }, document, window: anything(), navigator: anything(), localStorage: anything(),
    Audio: anything(), AudioContext: anything(), fetch: () => new Promise(() => {}), setInterval: () => 0,
    setTimeout: () => 0, clearInterval: () => {}, requestAnimationFrame: () => 0, console,
  };
  vm.runInNewContext(source, sb);
  // The view's tiles and header: a [data-k="name"] lookup finds the real element by name, anything else a stand-in.
  const scope = () => new Proxy(anything(), {
    get: (t, k) => (k === 'querySelector' ? sel => { const m = /data-k="([^"]+)"/.exec(sel); return (m && els[m[1]]) || anything(); } : t[k]),
  });
  assert.strictEqual(typeof sb.makeView, 'function', 'makeView is a top-level function in app.js');
  const view = sb.makeView({ base: '', root: scope(), hdr: scope(), local: true });
  view.drawGraphs = () => {};
  view.renderDrives = () => {};
  return { render: view.render, els, doc };
}
const stats = extra => Object.assign({ cpu: 5, cores: 8, memUsed: 2 * 1073741824, memTotal: 16 * 1073741824, rx: 0, tx: 0, hasGpu: false, services: [] }, extra);
const SERVICES = [{ name: 'Plex', online: true, cpu: 1, mem: 2, gpu: 0, tx: 0, rx: 0 }];

test('T90-12 render puts the host name in #host and the tab title, or SRRVRR when /stats has none', () => {
  let p = renderPage();
  assert.strictEqual(typeof p.render, 'function', 'render is a top-level function in app.js');
  p.render(stats({ role: 'workstation', hostName: 'DEV-PC' }));
  assert.strictEqual(p.els.host.textContent, 'DEV-PC');
  assert.strictEqual(p.doc.title, 'DEV-PC');
  p = renderPage();
  p.render(stats({ role: 'server' }));
  assert.strictEqual(p.els.host.textContent, 'SRRVRR');
  assert.strictEqual(p.doc.title, 'SRRVRR');
});

test('T90-11 render keeps the Processes card hidden on a Workstation, even when it has services', () => {
  const p = renderPage();
  assert.strictEqual(p.els.procCard.hidden, true, 'hidden before the first /stats');
  p.render(stats({ role: 'workstation', hostName: 'DEV-PC', services: SERVICES }));
  assert.strictEqual(p.els.procCard.hidden, true);
});

test('T90-11 render shows the Processes card for the server role, and for an older /stats with no role', () => {
  for (const role of ['server', undefined]) {
    const p = renderPage();
    p.render(stats({ role, services: SERVICES }));
    assert.strictEqual(p.els.procCard.hidden, false, 'role ' + role);
  }
});

test('T90-11 render hides the Processes card on the server when every process is turned off', () => {
  const p = renderPage();
  p.render(stats({ role: 'server', services: [] }));
  assert.strictEqual(p.els.procCard.hidden, true);
});
}
// #endregion 90

// #region 91 Video memory and GPU detail (#91)
{
  // Copied out of the sandbox: its arrays have their own Array prototype, which deepStrictEqual rejects.
  const plain = x => JSON.parse(JSON.stringify(x));
  const GiB = 2 ** 30;
  const dot = ' ' + String.fromCharCode(183) + ' ';
  const html = fs.readFileSync(path.join(__dirname, '..', '..', 'web', 'index.html'), 'utf8');
  const junk = /undefined|NaN|null/;

  test('T91-12 vramTile: dedicated of the total, the shared line, not spilling', () => {
    const t = plain(page.vramTile({ gpuMem: 17.8 * GiB, gpuMemTotal: 24 * GiB, gpuShared: 0.1 * GiB, gpuSpill: false }));
    assert.strictEqual(t.value, '17.8 / 24 GB');
    assert.strictEqual(t.sub, 'shared 0.1 GB');
    assert.strictEqual(t.spill, false);
    assert.strictEqual(typeof t.title, 'string');
  });

  test('T91-12 vramTile while spilling: spill true, and the badge reads Spilling into RAM', () => {
    const t = plain(page.vramTile({ gpuMem: 23.6 * GiB, gpuMemTotal: 24 * GiB, gpuShared: 2.1 * GiB, gpuSpill: true }));
    assert.strictEqual(t.spill, true);
    assert.strictEqual(t.value, '23.6 / 24 GB');
    assert.strictEqual(t.sub, 'shared 2.1 GB');
    // vramTile gives no badge text (plan, Shared interfaces): the badge's text is in the page's markup or script.
    assert.ok(html.includes('Spilling into RAM') || source.includes('Spilling into RAM'), 'the vramBadge text "Spilling into RAM"');
  });

  test('T91-12 vramTile with gpuMemTotal 0 or missing: n/a and no spill, with no error', () => {
    for (const s of [{ gpuMem: 0, gpuMemTotal: 0, gpuShared: 0, gpuSpill: false }, { gpuMem: 0, gpuShared: 0, gpuSpill: false }, {}]) {
      const t = plain(page.vramTile(s));
      assert.strictEqual(t.value, 'n/a', JSON.stringify(s));
      assert.strictEqual(t.spill, false, JSON.stringify(s));
      for (const v of [t.value, t.sub, t.title]) if (typeof v === 'string') assert.ok(!junk.test(v), JSON.stringify(t));
    }
  });

  test('T91-12 a Workstation with no NVIDIA card or no GPU counters: the tile says n/a, no spill, no GPU detail or badge', () => {
    // What such a PC sends: no nvidia-smi fields, no card total (Review Focus 3).
    const s = { role: 'workstation', hasGpu: false, gpu: 0, gpuMem: 0, gpuShared: 0, gpuSpill: false, gpuMemTotal: 0 };
    assert.strictEqual(page.vramTile(s).value, 'n/a');
    assert.strictEqual(page.vramTile(s).spill, false);
    assert.strictEqual(page.gpuDetailText(s), '', 'an empty detail line, so the GPU tile keeps today\'s line');
    assert.strictEqual(page.gpuBadge(s.gpuLimits), '');
    assert.strictEqual(page.gpuBadge(null), '');
  });

  test('T91-13 gpuDetailText: power of the limit, the clock of its max (#175) and the fan; missing parts left out', () => {
    const full = { gpuPower: 312, gpuPowerLimit: 450, gpuClock: 2610, gpuClockMax: 3105, gpuFan: 48, gpuPState: 'P2', gpuLimits: ['power'] };
    const without = (k, v) => Object.assign({}, full, { [k]: v });
    assert.strictEqual(page.gpuDetailText(full), '312 of 450 W' + dot + '2,610 / 3,105 MHz' + dot + 'fan 48%');
    assert.strictEqual(page.gpuDetailText(without('gpuPowerLimit', null)), '312 W' + dot + '2,610 / 3,105 MHz' + dot + 'fan 48%');
    const noLimit = Object.assign({}, full); delete noLimit.gpuPowerLimit;
    assert.strictEqual(page.gpuDetailText(noLimit), '312 W' + dot + '2,610 / 3,105 MHz' + dot + 'fan 48%');
    assert.strictEqual(page.gpuDetailText(without('gpuFan', null)), '312 of 450 W' + dot + '2,610 / 3,105 MHz');
    assert.strictEqual(page.gpuDetailText(without('gpuFan', 0)), '312 of 450 W' + dot + '2,610 / 3,105 MHz' + dot + 'fan 0%',
      'a fan at 0% is a reading, not a missing part');
    assert.strictEqual(page.gpuDetailText({}), '');
    assert.strictEqual(page.gpuDetailText({ gpu: 12, gpuMem: GiB, gpuEngine: '3D' }), '', 'a Server reading has no detail');
    // #175: with no usable max, the clock stands alone.
    for (const m of [null, undefined, 0, -5, NaN, '3105'])
      assert.strictEqual(page.gpuDetailText(without('gpuClockMax', m)), '312 of 450 W' + dot + '2,610 MHz' + dot + 'fan 48%', String(m));
  });

  test('T91-13 gpuBadge: Hot first, then Power limit, then Slowed, else nothing', () => {
    assert.strictEqual(page.gpuBadge(['power']), 'Power limit');
    assert.strictEqual(page.gpuBadge(['power', 'thermal']), 'Hot');
    assert.strictEqual(page.gpuBadge(['slowed']), 'Slowed');
    assert.strictEqual(page.gpuBadge([]), '');
    assert.strictEqual(page.gpuBadge(['power', 'thermal', 'slowed']), 'Hot');
    assert.strictEqual(page.gpuBadge(['slowed', 'power']), 'Power limit');
    assert.strictEqual(page.gpuBadge(undefined), '');
  });

  test('T91-14 bannerFor vram-spill and vram-spill-ended, and the Flagged row', () => {
    const b = plain(page.bannerFor({ id: 1, type: 'vram-spill', severity: 'warn', banner: true, logged: true, data: { dedicatedGb: 23.1, sharedGb: 2.0 } }));
    assert.strictEqual(b.title, 'Video memory full: spilling into RAM');
    assert.deepStrictEqual(b.lines, ['Work on the GPU will be slow']);
    const e = plain(page.bannerFor({ id: 2, type: 'vram-spill-ended', severity: 'info', banner: false, logged: true, data: {} }));
    assert.strictEqual(e.title, 'Video memory no longer spilling');
    assert.ok(!/undefined|null/.test(e.title + ' ' + e.lines.join(' ')));
    const row = page.flaggedHtml([{ id: 2, time: Date.UTC(2026, 10, 6, 19, 42), type: 'vram-spill-ended', severity: 'info', data: {} }], 31, 'UTC');
    assert.ok(row.includes('Video memory no longer spilling'), row);
  });

  test('T91-15 the shared line is amber (--warn) only while spilling, the secondary colour (--muted) otherwise', () => {
    assert.strictEqual(page.sharedLineVar(true), '--warn');
    assert.strictEqual(page.sharedLineVar(false), '--muted');
    assert.strictEqual(page.sharedLineVar(undefined), '--muted');
    assert.strictEqual(page.vramTile({ gpuMem: 23.6 * GiB, gpuMemTotal: 24 * GiB, gpuShared: 2.1 * GiB, gpuSpill: true }).spill, true);
    assert.strictEqual(page.vramTile({ gpuMem: 17.8 * GiB, gpuMemTotal: 24 * GiB, gpuShared: 0.1 * GiB, gpuSpill: false }).spill, false);
  });

  test('T91-15 fillFromHistory fills vram and vramShared (and leaves them empty from a Server)', () => {
    assert.ok(vm.runInContext("LINES.includes('vram') && LINES.includes('vramShared')", sandbox), 'LINES has vram and vramShared');
    const lines = { cpu: [1], mem: [2], gpu: [3], rx: [4], tx: [5] };
    const h = plain(page.fillFromHistory({ version: 1, newestMs: 5000, stepMs: 1000,
      lines: Object.assign({ vram: [17.81, null, 17.9], vramShared: [0.1, null, 2.05] }, lines) }));
    assert.deepStrictEqual(h.vram, [17.81, null, 17.9]);
    assert.deepStrictEqual(h.vramShared, [0.1, null, 2.05]);
    const server = plain(page.fillFromHistory({ version: 1, newestMs: 5000, stepMs: 1000, lines }));
    assert.deepStrictEqual(server.vram, []);
    assert.deepStrictEqual(server.vramShared, []);
  });

  test('T91-15 pushReading pushes video memory in GiB, and null for both lines without gpuShared', () => {
    const vs = page.newViewState();     // one machine view's buffers (#128)
    const base = { cpu: 1, memUsed: 1, memTotal: 2, gpu: 0, rx: 0, tx: 0, ready: true };
    page.pushReading(Object.assign({ ts: 1793900000000, gpuMem: 17.75 * GiB, gpuShared: 1.25 * GiB, gpuMemTotal: 24 * GiB }, base), vs);
    const hist = vs.hist;
    assert.ok(Array.isArray(hist.vram) && Array.isArray(hist.vramShared), 'hist has vram and vramShared');
    const last = n => hist[n][hist[n].length - 1];
    assert.strictEqual(last('vram'), 17.75);
    assert.strictEqual(last('vramShared'), 1.25);
    const length = hist.vram.length;
    page.pushReading(Object.assign({ ts: 1793900001000, gpuMem: GiB }, base), vs);   // a Server reading: no gpuShared
    assert.strictEqual(hist.vram.length, length + 1);
    assert.strictEqual(last('vram'), null);
    assert.strictEqual(last('vramShared'), null);
    assert.strictEqual(last('cpu'), 1);
  });
}
// #endregion 91

// #region 92 Memory detail and top programs (#92)
{
  // Block-scoped, so these names can't clash with the other regions'.
  const GiB = 2 ** 30;
  const dot = ' ' + String.fromCharCode(183) + ' ';
  const isFunction = name => assert.strictEqual(typeof page[name], 'function', 'app.js has a top-level function ' + name);

  test('T92-09 memDetailText: committed of the limit, paging, and amber at 90% committed', () => {
    isFunction('memDetailText');
    const r = page.memDetailText({ memCommit: 31 * GiB, memCommitLimit: 96 * GiB, memPageIn: 0 });
    assert.strictEqual(r.text, 'Committed 31 of 96 GB' + dot + 'paging 0 MB/s');
    assert.strictEqual(r.warn, false);
    assert.strictEqual(page.memDetailText({ memCommit: 90 * GiB, memCommitLimit: 100 * GiB, memPageIn: 0 }).warn, true);
    // No paging number yet (the first reading after a start): the commit part alone.
    assert.strictEqual(page.memDetailText({ memCommit: 31 * GiB, memCommitLimit: 96 * GiB, memPageIn: null }).text,
      'Committed 31 of 96 GB');
  });

  test('T92-10 topRowsHtml escapes program names and keeps the order; renderTopCard renders only into the element given', () => {
    isFunction('topRowsHtml');
    isFunction('renderTopCard');
    const evil = '<img src=x onerror=alert(1)>';
    const top = [
      { name: 'gameapp', count: 1, vram: 6 * GiB, mem: 1.8 * GiB, cpu: 25 },
      { name: evil, count: 1, vram: 1 * GiB, mem: 0.5 * GiB, cpu: null },   // cpu null: a program new since the last reading
      { name: 'browser', count: 3, vram: 0.6 * GiB, mem: 1.4 * GiB, cpu: 2.9 },
    ];
    const html = page.topRowsHtml(top);
    assert.strictEqual(typeof html, 'string');
    // The name shows as text, never as markup (Review Focus 2).
    assert.ok(!/<img/i.test(html), 'no <img element in ' + html);
    assert.ok(html.includes('&lt;img src=x onerror=alert(1)&gt;'), 'the name escaped by esc');
    // Rows in the order given (the server sorts them).
    const at = [html.indexOf('gameapp'), html.indexOf('&lt;img'), html.indexOf('browser')];
    assert.ok(at[0] >= 0 && at[0] < at[1] && at[1] < at[2], 'rows in order: ' + at.join(', '));
    // A grouped program shows its count in brackets; a single process shows none (spec section 1's sketch).
    assert.ok(html.includes('(3)'), 'browser (3)');
    assert.ok(!html.split('&lt;img src=x onerror=alert(1)&gt;').join('').includes('(1)'), 'no count for a single process');
    // The overlap line, and no total (spec section 5).
    assert.match(html, /share some video memory/);
    assert.ok(!/null|undefined|NaN/.test(html), 'a missing CPU number shows as nothing wrong: ' + html);

    // Render from the data passed in (spec section 8): only innerHTML and hidden on the element given.
    const set = [];
    const el = new Proxy(fakeElement(), { set: (t, k, v) => { set.push(k); t[k] = v; return true; } });
    page.renderTopCard(el, { top });
    assert.strictEqual(el.hidden, false);
    assert.strictEqual(el.innerHTML, page.topRowsHtml(top));
    page.renderTopCard(el, {});
    assert.strictEqual(el.hidden, true, 'hidden again without top');
    assert.ok(set.every(k => k === 'innerHTML' || k === 'hidden'), 'set only innerHTML and hidden: ' + set.join(', '));
  });

  test('T92-10 renderTopCard leaves the table alone when the rows are unchanged (a rebuild resets scroll and hover)', () => {
    const top = [{ name: 'gameapp', count: 1, vram: 6 * GiB, mem: 1.8 * GiB, cpu: 25 }];
    const writes = [];
    const el = new Proxy(fakeElement(), { set: (t, k, v) => { if (k === 'innerHTML') writes.push(v); t[k] = v; return true; } });
    page.renderTopCard(el, { top });
    page.renderTopCard(el, { top: [Object.assign({}, top[0])] });   // the next poll: the same rows, a new object
    assert.strictEqual(writes.length, 1, 'innerHTML written once for two identical polls');
    assert.strictEqual(el.hidden, false);
    page.renderTopCard(el, { top: [Object.assign({}, top[0], { cpu: 30 })] });
    assert.strictEqual(writes.length, 2, 'a changed row rebuilds');
    page.renderTopCard(el, {});
    assert.strictEqual(writes.length, 3, 'emptying rebuilds');
    assert.strictEqual(el.hidden, true);
    page.renderTopCard(el, { top });
    assert.strictEqual(writes.length, 4, 'and showing again');
    assert.strictEqual(el.innerHTML, page.topRowsHtml(top));
  });

  test('T92-11 memLine: the WSL VM is on the line when it is the reason and no AI card shows it, even with no commit reading', () => {
    isFunction('memLine');
    const hot = { running: true, mem: 9 * GiB, cap: 10 * GiB, capSource: 'config' };
    const ok = { running: true, mem: 2 * GiB, cap: 10 * GiB, capSource: 'config' };
    const commit = { memCommit: 31 * GiB, memCommitLimit: 96 * GiB, memPageIn: 0 };
    // Amber because of the WSL VM, with commit: both on the line, and the cap's source on hover.
    let m = page.memLine(Object.assign({ wsl: hot }, commit));
    assert.strictEqual(m.warn, true);
    assert.strictEqual(m.text, 'Committed 31 of 96 GB' + dot + 'paging 0 MB/s' + dot + 'WSL VM 9 of 10 GB');
    assert.match(m.title, /from \.wslconfig/);
    // No commit reading (the Memory counters failed): the line is the WSL text alone, not hidden.
    m = page.memLine({ wsl: hot, memCommit: null, memCommitLimit: null, memPageIn: null });
    assert.strictEqual(m.text, 'WSL VM 9 of 10 GB');
    assert.strictEqual(m.warn, true);
    // An AI card shows the WSL VM itself: the line stays the commit text, still amber.
    m = page.memLine(Object.assign({ wsl: hot, ai: [{ name: 'ComfyUI' }] }, commit));
    assert.strictEqual(m.text, 'Committed 31 of 96 GB' + dot + 'paging 0 MB/s');
    assert.strictEqual(m.warn, true);
    assert.strictEqual(m.title, '');
    // WSL fine: the commit text alone (as before), with the VM on hover; nothing at all with no readings.
    m = page.memLine(Object.assign({ wsl: ok }, commit));
    assert.strictEqual(m.text, 'Committed 31 of 96 GB' + dot + 'paging 0 MB/s');
    assert.strictEqual(m.warn, false);
    assert.match(m.title, /WSL VM 2 of 10 GB/);
    m = page.memLine({ wsl: ok, memCommit: null });
    assert.strictEqual(m.text, '');
  });

  test('T92-11 wslText: the WSL VM of its cap, amber at 90%, not running, running with no number, and a default cap', () => {
    isFunction('wslText');
    const w = page.wslText({ running: true, mem: 31.2 * GiB, cap: 48 * GiB, capSource: 'config' });
    assert.strictEqual(w.text, 'WSL VM 31.2 of 48 GB');
    assert.strictEqual(w.warn, false);
    assert.strictEqual(page.wslText({ running: true, mem: 9 * GiB, cap: 10 * GiB, capSource: 'config' }).warn, true);
    assert.strictEqual(page.wslText({ running: false, mem: null, cap: 48 * GiB, capSource: 'config' }).text, 'WSL VM: not running');
    assert.strictEqual(page.wslText({ running: true, mem: null, cap: 48 * GiB, capSource: 'config' }).text, 'WSL VM: running');
    const d = page.wslText({ running: true, mem: 12 * GiB, cap: 32 * GiB, capSource: 'default' });
    assert.match(d.title, /default/);
    assert.match(d.title, /half of RAM/);
  });
}
// #endregion 92

// #region 93 The AI server (#93)
// Spec section 6 (the states, "holds", "for 6 min", "last done"), section 7 and section 8 (render from data passed
// in); plan "The page": aiRowsHtml(ai, wsl, timeZone), renderAiCard(el, s), bannerFor. In a block, so its names
// never clash with another region's.
{
  const plain = x => JSON.parse(JSON.stringify(x));
  const GiB = 2 ** 30;
  // A row as Update-AiWatch makes it; off and starting rows carry no readings.
  const row = o => Object.assign({ name: 'Main', state: 'idle', queue: 0, workingSec: null, holds: Math.round(15.2 * GiB),
    vramTotal: Math.round(23.5 * GiB), vramFree: Math.round(8.4 * GiB), version: '0.3.99', lastDoneTs: null, lastDoneSec: null }, o);
  const bare = o => row(Object.assign({ queue: null, holds: null, vramTotal: null, vramFree: null, version: null }, o));
  const LABELS = { off: 'Off', starting: 'Starting', idle: 'Idle', working: 'Working', 'not-answering': 'Not answering', unknown: 'Unknown reply' };
  const word = label => new RegExp('(^|[^A-Za-z])' + label + '([^A-Za-z]|$)');
  const titles = html => Array.from(String(html).matchAll(/title="([^"]*)"/g), m => m[1]);
  const wsl = { running: true, mem: Math.round(31.2 * GiB), cap: 48 * GiB, capSource: 'config' };

  const states = [
    ['off', bare({ state: 'off' })],
    ['starting', bare({ state: 'starting' })],
    ['idle', row({ state: 'idle' })],
    ['working', row({ state: 'working', queue: 2, workingSec: 360 })],
    ['not-answering', row({ state: 'not-answering' })],
    ['unknown', bare({ state: 'unknown' })],
  ];
  for (const [state, r] of states) {
    test('T93-15 aiRowsHtml: ' + state + ' shows "' + LABELS[state] + '" and the entry name, and no other state', () => {
      const html = String(page.aiRowsHtml([r], null, 'UTC'));
      assert.match(html, word(LABELS[state]));
      assert.match(html, /Main/);
      for (const [other, label] of Object.entries(LABELS)) {
        if (other !== state && !LABELS[state].includes(label)) assert.doesNotMatch(html, word(label), state + ' row shows ' + label);
      }
      assert.doesNotMatch(html, /undefined|null|NaN/);
    });
  }

  test('T93-15 aiRowsHtml: working with queue 2 for 360 s, and queue 1', () => {
    assert.match(String(page.aiRowsHtml([row({ state: 'working', queue: 2, workingSec: 360 })], null, 'UTC')), /2 queued, for 6 min/);
    assert.match(String(page.aiRowsHtml([row({ state: 'working', queue: 1, workingSec: 360 })], null, 'UTC')), /1 queued/);
  });

  test('T93-15 aiRowsHtml: idle and working rows say "holds 15.2 GB"', () => {
    assert.match(String(page.aiRowsHtml([row({ state: 'idle' })], null, 'UTC')), /holds 15\.2 GB/);
    assert.match(String(page.aiRowsHtml([row({ state: 'working', queue: 2, workingSec: 360 })], null, 'UTC')), /holds 15\.2 GB/);
  });

  test('T93-15 aiRowsHtml: a lastDone is "last done 7:42 PM, 14 min", its time through fmtTime', () => {
    const ts = Date.UTC(2026, 10, 6, 19, 42);
    assert.strictEqual(page.fmtTime(ts, 'UTC'), '7:42 PM');
    const html = String(page.aiRowsHtml([row({ state: 'idle', lastDoneTs: ts, lastDoneSec: 840 })], null, 'UTC'));
    assert.match(html, /last done 7:42 PM, 14 min/);
    // On a working row too: the last batch stays shown while the next one runs (spec section 1's sketch).
    const working = String(page.aiRowsHtml([row({ state: 'working', queue: 2, workingSec: 360, lastDoneTs: ts, lastDoneSec: 840 })], null, 'UTC'));
    assert.match(working, /last done 7:42 PM, 14 min/);
  });

  test('T93-15 aiRowsHtml: each row has a title with the card as ComfyUI sees it (vramTotal, vramFree) and its version', () => {
    const a = row({ name: 'Main', vramTotal: Math.round(23.5 * GiB), vramFree: Math.round(8.4 * GiB), version: '0.3.99' });
    const b = row({ name: 'Second', vramTotal: Math.round(11.5 * GiB), vramFree: Math.round(2.5 * GiB), version: '0.4.1' });
    for (const [r, total, free, version] of [[a, '23.5', '8.4', '0.3.99'], [b, '11.5', '2.5', '0.4.1']]) {
      const t = titles(page.aiRowsHtml([r], null, 'UTC')).filter(x => x.includes(version));
      assert.ok(t.length >= 1, r.name + ': a title with the version ' + version);
      assert.ok(t.some(x => x.includes(total) && x.includes(free)), r.name + ': its title has ' + total + ' and ' + free + ' GB');
    }
  });

  test('T93-15 aiRowsHtml: HTML in a name or a ComfyUI version shows as text', () => {
    const evil = row({ name: '<img src=x onerror=alert(1)>', version: '<script>alert(1)</script>' });
    const html = String(page.aiRowsHtml([evil], wsl, 'UTC'));
    assert.doesNotMatch(html, /<img src=x|<script>/i);
    assert.match(html, /&lt;img src=x onerror=alert\(1\)&gt;/);
    assert.match(html, /&lt;script&gt;alert\(1\)&lt;\/script&gt;/);
    const quote = String(page.aiRowsHtml([row({ version: '0.3" onmouseover="alert(1)' })], null, 'UTC'));
    assert.doesNotMatch(quote, /"\s*onmouseover=/, 'a quote in the version never ends the title attribute');
  });

  test('T93-15 renderAiCard: hidden with no ai or an empty list; shown with two rows and the WSL VM row; sets only innerHTML and hidden', () => {
    const none = fakeElement();
    page.renderAiCard(none, { role: 'workstation', wsl });
    assert.strictEqual(none.hidden, true);
    const empty = fakeElement();
    page.renderAiCard(empty, { role: 'workstation', ai: [], wsl });
    assert.strictEqual(empty.hidden, true);
    const two = fakeElement();
    page.renderAiCard(two, { role: 'workstation', ai: [row({ name: 'Main' }), bare({ name: 'Second', state: 'off' })], wsl });
    assert.strictEqual(two.hidden, false);
    assert.match(two.innerHTML, /Main/);
    assert.match(two.innerHTML, /Second/);
    assert.match(two.innerHTML, /WSL VM/);
    assert.deepStrictEqual(Object.keys(two).sort(), ['hidden', 'innerHTML']);
    // From the data passed in, not the page's globals: a second host's card in another element is its own.
    const other = fakeElement();
    page.renderAiCard(other, { role: 'workstation', ai: [row({ name: 'Elsewhere' })], wsl: { running: false, mem: null, cap: 16 * GiB, capSource: 'default' } });
    assert.match(other.innerHTML, /Elsewhere/);
    assert.doesNotMatch(other.innerHTML, /Second/);
    assert.doesNotMatch(two.innerHTML, /Elsewhere/);
  });

  test('T93-16 bannerFor: ai-job-done (840 s) and ai-stopped-answering', () => {
    const done = plain(page.bannerFor({ id: 1, banner: true, type: 'ai-job-done', data: { name: 'Main', seconds: 840 } }));
    assert.strictEqual(done.title, 'AI job finished');
    assert.deepStrictEqual(done.lines, ['Main, took 14 min']);
    const stopped = plain(page.bannerFor({ id: 2, banner: true, type: 'ai-stopped-answering', data: { name: 'Main' } }));
    assert.strictEqual(stopped.title, 'AI server stopped answering during a job');
    assert.deepStrictEqual(stopped.lines, ['Main']);
  });
}
// #endregion 93

// #region 175 The GPU card's name on its own line (#175)
{
  const GiB = 2 ** 30;
  const dot = ' ' + String.fromCharCode(183) + ' ';
  const plain = o => Object.assign({}, o);
  const WS = { role: 'workstation', hasGpu: true, gpu: 20, gpuEngine: '3d', gpuMem: 3 * GiB, gpuLabel: 'NVIDIA GeForce RTX 4090',
    gpuPower: 45, gpuPowerLimit: 450, gpuClock: 705, gpuClockMax: 3105, gpuFan: 30, gpuLimits: [] };
  const SERVER = { role: 'server', hasGpu: true, gpu: 12, gpuEngine: '3d', gpuMem: 1.5 * GiB, gpuLabel: 'NVIDIA T600' };

  test('T175-01 gpuLines on a Workstation: the name, then power, clock of max and fan; the old line on hover', () => {
    const l = plain(page.gpuLines(WS, true));
    assert.strictEqual(l.name, 'NVIDIA GeForce RTX 4090');
    assert.strictEqual(l.detail, '45 of 450 W' + dot + '705 / 3,105 MHz' + dot + 'fan 30%');
    assert.strictEqual(l.title, 'NVIDIA GeForce RTX 4090' + dot + '3D engine' + dot + '3.0 GB dedicated memory');
  });

  test('T175-02 gpuLines on a Server, or a Workstation with no detail: one line as before, no second line', () => {
    const s = plain(page.gpuLines(SERVER, false));
    assert.strictEqual(s.name, 'NVIDIA T600' + dot + '3D engine' + dot + '1.5 GB dedicated memory');
    assert.strictEqual(s.detail, '');
    assert.strictEqual(s.title, '');
    const asServer = plain(page.gpuLines(WS, false));   // a Workstation reading drawn without the Workstation cards
    assert.strictEqual(asServer.detail, '');
    assert.strictEqual(asServer.name, 'NVIDIA GeForce RTX 4090' + dot + '3D engine' + dot + '3.0 GB dedicated memory');
    const noSmi = Object.assign({}, WS); ['gpuPower', 'gpuPowerLimit', 'gpuClock', 'gpuClockMax', 'gpuFan'].forEach(k => delete noSmi[k]);
    const n = plain(page.gpuLines(noSmi, true));        // a Workstation with no NVIDIA card: no detail, so today's line
    assert.strictEqual(n.detail, '');
    assert.strictEqual(n.name, 'NVIDIA GeForce RTX 4090' + dot + '3D engine' + dot + '3.0 GB dedicated memory');
    const none = plain(page.gpuLines({ role: 'workstation', hasGpu: false }, true));
    assert.strictEqual(none.name, 'No GPU counters on this machine');
    assert.strictEqual(none.detail, '');
  });

  test('T175-02 gpuLines with nvidia-smi readings but no Windows GPU counters: the readings stay on show', () => {
    const smiOnly = Object.assign({}, WS, { hasGpu: false });
    const l = plain(page.gpuLines(smiOnly, true));
    assert.strictEqual(l.name, 'NVIDIA GeForce RTX 4090');
    assert.strictEqual(l.detail, '45 of 450 W' + dot + '705 / 3,105 MHz' + dot + 'fan 30%');
    assert.strictEqual(l.title, 'No GPU counters on this machine');
    const noName = plain(page.gpuLines(Object.assign({}, smiOnly, { gpuLabel: '' }), true));
    assert.strictEqual(noName.name, 'No GPU counters on this machine');
    assert.strictEqual(noName.detail, '45 of 450 W' + dot + '705 / 3,105 MHz' + dot + 'fan 30%');
    assert.strictEqual(noName.title, '');
    assert.strictEqual(plain(page.gpuLines(smiOnly, false)).detail, '', 'a Server view shows no readings');
  });

  test('T175-03 gpuLines: a missing or unusable name falls back to the full line; the note is kept', () => {
    for (const bad of [undefined, null, '', '   ', 42, {}, ['x']]) {
      const l = plain(page.gpuLines(Object.assign({}, WS, { gpuLabel: bad }), true));
      assert.strictEqual(l.name, '3D engine' + dot + '3.0 GB dedicated memory', String(bad));
      assert.strictEqual(l.detail, '45 of 450 W' + dot + '705 / 3,105 MHz' + dot + 'fan 30%');
    }
    const note = plain(page.gpuLines(Object.assign({}, WS, { gpuNote: 'PreferredGpu not found' }), true));
    assert.strictEqual(note.name, 'PreferredGpu not found, showing NVIDIA GeForce RTX 4090', 'the PreferredGpu note stays on show');
    const pad = plain(page.gpuLines(Object.assign({}, WS, { gpuLabel: '  NVIDIA GeForce RTX 4090 ' }), true));
    assert.strictEqual(pad.name, 'NVIDIA GeForce RTX 4090');
  });

  test('T175-04 the page has one second GPU line: the readings, then the graph key set off at the right', () => {
    const html = fs.readFileSync(path.join(__dirname, '..', '..', 'web', 'index.html'), 'utf8');
    const card = html.slice(html.indexOf('data-tile="gpu"'), html.indexOf('</section>', html.indexOf('data-tile="gpu"')));
    assert.ok(/<div class="sub" data-k="gpuS">&nbsp;<\/div><div class="sub gline"><span data-k="gpuD" hidden><\/span><span class="gkey" data-k="gpuKey" hidden><\/span><\/div>/.test(card),
      'gpuS, then one line holding the hidden readings and the hidden key');
    assert.strictEqual((card.match(/class="sub/g) || []).length, 2, 'two text lines in the GPU tile, not three');
    const css = fs.readFileSync(path.join(__dirname, '..', '..', 'web', 'style.css'), 'utf8');
    assert.ok(css.includes('.gline:not(:has(> :not([hidden]))){display:none}'), 'the line is gone when both parts are hidden');
    assert.ok(/\.gline>\[data-k="gpuD"\]:not\(\[hidden\]\)\+\.gkey\{[^}]*margin-left:auto[^}]*border-left:1px solid var\(--border\)/.test(css),
      'after the readings, the key is pushed right behind a thin rule');
    assert.ok(/\$\('gpuD'\)/.test(source), 'app.js writes gpuD');
  });

  // A machine view's render() where only the GPU tile's lines are real elements; everything else is a stand-in and the
  // graphs and drives are stubbed (as T90-11 does).
  function renderGpu() {
    const els = { gpuS: { textContent: '', title: '' }, gpuD: { innerHTML: '', hidden: true } };
    const sb = {
      module: { exports: {} }, document: anything(), window: anything(), navigator: anything(), localStorage: anything(),
      Audio: anything(), AudioContext: anything(), fetch: () => new Promise(() => {}), setInterval: () => 0,
      setTimeout: () => 0, clearInterval: () => {}, requestAnimationFrame: () => 0, console,
    };
    vm.runInNewContext(source, sb);
    const scope = () => new Proxy(anything(), {
      get: (t, k) => (k === 'querySelector' ? sel => { const m = /data-k="([^"]+)"/.exec(sel); return (m && els[m[1]]) || anything(); } : t[k]),
    });
    const view = sb.makeView({ base: '', root: scope(), hdr: scope(), local: true });
    view.drawGraphs = () => {};
    view.renderDrives = () => {};
    return { render: view.render, els };
  }
  const base = { cpu: 5, cores: 8, memUsed: 2 * GiB, memTotal: 16 * GiB, rx: 0, tx: 0, services: [] };

  test('T175-05 render writes the two lines, and goes back to one line when the readings stop', () => {
    const p = renderGpu();
    p.render(Object.assign({}, base, WS));
    assert.strictEqual(p.els.gpuS.textContent, 'NVIDIA GeForce RTX 4090');
    assert.strictEqual(p.els.gpuS.title, 'NVIDIA GeForce RTX 4090' + dot + '3D engine' + dot + '3.0 GB dedicated memory');
    assert.strictEqual(p.els.gpuD.innerHTML, '45 of 450 W' + dot + '705 / 3,105 MHz' + dot + 'fan 30%', 'no stock top known: plain text');
    assert.strictEqual(p.els.gpuD.hidden, false);
    const noSmi = Object.assign({}, base, WS); ['gpuPower', 'gpuPowerLimit', 'gpuClock', 'gpuClockMax', 'gpuFan'].forEach(k => delete noSmi[k]);
    p.render(noSmi);
    assert.strictEqual(p.els.gpuS.textContent, 'NVIDIA GeForce RTX 4090' + dot + '3D engine' + dot + '3.0 GB dedicated memory');
    assert.strictEqual(p.els.gpuS.title, '', 'no hover left over from the last reading');
    assert.strictEqual(p.els.gpuD.innerHTML, '');
    assert.strictEqual(p.els.gpuD.hidden, true);
  });

  test('T175-05 render on a Server: one line, the second hidden', () => {
    const p = renderGpu();
    p.render(Object.assign({}, base, SERVER, { gpuPower: 20, gpuClock: 900 }));
    assert.strictEqual(p.els.gpuS.textContent, 'NVIDIA T600' + dot + '3D engine' + dot + '1.5 GB dedicated memory');
    assert.strictEqual(p.els.gpuS.title, '');
    assert.strictEqual(p.els.gpuD.hidden, true);
  });
}
// #endregion 175

// #region 176 The clock's colour against the card's stock top clock (#176)
{
  const dot = ' ' + String.fromCharCode(183) + ' ';
  const FIRE = String.fromCodePoint(0x1F525);
  const R = { gpuPower: 300, gpuPowerLimit: 450, gpuClockMax: 3105, gpuFan: 40, gpuClockStock: 3105 };
  const at = clock => Object.assign({}, R, { gpuClock: clock });

  test('T176-04 gpuClockLevel: yellow from 98% of the stock top, red above it, fire from 5% above', () => {
    const cases = [[2700, ''], [3042, ''], [3043, 'top'], [3105, 'top'], [3106, 'over'], [3260, 'over'], [3261, 'fire'], [4000, 'fire']];
    for (const [clock, want] of cases) assert.strictEqual(page.gpuClockLevel(clock, 3105), want, String(clock));
    for (const stock of [null, undefined, 0, -1, NaN, '3105', Infinity]) assert.strictEqual(page.gpuClockLevel(3300, stock), '', 'stock ' + String(stock));
    for (const clock of [null, undefined, 0, NaN, '3300']) assert.strictEqual(page.gpuClockLevel(clock, 3105), '', 'clock ' + String(clock));
  });

  test('T176-05 gpuDetailText: the fire emoji only when far over; text unchanged otherwise', () => {
    assert.strictEqual(page.gpuDetailText(at(3000)), '300 of 450 W' + dot + '3,000 / 3,105 MHz' + dot + 'fan 40%');
    assert.strictEqual(page.gpuDetailText(at(3200)), '300 of 450 W' + dot + '3,200 / 3,105 MHz' + dot + 'fan 40%');
    assert.strictEqual(page.gpuDetailText(at(3300)), '300 of 450 W' + dot + '3,300 / 3,105 MHz ' + FIRE + dot + 'fan 40%');
    assert.ok(!/[^\x00-\x7F]/.test(source), 'app.js stays ASCII: the emoji is built at runtime');
  });

  test('T176-06 gpuDetailHtml: the clock in a span coloured by its level, with the stock top on hover', () => {
    const span = (cls, title, text) => '<span class="clk' + (cls ? ' ' + cls : '') + '" title="' + title + '">' + text + '</span>';
    const pre = '300 of 450 W' + dot, post = dot + 'fan 40%';
    assert.strictEqual(page.gpuDetailHtml(at(2700)), pre + span('', 'Stock top clock 3,105 MHz', '2,700 / 3,105 MHz') + post);
    assert.strictEqual(page.gpuDetailHtml(at(3050)), pre + span('warn', 'Stock top clock 3,105 MHz: at 98% of it or more', '3,050 / 3,105 MHz') + post);
    assert.strictEqual(page.gpuDetailHtml(at(3200)), pre + span('bad', 'Stock top clock 3,105 MHz: above it (overclocked)', '3,200 / 3,105 MHz') + post);
    assert.strictEqual(page.gpuDetailHtml(at(3300)), pre + span('bad', 'Stock top clock 3,105 MHz: 5% or more above it', '3,300 / 3,105 MHz ' + FIRE) + post);
    const noStock = Object.assign(at(3300), { gpuClockStock: null });
    assert.strictEqual(page.gpuDetailHtml(noStock), pre + '3,300 / 3,105 MHz' + post, 'no stock top known: no colour, no span');
    assert.strictEqual(page.gpuDetailHtml({}), '');
    // Another machine's /stats is not trusted: anything that is not a number is not drawn as markup.
    const hostile = Object.assign(at(3000), { gpuPower: '<img src=x onerror=alert(1)>', gpuFan: '"><b>' });
    assert.ok(!/<img|<b>/.test(page.gpuDetailHtml(hostile)), page.gpuDetailHtml(hostile));
  });

  test('T176-07 the page styles the levels, and render shows the coloured clock', () => {
    const css = fs.readFileSync(path.join(__dirname, '..', '..', 'web', 'style.css'), 'utf8');
    assert.ok(css.includes('.clk.warn{color:var(--warn)}'), 'yellow: the warn colour');
    assert.ok(/\.clk\.bad\{color:var\(--bad\)/.test(css), 'red: the bad colour');
    assert.ok(/\$\('gpuD'\), gl\.detailHtml/.test(source), 'render writes the markup through showKey (set only when it changes)');
    const l = page.gpuLines(Object.assign({ hasGpu: true, gpuLabel: 'NVIDIA GeForce RTX 4090', gpuMem: 2 ** 30 }, at(3200)), true);
    assert.ok(l.detailHtml.includes('<span class="clk bad"'));
    assert.strictEqual(l.detail, '300 of 450 W' + dot + '3,200 / 3,105 MHz' + dot + 'fan 40%');
  });
}
// #endregion 176

// #region 177 How busy the video memory is (#177)
{
  const GiB = 2 ** 30;
  const dot = ' ' + String.fromCharCode(183) + ' ';
  const V = { gpuMem: 3 * GiB, gpuMemTotal: 24 * GiB, gpuShared: 0.1 * GiB, gpuSpill: false };
  const sub = extra => page.vramTile(Object.assign({}, V, extra)).sub;

  test('T177-02 vramTile: the shared line, then the memory bandwidth busy percent', () => {
    assert.strictEqual(sub({ gpuMemBusy: 10 }), 'shared 0.1 GB' + dot + 'bandwidth 10%');
    assert.strictEqual(sub({ gpuMemBusy: 0 }), 'shared 0.1 GB' + dot + 'bandwidth 0%', '0% is a reading');
    assert.strictEqual(sub({ gpuMemBusy: 100 }), 'shared 0.1 GB' + dot + 'bandwidth 100%');
    assert.strictEqual(sub({}), 'shared 0.1 GB', 'no figure: as before');
    assert.strictEqual(sub({ gpuShared: null, gpuMemBusy: 10 }), 'bandwidth 10%');
    assert.strictEqual(page.vramTile({ gpuMemBusy: 10 }).sub, 'bandwidth 10%', 'no size known: still shown');
  });

  test('T177-02 vramTile: a busy figure that is not a percent is left out', () => {
    for (const b of [null, undefined, NaN, -1, 101, '10', '<b>x</b>', {}, Infinity])
      assert.strictEqual(sub({ gpuMemBusy: b }), 'shared 0.1 GB', String(b));
    assert.strictEqual(sub({ gpuMemBusy: 37.6 }), 'shared 0.1 GB' + dot + 'bandwidth 38%');
  });
}
// #endregion 177

void test; void assert; void page; void fakeElement;
