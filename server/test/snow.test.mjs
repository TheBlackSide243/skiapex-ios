// The avalanche bulletin and the lifts of a place, and the step of "Connect with Strava" that
// needs a secret: through the worker, with an in-memory stand-in for the Durable Object and for
// the public sources. `npm test` in server/.
import test from 'node:test';
import assert from 'node:assert/strict';

const { default: worker, Maps } = await import('../src/index.js');
const { inside, regionsIn, fileOf, fileDay, shorten, pick, liftsView } = await import('../src/snow.js');

function fakeState() {
  const kept = new Map();
  return {
    storage: {
      async get(k) {
        return structuredClone(kept.get(k));
      },
      async put(k, v) {
        kept.set(k, structuredClone(v));
      },
      async delete(k) {
        for (const key of Array.isArray(k) ? k : [k]) kept.delete(key);
      },
      async list({ prefix }) {
        return new Map([...kept].filter(([k]) => k.startsWith(prefix)).map(([k, v]) => [k, structuredClone(v)]));
      },
      kept,
    },
    waitUntil: () => {},
  };
}

const square = (south, west, north, east) => [[[west, south], [east, south], [east, north], [west, north], [west, south]]];
const region = (id, coordinates, more = {}) => ({ type: 'Feature', properties: { id, ...more }, geometry: { type: 'Polygon', coordinates } });

const outlines = {
  'IT-25': {
    type: 'FeatureCollection',
    features: [
      region('IT-25-SO-03', square(46.3, 10.0, 46.7, 10.6), { start_date: '2025-11-03' }),
      // As it was drawn until last year: not for today.
      region('IT-25-SO-OLD', square(46.3, 10.0, 46.7, 10.6), { start_date: '2022-03-04', end_date: '2025-11-02' }),
      region('IT-25-BS-01', square(46.0, 10.3, 46.29, 10.7)),
    ],
  },
  'IT-25-SO-LI': { type: 'FeatureCollection', features: [region('IT-25-SO-LI', square(46.42, 10.04, 46.63, 10.22))] },
};

const bulletin = (ids, more = {}) => ({
  bulletinID: 'b-' + ids[0],
  lang: 'it',
  publicationTime: '2026-12-08T16:00:00+00:00',
  validTime: { startTime: '2026-12-08T23:00:00+00:00', endTime: '2026-12-09T23:00:00+00:00' },
  regions: ids.map(id => ({ regionID: id, name: id === 'IT-25-SO-03' ? 'RETICHE ORIENTALI' : id })),
  dangerRatings: [
    { mainValue: 'low', elevation: { upperBound: '2200' }, validTimePeriod: 'all_day' },
    { mainValue: 'considerable', elevation: { lowerBound: '2200' }, validTimePeriod: 'all_day' },
  ],
  avalancheProblems: [
    { problemType: 'wind_slab', aspects: ['E', 'N', 'NE', 'NW'], avalancheSize: 3, elevation: { lowerBound: '2200' }, frequency: 'some', validTimePeriod: 'all_day' },
    { problemType: 'persistent_weak_layers', aspects: ['N'], elevation: { lowerBound: 'treeline' }, validTimePeriod: 'later' },
    { problemType: 'something_new', aspects: ['S'] },
  ],
  tendency: [{ tendencyType: 'decreasing', validTime: { startTime: '2026-12-09T23:00:00+00:00', endTime: '2026-12-10T23:00:00+00:00' } }],
  avalancheActivity: { highlights: 'Neve ventata in quota.', comment: 'Gli accumuli sono instabili. <br/> Attenzione &amp; prudenza.' },
  snowpackStructure: { comment: 'Strati deboli.' },
  source: { provider: { name: 'AINEVA Lombardia', website: 'https://bollettini.aineva.it' } },
  customData: { heavy: 'x'.repeat(5000) },
  ...more,
});

const livigno = {
  bulletins: [{
    validTime: { startTime: '2026-12-09T00:00:00', endTime: '2026-12-09T23:59:59' },
    regions: [{ regionID: 'IT-25-SO-LI', name: 'Livigno' }],
    dangerRatings: [{ mainValue: 'moderate', elevation: { upperBound: 'treeline' }, validTimePeriod: 'all_day' }],
    avalancheProblems: [{ problemType: 'wind_slab' }],
    source: { provider: { name: 'ALPSOLUT', website: 'https://www.livigno.eu/en/avalanche-bulletin' } },
  }],
};

const files = {
  'https://regions.avalanches.org/micro-regions/latest/IT-25_micro-regions.geojson.json': outlines['IT-25'],
  'https://regions.avalanches.org/micro-regions/latest/IT-25-SO-LI_micro-regions.geojson.json': outlines['IT-25-SO-LI'],
  'https://static.avalanche.report/eaws_bulletins/2026-12-09/2026-12-09-IT-25.it.json': { bulletins: [bulletin(['IT-25-SO-03', 'IT-25-SO-02']), bulletin(['IT-25-BS-01'])] },
  'https://static.avalanche.report/eaws_bulletins/2026-12-09/2026-12-09-IT-25.json': { bulletins: [bulletin(['IT-25-SO-03'], { lang: 'en' })] },
  'https://static.avalanche.report/eaws_bulletins/2026-12-09/2026-12-09-IT-25-SO-LI.json': livigno,
};

/// A server of the app with public sources that answer as told: `sources` maps an address (or
/// what it begins with) to what is there; anything else is not found.
function server(sources = files, env = {}) {
  const state = fakeState();
  const object = new Maps(state, env);
  object.snow.areas = [['IT-25-SO-LI', 46.41, 10.04, 46.63, 10.22], ['IT-25', 44.67, 8.62, 46.64, 10.83]];
  let clock = Date.UTC(2026, 11, 9, 10);
  const calls = [];
  const answer = async (url, options) => {
    calls.push({ url: String(url), options });
    const key = Object.keys(sources).find(k => String(url) === k || (k.endsWith('?') && String(url).startsWith(k)));
    let says = key ? sources[key] : 404;
    if (typeof says === 'function') says = await says(String(url), options);
    if (typeof says === 'number') return new Response('no', { status: says });
    return new Response(JSON.stringify(says), { status: 200, headers: { 'Content-Type': 'application/json' } });
  };
  for (const part of [object.snow, object.strava]) {
    part.now = () => clock;
    part.fetcher = answer;
  }
  const all = { ...env, MAPS: { idFromName: n => n, get: () => ({ fetch: r => object.fetch(r) }) } };
  const get = async (path, ip = '9.9.9.9') => {
    const res = await worker.fetch(new Request('https://skiapex.test' + path, { headers: { 'CF-Connecting-IP': ip } }), all);
    return { status: res.status, cache: res.headers.get('Cache-Control'), body: await res.json() };
  };
  const post = async (path, body, ip = '9.9.9.9') => {
    const res = await worker.fetch(new Request('https://skiapex.test' + path, {
      method: 'POST', headers: { 'CF-Connecting-IP': ip, 'Content-Type': 'application/json' }, body: JSON.stringify(body),
    }), all);
    return { status: res.status, body: await res.json() };
  };
  return { get, post, calls, state, object, later: ms => { clock += ms; } };
}

const minute = 60 * 1000, hour = 60 * minute;

test('a point is inside an outline, outside it, or in a hole of it', () => {
  const holed = { type: 'Polygon', coordinates: [...square(46, 10, 47, 11), ...square(46.4, 10.4, 46.6, 10.6)] };
  assert.equal(inside(10.2, 46.2, holed), true);
  assert.equal(inside(10.5, 46.5, holed), false);
  assert.equal(inside(11.2, 46.2, holed), false);
  const two = { type: 'MultiPolygon', coordinates: [square(46, 10, 47, 11), square(44, 7, 45, 8)] };
  assert.equal(inside(7.5, 44.5, two), true);
  assert.equal(inside(9, 45.5, two), false);
  assert.equal(inside(7.5, 44.5, null), false);
  assert.equal(inside(7.5, 44.5, { type: 'Point', coordinates: [7.5, 44.5] }), false);
});

test('the regions of a place are the ones drawn for today', () => {
  assert.deepEqual(regionsIn(outlines['IT-25'], 46.54, 10.14, '2026-12-09'), ['IT-25-SO-03']);
  assert.deepEqual(regionsIn(outlines['IT-25'], 46.54, 10.14, '2024-01-10'), ['IT-25-SO-OLD']);
  assert.deepEqual(regionsIn(outlines['IT-25'], 45.0, 9.0, '2026-12-09'), []);
  assert.deepEqual(regionsIn(null, 46.54, 10.14, '2026-12-09'), []);
});

test('the file of an area, and the day it is filed under', () => {
  assert.equal(fileOf('IT-25'), 'IT-25');
  assert.equal(fileOf('IT-25-SO-LI'), 'IT-25-SO-LI');
  assert.equal(fileOf('ES-CT-L'), 'ES-CT');
  // Half past eleven at night in the Alps is already the next day in Greenwich time only later.
  assert.equal(fileDay(Date.UTC(2026, 11, 9, 22, 30)), '2026-12-09');
  assert.equal(fileDay(Date.UTC(2026, 11, 9, 23, 30)), '2026-12-10');
});

test('a bulletin is shortened to what the app shows', () => {
  const short = shorten(bulletin(['IT-25-SO-03', 'IT-25-SO-02']));
  assert.deepEqual(short.ids, ['IT-25-SO-03', 'IT-25-SO-02']);
  assert.deepEqual(short.names, { 'IT-25-SO-03': 'RETICHE ORIENTALI' });
  assert.equal(short.from, Date.UTC(2026, 11, 8, 23) / 1000);
  assert.equal(short.to, Date.UTC(2026, 11, 9, 23) / 1000);
  // From the top of the mountain down.
  assert.deepEqual(short.bands.map(b => [b.level, b.lo, b.hi]), [[3, 2200, undefined], [1, undefined, 2200]]);
  assert.deepEqual(short.problems.map(p => p.type), ['wind_slab', 'persistent_weak_layers']);
  assert.deepEqual(short.problems[0].aspects, ['N', 'NE', 'E', 'NW']);
  assert.equal(short.problems[0].size, 3);
  assert.equal(short.problems[1].loTree, true);
  assert.equal(short.problems[1].when, 'pm');
  assert.equal(short.trend, 'decreasing');
  assert.equal(short.headline, 'Neve ventata in quota.');
  assert.equal(short.text, 'Gli accumuli sono instabili.\nAttenzione & prudenza.');
  assert.deepEqual(short.source, { name: 'AINEVA Lombardia', url: 'https://bollettini.aineva.it' });
  assert.equal(JSON.stringify(short).includes('xxxx'), false);
  // Nothing to tell: no regions, or no time it holds.
  assert.equal(shorten({ regions: [] }), null);
  assert.equal(shorten({ regions: [{ regionID: 'X-1' }], validTime: {} }), null);
  // A link that is not https is not passed on; a long text is cut at a word.
  const odd = shorten(bulletin(['X-1'], { source: { provider: { name: 'Somebody', website: 'javascript:alert(1)' } }, avalancheActivity: { comment: 'parola '.repeat(400) } }));
  assert.equal(odd.source.url, undefined);
  assert.ok(odd.text.length <= 901 && odd.text.endsWith('parola…'));
  assert.equal(shorten(bulletin(['X-1'], { dangerRatings: [{ mainValue: 'no_snow', validTimePeriod: 'all_day' }] })).noSnow, true);
});

test('the bulletin that holds now is the one shown; else the nearest, within half a day', () => {
  const at = Date.UTC(2026, 11, 9, 10);
  const one = (from, to) => ({ from: (at + from * hour) / 1000, to: (at + to * hour) / 1000 });
  const today = one(-11, 13), tomorrow = one(13, 37), old = one(-40, -16), coming = one(6, 30), over = one(-30, -6);
  assert.equal(pick([tomorrow, today, old], at), today);
  assert.equal(pick([old, tomorrow], at), null);
  assert.equal(pick([old, coming], at), coming);
  assert.equal(pick([over, old], at), over);
  assert.equal(pick([], at), null);
});

test('the bulletin of a place comes from the public files, in the language asked, and is kept', async () => {
  const s = server();
  const first = await s.get('/snow/avalanche?lat=46.2&lon=10.5&lang=it');
  assert.equal(first.status, 200);
  assert.equal(first.body.region.id, 'IT-25-BS-01');
  assert.equal(first.body.max, 3);
  assert.equal(first.body.bands.length, 2);
  assert.equal(first.body.problems.length, 2);
  assert.equal(first.body.trend, 'decreasing');
  assert.equal(first.body.lang, 'it');
  assert.equal(first.body.source.name, 'AINEVA Lombardia');
  assert.equal(first.body.ids, undefined);
  assert.match(first.cache, /max-age=600/);
  assert.equal(s.calls[0].options.headers['User-Agent'], 'SkiApex server');
  // The outline once, then today's file in Italian and tomorrow's, which is not out yet.
  const asked = s.calls.length;
  assert.ok(s.calls.some(c => c.url.endsWith('/2026-12-09-IT-25.it.json')));
  assert.ok(s.calls.some(c => c.url.endsWith('/2026-12-10-IT-25.it.json')));
  // Again, and from the next valley: nothing is asked for the same place, only the outline is
  // looked at again for another.
  assert.equal((await s.get('/snow/avalanche?lat=46.2&lon=10.5&lang=it', '8.8.8.8')).body.region.id, 'IT-25-BS-01');
  assert.equal(s.calls.length, asked);
  assert.equal((await s.get('/snow/avalanche?lat=46.1&lon=10.6&lang=it')).body.region.id, 'IT-25-BS-01');
  assert.equal(s.calls.length, asked);
  // In a language the service does not write in, its own file is read.
  const english = await s.get('/snow/avalanche?lat=46.2&lon=10.5&lang=en');
  assert.equal(english.status, 200);
  assert.equal(english.body.none, true);
  // Half an hour later the files are read again.
  s.later(31 * minute);
  await s.get('/snow/avalanche?lat=46.2&lon=10.5&lang=it');
  assert.ok(s.calls.length > asked);
});

test('the fuller bulletin of a place comes first, the others are named', async () => {
  const s = server();
  const res = await s.get('/snow/avalanche?lat=46.54&lon=10.14&lang=it');
  assert.equal(res.status, 200);
  assert.equal(res.body.region.id, 'IT-25-SO-03');
  assert.equal(res.body.region.name, 'RETICHE ORIENTALI');
  assert.deepEqual(res.body.also, [{ name: 'ALPSOLUT', url: 'https://www.livigno.eu/en/avalanche-bulletin', max: 2, region: 'Livigno' }]);
});

test('where no service writes a bulletin the answer says so, and nothing is asked', async () => {
  const s = server();
  const sea = await s.get('/snow/avalanche?lat=40.0&lon=5.0');
  assert.deepEqual(sea.body, { none: true });
  assert.equal(s.calls.length, 0);
  // Inside the box of an area but in none of its regions.
  const plain = await s.get('/snow/avalanche?lat=45.0&lon=9.0');
  assert.deepEqual(plain.body, { none: true });
  // A region with no bulletin today.
  const quiet = server({ ...files, 'https://static.avalanche.report/eaws_bulletins/2026-12-09/2026-12-09-IT-25.it.json': 404, 'https://static.avalanche.report/eaws_bulletins/2026-12-09/2026-12-09-IT-25.json': 404 });
  const none = await quiet.get('/snow/avalanche?lat=46.2&lon=10.5&lang=it');
  assert.equal(none.body.none, true);
  assert.deepEqual(none.body.regions, ['IT-25-BS-01']);
  assert.equal((await s.get('/snow/avalanche?lat=abc&lon=10')).status, 400);
  assert.equal((await s.get('/snow/avalanche')).status, 400);
  assert.equal((await s.get('/snow/else?lat=46&lon=10')).status, 404);
});

test('an outline that cannot be read is asked again, not believed empty', async () => {
  const broken = { ...files, 'https://regions.avalanches.org/micro-regions/latest/IT-25_micro-regions.geojson.json': 500 };
  const s = server(broken);
  assert.equal((await s.get('/snow/avalanche?lat=46.2&lon=10.5&lang=it')).status, 502);
  assert.equal([...s.state.storage.kept.keys()].some(k => k.startsWith('avr:')), false);
  broken['https://regions.avalanches.org/micro-regions/latest/IT-25_micro-regions.geojson.json'] = outlines['IT-25'];
  assert.equal((await s.get('/snow/avalanche?lat=46.2&lon=10.5&lang=it')).body.region.id, 'IT-25-BS-01');
});

const pois = {
  Items: [
    { Id: 'urn:odhactivitypoi:dss:lift:4_1', Shortname: 'Ciampinoi', IsOpen: true, Number: '12', TagIds: ['lifts', 'gondola lift'], LastChange: '2026-12-09T08:00:00+00:00' },
    { Id: 'urn:odhactivitypoi:dss:lift:4_2', Shortname: 'Comici 1', IsOpen: false, Number: '51', TagIds: ['lifts', 'chairlift 6 persons'], LastChange: '2026-12-09T09:30:00+00:00' },
    { Id: 'urn:odhactivitypoi:dss:lift:4_3', Shortname: 'Pudra', IsOpen: false, TagIds: ['lifts', 'ski lift'] },
    { Id: 'urn:odhactivitypoi:dss:lift:4_4', Shortname: 'Skibus', IsOpen: true, TagIds: ['lifts', 'skibus'] },
    { Id: 'urn:odhactivitypoi:dss:slope:4_5', Shortname: 'Saslong', IsOpen: true, Number: '3', Difficulty: '6', TagIds: ['slopes'] },
    { Id: 'urn:odhactivitypoi:dss:slope:4_6', Shortname: 'Falk', IsOpen: false, Difficulty: '4', TagIds: ['slopes'] },
    { Id: 'urn:odhactivitypoi:dss:slope:4_6', Shortname: 'Falk', IsOpen: false, Difficulty: '4', TagIds: ['slopes'] },
    { Id: 'urn:odhactivitypoi:dss:slope:4_7', Shortname: 'Senza stato', Difficulty: '2', TagIds: ['slopes'] },
    { Id: 'urn:odhactivitypoi:dss:snowpark:4_8', Shortname: 'Snowpark', IsOpen: false, TagIds: ['snowpark'] },
  ],
};
const poisAt = 'https://tourism.opendatahub.com/v1/ODHActivityPoi?';

test('lifts and pistes are counted, the closed ones by name', () => {
  const view = liftsView(pois.Items);
  assert.deepEqual(view.lifts, { open: 1, total: 3, closed: [{ name: 'Comici 1', number: '51', kind: 'chair' }, { name: 'Pudra', number: undefined, kind: 'drag' }], more: undefined });
  assert.deepEqual(view.pistes, { open: 1, total: 2, closed: [{ name: 'Falk', number: undefined, difficulty: 'intermediate' }], more: undefined });
  assert.equal(view.updated, Date.UTC(2026, 11, 9, 9, 30) / 1000);
  assert.deepEqual(liftsView(null).lifts, { open: 0, total: 0, closed: [], more: undefined });
  const many = Array.from({ length: 55 }, (_, i) => ({ Id: `urn:odhactivitypoi:dss:lift:9_${i}`, Shortname: `Lift ${String(i).padStart(2, '0')}`, IsOpen: false, TagIds: ['chairlift'] }));
  const long = liftsView(many).lifts;
  assert.equal(long.closed.length, 40);
  assert.equal(long.more, 15);
});

test('the lifts of a place are asked to the open data of South Tyrol and kept five minutes', async () => {
  const s = server({ [poisAt]: pois });
  const first = await s.get('/snow/lifts?lat=46.555&lon=11.76');
  assert.equal(first.status, 200);
  assert.equal(first.body.lifts.open, 1);
  assert.equal(first.body.lifts.total, 3);
  assert.equal(first.body.pistes.total, 2);
  assert.equal(first.body.source.licence, 'CC0');
  assert.equal(s.calls.length, 1);
  const asked = new URL(s.calls[0].url).searchParams;
  assert.equal(asked.get('source'), 'dss');
  assert.equal(asked.get('latitude'), '46.5550');
  assert.equal(asked.get('radius'), '8000');
  // Somebody else, a few hundred meters away: the same answer, not asked again.
  await s.get('/snow/lifts?lat=46.553&lon=11.761', '8.8.8.8');
  assert.equal(s.calls.length, 1);
  s.later(6 * minute);
  await s.get('/snow/lifts?lat=46.555&lon=11.76');
  assert.equal(s.calls.length, 2);
  // The source is down: what was kept is given, however old.
  const down = server({ [poisAt]: pois });
  await down.get('/snow/lifts?lat=46.555&lon=11.76');
  down.object.snow.fetcher = async () => new Response('no', { status: 503 });
  down.later(2 * hour);
  const old = await down.get('/snow/lifts?lat=46.555&lon=11.76');
  assert.equal(old.status, 200);
  assert.equal(old.body.lifts.total, 3);
  const never = server({});
  assert.equal((await never.get('/snow/lifts?lat=46.555&lon=11.76')).status, 502);
});

test('away from the Dolomites the lifts are not asked about', async () => {
  const s = server({ [poisAt]: pois });
  assert.deepEqual((await s.get('/snow/lifts?lat=45.93&lon=7.63')).body, { none: true });
  assert.equal(s.calls.length, 0);
  // In the box but with no lift around: believed for an hour.
  const empty = server({ [poisAt]: { Items: [] } });
  assert.deepEqual((await empty.get('/snow/lifts?lat=46.0&lon=11.0')).body, { none: true });
  empty.later(30 * minute);
  await empty.get('/snow/lifts?lat=46.0&lon=11.0');
  assert.equal(empty.calls.length, 1);
});

test('one address cannot make the server ask the sources without end', async () => {
  const s = server({ [poisAt]: pois });
  const place = i => `/snow/lifts?lat=46.${String(10 + i)}&lon=11.50`;
  for (let i = 0; i < 60; i++) assert.equal((await s.get(place(i))).status, 200);
  assert.equal((await s.get(place(60))).status, 429);
  assert.equal((await s.get(place(3))).status, 200);
  assert.equal((await s.get(place(60), '8.8.8.8')).status, 200);
  s.later(61 * minute);
  assert.equal((await s.get(place(61))).status, 200);
});

test('nothing is kept of who asked', async () => {
  const s = server({ ...files, [poisAt]: pois });
  await s.get('/snow/avalanche?lat=46.54&lon=10.14&lang=it', '203.0.113.77');
  await s.get('/snow/lifts?lat=46.555&lon=11.76', '203.0.113.77');
  assert.equal(JSON.stringify([...s.state.storage.kept]).includes('203.0.113.77'), false);
});

const secrets = { STRAVA_CLIENT_ID: '12345', STRAVA_CLIENT_SECRET: 'shh-secret' };
const tokens = { token_type: 'Bearer', access_token: 'a'.repeat(40), refresh_token: 'b'.repeat(40), expires_at: 1796817600, expires_in: 21600, athlete: { id: 7, firstname: 'Ada', lastname: 'Neve' } };

test('without the secrets of the Strava application, Strava is off', async () => {
  const s = server({});
  assert.deepEqual((await s.get('/strava/config')).body, { ready: false });
  assert.equal((await s.post('/strava/token', { code: 'c'.repeat(40) })).status, 503);
  assert.equal(s.calls.length, 0);
  const on = server({}, secrets);
  assert.deepEqual((await on.get('/strava/config')).body, { ready: true, client: '12345' });
});

test('a code from Strava becomes the tokens, and nothing is kept', async () => {
  const s = server({ 'https://www.strava.com/oauth/token': tokens }, secrets);
  const res = await s.post('/strava/token', { code: 'c'.repeat(40) });
  assert.equal(res.status, 200);
  assert.deepEqual(res.body, { access: 'a'.repeat(40), refresh: 'b'.repeat(40), expires: 1796817600, name: 'Ada Neve' });
  const sent = new URLSearchParams(s.calls[0].options.body);
  assert.equal(sent.get('client_id'), '12345');
  assert.equal(sent.get('client_secret'), 'shh-secret');
  assert.equal(sent.get('grant_type'), 'authorization_code');
  assert.equal(sent.get('code'), 'c'.repeat(40));
  assert.equal(s.state.storage.kept.size, 0);
  // The secret never goes back to the phone.
  assert.equal(JSON.stringify(res.body).includes('shh'), false);
  const again = await s.post('/strava/token', { refresh: 'b'.repeat(40) });
  assert.equal(again.status, 200);
  const renewed = new URLSearchParams(s.calls[1].options.body);
  assert.equal(renewed.get('grant_type'), 'refresh_token');
  assert.equal(renewed.get('refresh_token'), 'b'.repeat(40));
});

test('what is not a code is not sent to Strava, and a refusal is told apart from silence', async () => {
  const s = server({ 'https://www.strava.com/oauth/token': () => 400 }, secrets);
  assert.equal((await s.post('/strava/token', {})).status, 400);
  assert.equal((await s.post('/strava/token', { code: 'has spaces & more' })).status, 400);
  assert.equal((await s.post('/strava/token', { code: 12345678 })).status, 400);
  assert.equal((await s.post('/strava/token', { code: 'c'.repeat(40), more: 'x'.repeat(8000) })).status, 400, 'too long to be a code');
  assert.equal(s.calls.length, 0);
  const refused = await s.post('/strava/token', { code: 'c'.repeat(40) });
  assert.equal(refused.status, 401);
  assert.equal(refused.body.error, 'refused');
  const silent = server({ 'https://www.strava.com/oauth/token': 500 }, secrets);
  assert.equal((await silent.post('/strava/token', { code: 'c'.repeat(40) })).status, 502);
  assert.equal((await s.get('/strava/token')).status, 404);
});

test('disconnecting takes the connection away on the side of Strava', async () => {
  const s = server({ 'https://www.strava.com/oauth/revoke': {} }, secrets);
  assert.deepEqual((await s.post('/strava/revoke', { token: 'b'.repeat(40) })).body, { ok: true });
  assert.equal(s.calls[0].options.headers.Authorization, 'Basic ' + btoa('12345:shh-secret'));
  assert.equal(new URLSearchParams(s.calls[0].options.body).get('token'), 'b'.repeat(40));
  assert.equal((await s.post('/strava/revoke', {})).status, 400);
});

test('one address cannot try codes without end', async () => {
  const s = server({ 'https://www.strava.com/oauth/token': tokens }, secrets);
  for (let i = 0; i < 30; i++) assert.equal((await s.post('/strava/token', { code: 'c'.repeat(40) })).status, 200);
  assert.equal((await s.post('/strava/token', { code: 'c'.repeat(40) })).status, 429);
  assert.equal((await s.post('/strava/token', { code: 'c'.repeat(40) }, '8.8.8.8')).status, 200);
});
