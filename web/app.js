// Live and 15m draw the page's own 15 minutes of seconds (900 values); 1h, 6h and 24h draw what /history?range= answers.
const N = 900, LINES = ['cpu', 'mem', 'gpu', 'gpuTemp', 'rx', 'tx', 'plexStreams', 'plexTranscodes', 'valheimPlayers', 'vram', 'vramShared', 'gpuPower'];
// --- A machine view (#128): everything the page keeps for one machine. The page itself keeps only the time view (range,
// zoom, hover), the layout and sound; each view keeps its own buffers, cursors and cards.
// A fresh state for one machine: a buffer per line (up to N seconds each), its clocks, its events cursor and range data.
function newViewState() {
  const hist = {};
  for (const n of LINES) hist[n] = [];
  return {hist,
    gpuLimit: null,                   // the card's power limit in W, kept from the last reading that had it
    vramMax: 0,                       // the card's dedicated memory in GiB, kept from the last reading that had it
    vramSpill: false,                 // whether the last reading was spilling; the shared line is amber only then
    lastTs: 0, lastSecMs: 0, wasDown: false, failures: 0,   // failures: /stats reads failed in a row (the peer's poll slows while failing)
    serverLines: [], lastActivity: null,   // lastActivity: /stats's activity, for the Activity card before any /history answer
    eventSince: null, flaggedAsked: false,
    events: null, eventsFetchMs: null, eventsOpened: true, eventsNew: false, eventsBusy: false,
    rangeData: null, rangeFetchMs: null, rangeAsked: 0, rangeBusy: false, rangeFails: 0, preZoom: null,   // preZoom: the range's data as it was before a zoom, drawn again (until the new answer) by Back
    ioPeak: {},                       // fastest speed seen per drive this session; raises the ceiling if needed
    markerXs: {},                     // per graph: its marker groups as last drawn, {x (px), sev, titles (escaped)}, for the tooltip
    wh: {events: undefined, data: undefined, last: -1, range: '', zoom: undefined, len: -1, from: 0, to: 0, markers: [], text: ''}};
}
// A view's address for a path: the base (empty for the copy serving the page) with any trailing / removed, then the path.
function viewUrl(base, path) { return String(base || '').replace(/\/+$/, '') + path; }
// A view's GET. The local view's is exactly as before; the peer's gives up after 8 s (PEER_TIMEOUT_MS), so a peer that
// hangs is reported like one that refuses, and never holds anything up (SB7).
function viewFetch(v, path) {
  const url = viewUrl(v.base, path);
  if (v.local) return fetch(url, {cache: 'no-store'});
  const ac = new AbortController();
  setTimeout(() => ac.abort(), PEER_TIMEOUT_MS);   // covers the body too; aborting a finished request does nothing
  return fetch(url, {cache: 'no-store', signal: ac.signal});
}
const missing = v => v == null || Number.isNaN(v);
const RANGES = ['live', '15m', '1h', '6h', '24h'];
function rangeFromStorage(storage) {
  try {
    const v = storage.getItem('srrvrr.range');
    if (v === '900') return '15m';        // the values before v0.11.0
    return RANGES.indexOf(v) >= 0 ? v : 'live';
  } catch (e) { return 'live'; }
}
const historyUrl = (r, zoom) => zoom ? '/history?from=' + zoom.from + '&to=' + zoom.to : (r === '1h' || r === '6h' || r === '24h') ? '/history?range=' + r : '/history';
const isLong = r => r === '1h' || r === '6h' || r === '24h';
const needsRangeRefetch = (lastFetchMs, nowMs, view) => nowMs >= view.toMs && nowMs - lastFetchMs >= 10000;
// Whether to ask the server for the chosen long range now. st: {range, hasData, inFlight, lastFetchMs (null: never asked),
// loading, view}. One decision for the page load, a retry after a failure, the wait while the server is still loading,
// and the refresh once the view's end has passed.
function rangeFetchDue(st, nowMs) {
  if (!isLong(st.range) || st.inFlight) return false;
  if (!st.hasData) return st.lastFetchMs == null || nowMs - st.lastFetchMs >= 5000;
  if (st.loading && nowMs - st.lastFetchMs >= 3000) return true;
  return needsRangeRefetch(st.lastFetchMs, nowMs, st.view);
}
// What rangeFetchDue is given for the page's state {range, zoom, data, inFlight, lastFetchMs}. The end it compares is the
// SERVER's own end from the last answer (data.serverToMs), not the view mergeLive has moved on: the merged end is always
// past now, so it would never say the bucket has closed. Zoomed: never refetched when its end passes.
const rangeFetchState = st => ({range: st.range, hasData: !!st.data && !st.data.stale, inFlight: !!st.inFlight, lastFetchMs: st.lastFetchMs,
  loading: !!(st.data && st.data.loading && !st.data.stale),
  view: st.zoom ? {toMs: Infinity} : st.data ? {toMs: st.data.serverToMs != null ? st.data.serverToMs : st.data.view.toMs} : null});
// One view's range state as the page keeps it (rangeTick's input): the page's time view {range, zoom} with that view's own
// range data.
const viewTickState = (time, vs) => ({range: time.range, zoom: time.zoom, data: vs.rangeData, inFlight: vs.rangeBusy, lastFetchMs: vs.rangeFetchMs});
// What rangeFetchDue is given for one view.
function viewRangeState(time, vs) { return rangeFetchState(viewTickState(time, vs)); }
// One page tick for the ranges: a new live reading (fresh) is merged into the shown range, then the fetch is decided from
// the state as the page keeps it. Returns {data, lastFetchMs, fetch}.
function rangeTick(st, s, fresh) {
  let data = st.data;
  if (fresh && isLong(st.range) && data && !data.stale && !st.zoom && data.view.bucketMs > 0 && data.count > 0) {
    const m = mergeLive(data.view, data.series, s);
    data = Object.assign({}, data, {view: m.view, series: m.series});
  }
  const lastFetchMs = st.lastFetchMs === -1 ? s.ts : st.lastFetchMs;
  return {data, lastFetchMs, fetch: rangeFetchDue(rangeFetchState({range: st.range, zoom: st.zoom, data, inFlight: st.inFlight, lastFetchMs}), s.ts)};
}
// A number, or null: a missing source is a gap, never 0 (the same values the server stores).
const numOrNull = v => typeof v === 'number' && isFinite(v) ? v : null;
const roundTo = (v, d) => v == null ? null : Math.round(v * Math.pow(10, d)) / Math.pow(10, d);
function liveValues(s) {
  const act = s.activity || {}, plex = act.Plex || {}, val = act.Valheim || {};
  const used = numOrNull(s.memUsed), total = numOrNull(s.memTotal), mem = used != null && total != null && total > 0 ? 100 * used / total : null;
  const mx = numOrNull(s.gpuMem), sh = numOrNull(s.gpuShared), ws = sh != null && mx != null;   // only the Workstation has video memory
  return {cpu: numOrNull(s.cpu), mem: roundTo(mem, 1), gpu: numOrNull(s.gpu), gpuTemp: numOrNull(s.gpuTemp), rx: numOrNull(s.rx), tx: numOrNull(s.tx),
    plexStreams: numOrNull(plex.streams), plexTranscodes: numOrNull(plex.transcoding), valheimPlayers: numOrNull(val.players),
    vram: ws ? roundTo(mx / 1073741824, 2) : null, vramShared: ws ? roundTo(sh / 1073741824, 2) : null, gpuPower: numOrNull(s.gpuPower)};
}
// A live reading folded into a range's newest bucket (the max), or into new buckets when it is past the view's end.
function mergeLive(view, series, s) {
  const live = liveValues(s), names = Object.keys(series);
  const out = {}; let next = {fromMs: view.fromMs, toMs: view.toMs, bucketMs: view.bucketMs};
  const len = names.length ? series[names[0]].length : 0;
  if (!(view.bucketMs > 0) || !len) { for (const n of names) out[n] = series[n].slice(); return {view: next, series: out}; }
  const kTrue = s.ts >= view.toMs ? Math.floor((s.ts - view.toMs) / view.bucketMs) + 1 : 0, k = Math.min(len, kTrue);
  for (const n of names) {
    const a = series[n].slice(), v = live[n] == null ? null : live[n];
    if (k === 0) { if (v != null) a[a.length - 1] = a[a.length - 1] == null ? v : Math.max(a[a.length - 1], v); }
    else { for (let i = 1; i < k; i++) a.push(null); a.push(v); a.splice(0, k); }
    out[n] = a;
  }
  if (k) next = {fromMs: view.fromMs + kTrue * view.bucketMs, toMs: view.toMs + kTrue * view.bucketMs, bucketMs: view.bucketMs};
  return {view: next, series: out};
}
function saveRange(storage, r) { try { storage.setItem('srrvrr.range', String(r)); } catch (e) {} }
// A drag from x0 to x1 (px, over a graph `width` px wide) -> the {from, to} ms it covers, whole, in order and inside the
// view; null under 5 px. A window under 60,000 ms is widened to 60,000 around its middle and kept inside the view.
function zoomWindow(view, x0, x1, width) {
  const cl = x => Math.max(0, Math.min(width, x)), a = cl(Math.min(x0, x1)), b = cl(Math.max(x0, x1));
  if (!(width > 0) || b - a < 5) return null;
  const span = view.toMs - (view.bucketMs > 0 ? view.bucketMs : 0) - view.fromMs, ms = x => Math.round(view.fromMs + x / width * span);   // the newest point (x = width) starts at toMs - bucketMs
  let from = ms(a), to = ms(b);
  if (to - from < 60000) {
    from = Math.round((from + to) / 2 - 30000); to = from + 60000;
    if (to > view.toMs) { to = view.toMs; from = to - 60000; }
    if (from < view.fromMs) { from = view.fromMs; to = from + 60000; }
  }
  return {from, to};
}
// The point index under x (0 to count - 1), over a graph `width` px wide: the nearest point, as drawn (point i sits at
// i * width / (count - 1)), so the hover line is under the mouse.
const pointAt = (view, count, x, width) => Math.max(0, Math.min(count - 1, Math.round(x / width * (count - 1))));
// The hover line: the time, then each recorded line's value at point i (n/a where that point has none, in the place the
// value would be: "Temp n/a", "Plex 3 streams, transcodes n/a", "+ shared n/a"). `lines` is keyed by line name; a line
// that isn't there leaves its part out. view ({fromMs, toMs}, optional): when it spans more than one calendar day in
// timeZone, the time carries its weekday ("Sat 2:14 AM").
function readoutText(lines, i, timeMs, timeZone, view) {
  const has = n => Array.isArray(lines[n]), val = n => has(n) && !missing(lines[n][i]) ? lines[n][i] : null;
  const num = (n, f) => val(n) == null ? 'n/a' : f(val(n));
  const pct = v => Math.round(v) + '%', one = v => v.toFixed(1);
  const multiDay = !!view && typeof view.fromMs === 'number' && typeof view.toMs === 'number' && fmtTime(view.fromMs, timeZone, 'day') !== fmtTime(view.toMs - 1, timeZone, 'day');
  let when = fmtTime(timeMs, timeZone);
  if (multiDay && when) when = fmtTime(timeMs, timeZone, 'weekday') + ' ' + when;
  const parts = [when];
  if (has('cpu')) parts.push('CPU ' + num('cpu', pct));
  if (has('mem')) parts.push('Memory ' + num('mem', pct));
  if (has('gpu')) parts.push('GPU ' + num('gpu', pct));
  if (has('gpuTemp')) parts.push(val('gpuTemp') == null ? 'Temp n/a' : Math.round(val('gpuTemp')) + ' ' + String.fromCharCode(176) + 'C');
  if (has('rx') || has('tx')) parts.push('\u2193 ' + num('rx', bits) + ' \u2191 ' + num('tx', bits));
  if (has('plexStreams')) {
    parts.push(val('plexStreams') == null ? 'Plex n/a' : 'Plex ' + plural(val('plexStreams'), 'stream') +
      (has('plexTranscodes') ? ', ' + (val('plexTranscodes') == null ? 'transcodes n/a' : plural(val('plexTranscodes'), 'transcode')) : ''));
  }
  if (has('valheimPlayers')) parts.push(val('valheimPlayers') == null ? 'Valheim n/a' : 'Valheim ' + plural(val('valheimPlayers'), 'player'));
  if (has('vram')) parts.push(val('vram') == null ? 'Video memory n/a' : 'Video memory ' + one(val('vram')) + ' GB' +
    (has('vramShared') ? ' + ' + (val('vramShared') == null ? 'shared n/a' : one(val('vramShared')) + ' GB shared') : ''));
  if (has('gpuPower')) parts.push(num('gpuPower', v => Math.round(v) + ' W'));
  return parts.filter(Boolean).join(' ' + String.fromCharCode(183) + ' ');
}
// Graph ID: the box beside the hover line on each graph lists that graph's lines (in the order they are drawn), values only,
// written as the top readout writes them.
const GRAPH_LINES = {cpuC: ['cpu'], memC: ['mem'], gpuC: ['gpu', 'gpuTemp', 'gpuPower'], netC: ['rx', 'tx'],
  vramC: ['vram', 'vramShared'], actC: ['plexStreams', 'plexTranscodes', 'valheimPlayers']};
const LINE_TEXT = {
  cpu: v => Math.round(v) + '%', mem: v => Math.round(v) + '%', gpu: v => Math.round(v) + '%',
  gpuTemp: v => Math.round(v) + ' ' + String.fromCharCode(176) + 'C', gpuPower: v => Math.round(v) + ' W',
  rx: v => bits(v), tx: v => bits(v), vram: v => v.toFixed(1) + ' GB', vramShared: v => v.toFixed(1) + ' GB',
  plexStreams: v => String(v), plexTranscodes: v => String(v), valheimPlayers: v => String(v),
};
// [{line, text}] for graph `id` at point i: only its lines that are in `lines` and have a value there (a zero is a value).
function graphValues(id, lines, i) {
  const out = [];
  for (const n of GRAPH_LINES[id] || []) {
    const a = lines[n];
    if (Array.isArray(a) && !missing(a[i])) out.push({line: n, text: LINE_TEXT[n](a[i])});
  }
  return out;
}
// The left edge of a box boxW wide beside a hover line at x on a canvas canvasW wide: gap px right of the line, or left of it
// when it would run off the right edge; never left of the canvas.
const boxLeft = (x, boxW, canvasW, gap) => Math.max(0, x + gap + boxW <= canvasW ? x + gap : x - gap - boxW);
const visibleSlice = (buffer, r) => buffer.slice(-r);
// [1, 2, null, 5] -> [[{i:0,v:1}, {i:1,v:2}], [{i:3,v:5}]]: a missing second is a gap in the line.
function toSegments(values) {
  const out = []; let cur = null;
  values.forEach((v, i) => {
    if (missing(v)) { cur = null; return; }
    if (!cur) { cur = []; out.push(cur); }
    cur.push({i, v});
  });
  return out;
}
// A segment's corners as a step line: each value holds until the next second, then jumps. [{i,v}] -> [[i,v]].
function stepPath(seg) {
  const out = [];
  seg.forEach((p, k) => { if (k) out.push([p.i, seg[k - 1].v]); out.push([p.i, p.v]); });
  return out;
}
// The line names a /history answer carries: the server sends Plex and Valheim only while it watches them.
const serverLinesOf = json => Object.keys((json && json.lines) || {});
// /history -> the page's buffers (only the lines the page draws; nulls kept as gaps).
function fillFromHistory(json) {
  const h = {newestMs: json.newestMs};
  for (const n of LINES) h[n] = Array.isArray(json.lines && json.lines[n]) ? json.lines[n].slice(-N) : [];
  return h;
}
const shouldRefetchHistory = (wasDown, nowOk) => wasDown && nowOk;
// More than 5 s since the last reading (a background tab whose timers the browser slowed): the server has them all.
const needsHistory = (lastMs, ts) => lastMs > 0 && Math.floor(ts / 1000) * 1000 - lastMs > 5000;
// Reading localStorage itself throws when site data is blocked, so it's fetched through this.
const store = () => { try { return localStorage; } catch (e) { return null; } };
const $ = id => document.getElementById(id);
const css = n => getComputedStyle(document.documentElement).getPropertyValue(n).trim();
const push = (a, v) => { a.push(v); if (a.length > N) a.shift(); };
const gb = b => (b / 1073741824).toFixed(1);
function bits(Bps) {
  const b = Bps * 8;
  if (b >= 1e9) return (b / 1e9).toFixed(2) + ' Gbps';
  if (b >= 1e6) return (b / 1e6).toFixed(1) + ' Mbps';
  if (b >= 1e3) return (b / 1e3).toFixed(0) + ' Kbps';
  return b.toFixed(0) + ' bps';
}
function niceMax(v) {               // round the network scale up to 1/2/5 x 10^n bits
  const b = Math.max(v * 8, 1e5), p = Math.pow(10, Math.floor(Math.log10(b)));
  for (const m of [1, 2, 5, 10]) if (b <= m * p) return m * p / 8;
}
function draw(c, series, max, scaleLabel, span) {
  const r = devicePixelRatio || 1, w = c.clientWidth, h = c.clientHeight;
  if (c.width !== w * r || c.height !== h * r) { c.width = w * r; c.height = h * r; }
  const g = c.getContext('2d');
  g.setTransform(r, 0, 0, r, 0, 0);
  g.clearRect(0, 0, w, h);
  g.strokeStyle = css('--grid'); g.lineWidth = 1;
  for (let i = 0; i <= 4; i++) { const y = Math.round((h - 1) * i / 4) + .5; g.beginPath(); g.moveTo(0, y); g.lineTo(w, y); g.stroke(); }
  for (const s of series) {
    const d = s.data; if (!d.length) continue;
    const x = i => w - (d.length - 1 - i) * w / Math.max(span - 1, 1), y = v => h - 1 - Math.min(v / max, 1) * (h - 2);
    for (const seg of toSegments(d)) {
      g.beginPath();
      (s.step ? stepPath(seg) : seg.map(p => [p.i, p.v])).forEach((p, k) => k ? g.lineTo(x(p[0]), y(p[1])) : g.moveTo(x(p[0]), y(p[1])));
      g.strokeStyle = s.color; g.lineWidth = span > 60 ? 1 : 1.5; g.setLineDash(s.dash || []); g.stroke(); g.setLineDash([]);
      if (s.fill) { g.lineTo(x(seg[seg.length - 1].i), h); g.lineTo(x(seg[0].i), h); g.closePath(); g.globalAlpha = .15; g.fillStyle = s.color; g.fill(); g.globalAlpha = 1; }
    }
  }
  if (scaleLabel) { g.fillStyle = css('--muted'); g.font = '11px system-ui,sans-serif'; g.fillText(scaleLabel, 4, 12); }
}
// The share of the card's power limit in use, capped at 100; null when either number is missing or the limit isn't above 0.
function powerPercent(w, limit) {
  if (typeof w !== 'number' || typeof limit !== 'number' || !isFinite(w) || !isFinite(limit) || limit <= 0) return null;
  return Math.min(100, 100 * w / limit);
}
// The Activity graph shows when there are Plex or Valheim counts.
function activityShown(names) { return names.indexOf('plexStreams') >= 0 || names.indexOf('valheimPlayers') >= 0; }
// --- What happened: alert markers on the graphs and the summary line, from /events?days=2 (newest first, at most 1000).
const EVENTS_MAX = 1000;
const inRange = (e, fromMs, toMs) => !!e && typeof e.time === 'number' && e.time >= fromMs && e.time < toMs;
// The events inside [fromMs, toMs), oldest first, as {t, sev, title}; sev is flag, warn or info. title is escaped for innerHTML.
function markersFor(events, fromMs, toMs) {
  return (events || []).filter(e => inRange(e, fromMs, toMs)).sort((a, b) => a.time - b.time || (a.id || 0) - (b.id || 0))
    .map(e => ({t: e.time, sev: e.severity === 'flag' || e.severity === 'warn' ? e.severity : 'info', title: esc(bannerFor(e).title)}));
}
// Where a marker at time t sits on a graph w px wide that draws len points over span (the point holding t, clamped to the
// first and last): the newest point is at x = w; a time between two points is between their x.
function markerX(view, len, span, w, t) {
  const idx = Math.max(0, Math.min(len - 1, (t - view.fromMs) / view.bucketMs));
  return w - (len - 1 - idx) * w / Math.max(span - 1, 1);
}
// The warn and flag events in the range. atLeast: the server's 1,000 didn't reach back to the start, so there may be more.
function alertCount(events, fromMs, toMs) {
  const list = events || [];
  let n = 0, oldest = Infinity;
  for (const e of list) {
    if (!e || typeof e.time !== 'number') continue;
    if (e.time < oldest) oldest = e.time;
    if (inRange(e, fromMs, toMs) && (e.severity === 'warn' || e.severity === 'flag')) n++;
  }
  return {n, atLeast: list.length >= EVENTS_MAX && oldest > fromMs};
}
// The highest value on a line and the start of the first point holding it: {v, ms}, or null with no values.
function peakOf(a, view) {
  if (!Array.isArray(a)) return null;
  let best = null, at = -1;
  for (let i = 0; i < a.length; i++) if (typeof a[i] === 'number' && !Number.isNaN(a[i]) && (best == null || a[i] > best)) { best = a[i]; at = i; }
  return best == null ? null : {v: best, ms: view.fromMs + at * view.bucketMs};
}
// The line under the header: "Last 24 h: 2 alerts . restarted at 3:02 AM . CPU peak 93% at 2:14 AM . ...". lines: name -> values,
// point i starting at view.fromMs + i * view.bucketMs. label null (a zoom): the view's own "2:00 AM to 3:00 AM".
function summaryText(view, lines, events, label, timeZone) {
  const dot = ' ' + String.fromCharCode(183) + ' ', at = ms => fmtTime(ms, timeZone), ln = lines || {};
  const head = label || at(view.fromMs) + ' to ' + at(view.toMs);
  const ac = alertCount(events, view.fromMs, view.toMs);
  // events null: no /events answer yet (or every fetch failed): never a false all-clear
  const parts = [events == null ? 'alerts unknown' : ac.atLeast ? 'alerts: at least ' + ac.n : ac.n === 0 ? 'No alerts' : plural(ac.n, 'alert')];
  const starts = (events || []).filter(e => e && e.type === 'started' && inRange(e, view.fromMs, view.toMs)).sort((a, b) => a.time - b.time);
  if (ac.atLeast) parts.push('restarts unknown');   // the 1,000 events don't reach back to the start: a restart may be missing
  else if (starts.length === 1) parts.push('restarted at ' + at(starts[0].time));
  else if (starts.length > 1) parts.push('restarted ' + starts.length + ' times');
  const cpu = peakOf(ln.cpu, view); if (cpu) parts.push('CPU peak ' + Math.round(cpu.v) + '% at ' + at(cpu.ms));
  const gpu = peakOf(ln.gpuTemp, view); if (gpu) parts.push('GPU ' + Math.round(gpu.v) + ' ' + String.fromCharCode(176) + 'C at ' + at(gpu.ms));
  const plex = peakOf(ln.plexStreams, view); if (plex && plex.v >= 1) parts.push('Plex ' + plural(plex.v, 'stream') + ' at ' + at(plex.ms));
  const val = peakOf(ln.valheimPlayers, view); if (val && val.v >= 1) parts.push('Valheim ' + plural(val.v, 'player') + ' at ' + at(val.ms));
  return head + ': ' + parts.join(dot);
}
// Markers (oldest first, so left to right) whose x is within `gap` px of the group's first one are one group: the highest
// severity, and every title (already escaped). xOf(m) gives a marker's x.
function groupMarkers(markers, xOf, gap) {
  const rank = {info: 0, warn: 1, flag: 2}, groups = [];
  for (const m of markers) {
    const x = xOf(m), last = groups[groups.length - 1];
    if (last && x - last.x <= gap) { if (rank[m.sev] > rank[last.sev]) last.sev = m.sev; last.titles.push(m.title); }
    else groups.push({x, sev: m.sev, titles: [m.title]});
  }
  return groups;
}
// The tooltip's html for a mouse at x: the titles of every group within radius px, one per line (the first 8, then a count);
// null when there is none. Calling it again with the same groups and x (a redraw) gives the same text.
function markerTipAt(groups, x, radius) {
  const titles = [];
  for (const gr of groups || []) if (Math.abs(gr.x - x) <= radius) for (const t of gr.titles) titles.push(t);
  if (!titles.length) return null;
  return titles.slice(0, 8).join('<br>') + (titles.length > 8 ? '<br>and ' + (titles.length - 8) + ' more' : '');
}
// Where the tooltip (tw x th px) goes for a mouse at (cx, cy) in a window iw x ih: below and right of the mouse, kept inside.
function tipPosition(cx, cy, tw, th, iw, ih) {
  let left = cx + 12, top = cy + 14;
  if (left + tw > iw - 8) left = iw - tw - 8;
  if (top + th > ih - 8) top = cy - th - 14;
  return {left: Math.max(0, left), top: Math.max(0, Math.min(top, ih - th - 8))};
}
// The lines the Activity card follows: the ones the server sent, or (before any /history answer) the ones /stats says it watches.
function activityNames(names, activity) {
  if (names && names.length) return names;
  const a = activity || {}, out = [];
  if (a.Plex) out.push('plexStreams', 'plexTranscodes');
  if (a.Valheim) out.push('valheimPlayers');
  return out;
}
// The Activity card's key: a swatch and a name for each watched line, in the colours the graph draws them in.
function activityKeyHtml(names) {
  const items = [['plexStreams', '--rx', 'Plex streams'], ['plexTranscodes', '--tx', 'Plex transcodes'], ['valheimPlayers', '--gpu', 'Valheim players']];
  return items.filter(i => names.indexOf(i[0]) >= 0).map(i => '<span class="key"><i style="background:var(' + i[1] + ')"></i>' + i[2] + '</span>').join('');
}
// The note under the GPU tile naming the extra lines on its graph: "dashed: C", and "dotted: power" where there is a power line.
function gpuKeyText(names) {
  const parts = [];
  if (names.indexOf('gpuTemp') >= 0) parts.push('dashed: ' + String.fromCharCode(176) + 'C');
  if (names.indexOf('gpuPower') >= 0) parts.push('dotted: power');
  return parts.join(' ' + String.fromCharCode(183) + ' ');
}
// Whether to fetch /events now: when a range opened, or a new logged event arrived and the last fetch was 10 s ago or more.
const eventsDue = (lastFetchMs, nowMs, opened, newLogged) => !!opened || (!!newLogged && (lastFetchMs == null || nowMs - lastFetchMs >= 10000));
function since(sec) {               // 273600 -> "3 days, 4 hours"
  const d = Math.floor(sec / 86400), h = Math.floor(sec % 86400 / 3600), m = Math.floor(sec % 3600 / 60);
  const unit = (n, w) => n + ' ' + w + (n === 1 ? '' : 's');
  return d ? unit(d, 'day') + ', ' + unit(h, 'hour') : h ? unit(h, 'hour') + ', ' + unit(m, 'minute') : unit(m, 'minute');
}
// A tile's temperature: amber from `warn`, red from `hot`. When temperatures can't be read,
// an amber "Temp n/a" with the reason on hover; a tile with no sensor (e.g. most DDR4) shows none.
// none: hover text for "No sensor", shown when the sensors were read but this part has none.
function showTemp(el, t, warn, hot, error, each, none) {
  const deg = String.fromCharCode(176) + 'C';
  el.textContent = t != null ? Math.round(t) + deg : error ? 'Temp n/a' : none ? 'No sensor' : '';
  el.className = 'temp' + (t != null ? (t >= hot ? ' hot' : t >= warn ? ' warn' : '') : error || none ? ' none' : '');
  el.title = t == null && error ? 'Temperature unavailable: ' + error : t == null && none ? none : (each || []).map(x => x.name + ': ' + x.t + deg).join('\n');
}
// The sensors were read (the CPU answered) but no memory stick reported a temperature.
function memNoSensor(s) {
  if (s.memTemp != null || s.cpuTemp == null || s.tempError) return '';
  const parts = [...new Set((s.memSticks || []).map(x => [x.maker, x.part].filter(Boolean).join(' ')).filter(Boolean))];
  return 'These memory sticks don\'t report a temperature' + (parts.length ? ' (' + parts.join(', ') + ')' : '') +
    '. Most DDR4 has no sensor; DDR5 does.';
}
// The version in the header: the text as given; amber, with a hover note, unless it is a release (v1.2.3).
function showVersion(v, el) {
  el = el || $('version');
  el.textContent = v;
  const release = /^v\d+\.\d+\.\d+$/.test(v);
  el.className = release ? '' : 'warn';
  el.title = release ? '' : 'Not a release build';
}
// The cards each role shows (any role but 'workstation', including none from an older SRRVRR, gets the server's).
function cardsFor(role) {
  return role === 'workstation' ? {proc: false, vram: true, ai: true, top: true, game: true} : {proc: true, vram: false, ai: false, top: false, game: false};
}
// The Video memory tile (Workstation): dedicated memory in use of the card's total, and the shared memory beside it.
function vramTile(s) {
  const GiB = 1073741824, total = s.gpuMemTotal > 0 ? s.gpuMemTotal : 0, spill = total > 0 && !!s.gpuSpill;
  // The shared line, then how busy the memory is (#177, nvidia-smi's utilization.memory): "shared 0.1 GB . bandwidth 10%".
  const busy = typeof s.gpuMemBusy === 'number' && s.gpuMemBusy >= 0 && s.gpuMemBusy <= 100 ? 'bandwidth ' + Math.round(s.gpuMemBusy) + '%' : '';
  const shared = [s.gpuShared != null ? 'shared ' + gb(s.gpuShared) + ' GB' : '', busy].filter(Boolean).join(' ' + String.fromCharCode(183) + ' ');
  if (!total) return {value: 'n/a', sub: shared, spill: false, title: 'No video memory size is known for this PC'};
  return {value: gb(s.gpuMem || 0) + ' / ' + +(total / GiB).toFixed(1) + ' GB', sub: shared, spill: spill,
    title: spill ? 'Video memory is full and Windows is using shared (system) memory instead' : 'Dedicated video memory in use, of the card\'s total'};
}
// The clock against the card's stock top clock (#176, gpuClockStock: the top clock nvidia-smi reported the first time
// SRRVRR saw the card): 'top' from 98% of it, 'over' above it (only possible overclocked), 'fire' from 5% above it,
// else ''. Nothing without two usable numbers.
function gpuClockLevel(clock, stock) {
  if (typeof clock !== 'number' || typeof stock !== 'number' || !(clock > 0) || !(stock > 0) || !Number.isFinite(stock)) return '';
  const r = clock / stock;
  return r >= 1.05 ? 'fire' : r > 1 ? 'over' : r >= 0.98 ? 'top' : '';
}
const GPU_CLOCK_LEVELS = {top: {cls: 'warn', says: 'at 98% of it or more'}, over: {cls: 'bad', says: 'above it (overclocked)'}, fire: {cls: 'bad', says: '5% or more above it'}};
// The GPU line's detail on a Workstation, in parts: power of its limit, the clock (with its colour class and hover,
// #176) and the fan, leaving out what nvidia-smi did not give.
function gpuDetailParts(s) {
  const has = v => v != null && !Number.isNaN(v), parts = [];
  if (has(s.gpuPower)) parts.push({text: s.gpuPower + (has(s.gpuPowerLimit) ? ' of ' + s.gpuPowerLimit : '') + ' W'});
  const mhz = n => String(n).replace(/\B(?=(\d{3})+(?!\d))/g, ',');
  if (has(s.gpuClock)) {
    // The clock of its max (#175): "705 / 3,105 MHz"; with no usable max, the clock alone.
    let text = mhz(s.gpuClock) + (typeof s.gpuClockMax === 'number' && s.gpuClockMax > 0 ? ' / ' + mhz(s.gpuClockMax) : '') + ' MHz';
    const stock = s.gpuClockStock, known = typeof stock === 'number' && stock > 0 && Number.isFinite(stock);
    const lv = GPU_CLOCK_LEVELS[gpuClockLevel(s.gpuClock, stock)];
    if (gpuClockLevel(s.gpuClock, stock) === 'fire') text += ' ' + String.fromCodePoint(0x1F525);
    parts.push({text, cls: lv ? lv.cls : '', title: known ? 'Stock top clock ' + mhz(stock) + ' MHz' + (lv ? ': ' + lv.says : '') : ''});
  }
  if (has(s.gpuFan)) parts.push({text: 'fan ' + s.gpuFan + '%'});
  return parts;
}
// The detail as text: "312 of 450 W . 2,610 / 3,105 MHz . fan 48%".
function gpuDetailText(s) { return gpuDetailParts(s).map(p => p.text).join(' ' + String.fromCharCode(183) + ' '); }
// The detail as markup for the page: the clock in a span (class clk, plus warn or bad) with the stock top on hover.
function gpuDetailHtml(s) {
  return gpuDetailParts(s).map(p => (p.cls || p.title)
    ? '<span class="clk' + (p.cls ? ' ' + p.cls : '') + '" title="' + esc(p.title) + '">' + esc(p.text) + '</span>'
    : esc(p.text)).join(' ' + String.fromCharCode(183) + ' ');
}
// The GPU tile's text (#175). name: the first line; detail: the second line ('' = hidden); title: the first line's hover.
// On a Workstation with power, clock and fan readings the first line is the card's name alone, the readings go on the
// second line and the full line (name, engine, memory) is the hover. Otherwise one line, as before #175. The readings
// come from nvidia-smi and the counters from Windows, independently: with readings but no counters, the name (or the
// no-counters text) is the first line and the readings the second.
function gpuLines(s, workstation) {
  const dot = ' ' + String.fromCharCode(183) + ' ';
  const label = typeof s.gpuLabel === 'string' ? s.gpuLabel.trim() : '';
  const card = (s.gpuNote ? s.gpuNote + ', showing ' : '') + (label || (s.gpuNote ? 'all GPUs' : ''));
  const usage = s.hasGpu ? (s.gpuEngine ? String(s.gpuEngine).toUpperCase() + ' engine' + dot : '') + gb(s.gpuMem) + ' GB dedicated memory' : '';
  const full = !s.hasGpu ? 'No GPU counters on this machine' : card ? card + dot + usage : usage;
  const detail = workstation ? gpuDetailText(s) : '';
  if (!detail) return {name: full, detail: '', detailHtml: '', title: ''};
  const detailHtml = gpuDetailHtml(s);
  if (!s.hasGpu) return {name: label || full, detail, detailHtml, title: label ? full : ''};
  return {name: card || usage, detail, detailHtml, title: full};
}
// Why the card is held back: Hot first, then Power limit, then Slowed; nothing when it is not.
function gpuBadge(limits) {
  const l = Array.isArray(limits) ? limits : [];
  return l.includes('thermal') ? 'Hot' : l.includes('power') ? 'Power limit' : l.includes('slowed') ? 'Slowed' : '';
}
// The name in the header and the tab: the host name from /stats, or SRRVRR.
function hostTitle(s) { return s.hostName || 'SRRVRR'; }
// Memory detail under the Memory tile (Workstation): commit against its limit, and paging in. Amber at 90% committed.
const trimNum = n => n.toFixed(1).replace(/\.0$/, '');
const gbNum = b => trimNum(b / 1073741824);
function memDetailText(s) {
  if (s.memCommit == null || !s.memCommitLimit) return {text: '', warn: false};
  const dot = ' ' + String.fromCharCode(183) + ' ';
  let text = 'Committed ' + gbNum(s.memCommit) + ' of ' + gbNum(s.memCommitLimit) + ' GB';
  if (s.memPageIn != null) text += dot + 'paging ' + trimNum(s.memPageIn / 1048576) + ' MB/s';
  return {text, warn: s.memCommit / s.memCommitLimit >= 0.9};
}
// The WSL VM against its memory cap; amber at 90%. The title says where the cap came from.
function wslText(wsl) {
  if (!wsl) return {text: '', warn: false, title: ''};
  if (!wsl.running) return {text: 'WSL VM: not running', warn: false, title: ''};
  const where = wsl.capSource === 'default' ? 'default: half of RAM; set memory= in .wslconfig to change it' : 'from .wslconfig';
  const title = wsl.cap ? 'Memory cap ' + gbNum(wsl.cap) + ' GB (' + where + ')' : '';
  if (wsl.mem == null) return {text: 'WSL VM: running', warn: false, title};
  if (!wsl.cap) return {text: 'WSL VM ' + gbNum(wsl.mem) + ' GB', warn: false, title};
  return {text: 'WSL VM ' + gbNum(wsl.mem) + ' of ' + gbNum(wsl.cap) + ' GB', warn: wsl.mem / wsl.cap >= 0.9, title};
}
// Top programs (Workstation): rows in the order the server sent them. All text goes through esc.
function topRowsHtml(top) {
  const amount = b => !b ? '&ndash;' : b >= 1073741824 ? gbNum(b) + ' GB' : (b / 1048576).toFixed(0) + ' MB';
  const cpu = v => v == null ? '&ndash;' : (v < 10 ? v.toFixed(1) : v.toFixed(0)) + '%';
  const rows = (top || []).map(p => '<tr><td>' + esc(p.name) + (p.count > 1 ? ' (' + p.count + ')' : '') + '</td><td>' +
    amount(p.vram) + '</td><td>' + amount(p.mem) + '</td><td>' + cpu(p.cpu) + '</td></tr>').join('');
  return '<div class="label">Top programs</div><div class="scroll"><table>' +
    '<colgroup><col style="width:40%"><col style="width:20%"><col style="width:20%"><col style="width:20%"></colgroup>' +
    '<thead><tr><th>Program</th><th>Video memory</th><th>Memory</th><th>CPU</th></tr></thead><tbody>' + rows + '</tbody></table></div>' +
    '<div class="sub">Programs share some video memory, so the rows can add up to more than the card holds.</div>';
}
// The HTML last put in each card: the page polls every second, and rebuilding the table resets its scroll and hover.
const topCardHtml = new WeakMap();
function renderTopCard(el, s) {
  const top = s && s.top;
  const html = top && top.length ? topRowsHtml(top) : '';
  if (topCardHtml.get(el) !== html) { el.innerHTML = html; topCardHtml.set(el, html); }
  el.hidden = !(top && top.length);
}
// The line under the Memory tile: commit and paging, and, when the WSL VM is the reason it is amber and no AI server
// card shows it, the WSL VM too (visible text, even when there is no commit reading). The title keeps the cap's source.
function memLine(s) {
  const d = memDetailText(s), w = wslText(s.wsl);
  const noAi = !aiCardShown(s.ai);
  const dot = ' ' + String.fromCharCode(183) + ' ';
  const text = w.warn && noAi ? (d.text ? d.text + dot + w.text : w.text) : d.text;
  return {text, warn: d.warn || w.warn, title: noAi && w.text ? w.text + (w.title ? ' (' + w.title + ')' : '') : ''};
}
function renderMemDetail(s, el) {
  const m = memLine(s);
  el.textContent = m.text;
  el.hidden = !m.text;
  el.className = 'sub' + (m.warn ? ' warn' : '');
  el.title = m.title;
}
// --- The AI server card (Workstation): one row per ComfyUI entry, then the WSL VM row. All text goes through esc.
const AI_STATES = {off: 'Off', starting: 'Starting', idle: 'Idle', working: 'Working', 'not-answering': 'Not answering', unknown: 'Unknown reply'};
const aiMinutes = sec => Math.max(1, Math.round(sec / 60)) + ' min';
function aiDetail(r, timeZone) {
  const parts = [];
  if (r.state === 'working' && r.queue != null) {
    const m = Math.floor((r.workingSec || 0) / 60);
    parts.push(r.queue + ' queued, for ' + (m >= 1 ? m + ' min' : 'under 1 min'));
  }
  if ((r.state === 'idle' || r.state === 'working') && r.holds != null) parts.push('holds ' + gb(r.holds) + ' GB');
  if (r.lastDoneTs != null && r.lastDoneSec != null) parts.push('last done ' + fmtTime(r.lastDoneTs, timeZone) + ', ' + aiMinutes(r.lastDoneSec));
  return parts;
}
// The hover: the card as ComfyUI sees it, and its version.
function aiTitle(r) {
  if (r.vramTotal == null || r.vramFree == null) return '';
  return 'The card as ComfyUI sees it: ' + gb(r.vramTotal) + ' GB total, ' + gb(r.vramFree) + ' GB free' + (r.version ? '. ComfyUI ' + r.version : '');
}
function aiRowsHtml(ai, wsl, timeZone) {
  const rows = (ai || []).map(r => {
    const title = aiTitle(r);
    return '<div class="airow"' + (title ? ' title="' + esc(title) + '"' : '') + '><span class="ainame">' + esc(r.name) + '</span>' +
      '<span class="aistate ' + esc(r.state) + '">' + esc(AI_STATES[r.state] || AI_STATES.unknown) + '</span>' +
      '<span class="aidetail">' + aiDetail(r, timeZone).map(esc).join(' &middot; ') + '</span></div>';
  });
  // The WSL VM row (spec section 4): wslText's words, amber and hover, with a bar when its memory and cap are known.
  const w = wslText(wsl);
  if (w.text) {
    const pct = wsl.running && wsl.mem != null && wsl.cap ? Math.min(100, 100 * wsl.mem / wsl.cap) : null;
    rows.push('<div class="airow"' + (w.title ? ' title="' + esc(w.title) + '"' : '') + '><span class="ainame">WSL VM</span>' +
      (wsl.running ? '<span class="aidetail">' + esc(w.text.replace(/^WSL VM:? /, '')) + '</span>' : '<span class="aistate off">not running</span>') +
      (pct == null ? '' : '<div class="bar' + (w.warn ? ' warn' : '') + '"><i style="width:' + pct.toFixed(0) + '%"></i></div>') + '</div>');
  }
  return rows.join('');
}
// Sets only el.innerHTML and el.hidden, from the reading passed in. Hidden when no entry is configured.
function renderAiCard(el, s) {
  const rows = cardsFor(s.role).ai && aiCardShown(s.ai) ? s.ai : [];
  el.hidden = !rows.length;
  el.innerHTML = rows.length ? '<div class="label">AI server</div>' + aiRowsHtml(rows, s.wsl) : '';
}
// --- Game card (#140): one row per running game, from the host's /stats `games` (docs/specs/2026-12-15-srrvrr-game-card-design.md).
function gameArtUrl(base, appId) { return viewUrl(base, '/game-art?app=' + appId); }
// "playing 1 h 12 min", "playing 59 min", "playing under 1 min".
function gamePlayingText(startedTs, nowMs) {
  if (typeof startedTs !== 'number' || !isFinite(startedTs) || typeof nowMs !== 'number' || !isFinite(nowMs)) return '';
  const m = Math.max(0, Math.floor((nowMs - startedTs) / 60000));
  if (!(m >= 1)) return 'playing under 1 min';
  return 'playing ' + (m >= 60 ? Math.floor(m / 60) + ' h ' + (m % 60) + ' min' : m + ' min');
}
// The use line's pieces, each with the trend field it draws: "CPU 4% (0.9 cores)", "RAM 11.0 GB", "GPU 34%", "Video memory 20.4 GB".
// A number the row lacks is left out.
function gameUseParts(g) {
  const parts = [];
  if (g.cpu != null) parts.push({kind: 'cpu', text: 'CPU ' + Math.round(g.cpu) + '%' + (g.cores != null ? ' (' + Number(g.cores).toFixed(1) + ' cores)' : '')});
  if (g.mem != null) parts.push({kind: 'mem', text: 'RAM ' + gb(g.mem) + ' GB'});
  if (g.gpu != null) parts.push({kind: 'gpu', text: 'GPU ' + Math.round(g.gpu) + '%'});
  if (g.vram != null) parts.push({kind: 'vram', text: 'Video memory ' + gb(g.vram) + ' GB'});
  return parts;
}
// "CPU 4% (0.9 cores) <dot> RAM 11.0 GB <dot> GPU 34% <dot> Video memory 20.4 GB"; a number the row lacks is left out.
function gameUseText(g) {
  return gameUseParts(g).map(p => p.text).join(' ' + String.fromCharCode(183) + ' ');
}
// --- Game graphs (#150): a tile per number with a 60-second graph, and the FPS high and low as text. `trend` comes from the
// host's /stats and may be missing or hostile.
const SPARK_KINDS = ['fps', 'cpu', 'gpu', 'mem', 'vram'];
// {fps, cpu, gpu, mem, vram}: each an array of at most 60 finite numbers or nulls (the last 60 entries kept); anything else is [].
function gameTrendOf(g) {
  const t = g && typeof g === 'object' ? g.trend : null;
  const ok = t !== null && typeof t === 'object' && !Array.isArray(t);
  const out = {};
  SPARK_KINDS.forEach(k => {
    const a = ok && Array.isArray(t[k]) ? t[k].slice(-60) : [];
    out[k] = a.map(v => (typeof v === 'number' && isFinite(v) ? v : null));
  });
  return out;
}
// The tiles, in the use line's order. FPS has no tile: it is a text line under them (current, then the 60 s high and low).
const GAME_TILES = [{k: 'cpu', label: 'CPU'}, {k: 'mem', label: 'RAM'}, {k: 'gpu', label: 'GPU'}, {k: 'vram', label: 'Video memory'}];
// The smallest range a graph spans, so a steady number is a steady line and not noise: 10 points, or 0.5 GB of memory.
const GAME_SPAN = {cpu: 10, gpu: 10, fps: 10, mem: 536870912, vram: 536870912};
const GAME_W = 96, GAME_H = 32;
// A graph's drawn width in pixels: the measured width rounded, from 48 to 2000; anything else (0 of a hidden tile, NaN, a string) draws at 96.
function gameW(px) { const w = typeof px === 'number' && isFinite(px) ? Math.round(px) : 0; return w >= 48 && w <= 2000 ? w : GAME_W; }
// A value as the tiles and the hover box show it: "13%", "9.0 GB", "135".
function gameFmt(kind, v) { return kind === 'fps' ? String(Math.round(v)) : kind === 'cpu' || kind === 'gpu' ? Math.round(v) + '%' : gb(v) + ' GB'; }
// The graph's scale: the data's own low and high, widened to GAME_SPAN around their middle; CPU and GPU kept inside 0 to 100.
// null when there is no usable range (a span too large to compute): the line is then drawn flat in the middle.
function gameScale(nums, kind) {
  let lo = Math.min.apply(null, nums), hi = Math.max.apply(null, nums);
  if (!isFinite(hi - lo)) return null;
  const span = GAME_SPAN[kind] || 0;
  if (hi - lo < span) { const m = lo / 2 + hi / 2; lo = m - span / 2; hi = m + span / 2; }
  if (kind === 'cpu' || kind === 'gpu') {
    if (lo < 0) { hi -= lo; lo = 0; }
    if (hi > 100) { lo = Math.max(0, lo - (hi - 100)); hi = 100; }
  }
  return hi > lo && isFinite(hi - lo) ? {lo, hi} : null;
}
// The x of reading i of n in a graph w pixels wide (the newest at the right edge, a short history filling from the right).
function gameX(i, n, w) { return (60 - n + i) * (w === undefined ? GAME_W : w) / 59; }
// A w by 32 inline SVG graph of `values` (oldest first; w from gameW, 96 without one): a soft fill, the line, a dot on the newest
// reading and the hover marker. A null breaks the line. Fewer than 2 numbers draw only the (hidden) marker, keeping the size.
function gameSpark(values, kind, w) {
  w = gameW(w);
  const r1 = x => String(Math.round(x * 10) / 10);
  const vals = Array.isArray(values) ? values.slice(-60).map(v => (typeof v === 'number' && isFinite(v) ? v : null)) : [];
  const pct = kind === 'cpu' || kind === 'gpu';
  const data = vals.map(v => (v !== null && pct ? Math.min(100, Math.max(0, v)) : v));
  const nums = data.filter(v => v !== null);
  const head = '<svg class="spark spark-' + kind + '" viewBox="0 0 ' + w + ' ' + GAME_H + '" width="' + w + '" height="' + GAME_H + '" aria-hidden="true">';
  const mk = '<line class="mk" x1="0" x2="0" y1="0" y2="' + GAME_H + '"/>';
  if (nums.length < 2) return head + mk + '</svg>';
  const sc = gameScale(nums, kind), n = data.length;
  const yOf = v => (sc ? (GAME_H - 2) - (GAME_H - 4) * ((v - sc.lo) / (sc.hi - sc.lo)) : GAME_H / 2);
  let line = '', area = '', seg = [], last = null;
  const flush = () => {
    if (seg.length) {
      line += 'M' + seg.join('L');
      area += 'M' + seg[0].split(',')[0] + ',' + GAME_H + 'L' + seg.join('L') + 'L' + seg[seg.length - 1].split(',')[0] + ',' + GAME_H + 'Z';
    }
    seg = [];
  };
  data.forEach((v, i) => {
    if (v === null) { flush(); return; }
    last = r1(gameX(i, n, w)) + ',' + r1(yOf(v));
    seg.push(last);
  });
  flush();
  const dot = last.split(',');
  return head + '<path class="ar" d="' + area + '"/><path class="ln" d="' + line + '"/><circle cx="' + dot[0] + '" cy="' + dot[1] + '" r="2"/>' + mk + '</svg>';
}
// The tiles as HTML: one per number the row has, with its label, its value and its graph. title="" keeps the row's own tooltip
// (the game's programs) off the tiles, where the page's hover box is shown instead.
// `widths` is an optional {cpu, mem, gpu, vram} of measured pixel widths (see gameW for what is accepted).
function gameTilesHtml(g, widths) {
  const tr = gameTrendOf(g);
  return '<div class="gtiles">' + GAME_TILES.filter(t => g[t.k] != null).map(t => {
    const v = Number(g[t.k]);
    const val = isFinite(v) ? gameFmt(t.k, v) + (t.k === 'cpu' && g.cores != null && isFinite(Number(g.cores)) ? ' <span class="sub">' + Number(g.cores).toFixed(1) + ' cores</span>' : '') : '';
    return '<div class="gtile" data-k="' + t.k + '" title=""><div class="gl">' + t.label + '</div><div class="gv">' + val + '</div>' + gameSpark(tr[t.k], t.k, widths ? widths[t.k] : undefined) + '</div>';
  }).join('') + '</div>';
}
// The hover box for one graph: the reading at `frac` (0 to 1 across the graph; null for the newest), how long ago it was, and the
// low and high of the last 60 s. {html, x} with x the marker's position in the graph, or null when the graph has no readings.
function gameTipAt(g, kind, frac, w) {
  const vals = gameTrendOf(g)[kind] || [];
  const pct = kind === 'cpu' || kind === 'gpu';
  const data = vals.map(v => (v !== null && pct ? Math.min(100, Math.max(0, v)) : v));
  const nums = data.filter(v => v !== null);
  if (!nums.length) return null;
  const n = data.length;
  let at = n - 1;
  if (typeof frac === 'number' && isFinite(frac)) at = Math.max(0, Math.min(n - 1, Math.round(Math.max(0, Math.min(1, frac)) * 59) - (60 - n)));
  const v = data[at], ago = n - 1 - at;
  const label = kind === 'fps' ? 'FPS' : (GAME_TILES.find(t => t.k === kind) || {label: kind}).label;
  return {x: Math.round(gameX(at, n, gameW(w)) * 10) / 10,
    html: '<b>' + esc(label) + '</b> ' + (v === null ? 'no reading' : gameFmt(kind, v)) + ' <span class="sub">' + (ago ? ago + ' s ago' : 'now') + '</span><br>' +
      '<span class="sub">Last 60 s: low</span> ' + gameFmt(kind, Math.min.apply(null, nums)) + ' <span class="sub">high</span> ' + gameFmt(kind, Math.max.apply(null, nums))};
}
function gameHasTrend(g) { return g.trend !== null && typeof g.trend === 'object' && !Array.isArray(g.trend); }
// The icon shown when the game has none (Lucide gamepad-2, ISC license; see the README).
const GAME_PAD_SVG = '<svg class="gicon" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" ' +
  'stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><line x1="6" x2="10" y1="11" y2="11"/>' +
  '<line x1="8" x2="8" y1="9" y2="13"/><line x1="15" x2="15.01" y1="12" y2="12"/><line x1="18" x2="18.01" y1="10" y2="10"/>' +
  '<path d="M17.32 5H6.68a4 4 0 0 0-3.978 3.59c-.006.052-.01.101-.017.152C2.604 9.416 2 14.456 2 16a3 3 0 0 0 3 3c1 0 1.5-.5 2-1l1.414-1.414A2 2 0 0 1 9.828 16h4.344a2 2 0 0 1 1.414.586L17 18c.5.5 1 1 2 1a3 3 0 0 0 3-3c0-1.545-.604-6.584-.685-7.258-.007-.05-.011-.1-.017-.151A4 4 0 0 0 17.32 5z"/></svg>';
// An icon that failed to load stays the gamepad: its URL is remembered, so a rebuilt row never asks for it again.
const gameArtFailed = new Set();
function gameIconError(img, url) { if (url) gameArtFailed.add(url); img.outerHTML = GAME_PAD_SVG; }
// The hover: the game's programs ("valheim", "RDR2 (2)"), the graphics API when RivaTuner gave one, and the Steam app.
function gameTitle(g) {
  const procs = (Array.isArray(g.procs) ? g.procs : []).filter(p => p && p.name != null).map(p => p.name + (p.count > 1 ? ' (' + p.count + ')' : ''));
  const lines = [];
  if (procs.length) lines.push(procs.join(', '));
  if (g.api) lines.push(g.api);
  lines.push('Steam app ' + g.appId);
  return lines.join('\n');
}
// The icon URL, or '' (the gamepad) when the app number is not 1 to 10 digits: another machine's /stats may hold anything.
function gameIconUrl(base, g) { return /^[0-9]{1,10}$/.test(String(g.appId)) ? gameArtUrl(base, g.appId) : ''; }
// The text part of a row (everything but the icon): the name line, the FPS line and the use line.
// The FPS line's text with a trend: the current reading, then the high and low of the last 60 s, then the rest of the line.
// "135 FPS (60 s high 137, low 88) <dot> 1% low 55 <dot> ...". RivaTuner off or waiting: its message, with the high and low
// while the last 60 s hold a reading. No readings: the line as before.
function gameFpsTrendText(g, fps) {
  const nums = gameTrendOf(g).fps.filter(v => v !== null);
  if (!nums.length || !fps.text) return fps.text;
  const hl = '60 s high ' + Math.round(Math.max.apply(null, nums)) + ', low ' + Math.round(Math.min.apply(null, nums));
  const m = g.fpsState === 'ok' ? /^(-?[0-9]+ FPS)(.*)$/.exec(fps.text) : null;
  if (m) return m[1] + ' (' + hl + ')' + m[2];
  return fps.text + ' (' + hl + ')';
}
// The body: the name line, then with a trend the tiles and the FPS line under them; without one (an older host) the v1.4.0 lines.
function gameBodyHtml(g, nowMs, widths) {
  const fps = gameFpsText(g) || {text: '', dim: false};
  const held = heldBackText(g);
  const use = gameUseText(g);
  const trended = gameHasTrend(g);
  const playing = g.stopped ? gameStoppedText(g.startedTs, g.endTs) : gamePlayingText(g.startedTs, nowMs);
  const cls = [trended ? 'gfps' : '', fps.dim ? 'sub' : ''].filter(Boolean).join(' ');
  const fpsLine = text => (text ? '<div' + (cls ? ' class="' + cls + '"' : '') + '>' + esc(text) + '</div>' : '');
  const head = '<div><strong>' + esc(g.name) + '</strong>' + (playing ? ' <span class="sub">' + esc(playing) + '</span>' : '') +
    (held ? ' <span class="badge">' + esc(held) + '</span>' : '') + '</div>';
  if (trended) return head + (use ? gameTilesHtml(g, widths) : '') + fpsLine(gameFpsTrendText(g, fps));
  return head + fpsLine(fps.text) + (use ? '<div class="sub">' + esc(use) + '</div>' : '');
}
function gameRowHtml(g, base, nowMs) {
  const url = gameIconUrl(base, g);
  return '<div class="gamerow" title="' + esc(gameTitle(g)) + '">' + (url ? '<img class="gicon" alt="" src="' + esc(url) + '">' : GAME_PAD_SVG) +
    '<div>' + gameBodyHtml(g, nowMs) + '</div></div>';
}
// One row's elements, made once. The icon is never touched again, so it does not flicker or ask the host for art every second.
function gameRowMake(doc, url) {
  const row = doc.createElement('div');
  row.className = 'gamerow';
  const body = doc.createElement('div');
  if (url && !gameArtFailed.has(url)) {
    const img = doc.createElement('img');
    img.className = 'gicon'; img.alt = '';
    // An icon that will not load (no art, an older host) becomes the gamepad; no error is shown.
    img.addEventListener('error', () => gameIconError(img, url));
    img.src = url;
    row.appendChild(img);
  } else {
    row.innerHTML = GAME_PAD_SVG;
  }
  row.appendChild(body);
  return {url, row, body, html: null, title: null};
}
// Renders from the reading passed in. Each game keeps its row (by app number and icon URL) from one reading to the next and only
// its text parts are updated when they change. Hidden when no game runs or stopped in the last 75 s (or an older host sends no `games`). The time is the
// host's own clock (s.ts), so the two machines' clocks never disagree about "playing".
const gameRowsOf = new WeakMap();
// The game each row element last showed, for the hover box; and the cards whose hover is wired, with the pointer's last place.
const gameOfRow = new WeakMap();
const gameHover = new WeakMap();
// Shows the hover box for the tile under (cx, cy), or hides it. Over a graph the box gives the reading under the pointer and a
// marker line shows where it is; elsewhere on the tile it gives the newest reading.
// The width a graph was drawn at: its svg's width attribute (96 when it has none).
function gameDrawnW(svg) { return gameW(Number(typeof svg.getAttribute === 'function' ? svg.getAttribute('width') : 0)); }
function gameHoverAt(el, cx, cy) {
  const doc = el.ownerDocument || document;
  const st = gameHover.get(el);
  if (!st) return;
  Array.prototype.forEach.call(el.querySelectorAll('line.mk.on'), m => m.setAttribute('class', 'mk'));
  const hit = st.inside ? doc.elementFromPoint(cx, cy) : null;
  const tile = hit && hit.closest ? hit.closest('.gtile') : null;
  const row = tile && el.contains(tile) ? tile.closest('.gamerow') : null;
  const g = row ? gameOfRow.get(row) : null;
  const kind = tile ? tile.getAttribute('data-k') : null;
  const svg = tile ? tile.querySelector('svg.spark') : null;
  let frac = null;
  if (svg) {
    const r = svg.getBoundingClientRect();
    if (r.width > 0 && cx >= r.left - 4 && cx <= r.right + 4) frac = (cx - r.left) / r.width;
  }
  const t = g && kind ? gameTipAt(g, kind, frac, svg ? gameDrawnW(svg) : undefined) : null;
  if (!t) { st.tip.hidden = true; return; }
  const mk = frac !== null && svg ? svg.querySelector('line.mk') : null;
  if (mk) { mk.setAttribute('x1', t.x); mk.setAttribute('x2', t.x); mk.setAttribute('class', 'mk on'); }
  st.tip.innerHTML = t.html;
  st.tip.hidden = false;
  const pos = tipPosition(cx, cy, st.tip.offsetWidth, st.tip.offsetHeight, innerWidth, innerHeight);
  st.tip.style.left = pos.left + 'px'; st.tip.style.top = pos.top + 'px';
}
// Wires the hover box to a card once (browsers only: it needs elementFromPoint). The box is the page's own, like the graphs' marker tip.
function gameHoverWire(el) {
  const doc = el.ownerDocument || document;
  if (gameHover.has(el) || typeof doc.elementFromPoint !== 'function' || typeof el.addEventListener !== 'function' || !doc.body) return;
  const tip = doc.createElement('div');
  tip.className = 'marktip'; tip.hidden = true;
  doc.body.appendChild(tip);
  const st = {tip, inside: false, cx: 0, cy: 0};
  gameHover.set(el, st);
  el.addEventListener('pointermove', e => { st.inside = true; st.cx = e.clientX; st.cy = e.clientY; gameHoverAt(el, st.cx, st.cy); });
  el.addEventListener('pointerleave', () => { st.inside = false; gameHoverAt(el, st.cx, st.cy); });
}
// Copies the child nodes of `src` onto those of `dst` in place: text values and attributes are updated, elements are kept. An
// element whose children differ in number or kind gets copies of the new ones. Returns false when `dst`'s own children differ.
function gameMorph(dst, src, doc) {
  const a = dst.childNodes, b = src.childNodes;
  if (!a || !b || a.length !== b.length) return false;
  for (let i = 0; i < b.length; i++) {
    const x = a[i], y = b[i];
    if (x.nodeType !== y.nodeType || (x.nodeType === 1 && x.nodeName !== y.nodeName)) return false;
    if (x.nodeType !== 1) { if (x.nodeValue !== y.nodeValue) x.nodeValue = y.nodeValue; continue; }
    Array.prototype.slice.call(y.attributes).forEach(n => { if (x.getAttribute(n.name) !== n.value) x.setAttribute(n.name, n.value); });
    Array.prototype.slice.call(x.attributes).forEach(n => { if (!y.hasAttribute(n.name)) x.removeAttribute(n.name); });
    if (!gameMorph(x, y, doc)) {
      while (x.firstChild) x.removeChild(x.firstChild);
      Array.prototype.slice.call(y.childNodes).forEach(c => x.appendChild(doc.importNode(c, true)));
    }
  }
  return true;
}
// The widths a row's graphs are drawn at, from each graph's measured width (CSS makes it the tile's inner width). Only a graph that
// reports 2 px or more away from its drawn width is redrawn; a hidden tile (width 0) keeps what it had, 96 at first.
function gameMeasure(body, drawn) {
  const out = {};
  let changed = false;
  const list = body && typeof body.querySelectorAll === 'function' ? body.querySelectorAll('svg.spark') : [];
  Array.prototype.forEach.call(list, svg => {
    const m = /spark-([a-z]+)/.exec(svg.getAttribute('class') || '');
    const px = typeof svg.getBoundingClientRect === 'function' ? svg.getBoundingClientRect().width : 0;
    if (!m || !(px > 0)) return;
    const w = gameW(px), had = gameW(drawn[m[1]]);
    if (Math.abs(w - had) >= 2) { out[m[1]] = w; changed = true; }
  });
  return changed ? out : null;
}
// The last reading each card drew and the cards watched for a width change: a resize redraws the graphs at the new width.
const gameLast = new WeakMap();
function gameResizeWire(el) {
  if (gameLast.has(el) || typeof el.getBoundingClientRect !== 'function') return;
  gameLast.set(el, null);
  // Only a card on show is redrawn: one hidden from outside (another role's view) must stay hidden, not come back with old rows.
  const again = () => { const l = gameLast.get(el); if (l && !el.hidden) renderGameCard(el, l.s, l.base); };
  if (typeof ResizeObserver === 'function') new ResizeObserver(again).observe(el);
  else if (typeof window.addEventListener === 'function') window.addEventListener('resize', again);
}
// --- Stopped games (#171): a game that leaves the host's list stays on the card for 75 s of the host's clock, its numbers at 0
// and a 0 added to each graph every second, so the graphs can be read as they wind down. Then the row (and an empty card) goes.
const GAME_LINGER_MS = 75000;
// Per card: the host it shows (base) and the last reading of each game it showed, by "appId:startedTs": {g, ts}, ts the host's clock.
const gameSeenOf = new WeakMap();
// "stopped after 1 h 12 min", "stopped after 59 min", "stopped after under 1 min"; "stopped" without usable times.
function gameStoppedText(startedTs, endTs) {
  const p = gamePlayingText(startedTs, endTs);
  return p ? p.replace(/^playing/, 'stopped after') : 'stopped';
}
// A stopped game's row at nowMs: its last reading with its numbers at 0, no FPS and no held-back badge, and for each whole second
// since it was last seen one 0 added to each graph (a null to FPS), keeping the last 60. The same inputs give the same row.
function gameStoppedRow(g, seenTs, nowMs) {
  const add = Math.max(0, Math.min(60, Math.floor((nowMs - seenTs) / 1000)));
  const out = Object.assign({}, g, {stopped: true, endTs: seenTs, heldBack: null, fpsState: 'stopped', fps: null, low1: null, frameMs: null});
  ['cpu', 'cores', 'gpu', 'mem', 'vram'].forEach(k => { if (out[k] != null) out[k] = 0; });
  if (gameHasTrend(g)) {
    const tr = gameTrendOf(g);
    out.trend = {};
    SPARK_KINDS.forEach(k => { out.trend[k] = tr[k].concat(new Array(add).fill(k === 'fps' ? null : 0)).slice(-60); });
  }
  return out;
}
// The rows to draw: the host's games, then each game that has left the list within the last 75 s, unless the same app runs again.
// A reading older than the last one (the host's clock stepped back) or from another host drops the stopped rows.
function gameRowsWithStopped(el, games, nowMs, base) {
  let st = gameSeenOf.get(el);
  if (!st || st.base !== base) { st = {base, seen: new Map()}; gameSeenOf.set(el, st); }
  const live = new Set(), apps = new Set();
  games.forEach(g => { const k = g.appId + ':' + g.startedTs; live.add(k); apps.add(String(g.appId)); st.seen.set(k, {g, ts: nowMs}); });
  const out = games.slice();
  Array.from(st.seen.keys()).forEach(k => {
    if (live.has(k)) return;
    const r = st.seen.get(k), age = nowMs - r.ts;
    if (!(age >= 0 && age < GAME_LINGER_MS) || apps.has(String(r.g.appId))) { st.seen.delete(k); return; }
    out.push(gameStoppedRow(r.g, r.ts, nowMs));
  });
  return out;
}
function renderGameCard(el, s, base) {
  if (!el) return;
  gameResizeWire(el);
  gameLast.set(el, {s, base});
  const nowMs = s && typeof s.ts === 'number' && isFinite(s.ts) ? s.ts : Date.now();
  const games = gameRowsWithStopped(el, (s && Array.isArray(s.games) ? s.games : []).filter(g => g && typeof g === 'object'), nowMs, base);
  const old = gameRowsOf.get(el) || [];
  const next = [];
  const doc = el.ownerDocument || document;
  games.forEach(g => {
    const url = gameIconUrl(base, g);
    const at = old.findIndex(r => r.url === url && r.appId === String(g.appId));
    let rec;
    if (at >= 0) rec = old.splice(at, 1)[0];
    else { rec = gameRowMake(doc, url); rec.appId = String(g.appId); }
    const title = gameTitle(g);
    if (!rec.widths) rec.widths = {};
    // In a browser the new body is parsed aside and copied onto the old one node by node (text, attributes, path d), so the
    // numbers and lines move while every element stays under the pointer. Elsewhere (no template element) it is rebuilt.
    const put = html => {
      if (rec.html === html) return;
      const t = rec.html != null && typeof doc.createElement === 'function' ? doc.createElement('template') : null;
      let done = false;
      if (t && t.content && t.content.childNodes && rec.body.childNodes) { t.innerHTML = html; done = gameMorph(rec.body, t.content, doc); }
      if (!done) rec.body.innerHTML = html;
      rec.html = html;
    };
    if (rec.title !== title) { rec.row.setAttribute('title', title); rec.title = title; }
    gameOfRow.set(rec.row, g);
    put(gameBodyHtml(g, nowMs, rec.widths));
    rec.redraw = () => put(gameBodyHtml(g, nowMs, rec.widths));
    next.push(rec);
  });
  old.forEach(r => el.removeChild(r.row));
  next.forEach((r, i) => { if (el.children[i] !== r.row) el.insertBefore(r.row, el.children[i] || null); });
  gameRowsOf.set(el, next);
  el.hidden = !games.length;
  // A card under 520 px (a phone) lays its tiles out 2 by 2. Checked once the card is shown (a hidden card is 0 wide),
  // so the first graphs are measured in the right layout.
  if (el.classList && el.clientWidth > 0) el.classList.toggle('gnarrow', el.clientWidth < 520);
  // The tiles are on the page now: measure each row's graphs and draw the row once more where one is 2 px or more off.
  next.forEach(r => {
    const now = gameMeasure(r.body, r.widths);
    if (now) { r.widths = Object.assign({}, r.widths, now); r.redraw(); }
  });
  // The hover box follows the new reading while the pointer rests on a tile.
  gameHoverWire(el);
  const st = gameHover.get(el);
  if (st && st.inside) gameHoverAt(el, st.cx, st.cy);
}

// --- FPS (#141): the FPS line of a game's row.
function gameFpsText(g) {
  // The FPS line: '82 FPS', '1% low 68', '12.1 ms a frame', '3440 x 1440', joined by a middle dot. The 1% low, the frame time and the resolution are left out while null or not a number.
  const dot = ' ' + String.fromCharCode(183) + ' ';
  const num = v => (v == null || v === '' ? NaN : Number(v));
  if (g.fpsState === 'ok') {
    const fps = num(g.fps), low = num(g.low1), ms = num(g.frameMs), rx = num(g.resX), ry = num(g.resY);
    if (!isFinite(fps)) return {text: 'FPS: waiting for RivaTuner', dim: true};
    const parts = [Math.round(fps) + ' FPS'];
    if (isFinite(low)) parts.push('1% low ' + Math.round(low));
    if (isFinite(ms)) parts.push(ms.toFixed(1) + ' ms a frame');
    if (isFinite(rx) && isFinite(ry)) parts.push(Math.round(rx) + ' x ' + Math.round(ry));
    return {text: parts.join(dot), dim: false};
  }
  if (g.fpsState === 'stopped') return {text: 'Stopped', dim: true};
  if (g.fpsState === 'off') return {text: "FPS: RivaTuner isn't running", dim: true};
  if (g.fpsState === 'waiting') return {text: 'FPS: waiting for RivaTuner', dim: true};
  return {text: '', dim: false};
}

// --- Held back (#142): the badge on a game's row.
const HELD_BACK_LABELS = {vram: 'Video memory', throttled: 'GPU throttled', gpu: 'GPU', cpu: 'CPU'};
function heldBackText(g) {
  const h = g && g.heldBack;
  return typeof h === 'string' && Object.prototype.hasOwnProperty.call(HELD_BACK_LABELS, h) ? 'Held back by: ' + HELD_BACK_LABELS[h] : '';
}

// --- AI on demand (#143): the AI server card shows only while some entry is doing something (any state but 'off').
function aiCardShown(ai) { return !!(ai && ai.some(r => r.state !== 'off')); }

// One /stats reading drawn into one view: v.q finds an element in the view's tiles, v.h one in its header.
function renderStats(v, s) {
  const $ = v.q, H = v.h, vs = v.state;
  vs.lastActivity = s.activity || null;
  H('host').textContent = hostTitle(s);
  if (v.local) document.title = hostTitle(s);
  if (s.uptime != null) H('uptime').textContent = 'Up ' + since(s.uptime);
  if (typeof s.version === 'string') showVersion(s.version, H('version'));
  showTemp($('cpuTemp'), s.cpuTemp, 80, 90, s.tempError, s.cpuTemps);       // CPU package: amber at 80, red at 90
  showTemp($('memTemp'), s.memTemp, 70, 80, s.tempError, s.memTemps, memNoSensor(s)); // hottest stick: amber at 70, red at 80
  H('restart').hidden = !s.restartPending;
  H('restart').title = s.restartReason ? 'Waiting on: ' + s.restartReason : '';
  $('cpuV').textContent = s.cpu.toFixed(0) + '%';
  const dot = ' ' + String.fromCharCode(183) + ' ';
  $('cpuIcon').dataset.v = s.cpuVendor || '';
  $('cpuS').textContent = (s.cpuName ? s.cpuName + dot : '') + s.cores + ' logical processors';
  const memPct = 100 * s.memUsed / s.memTotal;
  $('memV').textContent = memPct.toFixed(0) + '%';
  $('memIcon').dataset.v = s.memVendor || '';
  $('memLogo').className = 'blogo' + (s.memVendor ? ' blogo-' + String(s.memVendor).replace(/[^a-z0-9-]/g, '') : '');   // another machine's /stats: [a-z0-9-] only
  $('memLogo').title = s.memLabel || '';
  $('memS').textContent = (s.memLabel ? s.memLabel + dot : '') + gb(s.memUsed) + ' / ' + gb(s.memTotal) + ' GB in use';
  // Hover: each stick's slot, maker, part number, size and the speed it runs at now.
  $('memS').title = (s.memSticks || []).map(m => m.slot + ': ' + [m.maker, m.part].filter(Boolean).join(' ') +
    ', ' + (m.size / 1073741824).toFixed(0) + ' GB' + (m.mts ? ', ' + m.mts + ' MT/s' : '')).join('\n');
  const wk = cardsFor(s.role);
  $('gpuIcon').dataset.v = s.gpuVendor || '';
  const t = s.gpuTemp;                // degrees C from nvidia-smi; amber at 80, red at 90
  $('gpuTemp').textContent = t == null ? '' : t + String.fromCharCode(176) + 'C';
  $('gpuTemp').className = 'temp' + (t >= 90 ? ' hot' : t >= 80 ? ' warn' : '');
  $('gpuV').textContent = s.hasGpu ? s.gpu.toFixed(0) + '%' : 'N/A';
  // Workstation: the card's name, then power, clock and fan on a second line (#175); and why the card is held back.
  const gl = gpuLines(s, wk.vram), badge = wk.vram ? gpuBadge(s.gpuLimits) : '';
  $('gpuS').textContent = gl.name; $('gpuS').title = gl.title;
  showKey($('gpuD'), gl.detailHtml);   // markup (the clock's colour, #176), set only when it changes so its hover stays
  $('gpuBadge').textContent = badge; $('gpuBadge').hidden = !badge;
  $('vramCard').hidden = !wk.vram;
  if (wk.vram) {
    const vt = vramTile(s);
    if (numOrNull(s.gpuPowerLimit) > 0) vs.gpuLimit = s.gpuPowerLimit;
    if (s.gpuMemTotal > 0) vs.vramMax = s.gpuMemTotal / 1073741824;
    vs.vramSpill = vt.spill;
    $('vramV').textContent = vt.value; $('vramS').textContent = vt.sub || '\u00a0'; $('vramCard').title = vt.title;
    $('vramBadge').textContent = vt.spill ? 'Spilling into RAM' : ''; $('vramBadge').hidden = !vt.spill;
  }
  $('netV').textContent = bits(s.rx + s.tx);
  $('netS').innerHTML = '<span class="key"><i style="background:var(--rx)"></i>Receive ' + bits(s.rx) +
    '</span><span class="key"><i style="background:var(--tx)"></i>Send ' + bits(s.tx) + '</span>';
  v.drawGraphs();
  renderMemDetail(s, $('memD'));
  renderTopCard($('topCard'), s);
  renderProcs(s, $);
  renderAiCard($('aiCard'), s);
  const gameEl = $('gameCard');   // the Game card (#140): Workstation only, hidden on a Server and when no game runs
  if (cardsFor(s.role).game) renderGameCard(gameEl, s, v.base); else if (gameEl) gameEl.hidden = true;
  v.renderDrives(s);
}
function size(b) {                  // bytes -> "931 GB" / "7.3 TB", counted in 1024s like Windows does
  const TB = 1099511627776, GB = 1073741824;
  return b >= TB ? (b / TB).toFixed(1) + ' TB' : (b / GB).toFixed(0) + ' GB';
}
// Disk speeds are in bytes per second (the convention for storage; network speeds use bits).
function speed(b) {                 // bytes per second -> "0 B/s", "812 KB/s", "12.3 MB/s"
  const u = ['B/s', 'KB/s', 'MB/s', 'GB/s']; let i = 0;
  b = b || 0;
  while (b >= 1024 && i < u.length - 1) { b /= 1024; i++; }
  return (i && b < 100 ? b.toFixed(1) : b.toFixed(0)) + ' ' + u[i];
}
// One fixed-width cell: label, value, and a color for how close it is to the drive's ceiling.
function ioCell(label, b, ceiling) {
  const share = b / ceiling;
  const cls = share >= 0.9 ? 'iohot' : share >= 0.7 ? 'iobusy' : b > 0 ? 'ioact' : '';   // red at 90%, amber at 70%
  return '<span class="' + cls + '"><i>' + label + '</i>' + speed(b) + '</span>';
}
// ioPeak: the view's fastest speed seen per drive this session; raises the ceiling if needed.
function ioCells(d, x, ioPeak) {
  if (!x) return '<div class="dio"></div>';
  ioPeak[d.letter] = Math.max(ioPeak[d.letter] || 0, x.r, x.w);
  const ceiling = Math.max(d.ceiling || 500e6, ioPeak[d.letter]);
  const hover = 'Read ' + speed(x.r) + ', write ' + speed(x.w) + '. Colors compare against about ' +
    Math.round(ceiling / 1e6) + ' MB/s, ' + (ceiling > (d.ceiling || 0) ? 'the fastest seen on this drive' :
    'typical for a ' + (d.kind || 'drive')) + ': amber at 70%, red at 90%.';
  return '<div class="dio" title="' + esc(hover) + '">' + ioCell('R', x.r, ceiling) + ioCell('W', x.w, ceiling) + '</div>';
}
// q: the view's element lookup; ioPeak: the view's fastest speeds (ioCells).
function renderDrives(s, q, ioPeak) {
  const $ = q, drives = s.drives || [], io = s.diskIO || {};
  $('driveCard').hidden = !drives.length;
  $('drives').innerHTML = drives.map(d => {
    const used = d.size - d.free, pct = d.size ? 100 * used / d.size : 0;
    const level = d.level === 'full' ? 'crit' : d.level === 'filling' ? 'warn' : '';   // the server decides the level
    const h = d.health || '', cls = h === 'Healthy' ? 'ok' : h === 'Warning' ? 'warn' : h === 'Unhealthy' ? 'bad' : 'unknown';
    const title = (d.disk ? d.disk + ': ' : '') + (h || 'health not reported');
    return '<div class="drive"><div class="dname"><b>' + esc(d.letter) + '</b><span>' + esc(d.label || 'Local Disk') + '</span></div>' +
      '<div class="bar ' + level + '"><i style="width:' + pct.toFixed(1) + '%"></i></div>' +
      '<div class="dsize">' + size(used) + ' / ' + size(d.size) + ' &middot; ' + pct.toFixed(0) + '%</div>' +
      '<div class="dhealth ' + cls + '" title="' + esc(title) + '">' + esc(h || 'Unknown') + '</div>' +
      ioCells(d, io[d.letter], ioPeak) + '</div>';
  }).join('');
}
// Text from other programs (show titles, player names) is escaped before it goes into the page.
const esc = t => String(t == null ? '' : t).replace(/[&<>"]/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;'})[c]);
const plural = (n, w) => n + ' ' + w + (n === 1 ? '' : 's');
// A count or measure from /stats as a number, 0 for anything else: another machine's /stats may hold anything (#128).
const num = v => Number(v) || 0;
// One muted line under a running process: a short summary, details on hover.
function detail(p, a) {
  if (!a) return '';
  let text = '', hover = [];
  const cores = p.coresUsed != null ? ' &middot; using ' + num(p.coresUsed).toFixed(1) + ' cores' : '';
  if (a.error) {
    // A running server that stops answering is a real problem (amber); setup differences stay quiet.
    text = (p.name === 'Valheim' ? 'Player count' : esc(p.name) + ' details') + ' unavailable (' + esc(a.error) + ')' +
      (p.name === 'Valheim' ? cores : '');
    if (a.alert) text = '<span class="warn">' + text + '</span>';
  }
  else if (p.name === 'Valheim') {
    const players = num(a.players), replyMs = num(a.replyMs), slow = replyMs >= 250;   // a sluggish reply suggests the game loop is struggling
    text = (players ? plural(players, 'player') : 'No players') +
      ' &middot; ' + (slow ? '<span class="warn">' : '') + 'responding in ' + replyMs + ' ms' + (slow ? '</span>' : '') + cores;
    hover = (Array.isArray(a.names) ? a.names : []).map(n => (n && n.name) + ' (' + since(num(n && n.minutes) * 60) + ')');
    if (players && !hover.length) hover = ['Player names not reported by the server'];
  }
  else if (p.name === 'Plex') {
    const streams = num(a.streams), transcoding = num(a.transcoding);
    text = streams ? plural(streams, 'stream') + ' &middot; ' +
      (transcoding ? transcoding + ' transcoding' : 'direct play') : 'No one watching';
    hover = (Array.isArray(a.items) ? a.items : []).filter(i => i && typeof i === 'object').map(i => i.user + ': ' + i.title + (plexDevice(i) ? ' on ' + plexDevice(i) : '') + ' (' + (i.playback || 'direct play') + ')');
  }
  if (!text) return '';
  return '<tr class="detail"><td colspan="6" title="' + hover.map(esc).join('&#10;') + '">' + text + '</td></tr>';
}
function renderProcs(s, $) {
  const pct = v => { v = num(v); return (v < 10 ? v.toFixed(1) : v.toFixed(0)) + '%'; };
  const rate = v => v == null ? 'n/a' : bits(num(v));
  const name = p => (p.icon ? '<i class="plogo plogo-' + String(p.icon).replace(/[^a-z0-9-]/g, '') + '"></i>' : '') + esc(p.name);   // another machine's /stats: escaped
  $('procs').innerHTML = (s.services || []).map(p => p.online
    ? '<tr><td>' + name(p) + '</td><td>' + pct(p.cpu) + '</td><td>' + pct(p.mem) + '</td><td>' +
      (s.hasGpu ? pct(p.gpu) : 'N/A') + '</td><td class="up">' + rate(p.tx) + '</td><td class="down">' + rate(p.rx) + '</td></tr>' +
      detail(p, (s.activity || {})[p.name])
    : '<tr><td>' + name(p) + '</td><td class="offline" colspan="5">Offline</td></tr>').join('');
  $('procCard').hidden = !cardsFor(s.role).proc || !(s.services || []).length;   // every process turned off in the config
  $('procNote').hidden = !s.netError;
  $('procNote').textContent = s.netError ? 'Per-process network unavailable: ' + s.netError + '.' : '';
}
// --- Alerts: a banner that slides down from the top, and a soft ding when sound is on.
// Browsers only play sound after someone has clicked or tapped the page, so the header
// button turns sound on (remembered in this browser), and after a reload one click
// anywhere on the page allows it again.
function soundFromStorage(storage) {
  try { return storage.getItem('srrvrr.sound') === '1'; } catch (e) { return false; }
}
function saveSound(storage, on) { try { storage.setItem('srrvrr.sound', on ? '1' : '0'); } catch (e) {} }
let audio = null, soundOn = soundFromStorage(store()), lastDing = 0;
const soundAllowed = () => !navigator.userActivation || navigator.userActivation.hasBeenActive;
function ding() {
  if (!soundOn || !soundAllowed() || Date.now() - lastDing < 500) return;   // several alerts at once: one ding
  lastDing = Date.now();
  try {
    audio = audio || new (window.AudioContext || window.webkitAudioContext)();
    if (audio.state === 'suspended') audio.resume();
    // One sine tone at 880 Hz that starts at once and fades out over about a second.
    const t = audio.currentTime, o = audio.createOscillator(), g = audio.createGain();
    o.type = 'sine'; o.frequency.value = 880;
    g.gain.setValueAtTime(0.0001, t);
    g.gain.exponentialRampToValueAtTime(0.15, t + 0.01);
    g.gain.exponentialRampToValueAtTime(0.0001, t + 1.1);
    o.connect(g); g.connect(audio.destination);
    o.start(t); o.stop(t + 1.2);
  } catch (e) {}
}
let armed = soundAllowed();          // false after a reload, until the page is clicked
function showSound() {
  $('sound').dataset.on = soundOn ? '1' : '';
  $('sound').lastChild.textContent = !soundOn ? 'Sound off' : armed ? 'Sound on' : 'Sound on: tap to allow';
}
$('sound').onclick = () => {
  if (!(soundOn && !armed)) {        // when sound is on but not yet allowed, this click only allows it
    soundOn = !soundOn;
    saveSound(store(), soundOn);
  }
  armed = true; showSound(); ding(); // a sample ding
};
document.addEventListener('click', () => { if (!armed) { armed = true; showSound(); } });
showSound();
// One 12-hour time for the whole page ("7:42 PM"; with withDate "Nov 6, 7:42 PM"), in the browser's own time zone
// (the tests pass one). Newer ICU puts a narrow no-break space before AM/PM: it becomes a plain space.
const SPACES = new RegExp('[\\u202f\\u00a0]', 'g');
function fmtTime(ms, timeZone, withDate) {
  if (typeof ms !== 'number') return '';
  const o = {hour: 'numeric', minute: '2-digit', hour12: true, timeZone: timeZone};
  if (withDate === 'weekday') { delete o.hour; delete o.minute; delete o.hour12; o.weekday = 'short'; }   // "Sun"
  else if (withDate === 'day') { delete o.hour; delete o.minute; delete o.hour12; o.year = 'numeric'; o.month = 'numeric'; o.day = 'numeric'; }   // the calendar day, to compare
  else if (withDate) { o.month = 'short'; o.day = 'numeric'; }
  try { return new Intl.DateTimeFormat('en-US', o).format(ms).replace(SPACES, ' '); } catch (e) { return ''; }
}
// A banner's lines with the time it happened as the last one.
const bannerLines = (lines, time, timeZone) => (lines || []).filter(Boolean).concat(fmtTime(time, timeZone)).filter(Boolean);
// The banner's clock: call it from a timer; it says true once the banner has been shown for `seconds` by the clock
// (Date.now), counted from the first call on which the page was not hidden. Hiding the page afterwards does not pause
// it, and counting calls would not do either, because browsers slow a background tab's timers. A banner that arrived
// while the page was hidden waits until the page is shown, but closes at most `maxSeconds` after it arrived whatever
// the browser reports: Firefox reports a minimized or fully covered window as hidden.
function bannerTicker(hidden, seconds, now, maxSeconds) {
  now = now || Date.now;
  const showMs = (seconds || 60) * 1000, maxMs = (maxSeconds || BANNER_MAX_SECONDS) * 1000;
  let created = now(), shown = null, last = created;
  return () => {
    const t = now();
    // The clock stepped back (a time sync): keep the time already counted instead of adding the step to the wait.
    if (t < last) { created -= last - t; if (shown !== null) shown -= last - t; }
    last = t;
    if (shown === null && !hidden()) shown = t;
    return (shown !== null && t - shown >= showMs) || t - created >= maxMs;
  };
}
// How long a banner stays: 15 minutes after the page first shows it, and at most 60 minutes after it arrived.
const BANNER_SECONDS = 900;
const BANNER_MAX_SECONDS = 3600;
// The "Clear all" button shows while 2 or more banners do; clearBanners calls each banner's close function once.
const clearAllVisible = n => n >= 2;
function clearBanners(list) { for (const close of list.slice()) close(); }
const openBanners = [];     // the close functions of the banners on screen, newest first
let clearAllButton = null;
function showClearAll() {
  if (!clearAllButton) {
    clearAllButton = document.createElement('button');
    clearAllButton.type = 'button';
    clearAllButton.className = 'clearall';
    clearAllButton.textContent = 'Clear all';
    clearAllButton.onclick = () => clearBanners(openBanners);
    $('toasts').appendChild(clearAllButton);
  }
  clearAllButton.hidden = !clearAllVisible(openBanners.length);
}
// A banner: title, a line or two of detail, the time it happened, and a close button. It closes by itself
// (see bannerTicker), so alerts that arrive in a background tab are still there when you come back.
// quiet: no ding (for small notes).
function notify(icon, title, lines, quiet, time) {
  const el = document.createElement('div');
  el.className = 'toast';
  el.innerHTML = (icon ? '<i class="plogo plogo-' + icon + '"></i>' : '') + '<div><b>' + esc(title) + '</b>' +
    bannerLines(lines, time).map(l => '<small>' + esc(l) + '</small>').join('') +
    '</div><button type="button" title="Dismiss" aria-label="Dismiss">&times;</button>';
  const ticker = bannerTicker(() => document.hidden, BANNER_SECONDS, Date.now, BANNER_MAX_SECONDS);
  const timer = setInterval(() => { if (ticker()) close(); }, 1000);
  ticker();   // a banner that arrives on screen starts its 15 minutes now, not at the first tick
  // immediate: take it off the page at once (the 4-banner limit) instead of fading it out.
  function close(immediate) {
    clearInterval(timer);
    const i = openBanners.indexOf(close);
    if (i >= 0) openBanners.splice(i, 1);
    showClearAll();
    if (immediate === true) { el.remove(); return; }
    el.classList.remove('show'); setTimeout(() => el.remove(), 400);
  }
  el.lastChild.onclick = () => close();
  openBanners.unshift(close);
  $('toasts').prepend(el);
  while (openBanners.length > 4) openBanners[openBanners.length - 1](true);
  showClearAll();
  requestAnimationFrame(() => requestAnimationFrame(() => el.classList.add('show')));
  if (!quiet) ding();
}
// --- Events are decided on the server (spec section 4). The page asks /stats?since=<the newest id it has seen> and
// shows a banner for each new event the server marks for one. The first answer only sets the starting point, so
// nothing old pops up when the page opens; while Maintenance is on, nothing shows and nothing dings.
const statsUrl = id => id == null ? '/stats' : '/stats?since=' + id;
// The newest id in a /stats answer (lastEventId or any event's id), never going backwards; null until there is one.
function nextSince(s, current) {
  let n = typeof current === 'number' ? current : null;
  const ids = ((s && s.events) || []).map(e => e && e.id);
  if (s) ids.push(s.lastEventId);
  for (const id of ids) if (typeof id === 'number' && (n == null || id > n)) n = id;
  return n;
}
const shouldBanner =(e, m) => !!(e && e.banner && !e.maintenance && !(m && m.on));
// One /stats answer -> the banners to show, the next `since`, whether to say some were skipped (more than 50 new
// events), and whether a logged event arrived (the Flagged list then reloads). Ids up to `current` were seen already.
// hostName: the peer's name, which its banners start with (bannerFor).
function takeEvents(s, current, hostName) {
  const next = nextSince(s, current), quiet = !!(s && s.maintenance && s.maintenance.on);
  if (current == null) return {since: next, banners: [], more: false, flagged: false};
  const seen = new Set();
  const fresh = ((s && s.events) || []).filter(e => e && typeof e.id === 'number' && e.id > current && !seen.has(e.id) && seen.add(e.id));
  return {since: next, banners: fresh.filter(e => shouldBanner(e, s.maintenance)).map(e => Object.assign(bannerFor(e, hostName), {time: e.time})),
    more: !!(s && s.eventsTruncated) && !quiet, flagged: fresh.some(e => e.logged)};
}
// Plex: the device a stream plays on, with the app when it differs (for the row's hover). Plex streams raise no
// alerts (#57: short episodes made them constant).
const plexDevice = i => !i.device ? i.app || '' : i.app && i.app !== i.device ? i.device + ' (' + i.app + ')' : i.device;
// Valheim: who joined or left (names when the server reports them), and how many are on now.
function playerBanner(d, up) {
  const who = [].concat(d.who || []), n = Math.abs(d.change) || 1;
  return {icon: 'valheim', title: (who.length ? who.join(', ') : n === 1 ? 'A player' : n + ' players') + (up ? ' joined' : ' left') + ' Valheim',
    lines: [(d.players ? plural(d.players, 'player') : 'No players') + ' online']};
}
const serviceIcon = n => n === 'Valheim' ? 'valheim' : n === 'Plex' ? 'plex' : '';
// An event -> {icon, title, lines} for its banner, and for its row in the Flagged list (types with no banner too).
// hostName (side by side, the peer's events): the title starts with that machine's name.
function bannerFor(e, hostName) {
  const b = eventBanner(e);
  if (hostName) b.title = hostName + ': ' + b.title;
  return b;
}
function eventBanner(e) {
  const d = (e && e.data) || {}, name = d.name || 'A service', drive = 'Drive ' + (d.letter || '');
  const b = (icon, title, lines) => ({icon: icon, title: title, lines: lines.filter(Boolean)});
  switch (e && e.type) {
    case 'player-join': return playerBanner(d, true);
    case 'player-leave': return playerBanner(d, false);
    case 'service-offline': return b(serviceIcon(name), name + ' went offline', ['It is no longer running.']);
    case 'service-back': return b(serviceIcon(name), name + ' is back online', ['It is running again.']);
    case 'query-stopped': return b(serviceIcon(name), name + ' stopped answering', ['It is running, but not answering status checks.', d.error && 'Reason: ' + d.error]);
    case 'query-back': return b(serviceIcon(name), name + ' is answering again', []);
    case 'drive-health': return b('', drive + ' health: ' + (d.health || 'unknown'), [d.was && 'It was ' + d.was + ' before.']);
    case 'drive-filling': return b('', drive + ' is ' + d.usedPercent + '% full', [d.freeGB + ' GB free']);
    case 'drive-full': return b('', drive + ' is almost full (' + d.usedPercent + '%)', [d.freeGB + ' GB free']);
    case 'drive-space-ok': return b('', drive + ' has space again', [d.freeGB + ' GB free']);
    case 'data-drive-missing': return b('', drive + ' is missing', ['Windows can no longer see it.', d.was && 'It was ' + d.was + ' before.']);
    case 'data-fallback': return b('', 'Saving to the local data folder', ['SRRVRR could not use its usual data folder.', d.reason]);
    case 'vram-spill': return b('', 'Video memory full: spilling into RAM', ['Work on the GPU will be slow']);
    case 'vram-spill-ended': return b('', 'Video memory no longer spilling', []);
    case 'share-found': return b('', 'The data folder is shared on the network', ['Other computers may be able to read or change its files.', d.reason]);
    case 'history-save-failed': return b('', 'Could not save the graph history', ['The live graphs still work.', d.error]);
    case 'ai-job-done': return b('', 'AI job finished', [(d.name || 'AI server') + ', took ' + aiMinutes(d.seconds || 0)]);
    case 'ai-stopped-answering': return b('', 'AI server stopped answering during a job', [d.name]);
    case 'game-start': return b('', 'Game started', []);
    case 'game-stop': return b('', 'Game ended', ['after ' + d.minutes + ' min']);
    case 'game-ai-vram': return b('', 'AI server is holding video memory',
      [(d.entries || []).map(x => x.name + ' ' + Number(x.holdsGb).toFixed(1) + ' GB').join(', ') + ' while a game runs']);
    case 'restart-pending': return b('', 'Windows is waiting to restart', [d.reason]);
    case 'sampler-error': return b('', 'A reading failed', [d.error]);
    case 'worker-stopped': return b('', 'A background task stopped', [d.name, d.error]);
    case 'maintenance-on': return b('', 'Maintenance turned on', []);
    case 'maintenance-off': return b('', 'Maintenance turned off', []);
    case 'valheim-start': return b('', 'Valheim start requested', [d.address]);
    case 'valheim-stop': return b('', 'Valheim stop requested', [d.address]);
    case 'valheim-control-refused': return b('', 'Valheim button refused (wrong token)', [d.address]);
    case 'started': return b('', 'SRRVRR started', [d.reason]);
    case 'stopped': return b('', 'SRRVRR stopped', [d.reason]);
    case 'crashed': return b('', 'SRRVRR stopped unexpectedly', [d.reason, d.exitCode ? 'exit code ' + d.exitCode : '']);
    case 'unclean-shutdown': return b('', 'SRRVRR was not closed cleanly', [d.reason]);
    case 'valheim-offline-unexpected': return b('', 'Valheim went offline and nobody stopped it', []);
  }
  return b('', String((e && e.type) || 'Event').replace(/-/g, ' '), []);
}
// --- Maintenance: a checkbox kept on the server, so it applies to every browser. "Maintenance until 3:30 PM" is in
// the browser's own time zone (the tests pass one).
function maintenanceText(m, timeZone) {
  if (!m || !m.on) return '';
  const t = fmtTime(m.untilMs, timeZone);
  return t ? 'Maintenance until ' + t : 'Maintenance on';
}
// The peer column's Maintenance line (side by side): words only, the control stays on the peer's own page.
function peerMaintText(m, timeZone) {
  if (!m || !m.on) return '';
  const t = fmtTime(m.untilMs, timeZone);
  return t ? 'Maintenance on until ' + t : 'Maintenance on';
}
function maintenanceError(status) {
  return status === 429 ? 'Too many changes, try again in a few seconds.'
    : status === 403 ? 'The server refused the change from this page (403).'
    : status === 400 ? 'The server did not accept the change (400).'
    : status ? 'Could not change Maintenance (error ' + status + ').' : 'Could not reach SRRVRR to change Maintenance.';
}
let maint = {on: false, untilMs: 0}, maintBusy = false;
function showMaint(m) {
  if (m) maint = m;
  if (maintBusy) return;              // a change is on its way: don't flip the box back meanwhile
  $('maintBox').checked = !!maint.on;
  $('maint').dataset.on = maint.on ? '1' : '';
  $('maintText').textContent = maintenanceText(maint) || 'Maintenance';
}
async function setMaintenance(on) {
  let err = '';
  maintBusy = true; $('maintBox').disabled = true;
  try {
    const r = await fetch('/maintenance', {method: 'POST', cache: 'no-store',
      headers: {'X-SRRVRR': '1', 'Content-Type': 'application/json'}, body: JSON.stringify({on: on})});
    if (r.ok) maint = await r.json(); else err = maintenanceError(r.status);
  } catch (e) { err = maintenanceError(0); }
  maintBusy = false; $('maintBox').disabled = false;
  $('maintErr').textContent = err; $('maintErr').hidden = !err;
  showMaint();
}
$('maintBox').onchange = () => setMaintenance($('maintBox').checked);
// --- Valheim Start and Stop (the server only, and only when ValheimControlToken is set): POST /valheim with the
// token, which this browser keeps after the first time. SRRVRR and Plex are never stopped by these.
const VALHEIM_TOKEN_KEY = 'srrvrrValheimToken';
function valheimMessage(status, action) {
  const what = action === 'stop' ? 'stop' : 'start';
  return status === 202 ? 'Valheim ' + what + ' requested. It can take a minute or two.'
    : status === 401 ? 'Wrong token. Press the button again to enter it.'
    : status === 409 ? 'A start or stop is still running. Wait for it to finish.'
    : status === 429 ? 'Too many requests, try again in a minute.'
    : status === 404 ? 'The Valheim buttons are off on this SRRVRR.'
    : status === 403 ? 'The server refused the request from this page (403).'
    : status ? 'Could not ' + what + ' Valheim (error ' + status + ').' : 'Could not reach SRRVRR.';
}
let valheimBusy = false;
async function valheimControl(action) {
  if (valheimBusy) return;
  const st = store();
  let token = st ? st.getItem(VALHEIM_TOKEN_KEY) : '';
  if (!token) {
    token = (window.prompt('Valheim control token (from ValheimControlToken in SRRVRR.config.psd1):') || '').trim();
    if (!token) return;
  }
  if (action === 'stop' && !window.confirm('Stop the Valheim server? Players will be disconnected. The world is saved first.')) return;
  valheimBusy = true; $('vStart').disabled = true; $('vStop').disabled = true;
  let status = 0;
  try {
    const r = await fetch('/valheim', {method: 'POST', cache: 'no-store',
      headers: {'X-SRRVRR': '1', 'X-SRRVRR-Token': token, 'Content-Type': 'application/json'}, body: JSON.stringify({action: action})});
    status = r.status;
  } catch (e) { status = 0; }
  if (st) { try { if (status === 401) st.removeItem(VALHEIM_TOKEN_KEY); else if (status === 202) st.setItem(VALHEIM_TOKEN_KEY, token); } catch (e) { /* storage blocked: asked again next time */ } }
  valheimBusy = false; $('vStart').disabled = false; $('vStop').disabled = false;
  $('vMsg').textContent = valheimMessage(status, action); $('vMsg').dataset.bad = status === 202 ? '' : '1'; $('vMsg').hidden = false;
}
$('vStart').onclick = () => valheimControl('start');
$('vStop').onclick = () => valheimControl('stop');
// --- The Flagged list: the logged events of the last 31 days (fewer if the logs are kept fewer), newest first.
const flaggedDays = keep => Math.min(31, keep >= 1 ? Math.floor(keep) : 31);
const SEVERITY = {flag: 'Error', warn: 'Warning', ok: 'OK', info: 'Info'};
const flaggedError = status => '<div class="ferr">Couldn\'t load the Flagged list' +
  (status === 400 ? ': the server didn\'t accept the request (400).' : status ? ' (error ' + status + ').' : '.') + '</div>';
function flaggedHtml(events, days, timeZone) {
  if (!Array.isArray(events)) return flaggedError(0);
  const list = events.filter(e => e && typeof e === 'object').sort((x, y) => (y.id || 0) - (x.id || 0));
  if (!list.length) return '<div class="fnone">Nothing flagged in the last ' + plural(days, 'day') + '.</div>';
  return list.slice(0, 100).map(e => {
    const sev = ['flag', 'warn', 'ok', 'info'].includes(e.severity) ? e.severity : 'info', t = bannerFor(e);
    return '<div class="frow"><span class="fsev ' + sev + '">' + SEVERITY[sev] + '</span><span class="ftime">' + esc(fmtTime(e.time, timeZone, true)) +
      '</span><span class="ftext" title="' + t.lines.map(esc).join('&#10;') + '">' + esc(t.title) +
      (e.maintenance ? ' <small>(during maintenance)</small>' : '') + '</span></div>';
  }).join('') + (list.length > 100 ? '<div class="fnone">and ' + (list.length - 100) + ' older</div>' : '');
}
// The view's Flagged list (its own machine's logged events).
async function loadFlagged(v, keep) {
  const days = flaggedDays(keep);
  try {
    const r = await viewFetch(v, '/events?days=' + days);
    v.q('flagged').innerHTML = r.ok ? flaggedHtml((await r.json()).events, days) : flaggedError(r.status);
  } catch (e) { v.q('flagged').innerHTML = flaggedError(0); }
}
// One /stats answer's events for one view: its banners, its cursor, its Flagged list and its markers. Maintenance and the
// Valheim buttons are the serving copy's own (v.local).
function showEvents(v, s) {
  const vs = v.state;
  if (editing) { ensureTileBars(); showTray(); }
  const name = v.local ? undefined : hostTitle(s);   // the peer's banners start with its name (SB5)
  const r = takeEvents(s, vs.eventSince, name);
  vs.eventSince = r.since;
  for (const b of r.banners) notify(b.icon, b.title, b.lines, false, b.time);
  if (r.more) notify('', (name ? name + ': ' : '') + 'More events than shown', ['Some alerts were skipped. The logged ones are in the Flagged list.'], true, Date.now());
  if (v.local && s.maintenance) showMaint(s.maintenance);
  if (v.local) $('valheimCtl').hidden = !s.valheimControl;
  else { const pm = v.h('peerMaint'), t = peerMaintText(s.maintenance); if (pm) { pm.textContent = t; pm.hidden = !t; } }   // the peer's Maintenance: words, no control (SB6)
  // The first answer gives how many days the logs keep, so the list loads then, and again when a logged event arrives.
  if (!vs.flaggedAsked || r.flagged) { vs.flaggedAsked = true; loadFlagged(v, s.logRetentionDays); }
  if (r.flagged) vs.eventsNew = true;          // stays set until a fetch starts, so an event inside the 10 s wait is fetched later
  const now = typeof s.ts === 'number' ? s.ts : Date.now();   // the clock for the throttle: the reading's, or this PC's
  if (eventsDue(vs.eventsFetchMs, now, vs.eventsOpened, vs.eventsNew) && !vs.eventsBusy) loadEvents(v, now);
}
// The last two days of events: one list for the summary line and the markers. A failed fetch keeps the last list and retries
// after 10 s.
async function loadEvents(v, nowMs) {
  const vs = v.state;
  vs.eventsFetchMs = nowMs; vs.eventsOpened = false; vs.eventsNew = false; vs.eventsBusy = true;
  try {
    const resp = await viewFetch(v, '/events?days=2');
    if (!resp.ok) throw new Error('HTTP ' + resp.status);
    const j = await resp.json();
    if (!j || !Array.isArray(j.events)) throw new Error('not an events answer');
    vs.events = j.events; v.drawGraphs();
  } catch (e) { vs.eventsNew = true; }
  finally { vs.eventsBusy = false; }
}
// The shared-memory line is amber only while spilling (spec section 3), the secondary colour otherwise.
function sharedLineVar(spilling) { return spilling ? '--warn' : '--muted'; }
// The page's time view, one for every machine view: the range, the zoom and where the mouse is over a graph.
// zoom: the {from, to} dragged out, or null. While it is set the view is that fixed window: live readings aren't merged
// into it and it isn't refetched when its end passes (rangeTick, viewRangeState). Back and the range buttons clear it.
// hoverFraction: where the mouse is over a graph, as a fraction of its width.
const time = {range: 'live', zoom: null, hoverFraction: null};
let views = [];                      // the machine views on the page: today one, the copy serving it
// drag: {v (the view it started in), el (its canvas), w, x0, x1, view (that view's range view)} while selecting.
let drag = null;
let drawPending = false;
// Mouse moves redraw at most once a frame.
function scheduleDraw() {
  if (drawPending) return;
  drawPending = true;
  requestAnimationFrame(() => { drawPending = false; drawGraphs(); });
}
// Every view's graphs. One view that can't be drawn (a peer's odd data) never stops the others, or the caller (a range change, a zoom).
function drawGraphs() {
  for (const v of views) {
    try { v.drawGraphs(); } catch (e) { console.error(e); }
  }
}
const GRAPHS = ['cpuC', 'memC', 'gpuC', 'netC', 'vramC', 'actC'];
// What one view's graphs show: {lines (name -> values), len, span, view (1h, 6h, 24h) or null, endMs (live: the newest second)}.
function shownLines(vs, time) {
  const range = time.range, rangeData = vs.rangeData, lastSecMs = vs.lastSecMs;
  const long = isLong(range), span = long ? Math.max(1, rangeData ? rangeData.count : 0) : range === 'live' ? 60 : 900;
  const lines = {};
  for (const n of LINES) lines[n] = long ? (rangeData && rangeData.series[n]) || [] : visibleSlice(vs.hist[n], span);
  const len = long ? (rangeData ? rangeData.count : 0) : lines.cpu.length;
  const view = long && rangeData ? rangeData.view : null;
  // mview: the time each point covers, in every range (the readout's view is null in Live and 15m): for the markers and the summary.
  const mview = view || (!long && len && lastSecMs ? {fromMs: lastSecMs - (len - 1) * 1000, toMs: lastSecMs + 1000, bucketMs: 1000} : null);
  return {lines, len, span, view, mview, endMs: lastSecMs};
}
// The point under the mouse (hover: the page's hover fraction), the same moment on every graph: {i, ms} or null.
function hoverPoint(sh, hover) {
  if (hover == null || !sh.len) return null;
  if (sh.view) { const i = pointAt(sh.view, sh.len, hover, 1); return {i, ms: sh.view.fromMs + i * sh.view.bucketMs}; }
  if (!sh.endMs) return null;
  const i = Math.max(0, Math.min(sh.len - 1, sh.len - 1 - Math.round((1 - hover) * (sh.span - 1))));
  return {i, ms: sh.endMs - (sh.len - 1 - i) * 1000};
}
// On top of a graph (draw clears it first): the hover line at point hoverIndex, and the drag selection {x0, x1} in px.
// Returns the marker groups it drew, {x (px), sev, titles (escaped)}, which the view keeps for the tooltip.
const MARKER_RADIUS = 5;   // px: markers this close are one, and the tooltip lists everything this close to the mouse
let mouse = null;          // where the mouse is over a graph: {v (its view), id, x (px in the graph), cx, cy (window)}; null elsewhere
function drawOverlay(c, o) {
  const r = devicePixelRatio || 1, w = c.clientWidth, h = c.clientHeight, g = c.getContext('2d');
  g.setTransform(r, 0, 0, r, 0, 0);
  if (o.selection) {
    const a = Math.min(o.selection.x0, o.selection.x1), b = Math.max(o.selection.x0, o.selection.x1);
    g.globalAlpha = .15; g.fillStyle = css('--text'); g.fillRect(a, 0, b - a, h); g.globalAlpha = 1;
    g.strokeStyle = css('--muted'); g.lineWidth = 1;
    for (const x of [a, b]) { g.beginPath(); g.moveTo(Math.round(x) + .5, 0); g.lineTo(Math.round(x) + .5, h); g.stroke(); }
  }
  const placed = [];
  if (o.markers && o.view && o.len && o.view.bucketMs > 0) {
    // Markers within the hover radius of each other are one: the highest severity's colour.
    const groups = groupMarkers(o.markers, m => Math.round(markerX(o.view, o.len, o.span, w, m.t)) + .5, MARKER_RADIUS);
    for (const gr of groups) {
      const col = o.colors[gr.sev], x = gr.x;
      g.strokeStyle = col; g.fillStyle = col; g.lineWidth = 1; g.globalAlpha = gr.sev === 'info' ? .5 : .85;
      g.beginPath(); g.moveTo(x, 0); g.lineTo(x, h); g.stroke();
      g.beginPath(); g.moveTo(x - 4, 0); g.lineTo(x + 4, 0); g.lineTo(x, 6); g.closePath(); g.fill(); g.globalAlpha = 1;
      placed.push(gr);
    }
  }
  if (o.hoverIndex != null && o.len) {
    const x = Math.round(w - (o.len - 1 - o.hoverIndex) * w / Math.max(o.span - 1, 1)) + .5;
    g.strokeStyle = o.colors.info; g.lineWidth = 1; g.beginPath(); g.moveTo(x, 0); g.lineTo(x, h); g.stroke();
    if (o.values && o.values.length) drawValueBox(g, o.values, x, w);
  }
  return placed;
}
// Graph ID: the values at the hovered point, one row each in its line's colour, in a box at the top of the graph beside the line.
function drawValueBox(g, values, x, w) {
  const pad = 4, rowH = 14, top = 4;
  g.font = '11px system-ui,sans-serif';
  const boxW = Math.ceil(Math.max(...values.map(v => g.measureText(v.text).width))) + pad * 2, boxH = values.length * rowH + pad * 2 - 2;
  const left = boxLeft(x, boxW, w, 8);
  g.fillStyle = css('--card'); g.strokeStyle = css('--border'); g.lineWidth = 1;
  g.fillRect(left, top, boxW, boxH); g.strokeRect(left + .5, top + .5, boxW - 1, boxH - 1);
  g.textBaseline = 'top';
  values.forEach((v, k) => { g.fillStyle = v.color; g.fillText(v.text, left + pad, top + pad + k * rowH); });
  g.textBaseline = 'alphabetic';
}
// Each line lined up by its end, for the readout and the hover boxes.
function alignedLines(sh) {
  const shown = {};
  // Each line is lined up by its end (the buffers can differ in length), and a line with no data at all isn't recorded here.
  for (const n of LINES) {
    const a = sh.lines[n];
    if (a.some(v => !missing(v))) { const al = []; for (let k = 0; k < sh.len; k++) al.push(a[a.length - (sh.len - k)]); shown[n] = al; }
  }
  return shown;
}
// The line under the header row: the values at the hovered moment (empty when the mouse is elsewhere). aligned: alignedLines(sh).
function showReadout(el, hp, sh, aligned) {
  const text = hp ? readoutText(aligned, hp.i, hp.ms, undefined, sh.view) : '';
  el.textContent = text; el.title = text;
}
const RANGE_LABEL = {live: 'Live', '15m': 'Last 15 min', '1h': 'Last 1 h', '6h': 'Last 6 h', '24h': 'Last 24 h'};
const nulls = n => { const a = []; for (let i = 0; i < n; i++) a.push(null); return a; };
// The summary line for the range on screen, from the points the graphs draw (each line lined up by its end) and the events.
// Only the four lines it names are lined up. Rebuilt only when its inputs change (the events, the range's data, a new reading,
// the range or zoom), not on every hover frame; the markers share the same cache.
const SUMMARY_LINES = ['cpu', 'gpuTemp', 'plexStreams', 'valheimPlayers'];
// The view's summary and markers (vs.wh), rebuilt only when their inputs change.
function whatHappened(sh, vs, time) {
  const mv = sh.mview, events = vs.events, range = time.range, zoom = time.zoom;
  let wh = vs.wh;
  if (wh.events !== events || wh.data !== vs.rangeData || wh.last !== vs.lastSecMs || wh.range !== range || wh.zoom !== zoom || wh.len !== sh.len ||
      wh.from !== (mv ? mv.fromMs : 0) || wh.to !== (mv ? mv.toMs : 0)) {
    wh = vs.wh = {events, data: vs.rangeData, last: vs.lastSecMs, range, zoom, len: sh.len, from: mv ? mv.fromMs : 0, to: mv ? mv.toMs : 0, markers: [], text: ''};
    if (mv && sh.len) {
      const lines = {};
      for (const n of SUMMARY_LINES) { const a = sh.lines[n]; if (a.length) lines[n] = nulls(Math.max(0, sh.len - a.length)).concat(a.slice(-sh.len)); }
      wh.text = summaryText(mv, lines, events, zoom ? null : RANGE_LABEL[range]);
      wh.markers = markersFor(events, mv.fromMs, mv.toMs);
    }
  }
  return wh;
}
function showSummary(el, text) {
  if (!text) { el.hidden = true; return; }
  if (el.textContent !== text) el.textContent = text;
  el.hidden = false;
}
// A key line: html (the page's own markup) set only when it changed; hidden when empty.
const keyHtml = new WeakMap();
function showKey(el, html) {
  if (keyHtml.get(el) !== html) { keyHtml.set(el, html); el.innerHTML = html; }
  el.hidden = !html;
}
// One view's graphs, readout and summary, at the page's range, zoom and hover.
function drawView(view) {
  const $ = view.q, vs = view.state, sh = shownLines(vs, time), span = sh.span, v = n => sh.lines[n];
  draw($('cpuC'), [{data: v('cpu'), color: css('--cpu'), fill: true}], 100, '', span);
  draw($('memC'), [{data: v('mem'), color: css('--mem'), fill: true}], 100, '', span);
  draw($('gpuC'), [{data: v('gpu'), color: css('--gpu'), fill: true}, {data: v('gpuTemp'), color: css('--warn'), dash: [4, 3]},
    {data: v('gpuPower').map(w => powerPercent(w, vs.gpuLimit)), color: css('--muted'), dash: [1, 3]}], 100, '', span);
  const netMax = niceMax(Math.max(0, ...v('rx').concat(v('tx')).filter(x => !missing(x))));
  draw($('netC'), [{data: v('rx'), color: css('--rx'), fill: true}, {data: v('tx'), color: css('--tx'), dash: [4, 3]}], netMax, bits(netMax), span);
  if (vs.vramMax > 0) draw($('vramC'), [{data: v('vram'), color: css('--gpu'), fill: true}, {data: v('vramShared'), color: css(sharedLineVar(vs.vramSpill)), dash: [4, 3]}], vs.vramMax, '', span);
  const actNames = activityNames(vs.serverLines, vs.lastActivity), act = activityShown(actNames);   // shown while the server watches Plex or Valheim, even when every reading failed
  $('actCard').hidden = !act;
  showKey($('gpuKey'), gpuKeyText(vs.serverLines));
  if (act) {
    showKey($('actS'), activityKeyHtml(actNames));
    const peak = Math.max(0, ...v('plexStreams').concat(v('plexTranscodes'), v('valheimPlayers')).filter(x => !missing(x))), amax = Math.max(4, peak);
    draw($('actC'), [{data: v('plexStreams'), color: css('--rx'), step: true}, {data: v('plexTranscodes'), color: css('--tx'), step: true},
      {data: v('valheimPlayers'), color: css('--gpu'), step: true}], amax, String(amax), span);
  }
  const hp = hoverPoint(sh, time.hoverFraction), what = whatHappened(sh, vs, time), markers = what.markers;
  const colors = {flag: css('--bad'), warn: css('--warn'), info: css('--muted')};   // looked up once for all the graphs
  showSummary(view.l('summary'), what.text);
  // Graph ID: the values in the hover box, each in the colour its line is drawn in.
  const aligned = hp ? alignedLines(sh) : null, lineVar = {cpu: '--cpu', mem: '--mem', gpu: '--gpu', gpuTemp: '--warn', gpuPower: '--muted',
    rx: '--rx', tx: '--tx', vram: '--gpu', vramShared: sharedLineVar(vs.vramSpill), plexStreams: '--rx', plexTranscodes: '--tx', valheimPlayers: '--gpu'};
  for (const id of GRAPHS) {
    if (id === 'vramC' && !(vs.vramMax > 0)) continue;
    if (id === 'actC' && !act) continue;
    const c = $(id), w = c.clientWidth;
    vs.markerXs[id] = drawOverlay(c, {hoverIndex: hp ? hp.i : null, len: sh.len, span: span, view: sh.mview, markers: markers, colors: colors,
      values: hp ? graphValues(id, aligned, hp.i).map(e => ({text: e.text, color: css(lineVar[e.line])})) : [],
      selection: drag ? {x0: drag.x0 / drag.w * w, x1: drag.x1 / drag.w * w} : null});
  }
  showReadout(view.l('readout'), hp, sh, aligned);
  showMarkerTip();   // the markers may have moved under a still mouse: the tip follows them, or goes
}
// --- The range buttons: Live, 15m, 1h, 6h and 24h (the page's), and each view's loading note.
function showRange() {
  const range = time.range;
  for (const b of document.querySelectorAll('#range button')) b.setAttribute('aria-pressed', String(b.dataset.r === range));
  for (const v of views) showRangeNote(v);
  document.body.classList.toggle('zoomable', isLong(range));
  $('zoomBack').hidden = !time.zoom; $('zoomBack').textContent = 'Back to ' + range;
}
function showRangeNote(v) {
  const vs = v.state, range = time.range, el = v.l('rangeNote');
  const failing = isLong(range) && vs.rangeFails >= 2;
  el.textContent = failing ? 'Couldn\'t load the ' + range + ' history, retrying' : 'Loading earlier history...';
  el.hidden = !(failing || (isLong(range) && vs.rangeData && vs.rangeData.loading));
}
// Asks the view's server for the chosen long range; an answer for a range no longer chosen is dropped.
// nowMs -1: the page has no server time yet; the first reading fills it in.
async function loadRange(v, nowMs) {
  const vs = v.state, asked = vs.rangeAsked, r = time.range;
  if (!isLong(r)) return;
  vs.rangeFetchMs = nowMs; vs.rangeBusy = true;
  try {
    const resp = await viewFetch(v, historyUrl(r, time.zoom));
    if (!resp.ok) throw new Error('HTTP ' + resp.status);
    const j = await resp.json();
    if (!j || j.version !== 2 || !j.lines || typeof j.lines !== 'object') throw new Error('not a version 2 answer');
    if (asked !== vs.rangeAsked) return;
    vs.serverLines = serverLinesOf(j);
    const series = {};
    for (const n of Object.keys(j.lines || {})) if (Array.isArray(j.lines[n])) series[n] = j.lines[n].slice();
    const count = Math.max(0, ...Object.keys(series).map(n => series[n].length));
    vs.rangeData = {view: {fromMs: j.fromMs, toMs: j.toMs, bucketMs: j.bucketMs}, serverToMs: j.toMs, series, count, loading: !!j.loading};
    vs.rangeFails = 0; showRange(); v.drawGraphs();
  } catch (e) { if (asked === vs.rangeAsked) { vs.rangeFails++; showRange(); } }
  finally { if (asked === vs.rangeAsked) vs.rangeBusy = false; }
}
const stale = d => d ? Object.assign({}, d, {stale: true}) : null;   // drawn until the new answer comes, then replaced
// A range button (or Back): the page's time view changes, and every view starts that range again.
function chooseRange(r) {
  const same = r === time.range, zoomed = !!time.zoom;
  time.range = r; time.zoom = null;
  for (const v of views) {
    const vs = v.state, keep = same ? (zoomed ? vs.preZoom : vs.rangeData) : null;   // Back and the same button keep their graphs drawn; another range starts empty
    vs.preZoom = null; vs.rangeData = stale(keep); vs.rangeFails = 0; vs.rangeAsked++; vs.rangeBusy = false; vs.rangeFetchMs = null;
    vs.eventsOpened = true;   // the next reading fetches the events
  }
  mouse = null; $('markTip').hidden = true; saveRange(store(), time.range); showRange(); drawGraphs();
  for (const v of views) if (rangeFetchDue(viewRangeState(time, v.state), v.state.lastTs)) loadRange(v, v.state.lastTs || -1);
}
// A drag on a graph (1h, 6h, 24h) asks every view for just that window.
function startZoom(z) {
  const first = !time.zoom;
  time.zoom = z;
  for (const v of views) {
    const vs = v.state;
    if (first) vs.preZoom = vs.rangeData;
    vs.rangeData = stale(vs.rangeData); vs.rangeFails = 0; vs.rangeAsked++; vs.rangeBusy = false; vs.rangeFetchMs = null;
  }
  mouse = null; $('markTip').hidden = true; showRange(); drawGraphs();
  for (const v of views) loadRange(v, v.state.lastTs || -1);
}
$('zoomBack').onclick = () => chooseRange(time.range);
// The one tooltip for the markers: the titles of the markers within 5 px of the mouse (they are escaped when markersFor builds
// them). Called on a mouse move and after every redraw, so it stays while the mouse is still and its markers are redrawn.
function showMarkerTip() {
  const tip = $('markTip'), html = mouse && !drag ? markerTipAt(mouse.v.state.markerXs[mouse.id], mouse.x, MARKER_RADIUS) : null;
  if (!html) { tip.hidden = true; return; }
  if (tip.dataset.h !== html) { tip.dataset.h = html; tip.innerHTML = html; }
  tip.hidden = false;
  const pos = tipPosition(mouse.cx, mouse.cy, tip.offsetWidth, tip.offsetHeight, innerWidth, innerHeight);
  tip.style.left = pos.left + 'px'; tip.style.top = pos.top + 'px';
}
// The mouse on one view's graphs: hover on every graph, and the drag.
function wireGraphs(v) {
  for (const id of GRAPHS) {
    const c = v.q(id);
    c.addEventListener('mousemove', e => {
      const b = c.getBoundingClientRect(); time.hoverFraction = b.width > 0 ? Math.max(0, Math.min(1, (e.clientX - b.left) / b.width)) : null;
      mouse = {v, id, x: e.clientX - b.left, cx: e.clientX, cy: e.clientY}; showMarkerTip(); scheduleDraw();
    });
    c.addEventListener('mouseleave', () => { time.hoverFraction = null; mouse = null; $('markTip').hidden = true; scheduleDraw(); });
    c.addEventListener('mousedown', e => {
      const rd = v.state.rangeData;
      if (e.button !== 0 || !isLong(time.range) || !rd || rd.stale || !rd.view || !(rd.view.toMs > rd.view.fromMs)) return;
      const b = c.getBoundingClientRect(), x = Math.max(0, Math.min(b.width, e.clientX - b.left));
      drag = {v, el: c, w: b.width, x0: x, x1: x, view: rd.view}; e.preventDefault(); drawGraphs();
    });
  }
}
document.addEventListener('mousemove', e => {
  if (!drag) return;
  if (e.buttons === 0) { drag = null; scheduleDraw(); return; }   // released outside the window: no mouseup came, so cancel
  drag.x1 = Math.max(0, Math.min(drag.w, e.clientX - drag.el.getBoundingClientRect().left)); scheduleDraw();
});
document.addEventListener('mouseup', () => {
  if (!drag) return;
  const d = drag, z = zoomWindow(d.view, d.x0, d.x1, d.w);
  drag = null;
  if (z) startZoom(z); else drawGraphs();
});
// --- The server keeps 15 minutes of readings, so a new page (or one coming back after a lost connection) starts
// with full graphs. A second with no reading (SRRVRR stopped, or the page lost touch) is a gap in the line.
async function loadHistory(v) {
  const vs = v.state;
  try {
    const j = await (await viewFetch(v, '/history')).json(), h = fillFromHistory(j);
    vs.serverLines = serverLinesOf(j);
    for (const n of LINES) vs.hist[n] = h[n];
    vs.lastSecMs = h.newestMs || 0;
  } catch (e) {}
}
// One /stats reading into a view's buffers (vs: newViewState()).
function pushReading(s, vs) {
  const sec = Math.floor(s.ts / 1000) * 1000, hist = vs.hist, lastSecMs = vs.lastSecMs;
  if (lastSecMs && sec <= lastSecMs) return;                       // already in the history
  const skipped = lastSecMs ? Math.min(N, Math.round((sec - lastSecMs) / 1000) - 1) : 0;
  for (let i = 0; i < skipped; i++) for (const n of LINES) push(hist[n], null);
  const lv = liveValues(s);
  for (const n of LINES) push(hist[n], lv[n]);
  vs.lastSecMs = sec;
}
async function tick(v) {
  const vs = v.state, H = v.h;
  let read = false;                  // the peer: its /stats was read, so a failure after this is in drawing it
  try {
    const s = await (await viewFetch(v, statsUrl(vs.eventSince))).json();
    read = true;
    if (v.local && typeof s.peerUrl === 'string' && s.peerUrl && !peerAdded) addPeer(s.peerUrl);   // side by side: this copy names a peer
    vs.failures = 0;
    if (v.colBtn) v.colBtn.textContent = hostTitle(s);
    if (shouldRefetchHistory(vs.wasDown, true) || needsHistory(vs.lastSecMs, s.ts)) await loadHistory(v);
    vs.wasDown = false;
    const fresh = !!s.ready && s.ts !== vs.lastTs;
    if (fresh) { vs.lastTs = s.ts; pushReading(s, vs); }
    const rt = rangeTick({range: time.range, zoom: time.zoom, data: vs.rangeData, inFlight: vs.rangeBusy, lastFetchMs: vs.rangeFetchMs}, s, fresh);
    vs.rangeData = rt.data; vs.rangeFetchMs = rt.lastFetchMs;
    if (fresh) v.render(s);
    if (rt.fetch) loadRange(v, s.ts);
    showEvents(v, s);
    H('status').className = s.error ? 'bad' : '';
    H('status').textContent = s.error ? 'Counter error: ' + s.error : (s.ready ? 'Live \u00b7 updates every second' : 'Starting\u2026');
    if (!v.local) v.root.classList.toggle('stale', peerStale(vs.failures));
  } catch (e) {
    if (!v.local) v.root.classList.toggle('stale', peerStale(vs.failures + 1));   // the numbers shown are old: dimmed until the next good read
    if (!v.local && read) {
      // The peer answered but its answer couldn't be drawn: not down, so no history refetch; tried again in 5 s.
      vs.failures++;
      H('status').className = 'bad';
      H('status').textContent = peerDrawText((v.colBtn && v.colBtn.textContent) || v.base);
      setTimeout(() => tick(v), pollDelayMs(vs.failures));
      return;
    }
    vs.wasDown = true; vs.failures++;
    H('status').className = 'bad';
    // The peer: a refusal (no CORS for this origin), a dead copy and a hang (8 s) look alike to the page, so one message.
    H('status').textContent = v.local ? 'Disconnected, retrying\u2026' : peerDownText(v.base, location.origin);
  }
  setTimeout(() => tick(v), v.local ? 500 : pollDelayMs(vs.failures));   // the local view keeps its v1.1.0 pace
}
// A machine view: one machine's state, read from base ('' for the copy serving the page), drawn into root (its tiles,
// cloned from <template id="tiles">), hdr (its name, status, uptime, version and restart) and lines (its loading note,
// readout and summary). Elements are found by data-k within those, never by id. local: the copy serving the page (the
// tab title, Maintenance and the Valheim buttons are its own).
function makeView(o) {
  const tpl = document.getElementById('tiles');
  if (tpl && tpl.content) o.root.appendChild(tpl.content.cloneNode(true));
  const find = (el, n) => el.querySelector('[data-k="' + n + '"]');
  const v = {base: o.base || '', root: o.root, hdr: o.hdr, lines: o.lines || o.hdr, local: !!o.local, state: newViewState()};
  v.q = n => find(v.root, n);
  v.h = n => find(v.hdr, n);         // hdr and lines move into the local column's header when a peer is added
  v.l = n => find(v.lines, n);
  v.render = s => renderStats(v, s);
  v.drawGraphs = () => drawView(v);
  v.renderDrives = s => renderDrives(s, v.q, v.state.ioPeak);
  v.hover = f => { time.hoverFraction = f; drawGraphs(); };   // the page's hover position, at a fraction of the width (null: none), drawn in every view (SB3)
  v.start = () => loadHistory(v).then(() => tick(v));
  wireGraphs(v);
  return v;
}
// --- Arranging the page (v1.0.0): each browser keeps its own layout: the order of the tiles, each one half or wide
// width, and which the user has hidden. These are pure functions (tests/js/layout.test.js); the DOM part follows below.
const LAYOUT_KEY = 'srrvrr.layout';
const LAYOUT_TILES = [
  {id: 'cpu', size: 'half', label: 'CPU'}, {id: 'mem', size: 'half', label: 'Memory'}, {id: 'gpu', size: 'half', label: 'GPU'},
  {id: 'vram', size: 'half', label: 'Video memory'}, {id: 'net', size: 'half', label: 'Network'},
  {id: 'game', size: 'wide', label: 'Game'}, {id: 'activity', size: 'wide', label: 'Activity'}, {id: 'ai', size: 'wide', label: 'AI server'}, {id: 'top', size: 'wide', label: 'Top programs'},
  {id: 'procs', size: 'wide', label: 'Processes'}, {id: 'storage', size: 'wide', label: 'Storage'}, {id: 'flagged', size: 'wide', label: 'Flagged'},
];
const layoutDefault = id => LAYOUT_TILES.find(t => t.id === id);
const layoutOf = tiles => ({v: 1, tiles: tiles.map(t => ({id: t.id, size: t.size, hidden: !!t.hidden}))});
// Whatever was saved -> a layout that is always usable: unknown and repeated ids dropped, bad values replaced by the
// tile's defaults. A tile missing from it (one a later version added) goes straight after the nearest tile before it in
// the default order, or first when the layout has none of those (#154). Anything unreadable gives the default.
function normalizeLayout(raw) {
  let doc = raw;
  if (typeof raw === 'string') { try { doc = raw.length > 20000 ? null : JSON.parse(raw); } catch (e) { doc = null; } }
  const out = [], seen = {};
  if (doc && typeof doc === 'object' && doc.v === 1 && Array.isArray(doc.tiles)) {
    for (const t of doc.tiles) {
      const d = t && typeof t === 'object' ? layoutDefault(t.id) : null;
      if (!d || seen[d.id]) continue;
      seen[d.id] = true;
      out.push({id: d.id, size: t.size === 'half' || t.size === 'wide' ? t.size : d.size, hidden: t.hidden === true});
    }
  }
  LAYOUT_TILES.forEach((d, di) => {
    if (seen[d.id]) return;
    let at = 0;
    for (let i = di - 1; i >= 0; i--) {
      const k = out.findIndex(t => t.id === LAYOUT_TILES[i].id);
      if (k >= 0) { at = k + 1; break; }
    }
    out.splice(at, 0, {id: d.id, size: d.size, hidden: false});
  });
  return layoutOf(out);
}
function shiftTile(layout, id, delta) {
  const tiles = layout.tiles.slice(), i = tiles.findIndex(t => t.id === id);
  if (i < 0 || !Number.isFinite(delta)) return layout;
  const j = Math.max(0, Math.min(tiles.length - 1, i + Math.trunc(delta)));
  if (j === i) return layout;
  tiles.splice(j, 0, tiles.splice(i, 1)[0]);
  return layoutOf(tiles);
}
// Moves a tile to just before another (null: to the end).
function moveTileBefore(layout, id, beforeId) {
  const tiles = layout.tiles.slice(), i = tiles.findIndex(t => t.id === id);
  if (i < 0 || id === beforeId) return layout;
  const moved = tiles.splice(i, 1)[0];
  const j = beforeId === null ? tiles.length : tiles.findIndex(t => t.id === beforeId);
  if (j < 0) return layout;
  tiles.splice(j, 0, moved);
  return layoutOf(tiles);
}
function setTileSize(layout, id, size) {
  if (size !== 'half' && size !== 'wide') return layout;
  return layoutOf(layout.tiles.map(t => (t.id === id ? Object.assign({}, t, {size: size}) : t)));
}
function setTileHidden(layout, id, hidden) {
  if (typeof hidden !== 'boolean') return layout;
  return layoutOf(layout.tiles.map(t => (t.id === id ? Object.assign({}, t, {hidden: hidden}) : t)));
}
// The tiles the user has hidden that the page would otherwise show: present(id) says whether the code shows the tile.
function trayItems(layout, present) {
  return layout.tiles.filter(t => t.hidden && present(t.id)).map(t => ({id: t.id, label: layoutDefault(t.id).label}));
}
function loadLayout(storage) {
  try { return normalizeLayout(storage ? storage.getItem(LAYOUT_KEY) : null); } catch (e) { return normalizeLayout(null); }
}
function saveLayout(storage, layout) {
  try { storage.setItem(LAYOUT_KEY, JSON.stringify(layout)); return true; } catch (e) { return false; }
}
// The DOM part: tiles are found by data-tile; the user's hide flag is data-user-hidden, kept apart from the page's own
// "hidden" attribute (which the readings set), so a tile shows only when both allow it.
let layout = loadLayout(store()), editing = false, dragId = null, dragStart = null;
// One layout for every view: a tile's element in each view that has it.
const tileEls = id => views.map(v => v.root.querySelector('[data-tile="' + id + '"]')).filter(Boolean);
// Whether the page itself would show a tile, whatever the user chose (a tile the readings hide has nothing to show).
const tileShown = id => tileEls(id).some(el => !el.hidden);
function applyLayout() {
  for (const v of views) {
    for (const t of layout.tiles) {
      const el = v.root.querySelector('[data-tile="' + t.id + '"]');
      if (!el) continue;
      v.root.appendChild(el);
      el.dataset.size = shownTileSize(t.size, twoCols);   // in two columns every tile is full width (SB8)
      if (t.hidden) el.setAttribute('data-user-hidden', ''); else el.removeAttribute('data-user-hidden');
    }
  }
}
function layoutMessage(text) { $('editMsg').textContent = text; $('editMsg').hidden = !text; }
// Takes a new layout: saves it, shows it, and redraws the graphs now (a resized tile must not wait for the next reading).
function changeLayout(next, save) {
  if (next === layout) return;
  layout = next;
  if (save !== false) layoutMessage(saveLayout(store(), layout) ? '' : 'Can\'t save the layout in this browser; it lasts until this page closes.');
  applyLayout(); ensureTileBars(); showTray(); scheduleDraw();
}
// Up and Down step over tiles the page isn't showing, so one press always moves the tile past a visible one.
function stepTile(id, dir) {
  const list = layout.tiles.filter(t => !t.hidden && tileShown(t.id)), i = list.findIndex(t => t.id === id), j = i + dir;
  if (i < 0 || j < 0 || j >= list.length) return;
  if (dir < 0) { changeLayout(moveTileBefore(layout, id, list[j].id)); return; }
  const after = layout.tiles.findIndex(t => t.id === list[j].id) + 1;
  changeLayout(moveTileBefore(layout, id, after < layout.tiles.length ? layout.tiles[after].id : null));
}
// The edit handles are in the local column only; the layout they change applies to every column.
const editTileEls = id => views.filter(v => v.local).map(v => v.root.querySelector('[data-tile="' + id + '"]')).filter(Boolean);
function ensureTileBars() {
  if (!editing) return;
  for (const t of layout.tiles) for (const el of editTileEls(t.id)) {
    if (el.querySelector(':scope > .tilebar')) continue;
    const bar = document.createElement('div');
    bar.className = 'tilebar';
    bar.innerHTML = '<span class="thandle" title="Drag to move" role="img" aria-label="Drag handle">::</span><span class="tname"></span>' +
      '<button type="button" data-a="up" aria-label="Move earlier" title="Move earlier">&uarr;</button>' +
      '<button type="button" data-a="down" aria-label="Move later" title="Move later">&darr;</button>' +
      '<button type="button" data-a="size" class="tsize"></button>' +
      '<button type="button" data-a="hide" title="Hide this tile">Hide</button>';
    bar.querySelector('.tname').textContent = layoutDefault(t.id).label;
    el.insertBefore(bar, el.firstChild);
  }
  for (const t of layout.tiles) for (const el of editTileEls(t.id)) {
    const b = el.querySelector(':scope > .tilebar .tsize');
    if (b) { b.textContent = t.size === 'wide' ? 'Size: wide' : 'Size: half'; b.title = t.size === 'wide' ? 'Make this tile half width' : 'Make this tile full width'; }
  }
}
function showTray() {
  const items = trayItems(layout, tileShown);
  $('tray').hidden = !editing || !items.length;
  $('tray').innerHTML = 'Hidden tiles: ' + items.map(i => '<span>' + i.label + '<button type="button" data-show="' + i.id + '">Show</button></span>').join(' ');
}
function enterEdit() {
  editing = true; document.body.classList.add('editing'); $('editBar').hidden = false; $('editBtn').hidden = true;
  // The handles are in the local column only: with one column shown and it the peer's, show (and remember) the local one.
  if (peerView && !twoCols && shownCol !== 'local') { chosenCol = 'local'; saveColumn(store(), 'local'); applyColumns(true); }
  layoutMessage(''); ensureTileBars(); showTray();
}
function leaveEdit() {
  editing = false; dragId = null; document.body.classList.remove('editing'); $('editBar').hidden = true; $('editBtn').hidden = false; $('tray').hidden = true;
  for (const v of views) for (const bar of v.root.querySelectorAll('.tilebar')) bar.remove();
}
function resetLayout() {
  if (!window.confirm('Put every tile back in its original place, size and visibility?')) return;
  try { const st = store(); if (st) st.removeItem(LAYOUT_KEY); } catch (e) { /* storage blocked: nothing saved to remove */ }
  changeLayout(normalizeLayout(null), false); layoutMessage('');
}
$('editBtn').onclick = enterEdit;
$('editDone').onclick = leaveEdit;
$('editReset').onclick = resetLayout;
// The tile bars' buttons, in every view (wired to each view's root at the start).
function onTileBarClick(e) {
  const b = e.target.closest && e.target.closest('.tilebar button');
  const el = b && b.closest('[data-tile]');
  if (!el) return;
  const id = el.dataset.tile, a = b.dataset.a, t = layout.tiles.find(x => x.id === id);
  if (a === 'up') stepTile(id, -1);
  else if (a === 'down') stepTile(id, 1);
  else if (a === 'size') changeLayout(setTileSize(layout, id, t.size === 'wide' ? 'half' : 'wide'));
  else if (a === 'hide') changeLayout(setTileHidden(layout, id, true));
}
$('tray').addEventListener('click', e => {
  const id = e.target.dataset && e.target.dataset.show;
  if (id) changeLayout(setTileHidden(layout, id, false));
});
// Dragging by the handle (pointer events: mouse, pen and touch): the tile follows the pointer through the grid, and the
// order is saved when the pointer is let go. Escape puts it back where it was.
function onHandleDown(e) {
  const h = e.target.closest && e.target.closest('.thandle');
  const el = h && h.closest('[data-tile]');
  if (!el || !editing) return;
  dragId = el.dataset.tile; dragStart = layout; el.classList.add('dragging');
  try { h.setPointerCapture(e.pointerId); } catch (err) { /* no capture: the move events still arrive over the page */ }
  e.preventDefault();
}
document.addEventListener('pointermove', e => {
  if (!dragId) return;
  const under = document.elementFromPoint(e.clientX, e.clientY);
  const target = under && under.closest && under.closest('[data-tile]');
  if (!target || target.dataset.tile === dragId || !views.some(v => v.root.contains(target))) return;
  const r = target.getBoundingClientRect();
  const before = !twoCols && r.width < innerWidth * 0.6 ? e.clientX < r.left + r.width / 2 : e.clientY < r.top + r.height / 2;   // side by side: left or right half; full width: top or bottom half
  const i = layout.tiles.findIndex(t => t.id === target.dataset.tile), nextId = i + 1 < layout.tiles.length ? layout.tiles[i + 1].id : null;
  changeLayout(moveTileBefore(layout, dragId, before ? target.dataset.tile : nextId), false);
});
function endDrag(cancel) {
  if (!dragId) return;
  for (const el of tileEls(dragId)) el.classList.remove('dragging');
  dragId = null;
  if (cancel) { layout = dragStart; applyLayout(); ensureTileBars(); showTray(); scheduleDraw(); return; }
  layoutMessage(saveLayout(store(), layout) ? '' : 'Can\'t save the layout in this browser; it lasts until this page closes.');
}
document.addEventListener('pointerup', () => endDrag(false));
document.addEventListener('pointercancel', () => endDrag(true));
document.addEventListener('keydown', e => { if (e.key === 'Escape' && dragId) endDrag(true); });
// --- Side by side (#128): when this copy's /stats names a peer (PeerUrl), the page shows two columns, this machine first.
// The pure helpers first (tests/js/sidebyside.test.js), then the page part.
const COLUMN_KEY = 'srrvrr.column', PEER_TIMEOUT_MS = 8000, TWO_COLUMNS_PX = 900;
// Two columns from 900 CSS px with a peer; below that one, the remembered one ('local' for anything else or no peer).
function columnLayout(width, hasPeer, remembered) {
  return {two: !!hasPeer && width >= TWO_COLUMNS_PX, shown: hasPeer && (remembered === 'local' || remembered === 'peer') ? remembered : 'local'};
}
function columnFromStorage(storage) { try { return storage.getItem(COLUMN_KEY); } catch (e) { return null; } }
function saveColumn(storage, c) { try { storage.setItem(COLUMN_KEY, String(c)); } catch (e) {} }
// The peer column's status when its copy can't be read: its address, and the origin to add to its PeerOrigins.
function peerDownText(peerUrl, pageOrigin) {
  return "Can't read " + peerUrl + '. Check that SRRVRR is running there and that its PeerOrigins lists ' + pageOrigin + '.';
}
// The peer column's status when its copy answered but the answer couldn't be drawn (name: its name or address).
const peerDrawText = name => name + " answered but couldn't be drawn.";
// The peer's column shows old numbers while its reads fail (from the first failure to the next good read): dimmed.
const peerStale = failures => failures > 0;
// The peer's next /stats: the normal pace after a success, every 5 s while it fails.
const pollDelayMs = failures => failures ? 5000 : 500;
// A tile's width as shown: its saved size in one column, full width in two.
const shownTileSize = (size, two) => two ? 'wide' : size;
let peerView = null, peerAdded = false, twoCols = false, chosenCol = null, shownCol = 'local';
// The two columns and the peer's view. The local column's header is the colhead template with the page header's own fields
// (they keep their ids) in its slots; the peer's is the template as it is (data-k only). Runs at most once, even if it
// fails part way (peerAdded).
function addPeer(peerUrl) {
  if (peerAdded) return;
  peerAdded = true;
  const local = views[0], main = local.root, tpl = $('colhead');
  if (!tpl || !tpl.content || !main) return;
  const head = () => tpl.content.firstElementChild.cloneNode(true);
  const lh = head();
  for (const k of ['host', 'uptime', 'version', 'restart', 'status', 'rangeNote', 'readout', 'summary']) {
    const slot = lh.querySelector('[data-k="' + k + '"]');
    if (slot && $(k)) slot.replaceWith($(k));
  }
  // Maintenance and the Valheim buttons act on this machine, so they sit in its column's header (SB6), ids kept.
  const ctl = lh.querySelector('[data-k="controls"]');
  for (const id of ['maint', 'maintErr', 'valheimCtl', 'vMsg']) if (ctl && $(id)) ctl.appendChild($(id));
  $('lines').hidden = true;
  const sw = document.createElement('div'), cols = document.createElement('div');
  sw.id = 'colSwitch'; sw.setAttribute('role', 'group'); sw.setAttribute('aria-label', 'Machine shown');
  cols.id = 'cols';
  main.parentNode.insertBefore(sw, main); main.parentNode.insertBefore(cols, main);
  const column = (c, hd, root) => {
    const col = document.createElement('div');
    col.className = 'col'; col.dataset.col = c; root.classList.add('vroot');
    col.appendChild(hd); col.appendChild(root); cols.appendChild(col);
    const b = document.createElement('button');
    b.type = 'button'; b.dataset.c = c;
    b.onclick = () => { chosenCol = c; saveColumn(store(), c); if (c === 'peer' && editing) leaveEdit(); applyColumns(true); };   // the peer column has no handles: leave editing
    sw.appendChild(b);
    return b;
  };
  const ph = head(), proot = document.createElement('div');
  local.hdr = lh; local.lines = lh;
  local.colBtn = column('local', lh, main);
  local.colBtn.textContent = $('host').textContent;
  const peerBtn = column('peer', ph, proot);
  peerView = makeView({base: peerUrl, root: proot, hdr: ph, local: false});
  peerView.colBtn = peerBtn;
  peerBtn.textContent = peerView.h('host').textContent = peerUrl.replace(/^https?:\/\//, '');   // until its /stats names it
  views.push(peerView);
  proot.addEventListener('click', onTileBarClick); proot.addEventListener('pointerdown', onHandleDown);
  document.body.classList.add('peer');
  chosenCol = columnFromStorage(store());
  addEventListener('resize', () => applyColumns(false));
  applyColumns(true); showRange();
  peerView.start();
}
// Two columns or one (and which), from the window's width and the remembered choice; the tiles are laid out again.
function applyColumns(force) {
  const cl = columnLayout(innerWidth, true, chosenCol);
  if (!force && cl.two === twoCols && cl.shown === shownCol) return;
  twoCols = cl.two; shownCol = cl.shown;
  $('cols').classList.toggle('two', twoCols);
  $('colSwitch').hidden = twoCols;
  for (const col of $('cols').children) col.hidden = !twoCols && col.dataset.col !== shownCol;   // a hidden column still polls
  for (const b of $('colSwitch').children) b.setAttribute('aria-pressed', String(b.dataset.c === shownCol));
  mouse = null; $('markTip').hidden = true;
  applyLayout(); ensureTileBars(); drawGraphs();
}
// --- The start: the page's time view from this browser, then one machine view, the copy serving the page, drawn into
// <main> under the page header.
time.range = rangeFromStorage(store());
for (const b of document.querySelectorAll('#range button')) b.onclick = () => chooseRange(b.dataset.r);
views = [makeView({base: '', root: document.querySelector('main'), hdr: document.querySelector('header'), lines: $('lines'), local: true})];
for (const v of views) { v.root.addEventListener('click', onTileBarClick); v.root.addEventListener('pointerdown', onHandleDown); }
showRange();
for (const v of views) if (rangeFetchDue(viewRangeState(time, v.state), 0)) loadRange(v, -1);       // a remembered 1h, 6h or 24h is fetched on load
applyLayout();
for (const v of views) v.start();
// For tests under Node: the page's pure functions (tests/js). Browsers have no 'module', so this does nothing there.
if (typeof module !== 'undefined') {
  module.exports = { groupMarkers, markerTipAt, tipPosition, activityNames, activityKeyHtml, gpuKeyText, markerX, markersFor, alertCount, summaryText, eventsDue, stepPath, serverLinesOf, powerPercent, activityShown, bits, niceMax, zoomWindow, pointAt, readoutText, since, size, speed, rangeFromStorage, saveRange, historyUrl, mergeLive, needsRangeRefetch, rangeFetchDue, rangeTick, liveValues, visibleSlice, toSegments, fillFromHistory, shouldRefetchHistory, needsHistory,
    statsUrl, nextSince, shouldBanner, viewUrl, renderProcs, newViewState, viewRangeState, pushReading, takeEvents, bannerFor, renderDrives, plexDevice, maintenanceText, maintenanceError, valheimMessage, fmtTime, bannerLines, bannerTicker, BANNER_SECONDS, BANNER_MAX_SECONDS, clearAllVisible, clearBanners, notify, SEVERITY,
    flaggedDays, flaggedHtml, flaggedError, soundFromStorage, saveSound, showVersion };
}
if (typeof module !== 'undefined') {
  Object.assign(module.exports, { LAYOUT_TILES, normalizeLayout, shiftTile, moveTileBefore, setTileSize, setTileHidden, trayItems, loadLayout, saveLayout, GRAPH_LINES, graphValues, boxLeft });
}
if (typeof module !== 'undefined') {
  Object.assign(module.exports, { columnLayout, columnFromStorage, saveColumn, peerMaintText, peerDownText, peerDrawText, peerStale, pollDelayMs, shownTileSize });
}
