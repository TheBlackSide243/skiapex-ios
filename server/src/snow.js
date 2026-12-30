// The avalanche bulletin of a place, and which of its lifts and pistes are open: what the page of
// a ski area asks. Both come from public sources, asked here and kept for a while, so that the
// phone gets a short answer and the sources are not asked by every phone.
//
// Avalanche bulletins: the files the European avalanche warning services publish together every
// day (CAAML v6, at static.avalanche.report) and the outlines of their regions
// (regions.avalanches.org). Lifts and pistes: the Open Data Hub of South Tyrol, which has the
// ones of Dolomiti Superski with a CC0 licence; nowhere else is that public.
//
// Kept are the place asked about, to the hundred meters, and what the sources said: not who
// asked.

const BULLETINS = 'https://static.avalanche.report/eaws_bulletins';
const OUTLINES = 'https://regions.avalanches.org/micro-regions/latest';
const POIS = 'https://tourism.opendatahub.com/v1/ODHActivityPoi';

// The areas whose regions have an outline published, each with the box it is in (south, west,
// north, east). Made by scripts/avalanche-areas.mjs from the outlines themselves.
export const AREAS = [
  ['AD', 42.43, 1.41, 42.66, 1.79],
  ['AT-02', 46.37, 12.65, 47.14, 15.07],
  ['AT-03', 47.42, 14.47, 48.17, 16.38],
  ['AT-04', 47.46, 13.43, 47.98, 14.78],
  ['AT-05', 46.94, 12.07, 47.83, 14.00],
  ['AT-06', 46.64, 13.56, 47.83, 16.18],
  ['AT-07', 46.65, 10.09, 47.75, 12.97],
  ['AT-08', 46.84, 9.53, 47.60, 10.24],
  ['CH', 45.81, 5.95, 47.81, 10.50],
  ['CZ', 49.88, 15.35, 50.81, 17.64],
  ['DE-BY', 47.27, 9.96, 47.83, 13.10],
  ['ES-AR', 42.39, -0.86, 42.93, 0.77],
  ['ES-CT-L', 42.58, 0.63, 42.87, 1.04],
  ['ES-CT', 42.11, 0.71, 42.79, 2.41],
  ['ES', 40.72, -5.13, 43.32, -0.72],
  ['FI', 66.12, 20.55, 69.16, 29.49],
  ['FR', 41.70, -1.31, 46.41, 9.29],
  ['GB', 56.52, -5.74, 57.76, -3.13],
  ['IS', 63.93, -23.84, 66.20, -13.50],
  ['IT-21', 44.05, 6.62, 46.47, 8.70],
  ['IT-23', 45.46, 6.80, 45.99, 7.94],
  ['IT-25-SO-LI', 46.41, 10.04, 46.63, 10.22],
  ['IT-25', 44.67, 8.62, 46.64, 10.83],
  ['IT-32-BZ', 46.21, 10.38, 47.10, 12.48],
  ['IT-32-TN', 45.67, 10.45, 46.54, 11.97],
  ['IT-34', 45.52, 10.71, 46.69, 12.74],
  ['IT-36', 45.97, 12.32, 46.65, 13.72],
  ['IT-57', 42.68, 12.18, 43.87, 13.60],
  ['IT-MeteoMont', 37.61, 6.62, 46.69, 16.84],
  ['NO', 58.51, 5.27, 78.36, 28.53],
  ['PL-12', 49.17, 19.75, 49.30, 20.13],
  ['PL', 49.00, 15.46, 50.82, 22.89],
  ['RO', 45.11, 22.32, 47.65, 26.11],
  ['SE', 62.52, 11.97, 68.59, 19.79],
  ['SI', 45.42, 13.37, 46.66, 16.08],
  ['SK', 48.78, 18.58, 49.30, 20.32],
  ['UA', 47.72, 22.73, 49.15, 25.39],
];

const LEVELS = { low: 1, moderate: 2, considerable: 3, high: 4, very_high: 5 };
const ASPECTS = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
const PROBLEMS = ['new_snow', 'wind_slab', 'persistent_weak_layers', 'wet_snow', 'gliding_snow', 'cornices',
  'no_distinct_avalanche_problem', 'favourable_situation'];
const TRENDS = ['decreasing', 'steady', 'increasing'];
// In which regions a place is does not change in a season: asked again after a month.
const REGION_FRESH = 30 * 24 * 3600 * 1000;
// A bulletin is read again after half an hour, the lifts after five minutes; where there are
// none, after an hour.
const BULLETIN_FRESH = 30 * 60 * 1000;
const LIFTS_FRESH = 5 * 60 * 1000;
const NO_LIFTS_FRESH = 3600 * 1000;
// A bulletin just over, or not yet begun, is still shown when there is no other: this far.
const BULLETIN_SLACK = 12 * 3600 * 1000;
// What one address may make this server ask the sources within an hour.
const ASKS_PER_HOUR = 60;
const MAX_PLACES = 4000;
const TEXT_LENGTH = 900;
// Lifts and pistes are counted within this many meters of the place, and only where Dolomiti
// Superski is: asking for a place elsewhere would only find nothing.
const LIFTS_RADIUS = 8000;
const LIFTS_BOX = [45.9, 10.3, 47.2, 12.8];
const MAX_CLOSED = 40;

function reply(body, status = 200, seconds = 0) {
  const headers = { 'Content-Type': 'application/json' };
  headers['Cache-Control'] = seconds > 0 && status === 200 ? `public, max-age=${seconds}` : 'no-store';
  return new Response(JSON.stringify(body), { status, headers });
}

/// Whether a point is inside a polygon of GeoJSON (rings of [lon, lat], the first the outside,
/// the others holes in it) or one of many.
export function inside(lon, lat, geometry) {
  if (!geometry || !Array.isArray(geometry.coordinates)) return false;
  const polygons = geometry.type === 'Polygon' ? [geometry.coordinates] : geometry.type === 'MultiPolygon' ? geometry.coordinates : [];
  const within = ring => {
    let hit = false;
    for (let i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      const xi = ring[i][0], yi = ring[i][1], xj = ring[j][0], yj = ring[j][1];
      if ((yi > lat) !== (yj > lat) && lon < (xj - xi) * (lat - yi) / (yj - yi) + xi) hit = !hit;
    }
    return hit;
  };
  for (const polygon of polygons) {
    if (!Array.isArray(polygon) || !polygon.length || !within(polygon[0])) continue;
    if (!polygon.slice(1).some(within)) return true;
  }
  return false;
}

/// The regions of an outline file a point is in today: some regions were drawn again over the
/// years, and each has the days it is good from and to.
export function regionsIn(outline, lat, lon, today) {
  const out = [];
  for (const feature of (outline && outline.features) || []) {
    const about = feature.properties || {};
    if (typeof about.id !== 'string') continue;
    if (about.start_date && about.start_date > today) continue;
    if (about.end_date && about.end_date < today) continue;
    if (inside(lon, lat, feature.geometry)) out.push(about.id);
  }
  return out;
}

/// The file the bulletins of an area are published in: the one with its name, but for the
/// valley of Aran, which is in the file of Catalonia.
export function fileOf(area) {
  return area === 'ES-CT-L' ? 'ES-CT' : area;
}

/// The day of a moment as the bulletins are filed: the date in central Europe, winter time.
export function fileDay(ms) {
  return new Date(ms + 3600 * 1000).toISOString().slice(0, 10);
}

function plain(text, max = TEXT_LENGTH) {
  if (typeof text !== 'string') return null;
  const clean = text.replace(/<br\s*\/?>/gi, '\n').replace(/<[^>]+>/g, '').replace(/&nbsp;/g, ' ').replace(/&amp;/g, '&')
    .replace(/[ \t]+/g, ' ').replace(/\s*\n\s*/g, '\n').trim();
  if (!clean) return null;
  return clean.length > max ? clean.slice(0, max).replace(/\s+\S*$/, '') + '…' : clean;
}

/// From which altitude to which something holds: meters, or the treeline.
function span(elevation) {
  const out = {};
  if (!elevation || typeof elevation !== 'object') return out;
  const read = (value, key, tree) => {
    if (value === 'treeline') out[tree] = true;
    else if (value !== undefined && value !== null && value !== '' && Number.isFinite(Number(value))) out[key] = Number(value);
  };
  read(elevation.lowerBound, 'lo', 'loTree');
  read(elevation.upperBound, 'hi', 'hiTree');
  return out;
}

function period(value) {
  return value === 'earlier' ? 'am' : value === 'later' ? 'pm' : undefined;
}

function seconds(value) {
  const at = typeof value === 'string' ? Date.parse(value) : NaN;
  return Number.isFinite(at) ? Math.round(at / 1000) : null;
}

/// What is kept of one bulletin of a CAAML file: the regions it is for, when it holds, the
/// danger by altitude, the problems, the trend and its words. null when it says nothing.
export function shorten(bulletin) {
  if (!bulletin || !Array.isArray(bulletin.regions)) return null;
  const ids = bulletin.regions.map(r => r && r.regionID).filter(id => typeof id === 'string');
  const from = seconds(bulletin.validTime && bulletin.validTime.startTime);
  const to = seconds(bulletin.validTime && bulletin.validTime.endTime);
  if (!ids.length || from === null || to === null) return null;
  const names = {};
  for (const r of bulletin.regions) if (r && typeof r.name === 'string' && r.name && r.name !== r.regionID) names[r.regionID] = r.name;
  const ratings = Array.isArray(bulletin.dangerRatings) ? bulletin.dangerRatings : [];
  const bands = ratings.map(r => ({ level: LEVELS[r.mainValue] || 0, ...span(r.elevation), when: period(r.validTimePeriod) }));
  // From the top of the mountain down.
  const height = band => (band.lo !== undefined ? band.lo : band.loTree ? 1900 : band.hi !== undefined ? band.hi - 5000 : band.hiTree ? -3100 : 0);
  bands.sort((a, b) => height(b) - height(a));
  const problems = (Array.isArray(bulletin.avalancheProblems) ? bulletin.avalancheProblems : [])
    .filter(p => p && PROBLEMS.includes(p.problemType))
    .map(p => ({
      type: p.problemType,
      aspects: ASPECTS.filter(a => Array.isArray(p.aspects) && p.aspects.includes(a)),
      ...span(p.elevation),
      size: Number.isInteger(p.avalancheSize) && p.avalancheSize >= 1 && p.avalancheSize <= 5 ? p.avalancheSize : undefined,
      when: period(p.validTimePeriod),
    }));
  const trend = (Array.isArray(bulletin.tendency) ? bulletin.tendency : []).map(t => t && t.tendencyType).find(t => TRENDS.includes(t));
  const provider = (bulletin.source && bulletin.source.provider) || {};
  const website = typeof provider.website === 'string' && /^https:\/\//.test(provider.website) ? provider.website : undefined;
  const activity = bulletin.avalancheActivity || {};
  return {
    ids, names, from, to,
    published: seconds(bulletin.publicationTime) || undefined,
    bands,
    noSnow: ratings.length > 0 && ratings.every(r => r.mainValue === 'no_snow') ? true : undefined,
    problems,
    trend,
    headline: plain(activity.highlights, 400) || undefined,
    text: plain(activity.comment) || undefined,
    lang: typeof bulletin.lang === 'string' ? bulletin.lang : undefined,
    source: { name: typeof provider.name === 'string' ? provider.name.slice(0, 80) : '', url: website },
  };
}

/// The bulletin to show now among the ones for a region: the one that holds now, else the one
/// about to begin or just over.
export function pick(bulletins, now) {
  const at = now / 1000;
  const holding = bulletins.filter(b => b.from <= at && at < b.to).sort((a, b) => b.from - a.from);
  if (holding.length) return holding[0];
  const slack = BULLETIN_SLACK / 1000;
  const near = bulletins.filter(b => (b.from > at && b.from - at <= slack) || (b.to <= at && at - b.to <= slack));
  near.sort((a, b) => Math.min(Math.abs(a.from - at), Math.abs(a.to - at)) - Math.min(Math.abs(b.from - at), Math.abs(b.to - at)));
  return near[0] || null;
}

/// A bulletin as the app shows it, for one of its regions.
function view(bulletin, id) {
  const { ids, names, ...rest } = bulletin;
  return { region: { id, name: names[id] }, max: Math.max(0, ...bulletin.bands.map(b => b.level)), ...rest };
}

/// How much a bulletin tells: the ones of the regional services, with their words and the
/// aspects of each problem, before a coarser one for the same place.
function worth(b) {
  return (b.region.id.startsWith('IT-MeteoMont') ? 0 : 8) + (b.text ? 4 : 0) + (b.problems.some(p => p.aspects.length) ? 2 : 0) + (b.bands.length ? 1 : 0);
}

/// What a lift of the Open Data Hub is, from its tags.
function liftKind(tags) {
  const has = word => tags.some(t => typeof t === 'string' && t.includes(word));
  if (has('skibus')) return null;
  if (has('chairlift')) return 'chair';
  if (has('gondola') || has('cabinet')) return 'gondola';
  if (has('ropeway')) return 'cable';
  if (has('carpet')) return 'carpet';
  if (has('train') || has('railway')) return 'train';
  return 'drag';
}

const GRADES = { 2: 'easy', 4: 'intermediate', 6: 'advanced' };

/// The lifts and the pistes of an answer of the Open Data Hub: how many are open, and the
/// closed ones by name.
export function liftsView(items) {
  const lifts = { open: 0, total: 0, closed: [] }, pistes = { open: 0, total: 0, closed: [] };
  let updated = 0;
  const seen = new Set();
  for (const item of Array.isArray(items) ? items : []) {
    if (!item || typeof item.Id !== 'string' || seen.has(item.Id) || typeof item.IsOpen !== 'boolean') continue;
    seen.add(item.Id);
    const name = typeof item.Shortname === 'string' ? item.Shortname.trim().slice(0, 60) : '';
    const number = typeof item.Number === 'string' && item.Number.length <= 6 ? item.Number : undefined;
    const tags = Array.isArray(item.TagIds) ? item.TagIds : [];
    let group, entry;
    if (item.Id.includes(':lift:')) {
      const kind = liftKind(tags);
      if (!kind) continue;
      group = lifts;
      entry = { name, number, kind };
    } else if (item.Id.includes(':slope:')) {
      group = pistes;
      entry = { name, number, difficulty: GRADES[item.Difficulty] };
    } else {
      continue;
    }
    group.total++;
    if (item.IsOpen) group.open++;
    else if (name) group.closed.push(entry);
    const changed = seconds(item.LastChange);
    if (changed && changed > updated) updated = changed;
  }
  for (const group of [lifts, pistes]) {
    group.closed.sort((a, b) => a.name.localeCompare(b.name));
    group.more = Math.max(0, group.closed.length - MAX_CLOSED) || undefined;
    group.closed = group.closed.slice(0, MAX_CLOSED);
  }
  return { lifts, pistes, updated: updated || undefined };
}

/// The two questions of the page of a ski area, answered from the public sources with what
/// they said kept for a while. Lives inside the `Maps` object, with its storage.
export class Snow {
  constructor(state, env) {
    this.state = state;
    this.env = env || {};
    this.now = () => Date.now();
    this.fetcher = (url, options) => fetch(url, options);
    this.areas = AREAS;
    // The outlines read since the object woke up, the questions on their way to a source, and
    // who made this server ask how many times: all in memory only.
    this.outlines = new Map();
    this.going = new Map();
    this.asks = new Map();
    this.kept = 0;
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (request.method !== 'GET') return reply({ error: 'not found' }, 404);
    const lat = Number(url.searchParams.get('lat')), lon = Number(url.searchParams.get('lon'));
    const given = url.searchParams.get('lat') && url.searchParams.get('lon');
    if (!given || !Number.isFinite(lat) || !Number.isFinite(lon) || Math.abs(lat) > 90 || Math.abs(lon) > 180) return reply({ error: 'bad place' }, 400);
    const ip = request.headers.get('CF-Connecting-IP') || '';
    if (url.pathname === '/snow/avalanche') {
      const asked = url.searchParams.get('lang') || 'en';
      return this.avalanche(lat, lon, /^[a-z]{2}$/.test(asked) ? asked : 'en', ip);
    }
    if (url.pathname === '/snow/lifts') return this.lifts(lat, lon, ip);
    return reply({ error: 'not found' }, 404);
  }

  /// Whether this address may make the server ask a source once more.
  mayAsk(ip) {
    const now = this.now();
    if (this.asks.size > 5000) this.asks.clear();
    const recent = (this.asks.get(ip) || []).filter(t => now - t < 3600 * 1000);
    if (recent.length >= ASKS_PER_HOUR) return false;
    this.asks.set(ip, [...recent, now]);
    return true;
  }

  /// One question to a source at a time: who asks the same meanwhile waits for the same answer.
  once(key, work) {
    let going = this.going.get(key);
    if (!going) {
      going = work().finally(() => this.going.delete(key));
      this.going.set(key, going);
    }
    return going;
  }

  /// A file of a source as JSON; null when it is not there or is not JSON.
  async read(url) {
    try {
      const res = await this.fetcher(url, { headers: { 'User-Agent': 'SkiApex server', Accept: 'application/json' } });
      if (res.status !== 200) return null;
      return await res.json();
    } catch {
      return null;
    }
  }

  // MARK: Avalanche bulletins

  async avalanche(lat, lon, lang, ip) {
    const storage = this.state.storage;
    const now = this.now();
    const place = `avr:${lat.toFixed(3)},${lon.toFixed(3)}`;
    let spots = await storage.get(place);
    if (!spots || now - spots.at > REGION_FRESH) {
      if (!this.mayAsk(ip)) return reply({ error: 'too many questions' }, 429);
      const found = await this.regionsAt(lat, lon, now);
      // An outline that could not be read: not kept, to be asked again.
      if (!found) return spots ? this.bulletins(spots.list, lang, now, ip) : reply({ error: 'no answer' }, 502);
      spots = { at: now, list: found };
      await storage.put(place, spots);
      if (this.kept++ % 50 === 0) await this.tidy('avr:', MAX_PLACES);
    }
    return this.bulletins(spots.list, lang, now, ip);
  }

  /// The regions a place is in, each with the area its outline is filed under; null when an
  /// outline could not be read.
  async regionsAt(lat, lon, now) {
    const today = fileDay(now);
    const out = [];
    for (const [area, south, west, north, east] of this.areas) {
      if (lat < south || lat > north || lon < west || lon > east) continue;
      const outline = await this.outline(area, now);
      if (!outline) return null;
      for (const id of regionsIn(outline, lat, lon, today)) out.push({ id, area });
    }
    return out;
  }

  async outline(area, now) {
    const kept = this.outlines.get(area);
    if (kept && now - kept.at < 24 * 3600 * 1000) return kept.outline;
    const outline = await this.once('outline:' + area, () => this.read(`${OUTLINES}/${area}_micro-regions.geojson.json`));
    if (!outline || !Array.isArray(outline.features)) return null;
    if (this.outlines.size >= 12) this.outlines.delete(this.outlines.keys().next().value);
    this.outlines.set(area, { at: now, outline });
    return outline;
  }

  async bulletins(spots, lang, now, ip) {
    if (!spots.length) return reply({ none: true }, 200, 3600);
    const found = [];
    for (const spot of spots) {
      const day = await this.day(fileOf(spot.area), lang, now, ip);
      if (day === undefined) return reply({ error: 'too many questions' }, 429);
      const chosen = pick(day.filter(b => b.ids.includes(spot.id)), now);
      if (chosen) found.push(view(chosen, spot.id));
    }
    if (!found.length) return reply({ none: true, regions: spots.map(s => s.id) }, 200, 600);
    found.sort((a, b) => worth(b) - worth(a));
    const [main, ...others] = found;
    const also = others.filter(b => b.source.name && b.source.name !== main.source.name)
      .map(b => ({ name: b.source.name, url: b.source.url, max: b.max, noSnow: b.noSnow, region: b.region.name }));
    return reply({ ...main, also: also.length ? also : undefined }, 200, 600);
  }

  /// The bulletins of a file of today, of tomorrow when it is out, and of yesterday when today's
  /// is not: kept for half an hour. undefined when this address has asked too much.
  async day(file, lang, now, ip) {
    const storage = this.state.storage;
    const key = `avb:${file}:${lang}`;
    const kept = await storage.get(key);
    if (kept && now - kept.at < BULLETIN_FRESH) return kept.list;
    if (!this.mayAsk(ip)) return kept ? kept.list : undefined;
    return this.once(key, async () => {
      const list = [];
      const add = async at => {
        const day = fileDay(at);
        const names = lang === 'en' ? [`${day}-${file}.json`] : [`${day}-${file}.${lang}.json`, `${day}-${file}.json`];
        for (const name of names) {
          const root = await this.read(`${BULLETINS}/${day}/${name}`);
          if (!root || !Array.isArray(root.bulletins)) continue;
          for (const one of root.bulletins) {
            const short = shorten(one);
            if (short) list.push(short);
          }
          return true;
        }
        return false;
      };
      const today = await add(now);
      await add(now + 24 * 3600 * 1000);
      if (!today) await add(now - 24 * 3600 * 1000);
      // Nothing at all may be a source that is down: what was kept stays, when there is some.
      if (!list.length && kept && kept.list.length && now - kept.at < 6 * 3600 * 1000) return kept.list;
      await storage.put(key, { at: now, list });
      return list;
    });
  }

  // MARK: Lifts and pistes open

  async lifts(lat, lon, ip) {
    const [south, west, north, east] = LIFTS_BOX;
    if (lat < south || lat > north || lon < west || lon > east) return reply({ none: true }, 200, 3600);
    const storage = this.state.storage;
    const now = this.now();
    const key = `lift:${lat.toFixed(2)},${lon.toFixed(2)}`;
    const kept = await storage.get(key);
    if (kept && now - kept.at < (kept.view.none ? NO_LIFTS_FRESH : LIFTS_FRESH)) return reply(kept.view, 200, 120);
    if (!this.mayAsk(ip)) return kept ? reply(kept.view, 200, 120) : reply({ error: 'too many questions' }, 429);
    const answer = await this.once(key, async () => {
      const query = new URLSearchParams({
        source: 'dss', active: 'true', latitude: lat.toFixed(4), longitude: lon.toFixed(4), radius: String(LIFTS_RADIUS),
        pagesize: '600', fields: 'Id,Shortname,IsOpen,Number,Difficulty,TagIds,LastChange', removenullvalues: 'true',
      });
      const root = await this.read(`${POIS}?${query}`);
      if (!root || !Array.isArray(root.Items)) return null;
      const counted = liftsView(root.Items);
      const what = counted.lifts.total === 0 ? { none: true } : {
        ...counted, radius: LIFTS_RADIUS,
        source: { name: 'Dolomiti Superski · Open Data Hub', url: 'https://opendatahub.com', licence: 'CC0' },
      };
      await storage.put(key, { at: now, view: what });
      if (this.kept++ % 50 === 0) await this.tidy('lift:', MAX_PLACES);
      return what;
    });
    if (answer) return reply(answer, 200, 120);
    // The source did not answer: what was kept, however old, is better than nothing.
    return kept ? reply(kept.view, 200, 60) : reply({ error: 'no answer' }, 502);
  }

  /// The oldest of what is kept under a prefix go, beyond the most to keep.
  async tidy(prefix, most) {
    const storage = this.state.storage;
    const all = [...(await storage.list({ prefix }))].map(([key, value]) => ({ key, at: (value && value.at) || 0 }));
    if (all.length <= most) return;
    all.sort((a, b) => a.at - b.at);
    const gone = all.slice(0, all.length - most).map(one => one.key);
    for (let i = 0; i < gone.length; i += 100) await storage.delete(gone.slice(i, i + 100));
  }
}
