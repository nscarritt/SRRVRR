// T128-23 to T128-28: side by side on the page (web/app.js), run under Node. Loaded as views.test.js does: app.js runs its
// page code on load in a sandbox of harmless stand-ins, and the functions under test come from its module.exports.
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
// Values made inside the sandbox have its own prototypes, which deepStrictEqual rejects: copy them into this realm first.
const plain = x => JSON.parse(JSON.stringify(x));
// A localStorage stand-in; `blocked` throws on every call, as a browser with site data blocked does.
function memoryStorage(blocked) {
  const map = new Map();
  return {
    map,
    getItem: k => { if (blocked) throw new Error('SecurityError'); return map.has(k) ? map.get(k) : null; },
    setItem: (k, v) => { if (blocked) throw new Error('SecurityError'); map.set(k, String(v)); },
  };
}

// #region T128-23 one time view for both views
test('T128-23 a range change, a zoom and Back reach both views\' fetch decisions alike', () => {
  const make = fn('newViewState'), rs = fn('viewRangeState'), due = fn('rangeFetchDue');
  const a = make(), b = make();
  const time = { range: 'live', zoom: null, hoverFraction: null };
  assert.strictEqual(due(rs(time, a), 1000), false, 'Live: the local view fetches no range');
  assert.strictEqual(due(rs(time, b), 1000), false, 'Live: the peer view fetches no range');
  time.range = '6h';
  for (const vs of [a, b]) {
    const st = rs(time, vs);
    assert.strictEqual(st.range, '6h');
    assert.strictEqual(due(st, 1000), true, 'a new range is fetched by every view');
  }
  // Both views have their 6h answer; the page zooms: both see the zoom (never refetched when its end passes).
  const data = { view: { fromMs: 0, toMs: 60000, bucketMs: 1000 }, serverToMs: 60000, series: {}, count: 0, loading: false };
  a.rangeData = data; a.rangeFetchMs = 1000;
  b.rangeData = Object.assign({}, data); b.rangeFetchMs = 2000;
  time.zoom = { from: 10000, to: 50000 };
  for (const vs of [a, b]) {
    const st = rs(time, vs);
    assert.strictEqual(st.view.toMs, Infinity, 'zoomed: the view\'s end never passes');
    assert.strictEqual(due(st, 10000000), false, 'zoomed with data: no refetch in either view');
  }
  // Back: the zoom is gone for both, and both decide on the same range again.
  time.zoom = null;
  for (const vs of [a, b]) {
    const st = rs(time, vs);
    assert.strictEqual(st.range, '6h');
    assert.strictEqual(st.view.toMs, 60000);
    assert.strictEqual(due(st, 10000000), true, 'past the end and 10 s on: both refetch');
  }
});
// #endregion

// #region T128-24 the column helpers
test('T128-24 columnLayout: two columns from 900 px with a peer, otherwise one', () => {
  const cl = fn('columnLayout');
  for (const w of [375, 899]) assert.strictEqual(cl(w, true, null).two, false, w + ' px with a peer: one column');
  for (const w of [900, 1400]) assert.strictEqual(cl(w, true, null).two, true, w + ' px with a peer: two columns');
  for (const w of [375, 899, 900, 1400]) assert.strictEqual(cl(w, false, null).two, false, w + ' px with no peer: one column');
});

test('T128-24 columnLayout: the shown column is the remembered one, local for junk or none', () => {
  const cl = fn('columnLayout');
  for (const w of [375, 899, 900, 1400]) {
    assert.strictEqual(cl(w, true, 'peer').shown, 'peer', w + ' px, remembered peer');
    assert.strictEqual(cl(w, true, 'local').shown, 'local', w + ' px, remembered local');
    for (const junk of ['PEER', 'x', '', '1', null, undefined]) assert.strictEqual(cl(w, true, junk).shown, 'local', w + ' px, remembered ' + junk);
    assert.strictEqual(cl(w, false, 'peer').shown, 'local', w + ' px, no peer: local whatever was remembered');
  }
});

test('T128-24 columnFromStorage and saveColumn keep the choice under srrvrr.column and swallow storage errors', () => {
  const from = fn('columnFromStorage'), save = fn('saveColumn');
  const s = memoryStorage(false);
  assert.strictEqual(from(s), null, 'nothing remembered yet');
  save(s, 'peer');
  assert.strictEqual(s.map.get('srrvrr.column'), 'peer');
  assert.strictEqual(from(s), 'peer');
  save(s, 'local');
  assert.strictEqual(from(s), 'local');
  const blocked = memoryStorage(true);
  assert.doesNotThrow(() => save(blocked, 'peer'));
  assert.strictEqual(from(blocked), null);
  assert.strictEqual(from(null), null);
  assert.doesNotThrow(() => save(null, 'peer'));
});
// #endregion

// #region T128-25 the peer's banners carry its name
test('T128-25 bannerFor with the peer\'s name: the title starts with it; the lines and icon are unchanged', () => {
  const bannerFor = fn('bannerFor');
  const e = { id: 7, type: 'service-offline', banner: true, data: { name: 'Plex' } };
  const local = plain(bannerFor(e)), peer = plain(bannerFor(e, 'alexandria'));
  assert.strictEqual(local.title, 'Plex went offline', 'the local banner is unchanged');
  assert.strictEqual(peer.title, 'alexandria: Plex went offline');
  assert.deepStrictEqual(peer.lines, local.lines);
  assert.strictEqual(peer.icon, local.icon);
  assert.strictEqual(plain(bannerFor({ type: 'maintenance-on' }, 'DEV-PC')).title, 'DEV-PC: Maintenance turned on');
});

test('T128-25 takeEvents with the peer\'s name gives banners that start with it; without it, as before', () => {
  const take = fn('takeEvents');
  const s = { ts: 2000, events: [{ id: 6, type: 'service-offline', banner: true, time: 1500, data: { name: 'Valheim' } }] };
  assert.strictEqual(plain(take(s, 5)).banners[0].title, 'Valheim went offline');
  assert.strictEqual(plain(take(s, 5, 'alexandria')).banners[0].title, 'alexandria: Valheim went offline');
  assert.strictEqual(plain(take(s, 5, 'alexandria')).banners[0].time, 1500);
});
// #endregion

// #region T128-26 the peer's Maintenance line
test('T128-26 peerMaintText: empty when off or missing; "Maintenance on until" a time in the page\'s zone when on', () => {
  const pm = fn('peerMaintText'), fmt = fn('fmtTime');
  const until = Date.UTC(2026, 11, 13, 15, 30);
  assert.strictEqual(pm({ on: false, untilMs: until }, 'UTC'), '');
  assert.strictEqual(pm({ on: true, untilMs: until }, 'UTC'), 'Maintenance on until 3:30 PM');
  assert.strictEqual(pm({ on: true, untilMs: until }, 'America/New_York'), 'Maintenance on until ' + fmt(until, 'America/New_York'));
  assert.strictEqual(pm({ on: true, untilMs: until }, 'America/New_York'), 'Maintenance on until 10:30 AM');
  assert.strictEqual(pm(undefined, 'UTC'), '', 'an older peer with no maintenance field');
  assert.strictEqual(pm(null, 'UTC'), '');
  assert.strictEqual(pm({ on: true }, 'UTC'), 'Maintenance on', 'on with no untilMs: no dangling "until", as maintenanceText');
  assert.strictEqual(pm({ on: true, untilMs: 'soon' }, 'UTC'), 'Maintenance on');
});
// #endregion

// #region T128-27 an unreadable peer
test('T128-27 peerDownText names the peer\'s address and this page\'s origin', () => {
  const t = fn('peerDownText');
  assert.strictEqual(t('https://dev.tail1234.ts.net', 'https://alexandria.tail1234.ts.net'),
    "Can't read https://dev.tail1234.ts.net. Check that SRRVRR is running there and that its PeerOrigins lists https://alexandria.tail1234.ts.net.");
  assert.strictEqual(t('http://localhost:8192', 'http://localhost:8191'),
    "Can't read http://localhost:8192. Check that SRRVRR is running there and that its PeerOrigins lists http://localhost:8191.");
});

test('T128-27 peerDrawText: a peer that answered but couldn\'t be drawn is named, without the "can\'t read" advice', () => {
  const t = fn('peerDrawText');
  assert.strictEqual(t('DEV'), "DEV answered but couldn't be drawn.");
  assert.strictEqual(t('http://localhost:8192'), "http://localhost:8192 answered but couldn't be drawn.");
  assert.ok(!t('DEV').includes("Can't read"));
});

test('T128-27 peerStale: the peer column is dimmed from the first failed read until the next good one', () => {
  const s = fn('peerStale');
  assert.strictEqual(s(0), false);
  assert.strictEqual(s(1), true);
  assert.strictEqual(s(7), true);
});

test('T128-27 pollDelayMs: the normal pace after a success, 5 s while failing', () => {
  const d = fn('pollDelayMs');
  assert.strictEqual(d(0), 500);
  assert.strictEqual(d(1), 5000);
  assert.strictEqual(d(9), 5000);
});
// #endregion

// #region T128-28 tile sizes in two columns
test('T128-28 shownTileSize: as saved in one column, wide in two', () => {
  const s = fn('shownTileSize');
  assert.strictEqual(s('half', true), 'wide');
  assert.strictEqual(s('wide', true), 'wide');
  assert.strictEqual(s('half', false), 'half');
  assert.strictEqual(s('wide', false), 'wide');
});
// #endregion

// #region T128-20 the render functions escape another machine's data
// The peer's /stats goes into this page's innerHTML, so text from it must be escaped; normal values look the same as before.
test('T128-20 renderDrives escapes a drive\'s letter, label, disk and health; a normal drive is drawn as before', () => {
  const rd = fn('renderDrives');
  const els = { drives: { innerHTML: '' }, driveCard: { hidden: true } }, q = n => els[n];
  const GB = 1024 ** 3;
  rd({ drives: [{ letter: 'C:<b>', label: 'x"><img src=y onerror=alert(1)>', disk: 'Disk "0" <a>', size: 100 * GB, free: 50 * GB, health: '<Healthy>', kind: 'SSD"', ceiling: 600e6 }],
    diskIO: { 'C:<b>': { r: 1, w: 2 } } }, q, {});
  const html = els.drives.innerHTML;
  assert.ok(!html.includes('<img'), 'no tag from the label: ' + html);
  assert.ok(!html.includes('<a>') && !html.includes('<Healthy>') && !html.includes('C:<b>'), 'letter, disk and health escaped');
  assert.ok(html.includes('x&quot;&gt;&lt;img src=y onerror=alert(1)&gt;'), 'the label shows as text');
  assert.ok(html.includes('Disk &quot;0&quot; &lt;a&gt;: &lt;Healthy&gt;'), 'the disk and health in the title, escaped');
  assert.ok(html.includes('SSD&quot;'), 'the drive kind in the speed hover, escaped');
  rd({ drives: [{ letter: 'D:', label: 'Data', disk: 'Disk 1', size: 100 * GB, free: 50 * GB, health: 'Healthy' }] }, q, {});
  assert.ok(els.drives.innerHTML.includes('<b>D:</b><span>Data</span>'), 'a normal drive is unchanged');
  assert.ok(els.drives.innerHTML.includes('title="Disk 1: Healthy">Healthy</div>'));
});

test('T128-20 renderProcs escapes a process name and keeps only [a-z0-9-] of its icon; a normal row is drawn as before', () => {
  const rp = fn('renderProcs');
  const els = { procs: { innerHTML: '' }, procCard: { hidden: true }, procNote: { hidden: true, textContent: '' } }, q = n => els[n];
  const row = (name, icon, online) => ({ name, icon, online, cpu: 1, mem: 2, gpu: 3, tx: 4, rx: 5 });
  rp({ services: [row('<script>x</script>', 'plex" onclick="y', true), row('A<i>', 'v"x', false)], hasGpu: true }, q);
  const html = els.procs.innerHTML;
  assert.ok(!html.includes('<script>') && !html.includes('A<i>'), 'names escaped: ' + html);
  assert.ok(html.includes('&lt;script&gt;x&lt;/script&gt;') && html.includes('A&lt;i&gt;'));
  assert.ok(html.includes('class="plogo plogo-plexonclicky"'), 'the icon keeps only [a-z0-9-]: ' + html);
  assert.ok(!html.includes('onclick="'), 'no attribute from the icon');
  rp({ services: [row('Plex', 'plex', true)], hasGpu: true }, q);
  assert.ok(els.procs.innerHTML.startsWith('<tr><td><i class="plogo plogo-plex"></i>Plex</td>'), 'a normal row is unchanged');
});

test('T128-20 renderProcs puts no markup from a hostile /stats in any number it shows; normal values give the same HTML as before', () => {
  const rp = fn('renderProcs');
  const els = { procs: { innerHTML: '' }, procCard: { hidden: true }, procNote: { hidden: true, textContent: '' } }, q = n => els[n];
  const bad = '<img src=x onerror=alert(1)>';
  const row = (name, icon) => ({ name, icon, online: true, cpu: bad, mem: bad, gpu: bad, tx: bad, rx: bad, coresUsed: bad });
  const hostile = (valheim, plex) => ({ hasGpu: true, services: [row('Valheim', 'valheim'), row('Plex', 'plex')], activity: { Valheim: valheim, Plex: plex } });
  for (const s of [
    hostile({ players: bad, replyMs: bad, names: [{ name: 'Ann', minutes: bad }] }, { streams: bad, transcoding: bad, items: [{ user: 'Bo', title: 'Film' }] }),
    hostile({ players: 1, replyMs: bad, names: bad }, { streams: 1, transcoding: bad, items: bad }),
    hostile({ error: 'timeout', alert: true }, { error: 'no token' }),
  ]) {
    assert.doesNotThrow(() => rp(s, q));
    const html = els.procs.innerHTML;
    assert.ok(!html.includes('<img') && !html.includes('onerror'), 'nothing from the numbers: ' + html);
  }
  // The same rows with normal values, as v1.1.0 drew them.
  rp({ hasGpu: true, services: [
    { name: 'Valheim', icon: 'valheim', online: true, cpu: 12.3, mem: 4.5, gpu: 0, tx: 1000, rx: 2000, coresUsed: 1.5 },
    { name: 'Plex', icon: 'plex', online: true, cpu: 3, mem: 1, gpu: 2, tx: null, rx: 0 }],
  activity: { Valheim: { players: 2, replyMs: 40, names: [{ name: 'Ann', minutes: 5 }] },
    Plex: { streams: 2, transcoding: 1, items: [{ user: 'Bo', title: 'Film', device: 'TV', app: 'Plex Web', playback: 'transcode' }] } } }, q);
  assert.strictEqual(els.procs.innerHTML,
    '<tr><td><i class="plogo plogo-valheim"></i>Valheim</td><td>12%</td><td>4.5%</td><td>0.0%</td><td class="up">8 Kbps</td><td class="down">16 Kbps</td></tr>' +
    '<tr class="detail"><td colspan="6" title="Ann (5 minutes)">2 players &middot; responding in 40 ms &middot; using 1.5 cores</td></tr>' +
    '<tr><td><i class="plogo plogo-plex"></i>Plex</td><td>3.0%</td><td>1.0%</td><td>2.0%</td><td class="up">n/a</td><td class="down">0 bps</td></tr>' +
    '<tr class="detail"><td colspan="6" title="Bo: Film on TV (Plex Web) (transcode)">2 streams &middot; 1 transcoding</td></tr>');
  rp({ hasGpu: false, services: [{ name: 'Valheim', icon: 'valheim', online: true, cpu: 1, mem: 1, gpu: 0, tx: 0, rx: 0, coresUsed: 2 }],
    activity: { Valheim: { players: 0, replyMs: 300 } } }, q);
  assert.ok(els.procs.innerHTML.endsWith('<tr class="detail"><td colspan="6" title="">No players &middot; <span class="warn">responding in 300 ms</span> &middot; using 2.0 cores</td></tr>'), els.procs.innerHTML);
  rp({ hasGpu: false, services: [{ name: 'Valheim', online: true, cpu: 1, mem: 1, gpu: 0, tx: 0, rx: 0, coresUsed: 2 }],
    activity: { Valheim: { error: 'timeout', alert: true } } }, q);
  assert.ok(els.procs.innerHTML.endsWith('<tr class="detail"><td colspan="6" title=""><span class="warn">Player count unavailable (timeout) &middot; using 2.0 cores</span></td></tr>'), els.procs.innerHTML);
});
// #endregion
