// The pistes of OpenStreetMap with a copy kept, through the worker, with an in-memory stand-in
// for the Durable Object and for the public servers: `npm test` in server/.
import test from 'node:test';
import assert from 'node:assert/strict';

const { default: worker, Maps, mapQuestion, mapWords, mapAnswer } = await import('../src/index.js');

const box = '46.49,10.08,46.56,10.21';
const pistes = (b = box) => `[out:json][timeout:30];
(way["piste:type"="downhill"](${b});way["aerialway"](${b}););
out tags geom;
(relation["site"="piste"](${b});nwr["landuse"="winter_sports"](${b}););
out tags center;`;
const terrain = `[out:json][timeout:40];
(way["piste:type"="downhill"](${box});way["aerialway"](${box}););
out tags geom;
(nwr["tourism"="alpine_hut"]["name"](${box});nwr["amenity"~"^(restaurant|cafe|bar|pub|fast_food)$"]["name"](${box}););
out tags center 600;`;
const resorts = `[out:json][timeout:30];
(nwr["landuse"="winter_sports"]["name"](around:108000,46.5,10.1);relation["site"="piste"]["name"](around:108000,46.5,10.1););
out tags center 120;`;

// The questions as the app writes them, word for word (UnitTests/MapCopyTests.swift).
const fromTheApp = [
  `[out:json][timeout:40];
(way["piste:type"="downhill"](46.48,10.05,46.60,10.23);way["aerialway"](46.48,10.05,46.60,10.23););
out tags geom;
(nwr["tourism"="alpine_hut"]["name"](46.48,10.05,46.60,10.23);nwr["amenity"~"^(restaurant|cafe|bar|pub|fast_food)$"]["name"](46.48,10.05,46.60,10.23););
out tags center 600;`,
  `[out:json][timeout:30];
(way["piste:type"="downhill"](46.48,10.10,46.56,10.18);way["aerialway"](46.48,10.10,46.56,10.18););
out tags geom;
(relation["site"="piste"](46.48,10.10,46.56,10.18);nwr["landuse"="winter_sports"](46.48,10.10,46.56,10.18););
out tags center;`,
  `[out:json][timeout:30];
(nwr["landuse"="winter_sports"]["name"](around:108000,46.5,10.1);relation["site"="piste"]["name"](around:108000,46.5,10.1););
out tags center 120;`,
  // West of Greenwich and south of the equator, and the widest square the app asks for.
  pistes('-41.14,-71.46,-41.06,-71.34'),
  pistes('68.36,27.27,68.48,27.57'),
  // A day across a whole valley and the next.
  pistes('46.30,9.90,46.70,10.60'),
];

const data = (elements = [{ type: 'way', id: 1, tags: { name: 'Carosello' } }], more = {}) =>
  JSON.stringify({ version: 0.6, generator: 'Overpass API', elements, ...more });

function fakeState() {
  const kept = new Map();
  const waited = [];
  let alarm = null;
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
      // The waking the object asks for: one, as Cloudflare keeps it.
      async getAlarm() {
        return alarm;
      },
      async setAlarm(at) {
        alarm = Number(at);
      },
      async deleteAlarm() {
        alarm = null;
      },
      kept,
    },
    waitUntil: p => waited.push(p),
    waited,
  };
}

/// A server of the app with public servers that answer as told: `answers` maps a host to what
/// it says (a string, a number for a status, or a function), each call counted.
function server(answers) {
  const state = fakeState();
  const object = new Maps(state, {});
  object.servers = Object.keys(answers).map(host => `https://${host}/api/interpreter`);
  object.patience = 30;
  let clock = Date.UTC(2026, 11, 9, 10);
  object.now = () => clock;
  const calls = [];
  const before = globalThis.fetch;
  globalThis.fetch = async (url, init) => {
    const host = new URL(url).host;
    calls.push({ host, body: String(init.body), agent: init.headers['User-Agent'] });
    let says = answers[host];
    if (typeof says === 'function') says = await says(init);
    if (typeof says === 'number') return new Response('no', { status: says });
    return new Response(says, { status: 200 });
  };
  const env = { MAPS: { idFromName: n => n, get: () => ({ fetch: r => object.fetch(r) }) } };
  const ask = async (query, ip = '9.9.9.9') => {
    const res = await worker.fetch(new Request('https://skiapex.test/osm/interpreter', {
      method: 'POST',
      headers: { 'CF-Connecting-IP': ip, 'Content-Type': 'application/x-www-form-urlencoded; charset=utf-8' },
      body: 'data=' + encodeURIComponent(query),
    }), env);
    return { status: res.status, copy: res.headers.get('X-Copy'), text: await res.text() };
  };
  return {
    ask, calls, state, object, answers,
    later: ms => { clock += ms; },
    settled: () => Promise.all(state.waited.map(p => p.catch(() => null))),
    done: () => { globalThis.fetch = before; },
    // The questions put by to be asked again, and when the object asked to be woken.
    waiting: () => [...state.storage.kept].filter(([k]) => k.startsWith('osmw:')).map(([, v]) => v),
    alarm: () => state.storage.getAlarm(),
    // Wakes the object when it is time, as Cloudflare does: the alarm is no longer set while
    // the object is awake. False when it is not time yet, or nobody asked to be woken.
    wake: async () => {
      const at = await state.storage.getAlarm();
      if (at === null || at > clock) return false;
      await state.storage.deleteAlarm();
      await object.alarm();
      return true;
    },
    // Time goes by, and the object is woken each time it asked to be: how long it waited each time.
    wakings: async () => {
      const pauses = [];
      for (let at = await state.storage.getAlarm(); at !== null; at = await state.storage.getAlarm()) {
        if (pauses.length >= 60) throw new Error('woken again and again, without end');
        pauses.push(Math.max(0, at - clock) / 1000);
        clock = Math.max(clock, at);
        await state.storage.deleteAlarm();
        await object.alarm();
      }
      return pauses;
    },
  };
}

const hour = 3600 * 1000, day = 24 * hour;

test('the questions of the app are map questions, and nothing else is', () => {
  for (const q of [pistes(), terrain, resorts, ...fromTheApp]) assert.ok(mapQuestion(q), q);
  // The same question whatever its spaces.
  assert.equal(mapQuestion(pistes()), mapQuestion(pistes().replace(/\n/g, ' ')));
  assert.equal(mapQuestion('[out:json];node(1);out;'), null);
  assert.equal(mapQuestion('[out:json][timeout:30];(way["highway"](46.49,10.08,46.56,10.21););out tags geom;'), null);
  assert.equal(mapQuestion('[out:json][timeout:30];(way["aerialway"](46.49,10.08,46.56,10.21););out meta;'), null);
  assert.equal(mapQuestion('[out:csv(name)][timeout:30];(way["aerialway"](46.49,10.08,46.56,10.21););out tags geom;'), null);
  // The Alps in one go, a box upside down, a place that is nowhere.
  assert.equal(mapQuestion(pistes('44.00,6.00,48.00,14.00')), null);
  assert.equal(mapQuestion(pistes('46.56,10.08,46.49,10.21')), null);
  assert.equal(mapQuestion(pistes('96.49,10.08,96.56,10.21')), null);
  assert.equal(mapQuestion(resorts.replaceAll('108000', '900000')), null);
  assert.equal(mapQuestion(null), null);
  assert.equal(mapQuestion('x'.repeat(3000)), null);
});

test('an answer is data, or it is not', () => {
  const bytes = s => new TextEncoder().encode(s);
  assert.deepEqual(mapAnswer(bytes(data())), { empty: false });
  assert.deepEqual(mapAnswer(bytes(data([]))), { empty: true });
  assert.equal(mapAnswer(bytes('<html><body>The server is probably too busy</body></html>')), null);
  assert.equal(mapAnswer(bytes(data([], { remark: 'runtime error: Query timed out in "query" at line 3 after 31 seconds.' }))), null);
  assert.equal(mapAnswer(bytes('{"version": 0.6}')), null);
  // A long one, judged by its ends: whole, cut short, with an error at its end.
  const long = data(Array.from({ length: 9000 }, (_, i) => ({ type: 'way', id: i, tags: { name: 'Pista numero ' + i } })));
  assert.ok(long.length > 256 * 1024);
  assert.deepEqual(mapAnswer(bytes(long)), { empty: false });
  assert.equal(mapAnswer(bytes(long.slice(0, -40))), null);
  assert.equal(mapAnswer(bytes(long.slice(0, -1) + ',"remark":"runtime error: out of memory"}')), null);
});

test('a question is asked to the public servers once, then answered from the copy', async () => {
  const s = server({ one: data() });
  try {
    const first = await s.ask(pistes());
    assert.equal(first.status, 200);
    assert.equal(first.copy, 'new');
    assert.equal(first.text, data());
    assert.equal(s.calls.length, 1);
    assert.equal(s.calls[0].agent, 'SkiApex server');
    assert.equal(new URLSearchParams(s.calls[0].body).get('data'), pistes());
    const again = await s.ask(pistes().replace(/\n/g, ' '), '8.8.8.8');
    assert.equal(again.copy, 'kept');
    assert.equal(again.text, data());
    assert.equal(s.calls.length, 1);
    // Another place is another question.
    assert.equal((await s.ask(pistes('45.90,7.60,45.99,7.75'))).copy, 'new');
    assert.equal(s.calls.length, 2);
  } finally {
    s.done();
  }
});

test('nothing is kept of who asked', async () => {
  const s = server({ one: data() });
  try {
    await s.ask(pistes(), '203.0.113.77');
    const all = JSON.stringify([...s.state.storage.kept].map(([k, v]) => [k, v instanceof Uint8Array ? '' : v]));
    assert.ok(!all.includes('203.0.113.77'));
    assert.deepEqual([...s.state.storage.kept.keys()].map(k => k.slice(0, 5)).sort(), ['osmd:', 'osmi:']);
  } finally {
    s.done();
  }
});

test('what is not a map question is refused, and the public servers are not asked', async () => {
  const s = server({ one: data() });
  try {
    assert.equal((await s.ask('[out:json];node(1);out;')).status, 400);
    assert.equal((await s.ask(pistes('44.00,6.00,48.00,14.00'))).status, 400);
    assert.equal((await s.ask('x'.repeat(9000))).status, 413);
    assert.equal(s.calls.length, 0);
    const env = { MAPS: { idFromName: n => n, get: () => ({ fetch: r => s.object.fetch(r) }) } };
    assert.equal((await worker.fetch(new Request('https://skiapex.test/osm/interpreter'), env)).status, 404);
  } finally {
    s.done();
  }
});

test('a broken server is passed over and a slow one is not waited for', async () => {
  let slow, stopped = false;
  const s = server({
    full: 429,
    broken: '<html>error</html>',
    // It gives up when it is told that somebody else answered.
    slow: init => new Promise((r, no) => {
      slow = setTimeout(() => r(data([{ type: 'way', id: 9 }])), 5000);
      init.signal.addEventListener('abort', () => { clearTimeout(slow); stopped = true; no(new Error('stopped')); });
    }),
    good: data(),
  });
  try {
    const started = Date.now();
    const got = await s.ask(pistes());
    assert.equal(got.copy, 'new');
    assert.equal(got.text, data());
    assert.deepEqual(s.calls.map(c => c.host), ['full', 'broken', 'slow', 'good']);
    assert.ok(Date.now() - started < 2000);
    assert.ok(stopped);
  } finally {
    clearTimeout(slow);
    s.done();
  }
});

test('with every public server down the copy answers, however old; with no copy, nothing does', async () => {
  const s = server({ one: data(), two: data() });
  try {
    await s.ask(pistes());
    s.answers.one = 504;
    s.answers.two = '<html>error</html>';
    s.later(30 * day);
    const old = await s.ask(pistes());
    assert.equal(old.status, 200);
    assert.equal(old.copy, 'old');
    assert.equal(old.text, data());
    await s.settled();
    assert.equal((await s.ask(pistes())).copy, 'old');
    assert.equal((await s.ask(terrain)).status, 502);
  } finally {
    s.done();
  }
});

test('a copy past its week is given at once and renewed meanwhile', async () => {
  const s = server({ one: data() });
  try {
    await s.ask(pistes());
    s.later(6 * day);
    assert.equal((await s.ask(pistes())).copy, 'kept');
    assert.equal(s.calls.length, 1);
    s.later(2 * day);
    const renewed = data([{ type: 'way', id: 2, tags: { name: 'Mottolino' } }]);
    s.answers.one = renewed;
    const old = await s.ask(pistes());
    assert.equal(old.copy, 'old');
    assert.equal(old.text, data());
    await s.settled();
    assert.equal(s.calls.length, 2);
    const fresh = await s.ask(pistes());
    assert.equal(fresh.copy, 'kept');
    assert.equal(fresh.text, renewed);
    // The pieces of the old copy are gone.
    assert.equal([...s.state.storage.kept.keys()].filter(k => k.startsWith('osmd:')).length, 1);
  } finally {
    s.done();
  }
});

test('"nothing here" is believed for six hours only', async () => {
  const s = server({ one: data([]) });
  try {
    assert.equal((await s.ask(pistes())).copy, 'new');
    s.later(5 * hour);
    assert.equal((await s.ask(pistes())).copy, 'kept');
    s.later(2 * hour);
    s.answers.one = data();
    const now = await s.ask(pistes());
    assert.equal(now.copy, 'new');
    assert.equal(now.text, data());
    // And an empty copy is not given when the servers are down.
    const t = server({ one: data([]) });
    await t.ask(pistes());
    t.answers.one = 502;
    t.later(7 * hour);
    assert.equal((await t.ask(pistes())).status, 502);
    t.done();
  } finally {
    s.done();
  }
});

test('a long answer is kept in pieces and comes back the same', async () => {
  const long = data(Array.from({ length: 60000 }, (_, i) => ({ type: 'way', id: i, tags: { name: 'Pista è ž ' + i } })));
  assert.ok(long.length > 2 * 1024 * 1024);
  const s = server({ one: long });
  try {
    assert.equal((await s.ask(pistes())).text, long);
    assert.ok([...s.state.storage.kept.keys()].filter(k => k.startsWith('osmd:')).length >= 3);
    const again = await s.ask(pistes());
    assert.equal(again.copy, 'kept');
    assert.equal(again.text, long);
    // A piece lost: the copy is not given, the question is asked again.
    const piece = [...s.state.storage.kept.keys()].find(k => k.startsWith('osmd:') && k.endsWith(':1'));
    s.state.storage.kept.delete(piece);
    assert.equal((await s.ask(pistes())).copy, 'new');
  } finally {
    s.done();
  }
});

test('the same question asked twice at once goes to the public servers once', async () => {
  let let_go;
  const s = server({ one: () => new Promise(r => { let_go = () => r(data()); }) });
  try {
    const a = s.ask(pistes()), b = s.ask(pistes(), '8.8.8.8');
    while (!let_go) await new Promise(r => setTimeout(r, 5));
    let_go();
    assert.equal((await a).text, data());
    assert.equal((await b).text, data());
    assert.equal(s.calls.length, 1);
  } finally {
    s.done();
  }
});

test('one address cannot send the public servers question after question', async () => {
  const s = server({ one: data() });
  try {
    const place = i => pistes(`46.${String(10 + i)},10.08,46.${String(10 + i + 5)},10.21`);
    for (let i = 0; i < 40; i++) assert.equal((await s.ask(place(i))).status, 200);
    assert.equal((await s.ask(place(40))).status, 429);
    // What is kept is still given, and somebody else may still ask.
    assert.equal((await s.ask(place(3))).copy, 'kept');
    assert.equal((await s.ask(place(40), '8.8.8.8')).status, 200);
    s.later(61 * 60 * 1000);
    assert.equal((await s.ask(place(41))).status, 200);
  } finally {
    s.done();
  }
});

test('the copies nobody asks for go after a long time', async () => {
  const s = server({ one: data() });
  try {
    await s.ask(pistes());
    await s.ask(terrain);
    s.later(150 * day);
    assert.equal((await s.ask(terrain)).status, 200);
    await s.settled();
    s.later(100 * day);
    await s.object.tidy(s.object.now());
    const left = [...s.state.storage.kept.keys()];
    assert.equal(left.filter(k => k.startsWith('osmi:')).length, 1);
    assert.equal(left.filter(k => k.startsWith('osmd:')).length, 1);
    assert.equal((await s.ask(terrain)).status, 200);
  } finally {
    s.done();
  }
});

test('the public servers are asked the question as it was checked, not as it was sent', async () => {
  // The words of the app go on as they are.
  for (const q of [pistes(), terrain, resorts, ...fromTheApp]) assert.equal(mapWords(mapQuestion(q)), q);
  assert.equal(mapWords(mapQuestion(pistes().replace(/\n/g, '  '))), pistes());
  // With a space inside a name it is the same question here, and to the public servers it was
  // another one: they found no piste of the kind "down hill", and that nothing was kept as the
  // answer to the real question, for whoever asked it after.
  const bent = pistes().replace('downhill', 'down hill').replace('fast_food', 'fast _food');
  assert.equal(mapQuestion(bent), mapQuestion(pistes()));
  const s = server({ one: init => (new URLSearchParams(String(init.body)).get('data').includes('down hill') ? data([]) : data()) });
  try {
    const first = await s.ask(bent);
    assert.equal(first.status, 200);
    assert.equal(first.text, data());
    assert.equal(new URLSearchParams(s.calls[0].body).get('data'), pistes());
    const real = await s.ask(pistes(), '8.8.8.8');
    assert.equal(real.copy, 'kept');
    assert.equal(real.text, data());
    assert.equal(s.calls.length, 1);
  } finally {
    s.done();
  }
});

test('a question nobody answered is asked again by the server itself, and then it is here', async () => {
  const s = server({ main: 521, full: 504, shared: 429, broken: '<html>error</html>' });
  const logged = [], log = console.log;
  console.log = (...words) => logged.push(words.join(' '));
  try {
    const started = s.object.now();
    assert.equal((await s.ask(pistes(), '203.0.113.77')).status, 502);
    assert.equal(s.calls.length, 4);
    // Put by: the question as the public servers read it, how many times it was tried again,
    // when next. Not who asked, in what is kept or in the log.
    assert.deepEqual(s.waiting(), [{ query: pistes(), tries: 0, at: started + 5000 }]);
    assert.equal(await s.alarm(), started + 5000);
    assert.deepEqual(logged, ['No public server answered: main 521, full 504, shared 429, broken not data']);
    assert.ok(!JSON.stringify([...s.state.storage.kept]).includes('203.0.113.77'));
    // Not before its time.
    s.later(4000);
    assert.equal(await s.wake(), false);
    assert.equal(s.calls.length, 4);
    s.answers.shared = data();
    s.later(1000);
    assert.equal(await s.wake(), true);
    assert.deepEqual(s.calls.slice(4).map(c => c.host), ['main', 'full', 'shared']);
    assert.equal(new URLSearchParams(s.calls[6].body).get('data'), pistes());
    // Nothing waits any more, nobody is to be woken, and the answer is here for whoever asks.
    assert.deepEqual(s.waiting(), []);
    assert.equal(await s.alarm(), null);
    const again = await s.ask(pistes(), '8.8.8.8');
    assert.equal(again.copy, 'kept');
    assert.equal(again.text, data());
    assert.equal(s.calls.length, 7);
    assert.equal(logged.length, 1);
  } finally {
    console.log = log;
    s.done();
  }
});

test('a question put by waits longer each time, and after an hour it is forgotten', async () => {
  const s = server({ one: 504, two: 429 });
  const log = console.log;
  console.log = () => {};
  try {
    const started = s.object.now();
    assert.equal((await s.ask(pistes())).status, 502);
    assert.deepEqual(await s.wakings(), [5, 15, 45, 120, 300, 900, 2400]);
    // Asked eight times in all: by the phone, then seven times by itself.
    assert.equal(s.calls.length, 16);
    assert.deepEqual(s.waiting(), []);
    assert.equal(await s.alarm(), null);
    assert.ok(s.object.now() - started < 65 * 60 * 1000);
    // A phone that asks again starts it over.
    assert.equal((await s.ask(pistes())).status, 502);
    assert.deepEqual(s.waiting(), [{ query: pistes(), tries: 0, at: s.object.now() + 5000 }]);
  } finally {
    console.log = log;
    s.done();
  }
});

test('a question that fails again while it waits is put by once, and its time is not put off', async () => {
  const s = server({ one: 504 });
  const log = console.log;
  console.log = () => {};
  try {
    const started = s.object.now();
    assert.equal((await s.ask(pistes())).status, 502);
    s.later(2000);
    assert.equal((await s.ask(pistes(), '8.8.8.8')).status, 502);
    // Another question has a time of its own.
    assert.equal((await s.ask(terrain)).status, 502);
    assert.deepEqual(s.waiting(), [
      { query: pistes(), tries: 0, at: started + 5000 },
      { query: terrain, tries: 0, at: started + 7000 },
    ]);
    assert.equal(await s.alarm(), started + 5000);
    // Only the one whose time has come is asked, and the object is woken again for the other.
    s.later(3000);
    assert.equal(await s.wake(), true);
    assert.equal(s.calls.length, 4);
    assert.equal(new URLSearchParams(s.calls[3].body).get('data'), pistes());
    assert.deepEqual(s.waiting(), [
      { query: pistes(), tries: 1, at: started + 20000 },
      { query: terrain, tries: 0, at: started + 7000 },
    ]);
    assert.equal(await s.alarm(), started + 7000);
  } finally {
    console.log = log;
    s.done();
  }
});

test('a question answered meanwhile is not asked again', async () => {
  const s = server({ one: 504 });
  const log = console.log;
  console.log = () => {};
  try {
    assert.equal((await s.ask(pistes())).status, 502);
    s.answers.one = data();
    s.later(1000);
    // The phone asks once more, as the app does after a pause, and this time there is an answer.
    assert.equal((await s.ask(pistes())).copy, 'new');
    assert.deepEqual(s.waiting(), []);
    s.later(10000);
    assert.equal(await s.wake(), true);
    assert.equal(s.calls.length, 2);
    assert.equal(await s.alarm(), null);
  } finally {
    console.log = log;
    s.done();
  }
});

test('an old copy that could not be renewed is renewed by the server itself', async () => {
  const s = server({ one: data() });
  const log = console.log;
  console.log = () => {};
  try {
    await s.ask(pistes());
    s.later(8 * day);
    s.answers.one = 504;
    assert.equal((await s.ask(pistes())).copy, 'old');
    await s.settled();
    assert.equal(s.waiting().length, 1);
    const renewed = data([{ type: 'way', id: 2, tags: { name: 'Mottolino' } }]);
    s.answers.one = renewed;
    assert.deepEqual(await s.wakings(), [5]);
    const fresh = await s.ask(pistes());
    assert.equal(fresh.copy, 'kept');
    assert.equal(fresh.text, renewed);
    assert.equal(s.calls.length, 3);
  } finally {
    console.log = log;
    s.done();
  }
});

test('only so many questions wait, and a few are asked at each waking', async () => {
  const s = server({ one: 504 });
  const log = console.log;
  console.log = () => {};
  try {
    const place = i => pistes(`46.${String(10 + i)},10.08,46.${String(10 + i + 5)},10.21`);
    for (let i = 0; i < 45; i++) assert.equal((await s.ask(place(i), '10.0.0.' + i)).status, 502);
    assert.equal(s.waiting().length, 40);
    assert.equal(s.calls.length, 45);
    // The servers are back: three questions at each waking, a second apart, until none waits.
    s.answers.one = data();
    let most = 0, before = s.calls.length;
    const alarm = s.object.alarm.bind(s.object);
    s.object.alarm = async () => {
      await alarm();
      most = Math.max(most, s.calls.length - before);
      before = s.calls.length;
    };
    assert.deepEqual(await s.wakings(), [5, ...Array(13).fill(1)]);
    assert.equal(most, 3);
    assert.equal(s.calls.length, 85);
    assert.deepEqual(s.waiting(), []);
    assert.equal((await s.ask(place(7), '8.8.8.8')).copy, 'kept');
    // The five that found no room were not put by: a phone that asks is the one that asks.
    assert.equal((await s.ask(place(42), '8.8.8.8')).copy, 'new');
  } finally {
    console.log = log;
    s.done();
  }
});
