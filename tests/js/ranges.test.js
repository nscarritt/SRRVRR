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

// #region T102-05 powerPercent: the GPU's power as a share of its limit, for the dotted line on the GPU graph
test('T102-05 powerPercent: 225 of 450 is 50; 500 of 450 is capped at 100; a 0 limit, a missing power or limit is null', () => {
  const pp = fn('powerPercent');
  assert.strictEqual(pp(225, 450), 50);
  assert.strictEqual(pp(500, 450), 100, 'never over 100');
  assert.strictEqual(pp(100, 0), null, 'a limit of 0 (limit <= 0)');
  assert.strictEqual(pp(null, 450), null, 'no power reading');
  assert.strictEqual(pp(100, null), null, 'no limit');
  assert.strictEqual(pp(undefined, 450), null, 'power missing from the reading');
  assert.strictEqual(pp(100, undefined), null, 'limit missing from the reading');
  assert.strictEqual(pp(100, -450), null, 'a negative limit (limit <= 0)');
});
// #endregion

// #region T102-06 activityShown: the Activity graph shows when the lines have a Plex streams or Valheim players line
test('T102-06 activityShown: with plexStreams, with valheimPlayers, with neither', () => {
  const shown = fn('activityShown');
  assert.strictEqual(shown(['cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx', 'plexStreams', 'plexTranscodes']), true, 'plexStreams');
  assert.strictEqual(shown(['cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx', 'valheimPlayers']), true, 'valheimPlayers');
  assert.strictEqual(shown(['cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx', 'vram', 'vramShared', 'gpuPower']), false, 'neither (a Workstation)');
  assert.strictEqual(shown([]), false, 'no lines at all');
});
// #endregion
test('T102-06 the Activity card follows the lines the server sends: a watched source that failed all night keeps it; a Workstation hides it', () => {
  const names = json => Array.from(fn('serverLinesOf')(json));
  const allNull = { lines: { cpu: [1, 2], plexStreams: [null, null], plexTranscodes: [null, null] } };
  assert.strictEqual(fn('activityShown')(names(allNull)), true, 'Plex watched, every reading missing');
  const valheim = { lines: { cpu: [1], valheimPlayers: [null] } };
  assert.strictEqual(fn('activityShown')(names(valheim)), true, 'Valheim watched');
  const ws = { lines: { cpu: [1], vram: [1], vramShared: [0], gpuPower: [100] } };
  assert.strictEqual(fn('activityShown')(names(ws)), false, 'a Workstation-style set');
  assert.deepStrictEqual(names(null), [], 'no answer');
  assert.deepStrictEqual(names({}), [], 'no lines');
});

test('T102-05 stepPath holds each value until the next point, and a null splits the line', () => {
  const segs = fn('toSegments')([1, 3, null, 2, 2, 5]);
  const path = Array.from(segs, s => Array.from(fn('stepPath')(s), p => [p[0], p[1]]));
  assert.deepStrictEqual(path, [
    [[0, 1], [1, 1], [1, 3]],
    [[3, 2], [4, 2], [4, 2], [5, 2], [5, 5]],
  ]);
  assert.deepStrictEqual(Array.from(fn('stepPath')([])), [], 'an empty segment');
  assert.deepStrictEqual(Array.from(fn('stepPath')([{ i: 7, v: 4 }]), p => [p[0], p[1]]), [[7, 4]], 'one point');
});

// #region T102-01, 02, 03, 04, 07, 09: alert markers and the summary line ("what happened")
const DEG = String.fromCharCode(176);   // the degree sign; DOT (the middle dot, as render joins) is the one defined above
const T29 = (h, m, s) => Date.UTC(2026, 10, 29, h, m, s || 0);
const HTML = '<img src=x onerror=alert(1)>', HTML_ESC = '&lt;img src=x onerror=alert(1)&gt;';
// A logged event as /events returns it.
function logged(id, time, type, severity, data) {
  return { id, time, type, severity, key: type, data: data || {}, maintenance: false, banner: false, logged: true };
}
// /events answers newest first.
const newestFirst = list => list.slice().sort((a, b) => b.time - a.time);
const pickMarkers = ms => Array.from(ms, m => ({ t: m.t, sev: m.sev, title: m.title }));
const fill = (n, v) => Array.from({ length: n }, () => v);
// The index of the first point of `view` that starts inside minute h:m of day `day` (November 2026, UTC).
function pointIn(view, day, h, m) {
  const minute = Date.UTC(2026, 10, day, h, m, 0);
  const i = Math.ceil((minute - view.fromMs) / view.bucketMs), start = view.fromMs + i * view.bucketMs;
  assert.ok(start >= minute && start < minute + 60000, 'the test view has a point starting at ' + h + ':' + m);
  return i;
}

test('T102-01 markersFor: only fromMs <= time < toMs, oldest first; flag, warn, info, and anything else as info; titles from bannerFor', () => {
  const markersFor = fn('markersFor'), bannerFor = fn('bannerFor');
  const from = T29(2, 0), to = T29(3, 0);
  const evs = newestFirst([
    logged(1, from - 1, 'drive-full', 'flag', { letter: 'D', usedPercent: 97, freeGB: 12 }),    // before the range
    logged(2, from, 'service-offline', 'flag', { name: 'Plex' }),                                // at its start: in
    logged(3, T29(2, 14), 'drive-filling', 'warn', { letter: 'D', usedPercent: 91, freeGB: 40 }),
    logged(4, T29(2, 30), 'maintenance-on', 'info'),
    logged(5, T29(2, 45), 'restart-pending', 'odd', { reason: 'updates' }),
    logged(6, T29(2, 50), 'service-back', undefined, { name: 'Plex' }),
    logged(7, to, 'started', 'info', { reason: 'boot' }),                                         // at its end: out
    logged(8, to + 60000, 'service-back', 'info', { name: 'Valheim' }),                           // after it
  ]);
  const got = pickMarkers(markersFor(evs, from, to));
  assert.deepStrictEqual(got, [
    { t: from, sev: 'flag', title: 'Plex went offline' },
    { t: T29(2, 14), sev: 'warn', title: 'Drive D is 91% full' },
    { t: T29(2, 30), sev: 'info', title: 'Maintenance turned on' },
    { t: T29(2, 45), sev: 'info', title: 'Windows is waiting to restart' },
    { t: T29(2, 50), sev: 'info', title: 'Plex is back online' },
  ], 'the five inside, oldest first; odd and missing severities are info');
  [2, 3, 4, 5, 6].forEach((id, i) => assert.strictEqual(got[i].title, bannerFor(evs.find(e => e.id === id)).title, 'title is bannerFor(e).title'));
  assert.deepStrictEqual(pickMarkers(markersFor([], from, to)), [], 'no events, no markers');
});

test('T102-02 alertCount: 2 warn, 1 flag and 3 info in range is {n: 3, atLeast: false}; events outside the range are not counted', () => {
  const ac = fn('alertCount');
  const from = T29(2, 0), to = T29(3, 0);
  const evs = newestFirst([
    logged(1, from - 60000, 'drive-full', 'flag', { letter: 'D' }),      // before: not counted
    logged(2, T29(2, 5), 'drive-filling', 'warn', { letter: 'D' }),
    logged(3, T29(2, 10), 'maintenance-on', 'info'),
    logged(4, T29(2, 20), 'vram-spill', 'warn'),
    logged(5, T29(2, 30), 'started', 'info'),
    logged(6, T29(2, 40), 'service-offline', 'flag', { name: 'Plex' }),
    logged(7, T29(2, 50), 'maintenance-off', 'info'),
    logged(8, to, 'drive-health', 'flag', { letter: 'E' }),              // at the end: not counted
  ]);
  assert.deepStrictEqual(plainObject(ac(evs, from, to)), { n: 3, atLeast: false });
  assert.deepStrictEqual(plainObject(ac([], from, to)), { n: 0, atLeast: false }, 'no events');
});

test('T102-02 alertCount: 1,000 events whose oldest is after fromMs is atLeast: true; reaching back to the start, or 999, is false', () => {
  const ac = fn('alertCount');
  const from = T29(2, 0), to = T29(3, 0);
  const flood = (n, oldest) => newestFirst(Array.from({ length: n }, (x, k) => logged(k + 1, oldest + k * 1000, 'sampler-error', 'warn', { error: 'x' })));
  assert.deepStrictEqual(plainObject(ac(flood(1000, from + 1000), from, to)), { n: 1000, atLeast: true }, '1,000 back to just after the start');
  const reaches = flood(1000, from - 5000);                             // the oldest five are before the range
  assert.deepStrictEqual(plainObject(ac(reaches, from, to)), { n: 995, atLeast: false }, '1,000 that reach back past the start');
  assert.deepStrictEqual(plainObject(ac(flood(999, from + 1000), from, to)), { n: 999, atLeast: false }, '999: the server did not cap them');
});

test('T102-03 summaryText: a 24 h view built here, in UTC, gives the spec line exactly', () => {
  const st = fn('summaryText');
  // 864 points of 100 s. The view starts 50 s past a 100 s mark so that points start inside 2:14 AM: on the
  // 1970-aligned grid no 100 s point starts in a minute ending in 2, 4, 7 or 9.
  const bucketMs = 100000, count = 864, fromMs = Date.UTC(2026, 10, 28, 7, 0, 50);
  const view = { fromMs, toMs: fromMs + count * bucketMs, bucketMs };
  const at = (day, h, m) => pointIn(view, day, h, m);
  const lines = {
    cpu: fill(count, 12), mem: fill(count, 41), gpu: fill(count, 12), gpuTemp: fill(count, 45),
    rx: fill(count, 1500000), tx: fill(count, 375000),
    plexStreams: fill(count, 0), plexTranscodes: fill(count, 0), valheimPlayers: fill(count, 0),
  };
  for (let i = 0; i < 10; i++) { lines.cpu[i] = null; lines.gpuTemp[i] = null; lines.plexStreams[i] = null; }   // a gap: missing, not 0
  lines.cpu[at(29, 1, 0)] = 92;
  lines.cpu[at(29, 2, 14)] = 93;                       // the first point holding the peak
  lines.cpu[at(29, 4, 40)] = 93;                       // the same peak later: not named
  lines.mem[at(29, 1, 30)] = 97;                       // memory, GPU load and the network are not in the summary
  lines.gpu[at(28, 23, 0)] = 99;
  lines.rx[at(29, 0, 10)] = 90000000;
  lines.gpuTemp[at(29, 2, 14)] = 70;
  lines.gpuTemp[at(29, 2, 15)] = 71;
  lines.gpuTemp[at(29, 5, 0)] = 71;
  lines.plexStreams[at(28, 21, 0)] = 2;
  lines.plexStreams[at(28, 21, 40)] = 3;
  lines.plexStreams[at(28, 22, 20)] = 3;
  lines.plexTranscodes[at(28, 23, 10)] = 5;            // transcodes have no part
  lines.valheimPlayers[at(28, 19, 0)] = 2;
  lines.valheimPlayers[at(28, 20, 5)] = 4;
  lines.valheimPlayers[at(28, 20, 40)] = 4;
  const events = newestFirst([
    logged(1, Date.UTC(2026, 10, 28, 6, 30), 'started', 'info', { reason: 'boot' }),             // before the view
    logged(2, Date.UTC(2026, 10, 28, 6, 50), 'drive-filling', 'warn', { letter: 'D' }),          // before the view
    logged(3, Date.UTC(2026, 10, 28, 22, 0), 'maintenance-on', 'info'),
    logged(4, T29(2, 13, 40), 'drive-filling', 'warn', { letter: 'D', usedPercent: 91, freeGB: 40 }),
    logged(5, T29(3, 1, 10), 'service-offline', 'flag', { name: 'Plex' }),
    logged(6, T29(3, 2, 30), 'started', 'info', { reason: 'crash' }),
    logged(7, T29(3, 5), 'service-back', 'info', { name: 'Plex' }),
  ]);
  assert.strictEqual(st(view, lines, events, 'Last 24 h', 'UTC'),
    'Last 24 h: 2 alerts' + DOT + 'restarted at 3:02 AM' + DOT + 'CPU peak 93% at 2:14 AM' + DOT + 'GPU 71 ' + DEG + 'C at 2:15 AM' +
    DOT + 'Plex 3 streams at 9:40 PM' + DOT + 'Valheim 4 players at 8:05 PM');
});

// T102-04: a 1 h view of 360 points of 10 s from 2:00 AM UTC; CPU peaks at 60% at 2:15 AM (point 90).
const VIEW_1H = { fromMs: T29(2, 0), toMs: T29(3, 0), bucketMs: 10000 };
const cpu1h = () => { const a = fill(360, 10); a[90] = 60; return a; };
const CPU_PART = DOT + 'CPU peak 60% at 2:15 AM';

test('T102-04 summaryText: no events is No alerts; 1 warn is 1 alert; info events and events outside the range are not alerts', () => {
  const st = fn('summaryText'), lines = { cpu: cpu1h() };
  const say = evs => st(VIEW_1H, lines, newestFirst(evs), 'Last 1 h', 'UTC');
  assert.strictEqual(say([]), 'Last 1 h: No alerts' + CPU_PART);
  assert.strictEqual(say([logged(1, T29(2, 20), 'drive-filling', 'warn', { letter: 'D' })]), 'Last 1 h: 1 alert' + CPU_PART);
  assert.strictEqual(say([logged(1, T29(2, 20), 'service-offline', 'flag', { name: 'Plex' }), logged(2, T29(2, 21), 'maintenance-on', 'info'),
    logged(3, T29(2, 22), 'service-back', 'info', { name: 'Plex' })]), 'Last 1 h: 1 alert' + CPU_PART, 'a flag and two info');
  assert.strictEqual(say([logged(1, T29(2, 20), 'drive-filling', 'warn'), logged(2, T29(2, 30), 'vram-spill', 'warn'), logged(3, T29(2, 40), 'drive-full', 'flag')]),
    'Last 1 h: 3 alerts' + CPU_PART);
  assert.strictEqual(say([logged(1, T29(2, 0) - 1, 'drive-filling', 'warn'), logged(2, T29(3, 0), 'drive-full', 'flag')]),
    'Last 1 h: No alerts' + CPU_PART, 'just before the start and at the end');
});

test('T102-04 summaryText: one started event names its time; two are restarted 2 times; one outside the range is left out', () => {
  const st = fn('summaryText'), lines = { cpu: cpu1h() };
  const say = evs => st(VIEW_1H, lines, newestFirst(evs), 'Last 1 h', 'UTC');
  assert.strictEqual(say([logged(1, T29(2, 40, 30), 'started', 'info')]), 'Last 1 h: No alerts' + DOT + 'restarted at 2:40 AM' + CPU_PART);
  assert.strictEqual(say([logged(1, T29(2, 10), 'started', 'info'), logged(2, T29(2, 40), 'started', 'info')]),
    'Last 1 h: No alerts' + DOT + 'restarted 2 times' + CPU_PART);
  assert.strictEqual(say([logged(1, T29(2, 10), 'started', 'info'), logged(2, T29(2, 30), 'started', 'info'), logged(3, T29(2, 50), 'started', 'info')]),
    'Last 1 h: No alerts' + DOT + 'restarted 3 times' + CPU_PART);
  assert.strictEqual(say([logged(1, T29(1, 59), 'started', 'info'), logged(2, T29(2, 40, 30), 'started', 'info'), logged(3, T29(3, 0), 'started', 'info')]),
    'Last 1 h: No alerts' + DOT + 'restarted at 2:40 AM' + CPU_PART, 'the ones before the start and at the end are not in the range');
  assert.strictEqual(say([logged(1, T29(2, 20), 'drive-filling', 'warn'), logged(2, T29(2, 40, 30), 'started', 'info')]),
    'Last 1 h: 1 alert' + DOT + 'restarted at 2:40 AM' + CPU_PART, 'alerts first, then the restart');
});

test('T102-04 summaryText: no gpuTemp line, or one with no values, has no GPU part (GPU load is never named)', () => {
  const st = fn('summaryText');
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h(), gpu: fill(360, 80) }, [], 'Last 1 h', 'UTC'), 'Last 1 h: No alerts' + CPU_PART, 'no gpuTemp line');
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h(), gpuTemp: fill(360, null) }, [], 'Last 1 h', 'UTC'), 'Last 1 h: No alerts' + CPU_PART, 'gpuTemp all null');
  const temp = fill(360, 50); temp[100] = 66;
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h(), gpuTemp: temp }, [], 'Last 1 h', 'UTC'),
    'Last 1 h: No alerts' + CPU_PART + DOT + 'GPU 66 ' + DEG + 'C at 2:16 AM', 'with values: the part is there');
});

test('T102-04 summaryText: a Plex or Valheim peak of 0, all null, or no such line leaves its part out', () => {
  const st = fn('summaryText');
  const base = 'Last 1 h: No alerts' + CPU_PART;
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h(), plexStreams: fill(360, 0), plexTranscodes: fill(360, 2), valheimPlayers: fill(360, 0) }, [], 'Last 1 h', 'UTC'),
    base, 'peaks of 0');
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h(), plexStreams: fill(360, null), plexTranscodes: fill(360, null), valheimPlayers: fill(360, null) }, [], 'Last 1 h', 'UTC'),
    base, 'all null (a source that failed all hour)');
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h(), vram: fill(360, 17.8), vramShared: fill(360, 1.2), gpuPower: fill(360, 312) }, [], 'Last 1 h', 'UTC'),
    base, 'no such lines (a Workstation)');
});

test('T102-04 summaryText: a peak of 1 stream and 1 player is singular', () => {
  const st = fn('summaryText');
  const plex = fill(360, 0), players = fill(360, 0);
  plex[120] = 1; players[150] = 1;                     // 2:20 AM and 2:25 AM
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h(), plexStreams: plex, plexTranscodes: fill(360, 0), valheimPlayers: players }, [], 'Last 1 h', 'UTC'),
    'Last 1 h: No alerts' + CPU_PART + DOT + 'Plex 1 stream at 2:20 AM' + DOT + 'Valheim 1 player at 2:25 AM');
  plex[200] = 2; players[210] = 2;                     // 2:33:20 AM and 2:35 AM
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h(), plexStreams: plex, valheimPlayers: players }, [], 'Last 1 h', 'UTC'),
    'Last 1 h: No alerts' + CPU_PART + DOT + 'Plex 2 streams at 2:33 AM' + DOT + 'Valheim 2 players at 2:35 AM', 'and plural at 2');
});

test('T102-04 summaryText: CPU with no values in the range is left out; with every part out, only the alerts are left', () => {
  const st = fn('summaryText');
  assert.strictEqual(st(VIEW_1H, { cpu: fill(360, null) }, [], 'Last 1 h', 'UTC'), 'Last 1 h: No alerts');
  assert.strictEqual(st(VIEW_1H, {}, [logged(1, T29(2, 20), 'drive-filling', 'warn')], 'Last 1 h', 'UTC'), 'Last 1 h: 1 alert');
  const late = fill(360, null); late[359] = 7;         // only the newest point has a value: 2:59:50 AM
  assert.strictEqual(st(VIEW_1H, { cpu: late }, [], 'Last 1 h', 'UTC'), 'Last 1 h: No alerts' + DOT + 'CPU peak 7% at 2:59 AM');
});

test('T102-04 summaryText: a zoom view (no range label) is labelled 2:00 AM to 3:00 AM, in the time zone given', () => {
  const st = fn('summaryText');
  const zoom = { fromMs: T29(2, 0), toMs: T29(3, 0), bucketMs: 10000 };
  const evs = newestFirst([logged(1, T29(2, 0), 'drive-filling', 'warn'), logged(2, T29(3, 0), 'drive-full', 'flag')]);
  assert.strictEqual(st(zoom, { cpu: cpu1h() }, evs, null, 'UTC'), '2:00 AM to 3:00 AM: 1 alert' + CPU_PART);
  assert.strictEqual(st(zoom, { cpu: cpu1h() }, [], null, 'America/Chicago'), '8:00 PM to 9:00 PM: No alerts' + DOT + 'CPU peak 60% at 8:15 PM');
  assert.strictEqual(st(zoom, { cpu: cpu1h() }, [], 'Last 1 h', 'UTC'), 'Last 1 h: No alerts' + CPU_PART, 'a range label is used as given');
});

test('T102-04 summaryText: when the 1,000 events returned do not reach back to the start, the count is alerts: at least n', () => {
  const st = fn('summaryText');
  const evs = newestFirst(Array.from({ length: 1000 }, (x, k) => logged(k + 1, T29(2, 0) + 1000 + k * 1000, 'sampler-error', 'warn', { error: 'x' })));
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h() }, evs, 'Last 1 h', 'UTC'), 'Last 1 h: alerts: at least 1000' + DOT + 'restarts unknown' + CPU_PART);
});

test('T102-04 summaryText: no events answer yet (null) is alerts unknown, never No alerts; the rest of the line is as usual', () => {
  const st = fn('summaryText');
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h() }, null, 'Last 1 h', 'UTC'), 'Last 1 h: alerts unknown' + CPU_PART);
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h() }, undefined, 'Last 1 h', 'UTC'), 'Last 1 h: alerts unknown' + CPU_PART, 'undefined too');
  assert.strictEqual(st(VIEW_1H, {}, null, null, 'UTC'), '2:00 AM to 3:00 AM: alerts unknown', 'a zoom, no lines');
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h() }, [], 'Last 1 h', 'UTC'), 'Last 1 h: No alerts' + CPU_PART, 'an empty answer is a real all-clear');
});

test('T102-01 markerX: the newest point is at x = w; the first at 0; a time between points interpolates; outside is clamped', () => {
  const mx = fn('markerX'), view = { fromMs: T29(2, 0), toMs: T29(3, 0), bucketMs: 10000 };   // 360 points
  assert.strictEqual(mx(view, 360, 360, 718, view.toMs - view.bucketMs), 718, 'the newest point starts at toMs - bucketMs');
  assert.strictEqual(mx(view, 360, 360, 718, view.fromMs), 0, 'the first point');
  assert.strictEqual(mx(view, 360, 360, 718, view.toMs - 1), 718, 'inside the newest bucket: clamped to the last point');
  assert.strictEqual(mx(view, 360, 360, 718, view.fromMs - 5000), 0, 'before the start: clamped');
  const a = mx(view, 360, 360, 718, view.fromMs + 100 * 10000), b = mx(view, 360, 360, 718, view.fromMs + 101 * 10000), mid = mx(view, 360, 360, 718, view.fromMs + 100 * 10000 + 5000);
  assert.ok(Math.abs(mid - (a + b) / 2) < 1e-9 && mid > a && mid < b, 'half a bucket is half a point');
  const live = { fromMs: T29(2, 0, 0), toMs: T29(2, 1, 0), bucketMs: 1000 };   // Live: 60 points over a span of 60
  assert.strictEqual(mx(live, 60, 60, 590, live.toMs - 1000), 590);
});

test('T102-07 eventsDue: when a range opens; a new logged event 5 s after the last fetch waits; 12 s after fetches', () => {
  const due = fn('eventsDue'), last = T29(3, 0);
  assert.strictEqual(due(last, last + 5000, true, false), true, 'a range opened');
  assert.strictEqual(due(null, last, true, false), true, 'a range opened, never fetched before');
  assert.strictEqual(due(last, last + 5000, false, true), false, 'a new logged event 5 s after the last fetch');
  assert.strictEqual(due(last, last + 12000, false, true), true, 'a new logged event 12 s after');
  assert.strictEqual(due(last, last + 10000, false, true), true, 'exactly 10 s after (>= 10000)');
  assert.strictEqual(due(last, last + 60000, false, false), false, 'nothing opened and nothing new');
});

test('T102-09 markersFor: HTML in event data shows as text: titles come through esc', () => {
  const markersFor = fn('markersFor');
  const evs = newestFirst([
    logged(1, T29(2, 10), 'service-offline', 'flag', { name: HTML }),
    logged(2, T29(2, 20), 'drive-health', 'warn', { letter: 'D', health: HTML }),
    logged(3, T29(2, 30), HTML, 'info'),                                                  // an unknown type is its own title
    logged(4, T29(2, 40), 'service-offline', 'flag', { name: 'Tom & "Jerry"' }),
  ]);
  const got = pickMarkers(markersFor(evs, T29(2, 0), T29(3, 0)));
  assert.deepStrictEqual(got.map(m => m.title), [
    HTML_ESC + ' went offline',
    'Drive D health: ' + HTML_ESC,
    HTML_ESC,
    'Tom &amp; &quot;Jerry&quot; went offline',
  ]);
  for (const m of got) assert.ok(m.title.indexOf('<') < 0, 'no markup in ' + m.title);
});

test('T102-09 summaryText: HTML in event data never reaches the summary; it is counted and named as usual', () => {
  const st = fn('summaryText');
  const evs = newestFirst([
    logged(1, T29(2, 10), 'service-offline', 'flag', { name: HTML }),
    logged(2, T29(2, 20), HTML, 'warn', { error: HTML }),
    logged(3, T29(2, 40, 30), 'started', 'info', { reason: HTML }),
  ]);
  const text = st(VIEW_1H, { cpu: cpu1h() }, evs, 'Last 1 h', 'UTC');
  assert.strictEqual(text, 'Last 1 h: 2 alerts' + DOT + 'restarted at 2:40 AM' + CPU_PART);
  assert.ok(text.indexOf('<') < 0 && text.indexOf('onerror') < 0, 'no markup and no event data');
});
// #endregion

// #region the final review of #102: the tooltip, the Activity key, restarts unknown, the Activity fallback
test('T102-04 summaryText: when the 1,000 events do not reach back, restarts are unknown, even when one started is in the list', () => {
  const st = fn('summaryText');
  const flood = Array.from({ length: 999 }, (x, k) => logged(k + 2, T29(2, 0) + 2000 + k * 1000, 'sampler-error', 'warn', { error: 'x' }));
  const evs = newestFirst(flood.concat([logged(1, T29(2, 0) + 1000, 'started', 'info')]));
  assert.strictEqual(st(VIEW_1H, { cpu: cpu1h() }, evs, 'Last 1 h', 'UTC'), 'Last 1 h: alerts: at least 999' + DOT + 'restarts unknown' + CPU_PART);
});

test('T102-01 groupMarkers and markerTipAt: markers within 5 px are one group (highest severity, every title); the tip lists every group under the mouse', () => {
  const groupMarkers = fn('groupMarkers'), tipAt = fn('markerTipAt');
  const ms = [{ t: 1, sev: 'info', title: 'A' }, { t: 2, sev: 'flag', title: 'B' }, { t: 3, sev: 'warn', title: 'C' }, { t: 4, sev: 'info', title: 'D' }, { t: 5, sev: 'warn', title: 'E' }];
  const xs = { 1: 10.5, 2: 12.5, 3: 15.5, 4: 17.5, 5: 40.5 };
  const groups = Array.from(groupMarkers(ms, m => xs[m.t], 5), g => ({ x: g.x, sev: g.sev, titles: Array.from(g.titles) }));
  assert.deepStrictEqual(groups, [
    { x: 10.5, sev: 'flag', titles: ['A', 'B', 'C'] },      // 10.5 to 15.5: within 5 of the first
    { x: 17.5, sev: 'info', titles: ['D'] },                // 7 px from the first: its own
    { x: 40.5, sev: 'warn', titles: ['E'] },
  ]);
  assert.strictEqual(tipAt(groups, 12, 5), 'A<br>B<br>C', 'near the first group only');
  assert.strictEqual(tipAt(groups, 14, 5), 'A<br>B<br>C<br>D', 'between two groups: both are listed');
  assert.strictEqual(tipAt(groups, 100, 5), null, 'nothing near');
  assert.strictEqual(tipAt([], 5, 5), null);
  assert.strictEqual(tipAt(groups, 12, 5), tipAt(groups.map(g => Object.assign({}, g)), 12, 5), 'a redraw with the same mouse position keeps the same marker text');
  const many = [{ x: 5, sev: 'info', titles: Array.from({ length: 11 }, (x, k) => 't' + k) }];
  assert.strictEqual(tipAt(many, 5, 5), 't0<br>t1<br>t2<br>t3<br>t4<br>t5<br>t6<br>t7<br>and 3 more', 'the first 8 and a count');
});

test('T102-01 tipPosition: below and right of the mouse, kept inside the window', () => {
  const pos = fn('tipPosition');
  assert.deepStrictEqual(plainObject(pos(100, 100, 200, 50, 1000, 800)), { left: 112, top: 114 });
  assert.deepStrictEqual(plainObject(pos(950, 100, 200, 50, 1000, 800)), { left: 792, top: 114 }, 'too far right: pulled in');
  assert.deepStrictEqual(plainObject(pos(100, 790, 200, 50, 1000, 800)), { left: 112, top: 726 }, 'too low: above the mouse');
  assert.deepStrictEqual(plainObject(pos(100, 100, 200, 900, 1000, 800)), { left: 112, top: 0 }, 'taller than the window: at the top');
  assert.deepStrictEqual(plainObject(pos(5, 5, 2000, 50, 1000, 800)), { left: 0, top: 19 }, 'wider than the window: at the left');
});

test('T102-06 activityNames: the lines /history sent; before any answer, the ones /stats says are watched', () => {
  const names = fn('activityNames'), shown = fn('activityShown');
  assert.deepStrictEqual(Array.from(names(['cpu', 'plexStreams'], { Valheim: {} })), ['cpu', 'plexStreams'], 'the answer wins');
  assert.deepStrictEqual(Array.from(names([], { Plex: { streams: 1 } })), ['plexStreams', 'plexTranscodes']);
  assert.deepStrictEqual(Array.from(names([], { Valheim: { players: 0 } })), ['valheimPlayers']);
  assert.deepStrictEqual(Array.from(names([], { Plex: {}, Valheim: {} })), ['plexStreams', 'plexTranscodes', 'valheimPlayers']);
  assert.deepStrictEqual(Array.from(names([], null)), [], 'nothing watched');
  assert.strictEqual(shown(Array.from(names([], { Plex: { streams: 0 } }))), true, 'the card shows from /stats alone');
  assert.strictEqual(shown(Array.from(names([], {}))), false);
});

test('T102-08 activityKeyHtml lists only the watched lines, in the graph colours; gpuKeyText names the dashed and dotted lines that exist', () => {
  const key = fn('activityKeyHtml'), gk = fn('gpuKeyText');
  assert.strictEqual(key(['cpu', 'plexStreams']), '<span class="key"><i style="background:var(--rx)"></i>Plex streams</span>');
  assert.strictEqual(key(['plexStreams', 'plexTranscodes', 'valheimPlayers']),
    '<span class="key"><i style="background:var(--rx)"></i>Plex streams</span><span class="key"><i style="background:var(--tx)"></i>Plex transcodes</span>' +
    '<span class="key"><i style="background:var(--gpu)"></i>Valheim players</span>');
  assert.strictEqual(key(['valheimPlayers']), '<span class="key"><i style="background:var(--gpu)"></i>Valheim players</span>', 'Valheim alone');
  assert.strictEqual(key(['cpu', 'vram']), '', 'none watched');
  assert.strictEqual(gk(['cpu', 'gpu', 'gpuTemp']), 'dashed: ' + DEG + 'C', 'a Server: temperature only');
  assert.strictEqual(gk(['cpu', 'gpuTemp', 'gpuPower']), 'dashed: ' + DEG + 'C' + DOT + 'dotted: power', 'a Workstation');
  assert.strictEqual(gk(['cpu', 'gpu']), '', 'no extra lines');
  assert.strictEqual(gk([]), '');
});
// #endregion
