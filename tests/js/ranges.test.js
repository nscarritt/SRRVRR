// T101-01, T101-02, T101-05 and T101-06: the page's range functions in web/app.js (Live, 15m, 1h, 6h and 24h),
// run under Node. Loaded as history.test.js does: app.js runs its page code on load in a sandbox of harmless
// stand-ins, and the functions under test come from its module.exports.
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

// Objects and arrays made inside the sandbox have its own prototypes, which deepStrictEqual rejects, so results are
// copied into this realm first. Not through JSON: that would turn NaN into null and hide a NaN where null belongs.
const plainObject = o => Object.assign({}, o);
const plainSeries = s => {
  const out = {};
  for (const k of Object.keys(s)) out[k] = Array.from(s[k]);
  return out;
};

function memoryStorage(initial) {
  const m = new Map(Object.entries(initial || {}));
  return { getItem: k => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), map: m };
}

// #region T101-01 rangeFromStorage and saveRange
test('T101-01 rangeFromStorage: nothing, 60, 900, 1h, 6h, 24h, abc and storage that throws', () => {
  const r = fn('rangeFromStorage');
  const stored = v => memoryStorage({ 'srrvrr.range': v });
  assert.strictEqual(r(memoryStorage()), 'live', 'nothing stored');
  assert.strictEqual(r(stored('60')), 'live', "today's '60' carries over as live");
  assert.strictEqual(r(stored('900')), '15m', "today's '900' carries over as 15m");
  assert.strictEqual(r(stored('1h')), '1h');
  assert.strictEqual(r(stored('6h')), '6h');
  assert.strictEqual(r(stored('24h')), '24h');
  assert.strictEqual(r(stored('abc')), 'live', 'anything else');
  assert.strictEqual(r({ getItem: () => { throw new Error('blocked'); } }), 'live', 'storage that throws');
  assert.strictEqual(r(null), 'live', 'no storage at all (site data blocked)');
});

test("T101-01 saveRange(s, '6h') writes '6h', and every range saved reads back as itself", () => {
  const r = fn('rangeFromStorage'), save = fn('saveRange');
  const s = memoryStorage();
  save(s, '6h');
  assert.strictEqual(s.map.get('srrvrr.range'), '6h');
  for (const v of ['live', '15m', '1h', '6h', '24h']) {
    const t = memoryStorage();
    save(t, v);
    assert.strictEqual(t.map.get('srrvrr.range'), v, 'saveRange writes the new value');
    assert.strictEqual(r(t), v, v + ' is remembered');
  }
  assert.doesNotThrow(() => save({ setItem: () => { throw new Error('blocked'); } }, '6h'));
  assert.doesNotThrow(() => save(null, '6h'));
});
// #endregion

// #region T101-02 historyUrl
test('T101-02 historyUrl: live and 15m use /history; 1h, 6h, 24h ask for the range; a zoom asks for from and to', () => {
  const u = fn('historyUrl');
  assert.strictEqual(u('live'), '/history');
  assert.strictEqual(u('15m'), '/history');
  assert.strictEqual(u('1h'), '/history?range=1h');
  assert.strictEqual(u('6h'), '/history?range=6h');
  assert.strictEqual(u('24h'), '/history?range=24h');
  assert.strictEqual(u('24h', { from: 1000, to: 2000 }), '/history?from=1000&to=2000');
});
// #endregion

// #region T101-05 liveValues (lead ruling 34) and mergeLive
const GiB = 1073741824;
const LINE_NAMES = ['cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx', 'plexStreams', 'plexTranscodes', 'valheimPlayers',
  'vram', 'vramShared', 'gpuPower'];

// A Server /stats reading (no gpuShared, no gpuPower), with Plex and Valheim answering.
function serverReading(ts, over) {
  return Object.assign({
    ts, ready: true, cpu: 12.5, memUsed: 3337, memTotal: 10000, gpu: 40, gpuTemp: 65, rx: 1500.5, tx: 200,
    gpuMem: 2.345678 * GiB, hasGpu: true,
    activity: { Plex: { streams: 3, transcoding: 1, items: [] }, Valheim: { players: 4, maxPlayers: 10, names: [] } },
  }, over || {});
}
// A Workstation /stats reading: gpuShared and gpuPower, and no activity.
function workstationReading(ts, over) {
  return Object.assign({
    ts, ready: true, cpu: 22, memUsed: 16000, memTotal: 64000, gpu: 91, gpuTemp: 71, rx: 2000, tx: 300,
    gpuMem: 2.345678 * GiB, gpuShared: 0.5 * GiB, gpuPower: 180.25, gpuPowerLimit: 450,
  }, over || {});
}

test('T101-05 liveValues: a Server reading with activity gives all 12 lines, mem rounded to 1 decimal, no video memory', () => {
  const v = plainObject(fn('liveValues')(serverReading(1000000)));
  assert.deepStrictEqual(v, {
    cpu: 12.5, mem: 33.4, gpu: 40, gpuTemp: 65, rx: 1500.5, tx: 200, plexStreams: 3, plexTranscodes: 1,
    valheimPlayers: 4, vram: null, vramShared: null, gpuPower: null,
  });
  assert.deepStrictEqual(Object.keys(v).sort(), LINE_NAMES.slice().sort(), 'exactly the 12 lines');
});

test('T101-05 liveValues: a Plex error entry and no Valheim are null (a gap, never 0); a real 0 stays 0', () => {
  const s = serverReading(1000000, {
    cpu: 0, gpu: 0, rx: 0, tx: 0,
    activity: { Plex: { error: 'no Plex token found yet (checking every minute)' } },
  });
  assert.deepStrictEqual(plainObject(fn('liveValues')(s)), {
    cpu: 0, mem: 33.4, gpu: 0, gpuTemp: 65, rx: 0, tx: 0, plexStreams: null, plexTranscodes: null,
    valheimPlayers: null, vram: null, vramShared: null, gpuPower: null,
  });
  const zero = serverReading(1000000, { activity: { Plex: { streams: 0, transcoding: 0, items: [] },
    Valheim: { players: 0, maxPlayers: 10, names: [] } } });
  const z = plainObject(fn('liveValues')(zero));
  assert.strictEqual(z.plexStreams, 0);
  assert.strictEqual(z.plexTranscodes, 0);
  assert.strictEqual(z.valheimPlayers, 0);
});

test('T101-05 liveValues: a Workstation reading gives video memory in GiB (2 decimals) and gpuPower; no counts', () => {
  assert.deepStrictEqual(plainObject(fn('liveValues')(workstationReading(1000000))), {
    cpu: 22, mem: 25, gpu: 91, gpuTemp: 71, rx: 2000, tx: 300, plexStreams: null, plexTranscodes: null,
    valheimPlayers: null, vram: 2.35, vramShared: 0.5, gpuPower: 180.25,
  });
  const z = plainObject(fn('liveValues')(workstationReading(1000000, { gpuShared: 0, gpuPower: 0 })));
  assert.strictEqual(z.vramShared, 0, 'no shared memory in use is a real 0');
  assert.strictEqual(z.gpuPower, 0);
  assert.strictEqual(z.vram, 2.35);
});

test('T101-05 liveValues: missing, null, NaN and non-numeric values are null, not NaN or 0', () => {
  const s = { ts: 1000000, ready: true, cpu: '12', memUsed: 3337, tx: NaN, gpuTemp: null, rx: undefined };
  assert.deepStrictEqual(plainObject(fn('liveValues')(s)), {
    cpu: null, mem: null, gpu: null, gpuTemp: null, rx: null, tx: null, plexStreams: null, plexTranscodes: null,
    valheimPlayers: null, vram: null, vramShared: null, gpuPower: null,
  });
});

// A 1h-style view of three 10 s buckets: [970000, 980000), [980000, 990000), [990000, 1000000), the newest last.
const view3 = () => ({ fromMs: 970000, toMs: 1000000, bucketMs: 10000 });
const serverSeries = () => ({
  cpu: [10, 20, 30], mem: [40, 41, 42], gpu: [1, 2, 3], gpuTemp: [60, 61, 62], rx: [100, 200, 300], tx: [10, 20, 30],
  plexStreams: [0, 1, null], plexTranscodes: [0, 0, null], valheimPlayers: [2, 3, 1],
});

test('T101-05 mergeLive: a higher live reading inside the newest bucket raises it; a lower one leaves it', () => {
  const merge = fn('mergeLive');
  const higher = serverReading(995000, {
    cpu: 50, memUsed: 3337, gpu: 5, gpuTemp: 70, rx: 150, tx: 40,
    activity: { Plex: { streams: 2, transcoding: 1, items: [] }, Valheim: { players: 0, maxPlayers: 10, names: [] } },
  });
  const a = merge(view3(), serverSeries(), higher);
  assert.deepStrictEqual(plainObject(a.view), view3(), 'the view stays');
  const afterHigher = {
    cpu: [10, 20, 50], mem: [40, 41, 42], gpu: [1, 2, 5], gpuTemp: [60, 61, 70], rx: [100, 200, 300], tx: [10, 20, 40],
    plexStreams: [0, 1, 2], plexTranscodes: [0, 0, 1], valheimPlayers: [2, 3, 1],
  };
  assert.deepStrictEqual(plainSeries(a.series), afterHigher, 'each line: the max of the bucket and the live value');

  const lower = serverReading(996000, {
    cpu: 45, memUsed: 3000, gpu: 4, gpuTemp: 65, rx: 100, tx: 35,
    activity: { Plex: { streams: 1, transcoding: 0, items: [] }, Valheim: { players: 0, maxPlayers: 10, names: [] } },
  });
  const b = merge(a.view, a.series, lower);
  assert.deepStrictEqual(plainObject(b.view), view3());
  assert.deepStrictEqual(plainSeries(b.series), afterHigher, 'the bucket keeps its peak');
});

test('T101-05 mergeLive: a reading at view.toMs appends a bucket and drops the oldest; the view moves by bucketMs', () => {
  const merge = fn('mergeLive');
  const s = serverReading(1000000, {
    cpu: 7, memUsed: 2500, gpu: 0, gpuTemp: 50, rx: 0, tx: 1,
    activity: { Plex: { streams: 0, transcoding: 0, items: [] }, Valheim: { players: 2, maxPlayers: 10, names: [] } },
  });
  const r = merge(view3(), serverSeries(), s);
  assert.deepStrictEqual(plainObject(r.view), { fromMs: 980000, toMs: 1010000, bucketMs: 10000 });
  assert.deepStrictEqual(plainSeries(r.series), {
    cpu: [20, 30, 7], mem: [41, 42, 25], gpu: [2, 3, 0], gpuTemp: [61, 62, 50], rx: [200, 300, 0], tx: [20, 30, 1],
    plexStreams: [1, null, 0], plexTranscodes: [0, null, 0], valheimPlayers: [3, 1, 2],
  }, 'the same number of points, the live values in the new bucket (a real 0 stays 0)');

  const later = merge(view3(), serverSeries(), serverReading(1004000, { cpu: 8 }));
  assert.deepStrictEqual(plainObject(later.view), { fromMs: 980000, toMs: 1010000, bucketMs: 10000 },
    'any reading at or after toMs (inside the next bucket) starts the next bucket');
  assert.deepStrictEqual(Array.from(later.series.cpu), [20, 30, 8]);
});

test('T101-05 mergeLive: a null gpuTemp never lowers the bucket, and a new bucket with no reading is a gap', () => {
  const merge = fn('mergeLive');
  const inside = merge(view3(), serverSeries(), serverReading(995000, { gpuTemp: null, cpu: 5 }));
  assert.deepStrictEqual(Array.from(inside.series.gpuTemp), [60, 61, 62], 'null does not lower the bucket');
  const missing = Object.assign(serverReading(995000), { cpu: 5 });
  delete missing.gpuTemp;
  assert.deepStrictEqual(Array.from(merge(view3(), serverSeries(), missing).series.gpuTemp), [60, 61, 62],
    'a missing gpuTemp is the same as null');

  const gaps = () => Object.assign(serverSeries(), { gpuTemp: [60, null, null], plexStreams: [0, 1, null] });
  const g = merge(view3(), gaps(), serverReading(995000, { gpuTemp: null }));
  assert.deepStrictEqual(Array.from(g.series.gpuTemp), [60, null, null], 'a gap and no reading stays a gap, not 0');
  assert.deepStrictEqual(Array.from(g.series.plexStreams), [0, 1, 3], 'a gap and a reading becomes the reading');

  const appended = merge(view3(), serverSeries(), serverReading(1000000, { gpuTemp: null,
    activity: { Plex: { error: 'Plex did not answer' } } }));
  assert.deepStrictEqual(Array.from(appended.series.gpuTemp), [61, 62, null], 'the new bucket is a gap, not 0');
  assert.deepStrictEqual(Array.from(appended.series.plexStreams), [1, null, null]);
});

test('T101-05 mergeLive: on a Workstation the video memory and power lines take the same values as liveValues', () => {
  const merge = fn('mergeLive');
  const series = { cpu: [1, 2, 3], mem: [10, 20, 30], gpu: [4, 5, 6], rx: [7, 8, 9], tx: [1, 1, 1],
    vram: [1, 2, 3], vramShared: [0, 0, 0.25], gpuPower: [100, 200, 150] };
  const r = merge(view3(), series, workstationReading(1000000));
  assert.deepStrictEqual(plainSeries(r.series), {
    cpu: [2, 3, 22], mem: [20, 30, 25], gpu: [5, 6, 91], rx: [8, 9, 2000], tx: [1, 1, 300],
    vram: [2, 3, 2.35], vramShared: [0, 0.25, 0.5], gpuPower: [200, 150, 180.25],
  }, 'only the lines in the series, with the live values from liveValues');
});

test('T101-05 mergeLive: a reading k >= 2 buckets past view.toMs appends k buckets (the skipped ones null) and drops k', () => {
  const merge = fn('mergeLive');
  const r = merge(view3(), serverSeries(), serverReading(1020000, { cpu: 9, memUsed: 2500, gpuTemp: 55 }));
  assert.deepStrictEqual(plainObject(r.view), { fromMs: 1000000, toMs: 1030000, bucketMs: 10000 });
  assert.deepStrictEqual(Array.from(r.series.cpu), [null, null, 9], 'two skipped buckets are null, the newest holds the reading');
  assert.deepStrictEqual(Array.from(r.series.gpuTemp), [null, null, 55]);
  assert.strictEqual(r.series.cpu.length, 3, 'the length stays');
  const far = merge(view3(), serverSeries(), serverReading(5000000, { cpu: 9 }));
  assert.deepStrictEqual(Array.from(far.series.cpu), [null, null, 9], 'never more than the length');
  assert.strictEqual(far.series.mem.length, 3);
  assert.deepStrictEqual(plainObject(far.view), { fromMs: 4980000, toMs: 5010000, bucketMs: 10000 }, 'the view moves by the true gap, so toMs does not lag the reading');
});


test('T101-05 liveValues: Infinity, NaN and strings are null', () => {
  const v = plainObject(fn('liveValues')({ ts: 1, cpu: Infinity, gpu: -Infinity, rx: NaN, tx: '5', gpuTemp: '70', memUsed: Infinity, memTotal: 100 }));
  for (const n of ['cpu', 'gpu', 'rx', 'tx', 'gpuTemp', 'mem']) assert.strictEqual(v[n], null, n);
});
// #endregion

// #region T101-06 needsRangeRefetch
test('T101-06 needsRangeRefetch: before toMs; after toMs but 5 s since the last fetch; after both', () => {
  const need = fn('needsRangeRefetch');
  const view = { fromMs: 970000, toMs: 1000000, bucketMs: 10000 };
  assert.strictEqual(need(980000, 999999, view), false, 'before toMs, however long since the fetch');
  assert.strictEqual(need(996000, 1001000, view), false, 'after toMs, but only 5 s since the last fetch');
  assert.strictEqual(need(990000, 1001000, view), true, 'after toMs and 11 s since the last fetch');
  assert.strictEqual(need(990000, 1000000, view), true, 'at toMs and exactly 10 s: both are >=');
  assert.strictEqual(need(990001, 1000000, view), false, '9,999 ms since the last fetch');
});

test('T101-06 rangeFetchDue: false for live and 15m, and while a fetch is in flight', () => {
  const due = fn('rangeFetchDue');
  const base = { range: '1h', hasData: false, inFlight: false, lastFetchMs: null, loading: false, view: null };
  assert.strictEqual(due(Object.assign({}, base, { range: 'live' }), 5e6), false);
  assert.strictEqual(due(Object.assign({}, base, { range: '15m' }), 5e6), false);
  assert.strictEqual(due(Object.assign({}, base, { inFlight: true }), 5e6), false);
});

test('T101-06 rangeFetchDue: with no data, true when never asked (page load) and after 5 s since a failed attempt', () => {
  const due = fn('rangeFetchDue');
  const base = { range: '24h', hasData: false, inFlight: false, lastFetchMs: null, loading: false, view: null };
  assert.strictEqual(due(base, 1000), true, 'never asked');
  assert.strictEqual(due(Object.assign({}, base, { lastFetchMs: 1000 }), 5999), false, '4,999 ms since the attempt');
  assert.strictEqual(due(Object.assign({}, base, { lastFetchMs: 1000 }), 6000), true, '5,000 ms since the attempt');
});

test('T101-06 rangeFetchDue: while loading, true from 3 s since the last fetch; otherwise needsRangeRefetch decides', () => {
  const due = fn('rangeFetchDue');
  const view = { fromMs: 970000, toMs: 1000000, bucketMs: 10000 };
  const st = { range: '6h', hasData: true, inFlight: false, lastFetchMs: 990000, loading: true, view };
  assert.strictEqual(due(st, 992999), false, 'loading, 2,999 ms');
  assert.strictEqual(due(st, 993000), true, 'loading, 3,000 ms, before toMs');
  const idle = Object.assign({}, st, { loading: false });
  assert.strictEqual(due(idle, 999999), false, 'before toMs');
  assert.strictEqual(due(Object.assign({}, idle, { lastFetchMs: 996000 }), 1001000), false, 'after toMs, 5 s since the fetch');
  assert.strictEqual(due(idle, 1001000), true, 'after toMs and 11 s');
  assert.strictEqual(due(Object.assign({}, idle, { inFlight: true }), 1001000), false, 'in flight');
});
// #endregion

// #region T101-03 zoomWindow (lead ruling 37: under 5 px is null; under 60,000 ms is widened around its middle)
const DAY_END = Date.UTC(2026, 10, 29, 0, 0, 0);
// x 0 is the first point and x = width the newest point, which starts at toMs - bucketMs (as the graphs draw them), so
// the views run to one bucket past the newest point's start: 96,000 ms per px (24 h) and 4,000 ms per px (1 h) at 900 px.
const view24 = () => ({ fromMs: DAY_END - 86400000, toMs: DAY_END + 100000, bucketMs: 100000 });
const view1h = () => ({ fromMs: DAY_END - 3600000, toMs: DAY_END + 10000, bucketMs: 10000 });

test('T101-03 zoomWindow: a drag from 100 to 400 px and from 400 to 100 px give the same {from, to}, whole ms', () => {
  const zoom = fn('zoomWindow');
  const v = view24();
  const expected = { from: v.fromMs + 100 * 96000, to: v.fromMs + 400 * 96000 };
  const right = zoom(v, 100, 400, 900), left = zoom(v, 400, 100, 900);
  assert.deepStrictEqual(plainObject(right), expected, 'x maps linearly from fromMs (x 0) to the newest point, toMs - bucketMs (x width)');
  assert.deepStrictEqual(plainObject(left), expected, 'in order, whichever way the drag went');
  const odd = plainObject(zoom(v, 100.0001, 400.0003, 900));
  assert.ok(Number.isInteger(odd.from) && Number.isInteger(odd.to), 'whole ms for any x: ' + JSON.stringify(odd));
  assert.ok(Math.abs(odd.from - (v.fromMs + 100.0001 * 96000)) <= 1 && Math.abs(odd.to - (v.fromMs + 400.0003 * 96000)) <= 1);
});

test('T101-03 zoomWindow: 3 px and 0.5 px drags are null (under 5 px); 5 px is a window; a drag past the edges is clamped', () => {
  const zoom = fn('zoomWindow');
  const v = view24();
  assert.strictEqual(zoom(v, 100, 103, 900), null, '3 px');
  assert.strictEqual(zoom(v, 103, 100, 900), null, '3 px, leftwards');
  assert.strictEqual(zoom(v, 899.5, 900, 900), null, '0.5 px at the end of the view');
  assert.strictEqual(zoom(v, 100, 104.9, 900), null, '4.9 px');
  assert.deepStrictEqual(plainObject(zoom(v, 100, 105, 900)), { from: v.fromMs + 9600000, to: v.fromMs + 10080000 },
    '5 px is not under 5 px');
  assert.deepStrictEqual(plainObject(zoom(v, -50, 200, 900)), { from: v.fromMs, to: v.fromMs + 200 * 96000 },
    'clamped to the view at the start');
  assert.deepStrictEqual(plainObject(zoom(v, 950, 700, 900)), { from: v.fromMs + 700 * 96000, to: v.fromMs + 900 * 96000 },
    'clamped to the newest point at the end');
});

test('T101-03 zoomWindow: on a 1 h view a 10 px drag from 890 to 900 px is widened to 60,000 ms inside the view', () => {
  const zoom = fn('zoomWindow');
  const v = view1h();
  assert.deepStrictEqual(plainObject(zoom(v, 890, 900, 900)), { from: v.toMs - 60000, to: v.toMs },
    '40,000 ms at the end: widened to 60,000 ms and kept inside the view');
  assert.deepStrictEqual(plainObject(zoom(v, 900, 890, 900)), { from: v.toMs - 60000, to: v.toMs }, 'leftwards');
  // 895 to 900 px is 3,580,000 to 3,600,000 ms after fromMs; widened around its middle it would end at fromMs + 3,620,000,
  // past toMs (fromMs + 3,610,000), so it is moved back to end at toMs.  
  assert.deepStrictEqual(plainObject(zoom(v, 895, 900, 900)), { from: v.toMs - 60000, to: v.toMs }, 'the widened end past the view is clamped');
  assert.deepStrictEqual(plainObject(zoom(v, 0, 10, 900)), { from: v.fromMs, to: v.fromMs + 60000 },
    'at the start of the view');
  assert.deepStrictEqual(plainObject(zoom(v, 445, 455, 900)), { from: v.fromMs + 1770000, to: v.fromMs + 1830000 },
    'in the middle: widened around its middle (1,800,000 ms)');
});
// #endregion

// #region T101-04 pointAt and readoutText
test('T101-04 pointAt: x 0, the middle and width give 0, the middle index and count - 1; x outside is clamped', () => {
  const at = fn('pointAt');
  const v = view24();
  assert.strictEqual(at(v, 3, 0, 900), 0);
  assert.strictEqual(at(v, 3, 450, 900), 1);
  assert.strictEqual(at(v, 3, 900, 900), 2);
  assert.strictEqual(at(v, 900, 0, 900), 0);
  assert.strictEqual(at(v, 900, 450, 900), 450);
  assert.strictEqual(at(v, 900, 300, 900), 300, 'the nearest point as drawn, at i * width / (count - 1)');
  assert.strictEqual(at(v, 5, 224, 900), 1, 'x 224 is nearer point 1 (x 225) than point 0');
  assert.strictEqual(at(v, 900, 900, 900), 899, 'count - 1 at width');
  assert.strictEqual(at(v, 900, -10, 900), 0, 'left of the graph');
  assert.strictEqual(at(v, 900, 1000, 900), 899, 'right of the graph');
});

const DOT = ' ' + String.fromCharCode(183) + ' ';
const AT_214 = Date.UTC(2026, 10, 29, 2, 14, 0); // 2:14 AM in UTC
// Point 1 holds the context's Server example; point 2 has counts of 1 and 2 (singular and plural).
const serverLines = () => ({
  cpu: [10, 93, 50], mem: [40, 41, 42], gpu: [1, 12, 3], gpuTemp: [60, 71, 62], rx: [100, 1500000, 300],
  tx: [10, 375000, 30], plexStreams: [0, 3, 1], plexTranscodes: [0, 1, 2], valheimPlayers: [2, 4, 1],
});
const net = (rx, tx) => '\u2193 ' + app.bits(rx) + ' \u2191 ' + app.bits(tx);

test('T101-04 readoutText: a Server point with all lines is the exact text, in line order', () => {
  const read = fn('readoutText');
  assert.strictEqual(app.bits(1500000), '12.0 Mbps', 'the network part uses the page\'s bits()');
  const expected = ['2:14 AM', 'CPU 93%', 'Memory 41%', 'GPU 12%', '71 \u00b0C', net(1500000, 375000),
    'Plex 3 streams, 1 transcode', 'Valheim 4 players'].join(DOT);
  assert.strictEqual(read(serverLines(), 1, AT_214, 'UTC'), expected);
});

test('T101-04 readoutText: counts are singular at 1 ("1 stream", "1 transcode", "1 player")', () => {
  const read = fn('readoutText');
  const text = read(serverLines(), 2, AT_214, 'UTC');
  assert.ok(text.endsWith(DOT + 'Plex 1 stream, 2 transcodes' + DOT + 'Valheim 1 player'), text);
  const ones = Object.assign(serverLines(), { plexTranscodes: [0, 1, 1] });
  assert.ok(read(ones, 2, AT_214, 'UTC').endsWith(DOT + 'Plex 1 stream, 1 transcode' + DOT + 'Valheim 1 player'));
});

test('T101-04 readoutText: a null CPU is "CPU n/a"; a line not present is left out', () => {
  const read = fn('readoutText');
  const lines = Object.assign(serverLines(), { cpu: [10, null, 50] });
  assert.strictEqual(read(lines, 1, AT_214, 'UTC'), ['2:14 AM', 'CPU n/a', 'Memory 41%', 'GPU 12%', '71 \u00b0C',
    net(1500000, 375000), 'Plex 3 streams, 1 transcode', 'Valheim 4 players'].join(DOT));
  const noMem = Object.assign(serverLines(), { mem: [40, null, 42] });
  assert.ok(read(noMem, 1, AT_214, 'UTC').includes(DOT + 'Memory n/a' + DOT), 'any recorded line shows n/a (ruling 38)');
  const noGpu = serverLines();
  delete noGpu.gpu;
  delete noGpu.gpuTemp;
  assert.strictEqual(read(noGpu, 1, AT_214, 'UTC'), ['2:14 AM', 'CPU 93%', 'Memory 41%', net(1500000, 375000),
    'Plex 3 streams, 1 transcode', 'Valheim 4 players'].join(DOT), 'no GPU lines: no GPU parts');
});

test('T101-04 readoutText: a Workstation point has the video memory GB and W parts, and no counts', () => {
  const read = fn('readoutText');
  const lines = {
    cpu: [22, 93], mem: [25, 41], gpu: [91, 12], gpuTemp: [70, 71], rx: [2000, 1500000], tx: [300, 375000],
    vram: [2.35, 17.8], vramShared: [0.5, 1.2], gpuPower: [180, 312],
  };
  const text = read(lines, 1, AT_214, 'UTC');
  assert.strictEqual(text, ['2:14 AM', 'CPU 93%', 'Memory 41%', 'GPU 12%', '71 \u00b0C', net(1500000, 375000),
    'Video memory 17.8 GB + 1.2 GB shared', '312 W'].join(DOT));
  assert.ok(!/Plex|Valheim|stream|transcode|player/.test(text), 'no counts on a Workstation');
});
test('T101-04 readoutText: a missing Plex transcode count, shared video memory or temperature is n/a in place', () => {
  const read = fn('readoutText');
  const noT = Object.assign(serverLines(), { plexTranscodes: [0, null, 2] });
  assert.ok(read(noT, 1, AT_214, 'UTC').includes(DOT + 'Plex 3 streams, transcodes n/a' + DOT), 'transcodes n/a');
  const noTemp = Object.assign(serverLines(), { gpuTemp: [60, null, 62] });
  assert.ok(read(noTemp, 1, AT_214, 'UTC').includes(DOT + 'Temp n/a' + DOT), 'Temp n/a');
  const ws = { vram: [1, 17.8], vramShared: [0.5, null] };
  assert.strictEqual(read(ws, 1, AT_214, 'UTC'), ['2:14 AM', 'Video memory 17.8 GB + shared n/a'].join(DOT));
});

test('T101-04 readoutText: a view over more than one calendar day puts the weekday with the time', () => {
  const read = fn('readoutText');
  const lines = { cpu: [10, 93] };
  const multi = { fromMs: AT_214 - 86400000, toMs: AT_214 }, same = { fromMs: AT_214 - 3600000, toMs: AT_214 };
  assert.strictEqual(read(lines, 1, AT_214, 'UTC', multi), ['Sun 2:14 AM', 'CPU 93%'].join(DOT), '2026-11-29 is a Sunday');
  assert.strictEqual(read(lines, 1, AT_214, 'UTC', same), ['2:14 AM', 'CPU 93%'].join(DOT), 'one day: the time alone');
  assert.strictEqual(read(lines, 1, AT_214, 'UTC'), ['2:14 AM', 'CPU 93%'].join(DOT), 'no view: the time alone');
});
test('T101-04 readoutText: a 1 h view that ends at midnight is one day (toMs is exclusive), so no weekday', () => {
  const read = fn('readoutText');
  const midnight = Date.UTC(2026, 10, 30, 0, 0, 0);
  const view = { fromMs: midnight - 3600000, toMs: midnight };
  assert.strictEqual(read({ cpu: [10, 93] }, 1, midnight - 60000, 'UTC', view), ['11:59 PM', 'CPU 93%'].join(DOT));
});
// #endregion

// #region T101-06 rangeTick: merge, then decide from what the page keeps (the server's own end, not the merged view)
function longState(rangeName, bucketMs, count, serverToMs, lastFetchMs) {
  const series = { cpu: new Array(count).fill(1) };
  return { range: rangeName, zoom: null, inFlight: false, lastFetchMs,
    data: { view: { fromMs: serverToMs - count * bucketMs, toMs: serverToMs, bucketMs }, serverToMs, series, count, loading: false } };
}
// Plays the page: a tick merges and may ask for a fetch; an asked fetch is answered at once with the next bucket's end.
function playTicks(st, fromTs, toTs, stepMs, bucketMs) {
  const tick = fn('rangeTick');
  let fetches = 0;
  for (let ts = fromTs; ts <= toTs; ts += stepMs) {
    const rt = tick(st, { ts, cpu: 5 }, true);
    st = Object.assign({}, st, { data: rt.data, lastFetchMs: rt.lastFetchMs });
    if (rt.fetch) {
      fetches++;
      const end = (Math.floor(ts / bucketMs) + 1) * bucketMs;
      st.data = Object.assign({}, st.data, { serverToMs: end, view: { fromMs: end - st.data.count * bucketMs, toMs: end, bucketMs } });
      st.lastFetchMs = ts;
    }
  }
  return fetches;
}

test('T101-06 rangeTick: a 24 h view with a minute of 1 s ticks across a bucket close asks for exactly one refetch', () => {
  const T = Date.UTC(2026, 10, 29, 3, 0, 0);          // the server's end: the current 100 s bucket closes here
  const st = longState('24h', 100000, 864, T, T - 50000);
  assert.strictEqual(playTicks(st, T - 30000, T + 30000, 1000, 100000), 1);
});

test('T101-06 rangeTick: a 1 h view whose first reading comes ten minutes late asks for a refetch on that tick', () => {
  const tick = fn('rangeTick');
  const T = Date.UTC(2026, 10, 29, 3, 0, 0);
  const st = longState('1h', 10000, 360, T, T - 5000);
  const rt = tick(st, { ts: T + 600000, cpu: 5 }, true);
  assert.strictEqual(rt.fetch, true);
  assert.strictEqual(tick(st, { ts: T - 1000, cpu: 5 }, true).fetch, false, 'before the end: no');
  assert.strictEqual(tick(Object.assign({}, st, { zoom: { from: 1, to: 2 } }), { ts: T + 600000, cpu: 5 }, true).fetch, false, 'zoomed: no');
  assert.strictEqual(tick(Object.assign({}, st, { data: Object.assign({}, st.data, { stale: true }) }), { ts: T - 1000, cpu: 5 }, true).fetch, false, 'stale data waits for its own fetch');
});
// #endregion
