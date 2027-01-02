// Accounts, friends and leaderboards through the worker, with an in-memory stand-in for the
// Durable Object: `npm test` in server/.
import test from 'node:test';
import assert from 'node:assert/strict';

const { default: worker, Accounts } = await import('../src/index.js');

function fakeState() {
  const data = new Map();
  let alarm = null;
  return {
    storage: {
      async get(k) {
        return structuredClone(data.get(k));
      },
      async put(k, v) {
        if (typeof k === 'object') for (const [a, b] of Object.entries(k)) data.set(a, structuredClone(b));
        else data.set(k, structuredClone(v));
      },
      async delete(k) {
        for (const key of Array.isArray(k) ? k : [k]) data.delete(key);
      },
      async list({ prefix = '', startAfter = '', limit = Infinity } = {}) {
        const found = [...data.entries()].filter(([k]) => k.startsWith(prefix) && k > startAfter).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
        return new Map(found.slice(0, limit).map(([k, v]) => [k, structuredClone(v)]));
      },
      async setAlarm(when) {
        alarm = when;
      },
      async getAlarm() {
        return alarm;
      },
      data,
    },
  };
}

/// `objectEnv`: the settings as the object of the accounts has them; `workerEnv`: the ones the
/// worker itself reads, for the pages.
function server(objectEnv, workerEnv = {}) {
  const state = fakeState();
  const object = new Accounts(state, objectEnv);
  const env = {
    ...workerEnv,
    ACCOUNTS: {
      idFromName: name => name,
      get: () => ({ fetch: (input, init) => object.fetch(input instanceof Request ? input : new Request(input, init)) }),
    },
  };
  const call = async (method, path, { token, body, headers = {} } = {}) => {
    const h = { 'CF-Connecting-IP': '9.9.9.9', ...headers };
    if (token) h.Authorization = 'Bearer ' + token;
    if (body !== undefined) h['Content-Type'] = 'application/json';
    const res = await worker.fetch(new Request('https://skiapex.test' + path, {
      method,
      headers: h,
      body: body === undefined ? undefined : JSON.stringify(body),
    }), env);
    const type = res.headers.get('Content-Type') || '';
    return { status: res.status, body: type.includes('json') ? await res.json() : await res.text() };
  };
  const signUp = async username => {
    const made = await call('POST', '/v1/accounts', { body: { username, password: 'neve-2026' } });
    assert.equal(made.status, 201);
    return { token: made.body.token, id: made.body.account.id };
  };
  const befriend = async (a, b) => {
    const { body } = await call('POST', '/v1/me/invite', { token: a.token, body: {} });
    const accepted = await call('POST', '/v1/friends', { token: b.token, body: { code: body.code } });
    assert.equal(accepted.status, 201);
  };
  // Bytes instead of JSON, there and back: for the profile pictures.
  const send = (method, path, { token, bytes, type = 'image/jpeg' } = {}) => worker.fetch(new Request('https://skiapex.test' + path, {
    method,
    headers: { 'CF-Connecting-IP': '9.9.9.9', ...(token ? { Authorization: 'Bearer ' + token } : {}), ...(bytes ? { 'Content-Type': type } : {}) },
    body: bytes,
    ...(bytes instanceof ReadableStream ? { duplex: 'half' } : {}),
  }), env);
  return { call, signUp, befriend, send, data: state.storage.data, object };
}

const day = (date, vertical, more = {}) => ({ date, vertical, runs: 10, distance: 20000, time: 7200, maxSpeed: 18, ...more });

/// Something sent a piece at a time: its beginning at once, the rest when `finish` is called.
function slowly(bytes) {
  let controller;
  const stream = new ReadableStream({
    start(c) {
      controller = c;
      c.enqueue(bytes.slice(0, 10));
    },
  });
  return {
    stream,
    finish() {
      controller.enqueue(bytes.slice(10));
      controller.close();
    },
  };
}

const moment = () => new Promise(resolve => setTimeout(resolve, 20));

/// Many accounts, each made from an address of its own (one address may only make a few), and
/// each with four iPhones: `phone(n, k)` is the token of the k-th iPhone of the n-th account.
const phone = (n, k) => (n.toString(16).padStart(2, '0') + k).repeat(22).slice(0, 64);
async function crowd(call, count) {
  const people = [];
  for (let n = 0; n < count; n++) {
    const made = await call('POST', '/v1/accounts', { body: { username: 'Sciatore' + n, password: 'neve-2026' }, headers: { 'CF-Connecting-IP': '10.0.0.' + n } });
    assert.equal(made.status, 201);
    const who = { token: made.body.token, id: made.body.account.id };
    for (let k = 0; k < 4; k++) assert.equal((await call('PUT', '/v1/me/device', { token: who.token, body: { token: phone(n, k) } })).status, 200);
    people.push(who);
  }
  return people;
}

/// The key Apple would give for the notifications, made here.
async function appleKey() {
  const { privateKey } = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
  const pkcs8 = Buffer.from(await crypto.subtle.exportKey('pkcs8', privateKey)).toString('base64');
  return `-----BEGIN PRIVATE KEY-----\n${pkcs8.match(/.{1,64}/g).join('\n')}\n-----END PRIVATE KEY-----`;
}

/// What Apple would sign for someone who signs in with it: the object is given the key to check
/// it with, and the answer makes the token of a person there.
async function appleTokens(object) {
  const pair = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify']);
  object.jwks.set('apple', { keys: [{ ...(await crypto.subtle.exportKey('jwk', pair.publicKey)), kid: 'k1' }], at: Date.now() });
  const b64 = bytes => Buffer.from(bytes).toString('base64url');
  return async sub => {
    const claims = { iss: 'https://appleid.apple.com', aud: 'win.shadowbyte.skiapex', sub, exp: Math.floor(Date.now() / 1000) + 600 };
    const head = b64(JSON.stringify({ alg: 'RS256', kid: 'k1' })) + '.' + b64(JSON.stringify(claims));
    return head + '.' + b64(new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', pair.privateKey, new TextEncoder().encode(head))));
  };
}

test('an account signs up, signs in and out, and is not kept in clear', async () => {
  const { call, signUp, data } = server();
  const alessio = await signUp('Alessio');
  assert.equal((await call('GET', '/v1/me', { token: alessio.token })).body.name, 'Alessio');
  assert.equal((await call('POST', '/v1/accounts', { body: { username: 'alessio', password: 'neve-2026' } })).status, 409);
  assert.equal((await call('POST', '/v1/accounts', { body: { username: 'ab', password: 'neve-2026' } })).status, 400);
  assert.equal((await call('POST', '/v1/accounts', { body: { username: 'Corta', password: 'neve' } })).status, 400);
  assert.equal((await call('POST', '/v1/sessions', { body: { username: 'ALESSIO', password: 'sbagliata' } })).status, 403);
  const again = await call('POST', '/v1/sessions', { body: { username: 'ALESSIO', password: 'neve-2026' } });
  assert.equal(again.status, 200);
  assert.equal((await call('DELETE', '/v1/sessions', { token: again.body.token })).status, 200);
  assert.equal((await call('GET', '/v1/me', { token: again.body.token })).status, 401);
  assert.equal((await call('GET', '/v1/me', { token: alessio.token })).status, 200);
  assert.equal((await call('GET', '/v1/me')).status, 401);
  const stored = JSON.stringify([...data.entries()]);
  assert.ok(!stored.includes('neve-2026'), 'the password is hashed');
  assert.ok(!stored.includes(alessio.token), 'the token is hashed');
});

test('an invitation makes two people friends both ways, once', async () => {
  const { call, signUp } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const invite = await call('POST', '/v1/me/invite', { token: a.token, body: {} });
  assert.equal(invite.status, 201);
  assert.match(invite.body.code, /^[A-HJ-NP-Z2-9]{8}$/);
  assert.equal((await call('POST', '/v1/me/invite', { token: a.token, body: {} })).body.code, invite.body.code, 'the same link until you change it');
  assert.equal((await call('GET', '/v1/invites/' + invite.body.code.toLowerCase())).body.name, 'Alessio');
  assert.equal((await call('POST', '/v1/friends', { token: a.token, body: { code: invite.body.code } })).status, 409, 'not with yourself');
  assert.equal((await call('POST', '/v1/friends', { token: b.token, body: { code: 'AAAAAAAA' } })).status, 404);
  assert.equal((await call('POST', '/v1/friends', { token: b.token, body: { code: invite.body.code } })).status, 201);
  assert.equal((await call('POST', '/v1/friends', { token: b.token, body: { code: invite.body.code } })).status, 200, 'already friends');
  assert.deepEqual((await call('GET', '/v1/friends', { token: a.token })).body.friends.map(f => f.name), ['Alex']);
  assert.deepEqual((await call('GET', '/v1/friends', { token: b.token })).body.friends.map(f => f.name), ['Alessio']);
  const renewed = await call('POST', '/v1/me/invite', { token: a.token, body: { renew: true } });
  assert.notEqual(renewed.body.code, invite.body.code);
  assert.equal((await call('GET', '/v1/invites/' + invite.body.code)).status, 404, 'the old link stops working');
  assert.equal((await call('DELETE', '/v1/friends/' + a.id, { token: b.token })).status, 200);
  assert.deepEqual((await call('GET', '/v1/friends', { token: a.token })).body.friends, []);
  assert.equal((await call('DELETE', '/v1/friends/' + a.id, { token: b.token })).status, 404);
});

test('the leaderboard has you and your friends, and nobody else', async () => {
  const { call, signUp, befriend } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Estraneo');
  await befriend(a, b);
  const sent = await call('PUT', '/v1/me/seasons/2026', { token: a.token, body: { days: [
    day('2026-12-06', 4000), day('2026-12-06', 1000, { maxSpeed: 22 }), day('2027-01-10', 5000),
  ] } });
  assert.equal(sent.status, 200);
  assert.equal(sent.body.days, 2, 'two recordings on the same date are one day on the mountain');
  assert.equal(sent.body.vertical, 10000);
  assert.equal(sent.body.maxSpeed, 22);
  await call('PUT', '/v1/me/seasons/2026', { token: b.token, body: { days: [day('2026-12-20', 7000)] } });
  await call('PUT', '/v1/me/seasons/2026', { token: c.token, body: { days: [day('2026-12-20', 99000)] } });

  const board = await call('GET', '/v1/board?season=2026', { token: a.token });
  assert.deepEqual(board.body.rows.map(r => r.name).sort(), ['Alessio', 'Alex']);
  const me = board.body.rows.find(r => r.me);
  assert.equal(me.name, 'Alessio');
  assert.equal(me.runs, 30);
  assert.equal(board.body.rows.find(r => !r.me).vertical, 7000);
  assert.deepEqual((await call('GET', '/v1/board?season=2026', { token: c.token })).body.rows.map(r => r.vertical), [60000],
    'alone on your board, and a day is capped at what a day can be');
  assert.deepEqual((await call('GET', '/v1/board?season=2025', { token: a.token })).body.rows.map(r => r.days), [0, 0]);

  // Sent again with a day less: the totals follow, they do not pile up.
  const fewer = await call('PUT', '/v1/me/seasons/2026', { token: a.token, body: { days: [day('2027-01-10', 5000)] } });
  assert.equal(fewer.body.vertical, 5000);
  assert.equal(fewer.body.days, 1);
});

test('what is sent is checked', async () => {
  const { call, signUp } = server();
  const a = await signUp('Alessio');
  assert.equal((await call('PUT', '/v1/me/seasons/2026', { body: { days: [] } })).status, 401);
  assert.equal((await call('PUT', '/v1/me/seasons/2026', { token: a.token, body: { days: 'tutti' } })).status, 400);
  assert.equal((await call('PUT', '/v1/me/seasons/2026', { token: a.token, body: { days: [{ date: 'ieri', vertical: 1 }] } })).status, 400);
  assert.equal((await call('PUT', '/v1/me/seasons/1999', { token: a.token, body: { days: [] } })).status, 400);
  assert.equal((await call('PUT', '/v1/me/seasons/2026', { token: a.token, body: { days: new Array(401).fill(day('2026-12-01', 1)) } })).status, 400);
  const odd = await call('PUT', '/v1/me/seasons/2026', { token: a.token, body: { days: [{ date: '2026-12-01', vertical: 'molto', runs: -4, maxSpeed: 900 }] } });
  assert.equal(odd.body.vertical, 0);
  assert.equal(odd.body.runs, 0);
  assert.equal(odd.body.maxSpeed, 70);
  assert.equal((await call('GET', '/v1/board', { token: a.token })).status, 400);
  assert.equal((await call('GET', '/v1/altro', { token: a.token })).status, 404);
  assert.equal((await call('GET', '/altro')).status, 404);
  assert.equal((await call('GET', '/')).body.name, 'Ski Apex');
});

test('a deleted account leaves nothing behind', async () => {
  const { call, signUp, befriend, data } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  await befriend(a, b);
  await call('PUT', '/v1/me/seasons/2026', { token: a.token, body: { days: [day('2026-12-06', 4000)] } });
  assert.equal((await call('DELETE', '/v1/me', { token: a.token, body: { password: 'sbagliata' } })).status, 403);
  assert.equal((await call('DELETE', '/v1/me', { token: a.token, body: { password: 'neve-2026' } })).status, 200);
  assert.equal((await call('GET', '/v1/me', { token: a.token })).status, 401);
  assert.deepEqual((await call('GET', '/v1/friends', { token: b.token })).body.friends, []);
  assert.deepEqual((await call('GET', '/v1/board?season=2026', { token: b.token })).body.rows.map(r => r.name), ['Alex']);
  assert.ok(![...data.keys()].some(k => k.includes(a.id) || k === 'user:alessio'), 'no key of the account is left');
  assert.equal((await call('POST', '/v1/accounts', { body: { username: 'Alessio', password: 'neve-2026' } })).status, 201, 'the name is free again');
});

test('the invitation page opens the app, and says so when the link is old', async () => {
  const { call, signUp } = server();
  const a = await signUp('Alessio');
  const { body } = await call('POST', '/v1/me/invite', { token: a.token, body: {} });
  const page = await call('GET', '/f/' + body.code, { headers: { 'Accept-Language': 'it-IT' } });
  assert.equal(page.status, 200);
  assert.ok(page.body.includes('Alessio ti invita su Ski Apex'));
  assert.ok(page.body.includes(`skiapex://friend/${body.code}`));
  const english = await call('GET', '/f/' + body.code.toLowerCase());
  assert.ok(english.body.includes('Alessio invites you to Ski Apex'));
  const pasted = await call('GET', '/f/' + body.code + ').');
  assert.equal(pasted.status, 200, 'with the bracket and the full stop that came after it');
  const gone = await call('GET', '/f/AAAAAAAA');
  assert.equal(gone.status, 404);
  assert.ok(gone.body.includes('Invitation no longer valid'));
});

test('an invitation link does not run out by itself', async () => {
  const { call, signUp, data } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const { body } = await call('POST', '/v1/me/invite', { token: a.token, body: {} });
  // As the server that gave them a week left it, a day after that week.
  data.set('invite:' + body.code, { id: a.id, expires: Date.now() - 24 * 3600 * 1000 });
  assert.equal((await call('GET', '/f/' + body.code)).status, 200, 'the page of a link posted long ago');
  assert.equal((await call('POST', '/v1/me/invite', { token: a.token, body: {} })).body.code, body.code, 'still the same link');
  assert.equal((await call('POST', '/v1/friends', { token: b.token, body: { code: body.code } })).status, 201);
  const changed = await call('POST', '/v1/me/invite', { token: a.token, body: { renew: true } });
  assert.equal(changed.status, 201);
  assert.equal((await call('GET', '/f/' + body.code)).status, 404, 'closed by who made it');
});

test('a position shared live reaches friends only, and does not last', async () => {
  const { call, signUp, befriend, data, object } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Estraneo');
  await befriend(a, b);
  const here = { lat: 45.9336, lon: 7.6295, alt: 2500, speed: 12.5, phase: 'run' };
  assert.equal((await call('PUT', '/v1/me/position', { body: here })).status, 401);
  assert.equal((await call('PUT', '/v1/me/position', { token: a.token, body: { lat: 'qui', lon: 7 } })).status, 400);
  assert.equal((await call('PUT', '/v1/me/position', { token: a.token, body: { lat: 95, lon: 7 } })).status, 400);
  assert.equal((await call('PUT', '/v1/me/position', { token: a.token, body: { ...here, phase: 'volo', speed: 900 } })).status, 200);
  let seen = (await call('GET', '/v1/friends/positions', { token: b.token })).body.friends;
  assert.equal(seen.length, 1);
  assert.equal(seen[0].name, 'Alessio');
  assert.equal(seen[0].lat, 45.9336);
  assert.equal(seen[0].phase, 'idle', 'an unknown phase is standing');
  assert.equal(seen[0].speed, 70);
  assert.deepEqual((await call('GET', '/v1/friends/positions', { token: c.token })).body.friends, [], 'not to strangers');
  assert.deepEqual((await call('GET', '/v1/friends/positions', { token: a.token })).body.friends, [], 'not yourself');
  assert.ok(!JSON.stringify([...data.entries()]).includes('45.9336'), 'never written to storage');

  // Sending yours answers with theirs.
  const mine = await call('PUT', '/v1/me/position', { token: b.token, body: { ...here, lat: 45.94 } });
  assert.deepEqual(mine.body.friends.map(f => f.name), ['Alessio']);
  assert.deepEqual((await call('PUT', '/v1/me/position', { token: c.token, body: here })).body.friends, []);
  await call('DELETE', '/v1/me/position', { token: b.token });
  await call('DELETE', '/v1/me/position', { token: c.token });

  // Ten minutes without news and it is gone.
  object.positions.get(a.id).at -= 11 * 60 * 1000;
  assert.deepEqual((await call('GET', '/v1/friends/positions', { token: b.token })).body.friends, []);
  assert.equal(object.positions.size, 0);

  // Stopped by hand, and gone with the friendship and with the account.
  await call('PUT', '/v1/me/position', { token: a.token, body: here });
  assert.equal((await call('DELETE', '/v1/me/position', { token: a.token })).status, 200);
  assert.deepEqual((await call('GET', '/v1/friends/positions', { token: b.token })).body.friends, []);
  await call('PUT', '/v1/me/position', { token: a.token, body: here });
  await call('DELETE', '/v1/friends/' + a.id, { token: b.token });
  assert.deepEqual((await call('GET', '/v1/friends/positions', { token: b.token })).body.friends, []);
  await call('DELETE', '/v1/me', { token: a.token, body: { password: 'neve-2026' } });
  assert.equal(object.positions.size, 0);
});

test('too many wrong passwords stop the guessing', async () => {
  const { call, signUp } = server();
  await signUp('Alessio');
  for (let i = 0; i < 10; i++) {
    assert.equal((await call('POST', '/v1/sessions', { body: { username: 'Alessio', password: 'prova-' + i } })).status, 403);
  }
  assert.equal((await call('POST', '/v1/sessions', { body: { username: 'Alessio', password: 'neve-2026' } })).status, 429);
});

test('the password to delete an account cannot be tried without end, and what is not a name is not counted', async () => {
  const { call, signUp, object } = server();
  const a = await signUp('Alessio');
  for (let i = 0; i < 10; i++) {
    assert.equal((await call('DELETE', '/v1/me', { token: a.token, body: { password: 'prova-' + i } })).status, 403);
  }
  assert.equal((await call('DELETE', '/v1/me', { token: a.token, body: { password: 'neve-2026' } })).status, 429, 'not even the right one, for a while');
  assert.equal((await call('GET', '/v1/me', { token: a.token })).status, 200, 'the account is still there');
  // A quarter of an hour later the right one deletes it, and nothing is left of the count.
  const clock = Date.now;
  Date.now = () => clock() + 16 * 60 * 1000;
  try {
    assert.equal((await call('DELETE', '/v1/me', { token: a.token, body: { password: 'neve-2026' } })).status, 200);
    assert.ok(![...object.failures.keys()].some(k => k.includes(a.id)));
  } finally {
    Date.now = clock;
  }

  // What cannot be the name of an account is refused without being kept, however long it is
  // and however many of them come; the address they come from is counted all the same.
  const other = server();
  for (let i = 0; i < 9; i++) {
    const tried = await other.call('POST', '/v1/sessions', { body: { username: 'x'.repeat(2000) + i, password: 'prova' } });
    assert.equal(tried.status, 403);
  }
  assert.deepEqual([...other.object.failures.keys()], ['ip:9.9.9.9']);
  assert.equal((await other.call('POST', '/v1/sessions', { body: { username: 'y'.repeat(2000), password: 'prova' } })).status, 403);
  assert.equal((await other.call('POST', '/v1/sessions', { body: { username: 'z'.repeat(2000), password: 'prova' } })).status, 429);
  // A name only asked about, from an address with nothing against it, leaves nothing behind.
  const third = server();
  await third.signUp('Alex');
  assert.equal((await third.call('POST', '/v1/sessions', { body: { username: 'Alex', password: 'neve-2026' } })).status, 200);
  assert.equal(third.object.failures.size, 0);

  // A list of tries grown long loses what is old.
  const old = Date.now() - 60 * 60 * 1000;
  for (let i = 0; i < 5000; i++) third.object.failures.set('name:old' + i, [old]);
  assert.equal((await third.call('POST', '/v1/sessions', { body: { username: 'Alex', password: 'sbagliata' } })).status, 403);
  assert.deepEqual([...third.object.failures.keys()].sort(), ['ip:9.9.9.9', 'name:alex']);
});

test('a profile picture is seen by friends only', async () => {
  const { call, signUp, befriend, send, data } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Estraneo');
  await befriend(a, b);
  const jpeg = new Uint8Array(400).fill(7);
  jpeg.set([0xff, 0xd8, 0xff, 0xe0]);
  assert.equal((await send('PUT', '/v1/me/photo', { bytes: jpeg })).status, 401);
  assert.equal((await send('PUT', '/v1/me/photo', { token: a.token, bytes: new Uint8Array(400).fill(1) })).status, 400, 'not a JPEG');
  assert.equal((await send('PUT', '/v1/me/photo', { token: a.token, bytes: new Uint8Array(200 * 1024).fill(0xff) })).status, 413);
  const set = await send('PUT', '/v1/me/photo', { token: a.token, bytes: jpeg });
  assert.equal(set.status, 200);
  const version = (await set.json()).photo;
  assert.ok(version > 0);
  assert.equal((await call('GET', '/v1/me', { token: a.token })).body.photo, version);

  // The friend sees it, in the list, in the leaderboard and by its address; a stranger does not.
  const friends = (await call('GET', '/v1/friends', { token: b.token })).body.friends;
  assert.equal(friends[0].photo, version);
  assert.equal(friends[0].kind, undefined, 'how a friend signs in is their own business');
  const rows = (await call('GET', '/v1/board?season=2026', { token: b.token })).body.rows;
  assert.equal(rows.find(r => r.name === 'Alessio').photo, version);
  assert.equal(rows.find(r => r.name === 'Alex').photo, 0);
  const got = await send('GET', '/v1/photos/' + a.id, { token: b.token });
  assert.equal(got.status, 200);
  assert.equal(got.headers.get('Content-Type'), 'image/jpeg');
  assert.deepEqual(new Uint8Array(await got.arrayBuffer()), jpeg);
  assert.equal((await send('GET', '/v1/photos/' + a.id, { token: a.token })).status, 200, 'and you see your own');
  assert.equal((await send('GET', '/v1/photos/' + a.id, { token: c.token })).status, 404);
  assert.equal((await send('GET', '/v1/photos/' + b.id, { token: a.token })).status, 404, 'no picture set');

  // Taken off, and gone with the account.
  assert.equal((await call('DELETE', '/v1/me/photo', { token: a.token })).body.photo, 0);
  assert.equal((await send('GET', '/v1/photos/' + a.id, { token: b.token })).status, 404);
  await send('PUT', '/v1/me/photo', { token: a.token, bytes: jpeg });
  assert.ok(data.has('photo:' + a.id));
  await call('DELETE', '/v1/me', { token: a.token, body: { password: 'neve-2026' } });
  assert.ok(!data.has('photo:' + a.id));
});

test('signing in with Apple or Google makes one account for each person', async () => {
  const { call, object, data } = server();
  const pair = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify']);
  const jwk = { ...(await crypto.subtle.exportKey('jwk', pair.publicKey)), kid: 'k1' };
  const b64 = bytes => Buffer.from(bytes).toString('base64url');
  const token = async (claims, { kid = 'k1', key = pair.privateKey } = {}) => {
    const head = b64(JSON.stringify({ alg: 'RS256', kid })) + '.' + b64(JSON.stringify(claims));
    return head + '.' + b64(new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(head))));
  };
  const soon = Math.floor(Date.now() / 1000) + 600;
  object.jwks.set('apple', { keys: [jwk], at: Date.now() });
  object.jwks.set('google', { keys: [jwk], at: Date.now() });
  const apple = { iss: 'https://appleid.apple.com', aud: 'win.shadowbyte.skiapex', sub: '001.abc', exp: soon };

  // Apple: made the first time with the name the phone gives, found again the second.
  const first = await call('POST', '/v1/sessions/apple', { body: { token: await token(apple), name: 'Alessio Vitàli' } });
  assert.equal(first.status, 201);
  assert.equal(first.body.account.name, 'Alessio.Vitali');
  assert.equal(first.body.account.kind, 'apple');
  const again = await call('POST', '/v1/sessions/apple', { body: { token: await token(apple) } });
  assert.equal(again.status, 200);
  assert.equal(again.body.account.id, first.body.account.id);
  assert.equal((await call('GET', '/v1/me', { token: again.body.token })).body.name, 'Alessio.Vitali');
  assert.ok(!JSON.stringify([...data.entries()]).includes('@'), 'no email anywhere');

  // Someone else with the same name gets a number; with no name at all, a plain one.
  const other = await call('POST', '/v1/sessions/apple', { body: { token: await token({ ...apple, sub: '001.def' }), name: 'Alessio Vitali' } });
  assert.equal(other.body.account.name, 'Alessio.Vitali2');
  const nameless = await call('POST', '/v1/sessions/apple', { body: { token: await token({ ...apple, sub: '001.ghi' }) } });
  assert.equal(nameless.body.account.name, 'sciatore');

  // What is not a good token gets nothing.
  const stranger = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify']);
  for (const bad of [
    await token(apple, { key: stranger.privateKey }),
    await token(apple, { kid: 'k9' }),
    await token({ ...apple, aud: 'com.someone.else' }),
    await token({ ...apple, iss: 'https://evil.example' }),
    await token({ ...apple, exp: soon - 3600 }),
    'not.a.token',
    42,
  ]) {
    assert.equal((await call('POST', '/v1/sessions/apple', { body: { token: bad } })).status, 403);
  }

  // Google: off until the worker is told which app it is for.
  const google = { iss: 'https://accounts.google.com', aud: '123.apps.googleusercontent.com', sub: '9988', exp: soon, given_name: 'Giulia' };
  assert.equal((await call('POST', '/v1/sessions/google', { body: { token: await token(google) } })).status, 503);
  object.env.GOOGLE_CLIENT_IDS = '999.apps.googleusercontent.com, 123.apps.googleusercontent.com';
  const g = await call('POST', '/v1/sessions/google', { body: { token: await token(google) } });
  assert.equal(g.status, 201);
  assert.equal(g.body.account.name, 'Giulia');
  assert.equal(g.body.account.kind, 'google');
  assert.equal((await call('POST', '/v1/sessions/google', { body: { token: await token(apple) } })).status, 403, 'an Apple token is not a Google one');

  // No password to sign in with, and the account goes with a plain yes.
  assert.equal((await call('POST', '/v1/sessions', { body: { username: 'Giulia', password: 'undefined' } })).status, 403);
  assert.equal((await call('DELETE', '/v1/me', { token: g.body.token, body: {} })).status, 403);
  assert.equal((await call('DELETE', '/v1/me', { token: g.body.token, body: { confirm: true } })).status, 200);
  assert.ok(!data.has('ext:google:9988'));
  assert.equal((await call('POST', '/v1/sessions/google', { body: { token: await token(google) } })).status, 201, 'a new account, from nothing');
});

test('how the snow was is told to everyone, who was there to friends only', async () => {
  const { call, signUp, befriend, data } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Estraneo');
  await befriend(a, b);
  const today = new Date().toISOString().slice(0, 10);
  const yesterday = new Date(Date.now() - 24 * 3600 * 1000).toISOString().slice(0, 10);
  const long = new Date(Date.now() - 20 * 24 * 3600 * 1000).toISOString().slice(0, 10);
  const here = { lat: 45.93361, lon: 7.62954 };
  const stats = { vertical: 4000, distance: 20000, runTime: 4000, liftTime: 3000, avgSpeed: 9, runs: 10 };

  assert.equal((await call('PUT', '/v1/places/visits', { body: { ...here, date: today } })).status, 401);
  assert.equal((await call('PUT', '/v1/places/visits', { token: a.token, body: { ...here, date: 'oggi' } })).status, 400);
  assert.equal((await call('PUT', '/v1/places/visits', { token: a.token, body: { ...here, date: today, snow: 'marmo' } })).status, 400);
  assert.equal((await call('PUT', '/v1/places/visits', { token: a.token, body: { lat: 95, lon: 7, date: today } })).status, 400);

  // Alessio today: powder, his numbers, and friends may see he was there. Told twice: once.
  for (let i = 0; i < 2; i++) {
    assert.equal((await call('PUT', '/v1/places/visits', { token: a.token, body: { ...here, date: today, snow: 'powder', friends: true, stats } })).status, 201);
  }
  // The stranger, a kilometer away: yesterday icy, today powder, with other numbers, not for friends.
  const near = { lat: 45.94, lon: 7.64 };
  await call('PUT', '/v1/places/visits', { token: c.token, body: { ...near, date: yesterday, snow: 'icy' } });
  await call('PUT', '/v1/places/visits', { token: c.token, body: { ...near, date: today, snow: 'powder', stats: { ...stats, vertical: 2000, runs: 6 } } });
  // Long ago, and far away: neither counts for the snow of here and now.
  await call('PUT', '/v1/places/visits', { token: c.token, body: { ...near, date: long, snow: 'wet' } });
  await call('PUT', '/v1/places/visits', { token: c.token, body: { lat: 46.5, lon: 10.1, date: today, snow: 'crust' } });

  const seen = (await call('GET', `/v1/places?lat=${here.lat}&lon=${here.lon}`, { token: b.token })).body;
  assert.deepEqual(seen.snow, [{ kind: 'powder', count: 2 }, { kind: 'icy', count: 1 }]);
  assert.deepEqual(seen.latest, { kind: 'powder', date: today });
  assert.equal(seen.reports, 3);
  assert.equal(seen.averages.days, 2);
  assert.equal(seen.averages.vertical, 3000);
  assert.equal(seen.averages.runs, 8);
  assert.deepEqual(seen.friends.map(f => [f.name, f.days, f.last]), [['Alessio', 1, today]], 'the friend who said so, not the stranger');
  assert.equal(seen.mine, 0);
  assert.equal((await call('GET', `/v1/places?lat=${here.lat}&lon=${here.lon}`, { token: a.token })).body.mine, 1);
  // To the stranger: the snow and the averages, no names.
  const stranger = (await call('GET', `/v1/places?lat=${here.lat}&lon=${here.lon}`, { token: c.token })).body;
  assert.equal(stranger.reports, 3);
  assert.deepEqual(stranger.friends, []);
  // Elsewhere, only what was told there.
  const far = (await call('GET', '/v1/places?lat=46.5&lon=10.1', { token: b.token })).body;
  assert.deepEqual(far.snow, [{ kind: 'crust', count: 1 }]);
  assert.equal(far.averages, null);
  assert.equal((await call('GET', '/v1/places?lat=x&lon=7', { token: b.token })).status, 400);
  // Kept to the kilometer, not to the meter.
  assert.ok(!JSON.stringify([...data.entries()]).includes('45.93361'));

  // A day taken back, and everything gone with the account.
  assert.equal((await call('DELETE', '/v1/places/visits', { token: c.token, body: { date: yesterday } })).status, 200);
  assert.deepEqual((await call('GET', `/v1/places?lat=${here.lat}&lon=${here.lon}`, { token: b.token })).body.snow, [{ kind: 'powder', count: 2 }]);
  await call('DELETE', '/v1/me', { token: a.token, body: { password: 'neve-2026' } });
  const after = (await call('GET', `/v1/places?lat=${here.lat}&lon=${here.lon}`, { token: b.token })).body;
  assert.deepEqual(after.snow, [{ kind: 'powder', count: 1 }]);
  assert.deepEqual(after.friends, []);
  assert.ok(!JSON.stringify([...data.entries()]).includes(a.id));
});

test('the best time on a piste is seen by friends only, piste by piste', async () => {
  const { call, signUp, befriend, data } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Estraneo');
  await befriend(a, b);
  const here = { lat: 45.93361, lon: 7.62954 };
  const piste = (name, best, more = {}) => ({ name, ...here, best, speed: 19, runs: 3, date: '2026-11-20', ...more });

  assert.equal((await call('PUT', '/v1/me/pistes', { body: { pistes: [] } })).status, 401);
  assert.equal((await call('PUT', '/v1/me/pistes', { token: a.token, body: { pistes: 'tutte' } })).status, 400);
  assert.equal((await call('PUT', '/v1/me/pistes', { token: a.token, body: { pistes: [{ ...piste('Ventina', 300), name: '' }] } })).status, 400);
  assert.equal((await call('PUT', '/v1/me/pistes', { token: a.token, body: { pistes: [piste('Ventina', 300, { lat: 95 })] } })).status, 400);
  assert.equal((await call('PUT', '/v1/me/pistes', { token: a.token, body: { pistes: [piste('Ventina', 300, { date: 'ieri' })] } })).status, 400);

  // Sent twice: the second time replaces the first.
  await call('PUT', '/v1/me/pistes', { token: a.token, body: { pistes: [piste('Ventina', 400)] } });
  assert.equal((await call('PUT', '/v1/me/pistes', { token: a.token, body: { pistes: [piste('Ventina', 312.4), piste('Gran Bosco', 95)] } })).body.pistes, 2);
  // The friend a kilometer away on the same piste, faster; the stranger too; a Ventina of somewhere else.
  await call('PUT', '/v1/me/pistes', { token: b.token, body: { pistes: [piste('Ventina', 290, { lat: 45.94, lon: 7.64, runs: 1 }), piste('Ventina', 100, { lat: 46.5, lon: 10.1 })] } });
  await call('PUT', '/v1/me/pistes', { token: c.token, body: { pistes: [piste('Ventina', 200)] } });

  const board = (await call('GET', `/v1/pistes?name=Ventina&lat=${here.lat}&lon=${here.lon}`, { token: a.token })).body.rows;
  assert.deepEqual(board.map(r => [r.name, r.me, r.best, r.runs]), [['Alex', false, 290, 1], ['Alessio', true, 312.4, 3]], 'the fastest first, no stranger');
  assert.deepEqual((await call('GET', `/v1/pistes?name=Gran%20Bosco&lat=${here.lat}&lon=${here.lon}`, { token: b.token })).body.rows.map(r => r.name), ['Alessio']);
  assert.deepEqual((await call('GET', `/v1/pistes?name=Ventina&lat=${here.lat}&lon=${here.lon}`, { token: c.token })).body.rows.map(r => r.name), ['Estraneo']);
  assert.deepEqual((await call('GET', '/v1/pistes?name=Ventina&lat=46.5&lon=10.1', { token: a.token })).body.rows.map(r => r.best), [100]);
  assert.equal((await call('GET', '/v1/pistes?lat=45.9&lon=7.6', { token: a.token })).status, 400);
  assert.equal((await call('GET', '/v1/pistes?name=Ventina&lat=x&lon=7.6', { token: a.token })).status, 400);
  // Kept to the kilometer, not to the meter.
  assert.ok(!JSON.stringify([...data.entries()]).includes('45.93361'));

  // Taken back, and gone with the account.
  assert.equal((await call('DELETE', '/v1/me/pistes', { token: b.token })).status, 200);
  assert.deepEqual((await call('GET', `/v1/pistes?name=Ventina&lat=${here.lat}&lon=${here.lon}`, { token: a.token })).body.rows.map(r => r.name), ['Alessio']);
  await call('DELETE', '/v1/me', { token: a.token, body: { password: 'neve-2026' } });
  assert.ok(!data.has('pistes:' + a.id));
});

test('a meeting point reaches friends only, and is over after its time', async () => {
  const { call, signUp, befriend, data } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Estraneo');
  await befriend(a, b);
  const hut = { lat: 45.9412, lon: 7.6388, label: 'Rifugio Teodulo' };
  // Alex and the stranger are skiing around there today.
  for (const who of [b, c]) await call('PUT', '/v1/me/presence', { token: who.token, body: { lat: 45.93, lon: 7.63 } });

  assert.equal((await call('PUT', '/v1/me/meeting', { body: hut })).status, 401);
  assert.equal((await call('PUT', '/v1/me/meeting', { token: a.token, body: { lat: 'qui', lon: 7 } })).status, 400);
  const when = Date.now() + 2 * 3600 * 1000;
  const set = await call('PUT', '/v1/me/meeting', { token: a.token, body: { ...hut, when } });
  assert.equal(set.status, 201);
  assert.deepEqual(set.body.meetings.map(m => [m.name, m.mine, m.label, m.when]), [['Alessio', true, 'Rifugio Teodulo', when]]);

  // The friend sees it, with the positions too; the stranger does not.
  const seen = (await call('GET', '/v1/meetings', { token: b.token })).body.meetings;
  assert.deepEqual(seen.map(m => [m.name, m.mine, m.lat, m.lon]), [['Alessio', false, 45.9412, 7.6388]]);
  assert.equal((await call('GET', '/v1/friends/positions', { token: b.token })).body.meetings.length, 1);
  assert.equal((await call('PUT', '/v1/me/position', { token: b.token, body: { lat: 45.93, lon: 7.63 } })).body.meetings.length, 1);
  assert.deepEqual((await call('GET', '/v1/meetings', { token: c.token })).body.meetings, []);

  // One for each account: a new one replaces it. A time long gone, or too far ahead, is no time.
  await call('PUT', '/v1/me/meeting', { token: a.token, body: { ...hut, label: 'x'.repeat(200), when: Date.now() + 9 * 24 * 3600 * 1000 } });
  const again = (await call('GET', '/v1/meetings', { token: b.token })).body.meetings;
  assert.equal(again.length, 1);
  assert.equal(again[0].label.length, 80);
  assert.equal(again[0].when, null);

  // Over: forgotten the next time someone looks.
  const kept = data.get('meet:' + a.id);
  data.set('meet:' + a.id, { ...kept, until: Date.now() - 1000 });
  assert.deepEqual((await call('GET', '/v1/meetings', { token: b.token })).body.meetings, []);
  assert.ok(!data.has('meet:' + a.id));

  // Taken back by hand, and gone with the account.
  await call('PUT', '/v1/me/meeting', { token: a.token, body: hut });
  assert.deepEqual((await call('DELETE', '/v1/me/meeting', { token: a.token })).body.meetings, []);
  await call('PUT', '/v1/me/meeting', { token: a.token, body: hut });
  await call('DELETE', '/v1/me', { token: a.token, body: { password: 'neve-2026' } });
  assert.ok(!data.has('meet:' + a.id));
  assert.deepEqual((await call('GET', '/v1/meetings', { token: b.token })).body.meetings, []);
});

test('a meeting point is accepted or refused, and only who set it sees who said what', async () => {
  const { call, signUp, befriend, data } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const d = await signUp('Estraneo');
  await befriend(a, b);
  await befriend(a, c);
  const hut = { lat: 45.9412, lon: 7.6388, label: 'Rifugio Teodulo' };
  // Everyone but Alessio is skiing around there today.
  for (const who of [b, c, d]) await call('PUT', '/v1/me/presence', { token: who.token, body: { lat: 45.93, lon: 7.63 } });
  await call('PUT', '/v1/me/meeting', { token: a.token, body: hut });
  const mine = async () => (await call('GET', '/v1/meetings', { token: a.token })).body.meetings[0];
  const theirs = async who => (await call('GET', '/v1/meetings', { token: who.token })).body.meetings[0];

  // Nobody answered yet: whose it is sees every friend waiting, a friend sees no answer of their own.
  assert.deepEqual((await mine()).answers.map(x => [x.name, x.answer]), [['Alex', null], ['Carla', null]]);
  assert.equal((await theirs(b)).answer, null);
  assert.equal((await theirs(b)).answers, undefined, 'a friend does not see what the others said');

  assert.equal((await call('PUT', `/v1/meetings/${a.id}/answer`, { body: { coming: true } })).status, 401);
  assert.equal((await call('PUT', `/v1/meetings/${a.id}/answer`, { token: b.token, body: { coming: 'forse' } })).status, 400);
  assert.equal((await call('PUT', `/v1/meetings/${a.id}/answer`, { token: d.token, body: { coming: true } })).status, 404, 'not a friend');
  assert.equal((await call('PUT', `/v1/meetings/${b.id}/answer`, { token: a.token, body: { coming: true } })).status, 404, 'no place set');
  assert.equal((await call('PUT', `/v1/meetings/${a.id}/answer`, { token: a.token, body: { coming: true } })).status, 404, 'not to your own');

  // Carla is not coming, Alex is: the answer comes back with the meetings, and whose it is sees both.
  const no = await call('PUT', `/v1/meetings/${a.id}/answer`, { token: c.token, body: { coming: false } });
  assert.equal(no.status, 200);
  assert.equal(no.body.meetings[0].answer, 'no');
  await call('PUT', `/v1/meetings/${a.id}/answer`, { token: b.token, body: { coming: true } });
  assert.equal((await theirs(b)).answer, 'yes');
  assert.deepEqual((await mine()).answers.map(x => [x.name, x.answer]), [['Alex', 'yes'], ['Carla', 'no']]);
  // A change of mind.
  await call('PUT', `/v1/meetings/${a.id}/answer`, { token: c.token, body: { coming: true } });
  assert.deepEqual((await mine()).answers.map(x => [x.name, x.answer]), [['Alex', 'yes'], ['Carla', 'yes']]);

  // No longer a friend: no longer in the list. A new place is a new question for everyone.
  await call('DELETE', '/v1/friends/' + c.id, { token: a.token });
  assert.deepEqual((await mine()).answers.map(x => x.name), ['Alex']);
  await call('PUT', '/v1/me/meeting', { token: a.token, body: { ...hut, label: 'Baita del Sole' } });
  assert.deepEqual((await mine()).answers.map(x => [x.name, x.answer]), [['Alex', null]]);
  assert.equal((await theirs(b)).answer, null);

  // Over: nothing left to answer.
  data.set('meet:' + a.id, { ...data.get('meet:' + a.id), until: Date.now() - 1000 });
  assert.equal((await call('PUT', `/v1/meetings/${a.id}/answer`, { token: b.token, body: { coming: true } })).status, 404);
});

test('a meeting point reaches only the friends skiing around there that day', async () => {
  const { call, signUp, befriend, data } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const e = await signUp('Elena');
  for (const who of [b, c, e]) await befriend(a, who);
  const hut = { lat: 45.9412, lon: 7.6388, label: 'Rifugio Teodulo' };
  const seen = async who => (await call('GET', '/v1/meetings', { token: who.token })).body.meetings;

  assert.equal((await call('PUT', '/v1/me/presence', { body: { lat: 45.93, lon: 7.63 } })).status, 401);
  assert.equal((await call('PUT', '/v1/me/presence', { token: b.token, body: { lat: 'qui', lon: 7 } })).status, 400);
  // Alex skis there, Carla in Livigno, Elena is at home.
  await call('PUT', '/v1/me/presence', { token: b.token, body: { lat: 45.93361, lon: 7.62954 } });
  await call('PUT', '/v1/me/presence', { token: c.token, body: { lat: 46.5386, lon: 10.1357 } });
  await call('PUT', '/v1/me/meeting', { token: a.token, body: hut });

  assert.deepEqual((await seen(b)).map(m => m.label), ['Rifugio Teodulo']);
  assert.deepEqual(await seen(c), [], 'skiing somewhere else');
  assert.deepEqual(await seen(e), [], 'not skiing');
  assert.deepEqual((await seen(a))[0].answers.map(x => x.name), ['Alex'], 'whose it is sees who it reached');
  assert.equal((await call('PUT', `/v1/meetings/${a.id}/answer`, { token: e.token, body: { coming: true } })).status, 404);
  // Kept to the kilometer.
  assert.ok(!JSON.stringify([...data.entries()]).includes('45.93361'));

  // Elena starts her day there: the place reaches her too, and saying where she is answers with it.
  const started = await call('PUT', '/v1/me/presence', { token: e.token, body: { lat: 45.95, lon: 7.65 } });
  assert.deepEqual(started.body.meetings.map(m => m.label), ['Rifugio Teodulo']);
  assert.deepEqual((await seen(a))[0].answers.map(x => x.name), ['Alex', 'Elena']);

  // Half a day later Alex is no longer skiing there: unless he answered, which stays.
  await call('PUT', `/v1/meetings/${a.id}/answer`, { token: e.token, body: { coming: true } });
  for (const who of [b, e]) data.set('here:' + who.id, { ...data.get('here:' + who.id), at: Date.now() - 13 * 3600 * 1000 });
  assert.deepEqual(await seen(b), []);
  assert.deepEqual((await seen(e)).map(m => m.answer), ['yes']);
  assert.deepEqual((await seen(a))[0].answers.map(x => [x.name, x.answer]), [['Elena', 'yes']]);
  assert.ok(!data.has('here:' + b.id), 'forgotten');

  // Taken back by hand, and gone with the account.
  await call('PUT', '/v1/me/presence', { token: b.token, body: { lat: 45.93, lon: 7.63 } });
  assert.deepEqual((await call('DELETE', '/v1/me/presence', { token: b.token })).body.meetings, []);
  await call('PUT', '/v1/me/presence', { token: c.token, body: { lat: 45.93, lon: 7.63 } });
  await call('DELETE', '/v1/me', { token: c.token, body: { password: 'neve-2026' } });
  assert.ok(!data.has('here:' + c.id));
});

test('notifications go out through Apple for a new friend, a meeting point and its answers', async () => {
  const sent = [];
  let gone = null;
  const { privateKey } = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
  const pkcs8 = Buffer.from(await crypto.subtle.exportKey('pkcs8', privateKey)).toString('base64');
  const { call, signUp, befriend, data } = server({
    APNS_KEY: `-----BEGIN PRIVATE KEY-----\n${pkcs8.match(/.{1,64}/g).join('\n')}\n-----END PRIVATE KEY-----`,
    APNS_KEY_ID: 'KEY1234567',
    APNS_TEAM_ID: 'TEAM123456',
    APNS_SEND: async (url, init) => {
      const token = url.split('/').pop();
      sent.push({ url, token, headers: init.headers, body: JSON.parse(init.body) });
      return token === gone ? new Response(JSON.stringify({ reason: 'Unregistered' }), { status: 410 }) : new Response('', { status: 200 });
    },
  });
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const phone = letter => letter.repeat(64);
  const devices = async who => (await call('GET', '/v1/me', { token: who.token })).body.devices;
  const seen = async who => (await call('GET', '/v1/meetings', { token: who.token })).body.meetings;

  assert.equal((await call('PUT', '/v1/me/device', { body: { token: phone('a') } })).status, 401);
  assert.equal((await call('PUT', '/v1/me/device', { token: a.token, body: { token: 'not a token' } })).status, 400);
  assert.deepEqual((await call('PUT', '/v1/me/device', { token: a.token, body: { token: phone('A') } })).body, { ok: true, push: true });
  await call('PUT', '/v1/me/device', { token: b.token, body: { token: phone('b') } });
  assert.equal(await devices(a), 1);

  // A new friend: who sent the invitation hears of it. Carla has no iPhone here: nothing for her.
  await befriend(a, b);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].url, 'https://api.push.apple.com/3/device/' + phone('a'));
  assert.equal(sent[0].headers['apns-topic'], 'win.shadowbyte.skiapex');
  assert.equal(sent[0].headers['apns-push-type'], 'alert');
  assert.match(sent[0].headers.authorization, /^bearer [\w-]+\.[\w-]+\.[\w-]+$/);
  assert.deepEqual(sent[0].body.aps.alert['title-loc-args'], ['Alex']);
  assert.equal(sent[0].body.aps.alert['title-loc-key'], '%@ ha accettato il tuo invito');
  await befriend(c, a);
  assert.equal(sent.length, 1, 'Carla sent the invitation and has no iPhone');

  // A place to meet: a notification to the friends skiing there, and the app is told so.
  for (const who of [b, c]) await call('PUT', '/v1/me/presence', { token: who.token, body: { lat: 45.93, lon: 7.63 } });
  await call('PUT', '/v1/me/meeting', { token: a.token, body: { lat: 45.9412, lon: 7.6388, label: 'Rifugio Teodulo' } });
  assert.equal(sent.length, 2);
  assert.equal(sent[1].token, phone('b'));
  assert.deepEqual(sent[1].body.aps.alert['loc-args'], ['Rifugio Teodulo']);
  assert.equal(sent[1].body.kind, 'meeting');
  assert.equal((await seen(b))[0].pushed, true);
  assert.equal((await seen(c))[0].pushed, false);

  // The answers: whose place it is hears each, and a change of mind, not the same answer twice.
  await call('PUT', `/v1/meetings/${a.id}/answer`, { token: b.token, body: { coming: true } });
  assert.equal(sent.length, 3);
  assert.equal(sent[2].token, phone('a'));
  assert.equal(sent[2].body.aps.alert['title-loc-key'], '%@ ci sarà');
  assert.equal(sent[2].body.aps.alert.body, 'Rifugio Teodulo');
  await call('PUT', `/v1/meetings/${a.id}/answer`, { token: b.token, body: { coming: true } });
  assert.equal(sent.length, 3);
  await call('PUT', `/v1/meetings/${a.id}/answer`, { token: b.token, body: { coming: false } });
  assert.equal(sent.length, 4);
  assert.equal(sent[3].body.aps.alert['title-loc-key'], '%@ non viene');
  assert.deepEqual((await seen(a))[0].answers.map(x => [x.name, x.answer, x.pushed]), [['Alex', 'no', true], ['Carla', null, false]]);

  // An iPhone Apple no longer knows is forgotten, and the app is told nothing went out.
  gone = phone('a');
  await call('PUT', `/v1/meetings/${a.id}/answer`, { token: c.token, body: { coming: true } });
  assert.equal(sent.length, 5);
  assert.equal(await devices(a), 0);
  assert.ok(!data.has('device:' + phone('a')));
  assert.deepEqual((await seen(a))[0].answers.map(x => [x.name, x.pushed]), [['Carla', false], ['Alex', true]]);

  // One iPhone, one account: signing in as someone else there moves it. Then it is taken back.
  await call('PUT', '/v1/me/device', { token: c.token, body: { token: phone('b') } });
  assert.deepEqual([await devices(b), await devices(c)], [0, 1]);
  await call('DELETE', '/v1/me/device', { token: c.token, body: { token: phone('b') } });
  assert.equal(await devices(c), 0);
  assert.ok(!data.has('device:' + phone('b')));
  // Gone with the account, too.
  await call('PUT', '/v1/me/device', { token: b.token, body: { token: phone('d') } });
  await call('DELETE', '/v1/me', { token: b.token, body: { password: 'neve-2026' } });
  assert.ok(!data.has('device:' + phone('d')));
});

test('without the key from Apple no notification is sent, and the app is told', async () => {
  const { call, signUp, befriend } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  assert.deepEqual((await call('PUT', '/v1/me/device', { token: b.token, body: { token: 'b'.repeat(64) } })).body, { ok: true, push: false });
  await befriend(a, b);
  await call('PUT', '/v1/me/presence', { token: b.token, body: { lat: 45.93, lon: 7.63 } });
  await call('PUT', '/v1/me/meeting', { token: a.token, body: { lat: 45.9412, lon: 7.6388, label: 'Rifugio Teodulo' } });
  const mine = (await call('GET', '/v1/meetings', { token: b.token })).body.meetings;
  assert.deepEqual(mine.map(m => [m.label, m.pushed]), [['Rifugio Teodulo', false]]);
});

test('the medals of the seasons are kept as last said, and friends see them', async () => {
  const { call, signUp, befriend, data } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  await befriend(a, b);
  const medals = [{ k: 'days', s: 2026, l: 3 }, { k: 'speed', s: 2026, l: 1 }, { k: 'vertical', s: 2025, l: 2 }];
  assert.deepEqual((await call('PUT', '/v1/me/medals', { token: a.token, body: { medals } })).body, { ok: true, medals: 3 });
  // A friend sees them; who is not a friend sees nobody.
  const seen = (await call('GET', '/v1/friends', { token: b.token })).body.friends;
  assert.deepEqual(seen.map(f => [f.name, f.medals]), [['Alessio', medals]]);
  assert.deepEqual((await call('GET', '/v1/friends', { token: c.token })).body.friends, []);
  // Without any, an empty list.
  assert.deepEqual((await call('GET', '/v1/friends', { token: a.token })).body.friends.map(f => f.medals), [[]]);
  // Said again, they replace the ones before; the same one twice counts once, the last.
  const fewer = [{ k: 'days', s: 2026, l: 1 }, { k: 'days', s: 2026, l: 2 }];
  assert.equal((await call('PUT', '/v1/me/medals', { token: a.token, body: { medals: fewer } })).body.medals, 1);
  assert.deepEqual((await call('GET', '/v1/friends', { token: b.token })).body.friends[0].medals, [{ k: 'days', s: 2026, l: 2 }]);
  // Nothing made up.
  for (const bad of [{ k: 'luck', s: 2026, l: 1 }, { k: 'days', s: 1999, l: 1 }, { k: 'days', s: 2026, l: 4 }, { k: 'days', s: 2026.5, l: 1 }]) {
    assert.equal((await call('PUT', '/v1/me/medals', { token: a.token, body: { medals: [bad] } })).status, 400);
  }
  assert.equal((await call('PUT', '/v1/me/medals', { token: a.token, body: {} })).status, 400);
  assert.equal((await call('PUT', '/v1/me/medals', { body: { medals } })).status, 401);
  // Gone with the account.
  await call('DELETE', '/v1/me', { token: a.token, body: { password: 'neve-2026' } });
  assert.ok(!data.has('medals:' + a.id));
});

test('a friend taken away does not come back with the link they have', async () => {
  const { call, signUp } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const link = async (who, renew = false) => (await call('POST', '/v1/me/invite', { token: who.token, body: { renew } })).body.code;
  const accept = async (who, code) => (await call('POST', '/v1/friends', { token: who.token, body: { code } })).status;
  const names = async who => (await call('GET', '/v1/friends', { token: who.token })).body.friends.map(f => f.name);
  const remove = async (who, other) => (await call('DELETE', '/v1/friends/' + other.id, { token: who.token })).status;

  const code = await link(a);
  assert.equal(await accept(b, code), 201);
  assert.equal(await remove(a, b), 200);
  // To Alex the link he has is one that no longer works; to anyone else it is the link it was.
  assert.equal(await accept(b, code), 404);
  assert.deepEqual(await names(a), []);
  assert.deepEqual(await names(b), []);
  assert.equal(await accept(c, code), 201);
  assert.equal(await link(a), code);

  // Alessio changes his mind by accepting an invitation of Alex's: friends as before.
  assert.equal(await accept(a, await link(b)), 201);
  assert.deepEqual(await names(a), ['Alex', 'Carla']);
  // Taken away by Alex this time, it is Alessio who does not come back; Alex may.
  assert.equal(await remove(b, a), 200);
  assert.equal(await accept(a, await link(b)), 404);
  assert.equal(await accept(b, code), 201);
  assert.deepEqual(await names(b), ['Alessio']);

  // Or by giving a new link: that one is for whoever it is given to.
  assert.equal(await remove(a, b), 200);
  assert.equal(await accept(b, code), 404);
  const fresh = await link(a, true);
  assert.notEqual(fresh, code);
  assert.equal(await accept(b, code), 404, 'the old link is gone for everyone');
  assert.equal(await accept(b, fresh), 201);
  assert.deepEqual(await names(a), ['Alex', 'Carla']);
});

test('what is slow to arrive does not undo what happened meanwhile', async () => {
  const { call, signUp, send } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const code = (await call('POST', '/v1/me/invite', { token: a.token, body: {} })).body.code;
  const names = async who => (await call('GET', '/v1/friends', { token: who.token })).body.friends.map(f => f.name);

  // A season of Alessio's is on its way, a piece at a time, when Alex accepts his invitation.
  const season = slowly(new TextEncoder().encode(JSON.stringify({ days: [day('2026-12-01', 1200)] })));
  const sending = send('PUT', '/v1/me/seasons/2026', { token: a.token, bytes: season.stream, type: 'application/json' });
  await moment();
  assert.equal((await call('POST', '/v1/friends', { token: b.token, body: { code } })).status, 201);
  season.finish();
  const shared = await sending;
  assert.equal(shared.status, 200);
  assert.equal((await shared.json()).vertical, 1200);
  assert.deepEqual(await names(a), ['Alex'], 'the season saved does not take the new friend away');
  assert.deepEqual(await names(b), ['Alessio']);

  // The same with a picture, which is read apart.
  const jpeg = new Uint8Array(400).fill(7);
  jpeg.set([0xff, 0xd8, 0xff, 0xe0]);
  const picture = slowly(jpeg);
  const setting = send('PUT', '/v1/me/photo', { token: a.token, bytes: picture.stream });
  await moment();
  assert.equal((await call('POST', '/v1/friends', { token: c.token, body: { code } })).status, 201);
  picture.finish();
  assert.equal((await setting).status, 200);
  assert.deepEqual(await names(a), ['Alex', 'Carla']);
  assert.ok((await call('GET', '/v1/me', { token: a.token })).body.photo > 0);
  const got = await send('GET', '/v1/photos/' + a.id, { token: c.token });
  assert.deepEqual(new Uint8Array(await got.arrayBuffer()), jpeg);
});

test('while Apple is asked, what else happens to an account or to a place to meet is kept', async () => {
  // What to do while the next notification is on its way to Apple, once: it may answer for Apple.
  let during = null;
  const sent = [];
  const { call, signUp } = server({
    APNS_KEY: await appleKey(),
    APNS_KEY_ID: 'KEY1234567',
    APNS_TEAM_ID: 'TEAM123456',
    APNS_SEND: async url => {
      const token = url.split('/').pop();
      sent.push(token);
      const meanwhile = during;
      during = null;
      return (meanwhile && (await meanwhile(token))) || new Response('', { status: 200 });
    },
  });
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const phone = letter => letter.repeat(64);
  const link = async (who, renew = false) => (await call('POST', '/v1/me/invite', { token: who.token, body: { renew } })).body.code;
  const names = async who => (await call('GET', '/v1/friends', { token: who.token })).body.friends.map(f => f.name);
  const answer = (who, coming) => call('PUT', `/v1/meetings/${a.id}/answer`, { token: who.token, body: { coming } });
  const seen = async who => (await call('GET', '/v1/meetings', { token: who.token })).body.meetings[0];

  // Alex accepts the invitation. While Alessio's iPhone is told, Alessio changes his link, and
  // Apple says it no longer knows that iPhone: forgetting it does not bring the old link back.
  await call('PUT', '/v1/me/device', { token: a.token, body: { token: phone('a') } });
  const code = await link(a);
  let renewed;
  during = async () => {
    renewed = await link(a, true);
    return new Response(JSON.stringify({ reason: 'Unregistered' }), { status: 410 });
  };
  assert.equal((await call('POST', '/v1/friends', { token: b.token, body: { code } })).status, 201);
  assert.deepEqual(sent, [phone('a')]);
  assert.notEqual(renewed, code);
  assert.equal(await link(a), renewed, 'the new link is still the link');
  assert.equal((await call('GET', '/v1/invites/' + renewed)).body.name, 'Alessio');
  assert.equal((await call('GET', '/v1/me', { token: a.token })).body.devices, 0);
  assert.deepEqual(await names(a), ['Alex']);

  // A place to meet, and two friends who answer at the same moment: Carla's answer comes while
  // Alessio's iPhone is told of Alex's. Both are kept.
  await call('PUT', '/v1/me/device', { token: a.token, body: { token: phone('d') } });
  assert.equal((await call('POST', '/v1/friends', { token: c.token, body: { code: renewed } })).status, 201);
  for (const who of [b, c]) await call('PUT', '/v1/me/presence', { token: who.token, body: { lat: 45.93, lon: 7.63 } });
  await call('PUT', '/v1/me/meeting', { token: a.token, body: { lat: 45.9412, lon: 7.6388, label: 'Rifugio Teodulo' } });
  during = async () => {
    assert.equal((await answer(c, true)).status, 200);
  };
  assert.equal((await answer(b, true)).status, 200);
  assert.deepEqual((await seen(a)).answers.map(x => [x.name, x.answer, x.pushed]), [['Alex', 'yes', true], ['Carla', 'yes', true]]);

  // A new place: Alex answers while his own iPhone is still being told of it. His answer is
  // kept, and so is that he was told.
  await call('PUT', '/v1/me/device', { token: b.token, body: { token: phone('b') } });
  during = async token => {
    assert.equal(token, phone('b'));
    assert.equal((await answer(b, false)).status, 200);
  };
  assert.equal((await call('PUT', '/v1/me/meeting', { token: a.token, body: { lat: 45.9412, lon: 7.6388, label: 'Plateau Rosa' } })).status, 201);
  assert.deepEqual((await seen(a)).answers.map(x => [x.name, x.answer, x.pushed]), [['Alex', 'no', true], ['Carla', null, false]]);
  assert.equal((await seen(b)).pushed, true);
  assert.equal((await seen(b)).answer, 'no');
});

test('how the snow was is not told for days to come, nor by one account without end', async () => {
  const { call, signUp } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const here = { lat: 45.93, lon: 7.63 };
  const ago = days => new Date(Date.now() - days * 24 * 3600 * 1000).toISOString().slice(0, 10);
  const tell = (who, body) => call('PUT', '/v1/places/visits', { token: who.token, body });
  const about = async who => (await call('GET', `/v1/places?lat=${here.lat}&lon=${here.lon}`, { token: who.token })).body;

  // The day after tomorrow, a day of the next century, a day that is on no calendar.
  assert.equal((await tell(a, { ...here, date: ago(-2), snow: 'powder' })).status, 400);
  assert.equal((await tell(a, { ...here, date: '2099-01-01', snow: 'powder' })).status, 400);
  assert.equal((await tell(a, { ...here, date: '2026-13-45', snow: 'powder' })).status, 400);
  assert.equal((await about(b)).latest, null);
  // Tomorrow, by the clock of Greenwich, is today somewhere.
  assert.equal((await tell(a, { ...here, date: ago(-1), snow: 'icy' })).status, 201);
  assert.equal((await call('DELETE', '/v1/places/visits', { token: a.token, body: { date: ago(-1) } })).status, 200);

  // What Alex told stays, however many days Alessio tells of the same place.
  await tell(b, { ...here, date: ago(200), snow: 'groomed' });
  for (let i = 0; i < 130; i++) assert.equal((await tell(a, { ...here, date: ago(i), friends: true })).status, 201);
  assert.equal((await about(a)).mine, 100, 'the newest hundred of his days');
  assert.equal((await about(b)).mine, 1);

  // And an account tells of so many places, not of the whole world.
  let told = 0;
  for (let i = 0; i < 405; i++) {
    const res = await tell(c, { lat: 40.05 + Math.floor(i / 20) * 0.1, lon: 5.05 + (i % 20) * 0.1, date: ago(1) });
    if (res.status === 201) told++;
    else assert.equal(res.status, 409);
  }
  assert.equal(told, 400);
  // A place already told of is still hers to tell of.
  assert.equal((await tell(c, { lat: 40.05, lon: 5.05, date: ago(2), snow: 'hard' })).status, 201);
});

test('what is too long to be the app is not read to its end, and one piste too long in name is left out', { timeout: 10000 }, async () => {
  const { call, signUp, send, data } = server();
  const a = await signUp('Alessio');
  const piste = name => ({ name, lat: 45.93, lon: 7.63, best: 300, speed: 19, runs: 3, date: '2026-11-20' });
  const kept = await call('PUT', '/v1/me/pistes', { token: a.token, body: { pistes: [piste('Ventina'), piste('x'.repeat(121)), piste('Gran Bosco')] } });
  assert.equal(kept.status, 200);
  assert.equal(kept.body.pistes, 2);
  assert.deepEqual(data.get('pistes:' + a.id).map(p => p.n), ['Ventina', 'Gran Bosco']);

  // Half a megabyte: refused as it is, and what was there stays.
  const long = { pistes: [piste('Sola')], more: 'x'.repeat(500 * 1024) };
  assert.equal((await call('PUT', '/v1/me/pistes', { token: a.token, body: long })).status, 400);
  assert.equal(data.get('pistes:' + a.id).length, 2);
  // Something that never ends is not waited for.
  let pieces = 0;
  const endless = new ReadableStream({
    pull(controller) {
      pieces++;
      controller.enqueue(new Uint8Array(64 * 1024).fill(0x20));
    },
  });
  assert.equal((await send('PUT', '/v1/me/pistes', { token: a.token, bytes: endless, type: 'application/json' })).status, 400);
  assert.ok(pieces < 12, 'given up after a quarter of a megabyte');
  // The same for an account being made: nobody is signed in yet.
  assert.equal((await call('POST', '/v1/accounts', { body: { username: 'Lungo', password: 'neve-2026', more: 'x'.repeat(500 * 1024) } })).status, 400);
  assert.ok(!data.has('user:lungo'));
});

test('someone blocked does not come back with any link, and is not told', async () => {
  const { call, signUp, befriend } = server();
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const link = async (who, renew = false) => (await call('POST', '/v1/me/invite', { token: who.token, body: { renew } })).body.code;
  const accept = (who, code) => call('POST', '/v1/friends', { token: who.token, body: { code } });
  const names = async who => (await call('GET', '/v1/friends', { token: who.token })).body.friends.map(f => f.name);
  const blocked = async who => (await call('GET', '/v1/blocks', { token: who.token })).body.blocked.map(x => x.name);

  await befriend(a, b);
  const first = await link(a);
  assert.equal((await call('PUT', '/v1/blocks/' + a.id, { token: a.token })).status, 409, 'not oneself');
  assert.equal((await call('PUT', '/v1/blocks/nobody', { token: a.token })).status, 404);
  assert.equal((await call('PUT', '/v1/blocks/' + b.id)).status, 401);
  const done = await call('PUT', '/v1/blocks/' + b.id, { token: a.token });
  assert.equal(done.status, 200);
  assert.deepEqual(done.body.blocked.map(x => x.name), ['Alex']);
  assert.deepEqual(await names(a), []);
  assert.deepEqual(await names(b), [], 'gone from the friends of both');
  assert.deepEqual(await blocked(b), [], 'who is blocked has nothing that says so');

  // The link Alessio had is gone for everyone. Alex has it, and with another account it would
  // have let him back in: it does not, and the page of the link says it is an old one.
  const alias = await signUp('Xela');
  assert.equal((await accept(alias, first)).status, 404);
  assert.equal((await accept(c, first)).status, 404);
  assert.equal((await call('GET', '/v1/invites/' + first)).status, 404);

  // The next link is made when Alessio asks for one. It does not work for Alex, and neither does
  // the one after it: that is what tells blocking from taking a friend away.
  const second = await link(a);
  assert.notEqual(second, first);
  assert.equal((await accept(b, second)).status, 404);
  const fresh = await link(a, true);
  const refused = await accept(b, fresh);
  assert.equal(refused.status, 404);
  assert.equal(refused.body.error, 'no such invitation', 'the answer a link that does not exist gets');
  // For anyone else it is a link like any other.
  assert.equal((await accept(c, fresh)).status, 201);
  // Alessio does not undo it by opening a link of Alex's: he unblocks first.
  const mine = await accept(a, await link(b));
  assert.equal(mine.status, 409);
  assert.equal(mine.body.error, 'blocked');
  assert.deepEqual(await names(a), ['Carla']);

  // Unblocked, Alex can be a friend again: with the link of now, not with the one of before.
  const undone = await call('DELETE', '/v1/blocks/' + b.id, { token: a.token });
  assert.deepEqual(undone.body.blocked, []);
  assert.equal((await accept(b, first)).status, 404, 'unblocking does not bring the old link back');
  assert.equal((await accept(b, fresh)).status, 201);
  assert.deepEqual(await names(a), ['Alex', 'Carla']);

  // Someone who is not a friend at the time can be blocked too. Blocked twice is blocked once:
  // the link made since the first time stays.
  await call('DELETE', '/v1/friends/' + b.id, { token: a.token });
  assert.equal((await call('PUT', '/v1/blocks/' + b.id, { token: a.token })).status, 200);
  const third = await link(a);
  assert.notEqual(third, fresh);
  assert.equal((await call('PUT', '/v1/blocks/' + b.id, { token: a.token })).status, 200, 'twice is once');
  assert.equal(await link(a), third);
  assert.deepEqual(await blocked(a), ['Alex']);

  // When their account goes, they go from the list; and back under the same name, with a new
  // account, none of the links they had lets them in.
  assert.equal((await call('DELETE', '/v1/me', { token: b.token, body: { password: 'neve-2026' } })).status, 200);
  assert.deepEqual(await blocked(a), []);
  const back = await signUp('Alex');
  for (const code of [first, second, fresh]) assert.equal((await accept(back, code)).status, 404);
  assert.deepEqual(await names(a), ['Carla']);
});

test('a report is kept for who looks at the reports, and nobody else knows of it', async () => {
  const env = {};
  const { call, signUp, befriend, object } = server(env);
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const m = await signUp('Guardia');
  env.MODERATORS = 'guardia, NonEsiste';
  const report = (who, about, more = {}) => call('POST', '/v1/reports', { token: who.token, body: { id: about.id, reason: 'name', ...more } });
  const waiting = async () => (await call('GET', '/v1/reports', { token: m.token })).body.reports;

  await befriend(a, b);
  assert.equal((await report(a, c)).status, 404, 'only someone you have or had as a friend');
  assert.equal((await report(a, a)).status, 404);
  assert.equal((await report(a, b, { reason: 'ugly' })).status, 400);
  assert.equal((await call('POST', '/v1/reports', { body: { id: b.id, reason: 'name' } })).status, 401);

  // What Alex called his place to meet is kept with the report, and the note is cut to size.
  await call('PUT', '/v1/me/meeting', { token: b.token, body: { lat: 45.9, lon: 7.6, label: 'Da me' } });
  assert.equal((await report(a, b, { reason: 'meeting', note: '  Non mi piace. ' + 'x'.repeat(400) })).status, 201);
  let all = await waiting();
  assert.equal(all.length, 1);
  assert.equal(all[0].reason, 'meeting');
  assert.equal(all[0].from, 'Alessio');
  assert.deepEqual(all[0].about, { id: b.id, name: 'Alex', photo: 0, gone: false });
  assert.equal(all[0].label, 'Da me');
  assert.ok(all[0].note.startsWith('Non mi piace.') && all[0].note.length === 300);
  assert.match(all[0].key, /^\d{15}-[A-Z2-9]{6}$/);

  // Nobody but who looks at them knows there are reports: not who sent one, not who it is about.
  for (const who of [a, b, c]) {
    assert.equal((await call('GET', '/v1/reports', { token: who.token })).status, 404);
    assert.equal((await call('PUT', '/v1/reports/' + all[0].key, { token: who.token, body: { action: 'dismiss' } })).status, 404);
    assert.equal((await call('GET', '/v1/me', { token: who.token })).body.moderator, undefined);
  }
  assert.equal((await call('GET', '/v1/me', { token: m.token })).body.moderator, true);
  assert.equal((await waiting()).length, 1);

  // Sent again it replaces the one before; someone taken away, or blocked, can still be reported.
  await call('DELETE', '/v1/friends/' + b.id, { token: a.token });
  assert.equal((await report(a, b, { reason: 'behaviour' })).status, 201);
  await call('PUT', '/v1/blocks/' + b.id, { token: a.token });
  assert.equal((await report(a, b, { reason: 'other' })).status, 201);
  all = await waiting();
  assert.deepEqual(all.map(r => r.reason), ['other']);

  // Looked at and found to be nothing: it goes, and nothing else changes.
  assert.equal((await call('PUT', '/v1/reports/' + all[0].key, { token: m.token, body: { action: 'burn' } })).status, 400);
  assert.equal((await call('PUT', '/v1/reports/not-a-key', { token: m.token, body: { action: 'dismiss' } })).status, 400);
  const done = await call('PUT', '/v1/reports/' + all[0].key, { token: m.token, body: { action: 'dismiss' } });
  assert.deepEqual(done.body.reports, []);
  assert.equal((await call('GET', '/v1/me', { token: b.token })).status, 200);
  assert.equal((await call('PUT', '/v1/reports/' + all[0].key, { token: m.token, body: { action: 'dismiss' } })).status, 404);

  // Not without end from one account: ten in a day, and three were sent above.
  const statuses = [];
  for (let i = 0; i < 8; i++) statuses.push((await report(a, b)).status);
  assert.deepEqual(statuses, [201, 201, 201, 201, 201, 201, 201, 429]);
  assert.equal((await waiting()).length, 1);

  // The count is kept with the account: the object put to sleep and woken has not forgotten it.
  const woken = new Accounts(object.state, env);
  const asked = await woken.fetch(new Request('https://skiapex.test/v1/reports', {
    method: 'POST',
    headers: { Authorization: 'Bearer ' + a.token, 'Content-Type': 'application/json' },
    body: JSON.stringify({ id: b.id, reason: 'name' }),
  }));
  assert.equal(asked.status, 429);
  // A day later there is room again.
  const clock = Date.now;
  Date.now = () => clock() + 24 * 3600 * 1000 + 1000;
  try {
    assert.equal((await report(a, b)).status, 201);
  } finally {
    Date.now = clock;
  }
});

test('when the reports waiting are too many, what goes is one of whoever sent the most', async () => {
  const env = {};
  const { call, signUp, befriend, data } = server(env);
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  await befriend(a, b);
  // The one report of someone, the oldest of all, and after it 299 of one account.
  const key = n => `report:${String(1000 + n).padStart(15, '0')}-AAAAAA`;
  data.set(key(0), { at: 1000, from: { id: 'quiet', name: 'Piano' }, about: { id: 'x', name: 'X' }, reason: 'name', note: '', label: '' });
  for (let n = 1; n < 300; n++) {
    data.set(key(n), { at: 1000 + n, from: { id: 'loud', name: 'Forte' }, about: { id: 'y' + n, name: 'Y' }, reason: 'name', note: '', label: '' });
  }
  assert.equal((await call('POST', '/v1/reports', { token: a.token, body: { id: b.id, reason: 'name' } })).status, 201);
  assert.equal([...data.keys()].filter(k => k.startsWith('report:')).length, 300);
  assert.ok(data.has(key(0)), 'the one report of someone else is still there');
  assert.ok(!data.has(key(1)), 'the oldest of the 299 went');
  assert.equal((await call('GET', '/v1/reports', { token: m.token })).body.reports[0].about.name, 'Alex');
});

test('who looks at the reports takes away a picture, or an account that does not come back', async () => {
  const env = {};
  const { call, signUp, befriend, send, data } = server(env);
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  const jpeg = new Uint8Array(400).fill(7);
  jpeg.set([0xff, 0xd8, 0xff, 0xe0]);
  const report = (who, about, reason) => call('POST', '/v1/reports', { token: who.token, body: { id: about.id, reason } });
  const waiting = async () => (await call('GET', '/v1/reports', { token: m.token })).body.reports;
  const settle = (key, action) => call('PUT', '/v1/reports/' + key, { token: m.token, body: { action } });

  await befriend(a, b);
  await befriend(c, b);
  assert.equal((await send('PUT', '/v1/me/photo', { token: b.token, bytes: jpeg })).status, 200);
  await call('PUT', '/v1/me/meeting', { token: b.token, body: { lat: 45.9, lon: 7.6, label: 'Qui' } });
  assert.equal((await report(a, b, 'photo')).status, 201);
  assert.equal((await report(c, b, 'behaviour')).status, 201);
  let all = await waiting();
  assert.deepEqual(all.map(r => r.reason).sort(), ['behaviour', 'photo']);
  assert.ok(all[0].about.photo > 0);

  // The picture as it is now: for who looks at the reports, and of who was reported only.
  const seen = await send('GET', '/v1/reports/photos/' + b.id, { token: m.token });
  assert.equal(seen.status, 200);
  assert.deepEqual(new Uint8Array(await seen.arrayBuffer()), jpeg);
  assert.equal((await send('GET', '/v1/reports/photos/' + a.id, { token: m.token })).status, 404, 'nobody reported Alessio');
  assert.equal((await send('GET', '/v1/reports/photos/' + b.id, { token: c.token })).status, 404);

  // The picture and the place to meet go; the account stays, and so does the other report.
  const after = await settle(all.find(r => r.reason === 'photo').key, 'content');
  assert.deepEqual(after.body.reports.map(r => r.reason), ['behaviour']);
  assert.equal(after.body.reports[0].about.photo, 0);
  assert.equal((await call('GET', '/v1/me', { token: b.token })).body.photo, 0);
  assert.ok(!data.has('photo:' + b.id) && !data.has('meet:' + b.id));
  assert.equal((await send('GET', '/v1/photos/' + b.id, { token: a.token })).status, 404);
  assert.equal((await call('GET', '/v1/friends', { token: a.token })).body.friends.length, 1, 'still friends');

  // The account goes with everything it had, the other reports about it too, and its name
  // does not come back.
  assert.equal((await report(a, b, 'name')).status, 201);
  all = await waiting();
  assert.equal(all.length, 2);
  const gone = await settle(all[0].key, 'account');
  assert.equal(gone.status, 200);
  assert.deepEqual(gone.body.reports, []);
  assert.equal((await call('GET', '/v1/me', { token: b.token })).status, 401);
  assert.deepEqual((await call('GET', '/v1/friends', { token: a.token })).body.friends, []);
  assert.ok(![...data.keys()].some(k => k.includes(b.id)) && !data.has('user:alex'), 'nothing of the account is left');
  assert.equal((await call('POST', '/v1/accounts', { body: { username: 'alex', password: 'neve-2026' } })).status, 409);
  assert.equal((await call('POST', '/v1/sessions', { body: { username: 'Alex', password: 'neve-2026' } })).status, 403);

  // Who looks at the reports is not taken away from here.
  await befriend(a, m);
  assert.equal((await call('POST', '/v1/reports', { token: a.token, body: { id: m.id, reason: 'other', note: 'Sei tu.' } })).status, 201);
  all = await waiting();
  assert.equal((await settle(all[0].key, 'account')).status, 409);
  // Nor are they shown who reported them, or what was written: someone else who looks at the
  // reports is.
  assert.equal(all[0].own, true);
  assert.equal(all[0].from, null);
  assert.equal(all[0].note, '');
  env.MODERATORS = 'Guardia, Carla';
  const [other] = (await call('GET', '/v1/reports', { token: c.token })).body.reports;
  assert.equal(other.own, undefined);
  assert.equal(other.from, 'Alessio');
  assert.equal(other.note, 'Sei tu.');
  assert.equal((await call('GET', '/v1/me', { token: m.token })).status, 200);
  assert.equal((await waiting()).length, 1);
});

test('deleting an account made with Apple takes back what Apple was told, when the key is set', async () => {
  const asked = [];
  let answer = () => new Response(JSON.stringify({ refresh_token: 'r-one' }), { status: 200, headers: { 'Content-Type': 'application/json' } });
  const env = {
    APPLE_SIGNIN_KEY: await appleKey(),
    APPLE_SIGNIN_KEY_ID: 'KEY123',
    APPLE_TEAM_ID: 'TEAM456',
    APPLE_SEND: async (url, init) => {
      asked.push({ url, fields: Object.fromEntries(new URLSearchParams(init.body)), type: init.headers['Content-Type'] });
      return url.endsWith('/auth/token') ? answer() : new Response('', { status: 200 });
    },
  };
  const { call, object, data } = server(env);
  const pair = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify']);
  const jwk = { ...(await crypto.subtle.exportKey('jwk', pair.publicKey)), kid: 'k1' };
  const b64 = bytes => Buffer.from(bytes).toString('base64url');
  const token = async sub => {
    const claims = { iss: 'https://appleid.apple.com', aud: 'win.shadowbyte.skiapex', sub, exp: Math.floor(Date.now() / 1000) + 600 };
    const head = b64(JSON.stringify({ alg: 'RS256', kid: 'k1' })) + '.' + b64(JSON.stringify(claims));
    return head + '.' + b64(new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', pair.privateKey, new TextEncoder().encode(head))));
  };
  object.jwks.set('apple', { keys: [jwk], at: Date.now() });
  const part = s => JSON.parse(Buffer.from(s, 'base64url').toString());

  // The code of the sign-in is exchanged, signed as the developer, and what Apple gives is kept.
  const a = await call('POST', '/v1/sessions/apple', { body: { token: await token('001.a'), name: 'Anna', code: 'code-a' } });
  assert.equal(a.status, 201);
  assert.equal(asked.length, 1);
  assert.equal(asked[0].url, 'https://appleid.apple.com/auth/token');
  assert.equal(asked[0].type, 'application/x-www-form-urlencoded');
  assert.equal(asked[0].fields.client_id, 'win.shadowbyte.skiapex');
  assert.equal(asked[0].fields.code, 'code-a');
  assert.equal(asked[0].fields.grant_type, 'authorization_code');
  const [head, claims, signature] = asked[0].fields.client_secret.split('.');
  assert.deepEqual(part(head), { alg: 'ES256', kid: 'KEY123' });
  assert.equal(part(claims).iss, 'TEAM456');
  assert.equal(part(claims).sub, 'win.shadowbyte.skiapex');
  assert.equal(part(claims).aud, 'https://appleid.apple.com');
  assert.ok(part(claims).exp - part(claims).iat <= 600 && signature.length > 40);
  assert.deepEqual(data.get('apple:' + a.body.account.id), { token: 'r-one', client: 'win.shadowbyte.skiapex' });
  // It is not something the app, or a friend, is ever told.
  assert.ok(!JSON.stringify(a.body).includes('r-one'));
  assert.ok(!JSON.stringify((await call('GET', '/v1/me', { token: a.body.token })).body).includes('r-one'));

  // Deleting the account revokes it at Apple and leaves nothing of it here.
  assert.equal((await call('DELETE', '/v1/me', { token: a.body.token, body: { confirm: true } })).status, 200);
  assert.equal(asked.length, 2);
  assert.equal(asked[1].url, 'https://appleid.apple.com/auth/revoke');
  assert.equal(asked[1].fields.token, 'r-one');
  assert.equal(asked[1].fields.token_type_hint, 'refresh_token');
  assert.equal(asked[1].fields.client_id, 'win.shadowbyte.skiapex');
  assert.ok(![...data.keys()].some(k => k.startsWith('apple:')));

  // Apple saying no, or not answering, does not keep anyone out; with no token there is nothing to revoke.
  answer = () => new Response('{"error":"invalid_grant"}', { status: 400 });
  const b = await call('POST', '/v1/sessions/apple', { body: { token: await token('001.b'), name: 'Bruno', code: 'code-b' } });
  assert.equal(b.status, 201);
  answer = () => { throw new Error('no network'); };
  assert.equal((await call('POST', '/v1/sessions/apple', { body: { token: await token('001.b'), code: 'code-b2' } })).status, 200);
  assert.ok(![...data.keys()].some(k => k.startsWith('apple:')));
  const before = asked.length;
  assert.equal((await call('DELETE', '/v1/me', { token: b.body.token, body: { confirm: true } })).status, 200);
  assert.equal(asked.length, before);

  // An app of before sends no code: nothing is asked.
  const c = await call('POST', '/v1/sessions/apple', { body: { token: await token('001.c'), name: 'Carla' } });
  assert.equal(c.status, 201);
  assert.equal(asked.length, before);
});

test('without the key of Sign in with Apple nothing is asked of Apple', async () => {
  let asked = 0;
  const { call, object, data } = server({ APPLE_SEND: async () => { asked += 1; return new Response('{}', { status: 200 }); } });
  const pair = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify']);
  const jwk = { ...(await crypto.subtle.exportKey('jwk', pair.publicKey)), kid: 'k1' };
  const b64 = bytes => Buffer.from(bytes).toString('base64url');
  const claims = { iss: 'https://appleid.apple.com', aud: 'win.shadowbyte.skiapex', sub: '001.z', exp: Math.floor(Date.now() / 1000) + 600 };
  const head = b64(JSON.stringify({ alg: 'RS256', kid: 'k1' })) + '.' + b64(JSON.stringify(claims));
  const token = head + '.' + b64(new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', pair.privateKey, new TextEncoder().encode(head))));
  object.jwks.set('apple', { keys: [jwk], at: Date.now() });
  const z = await call('POST', '/v1/sessions/apple', { body: { token, name: 'Zeno', code: 'code-z' } });
  assert.equal(z.status, 201);
  assert.ok(![...data.keys()].some(k => k.startsWith('apple:')));
  assert.equal((await call('DELETE', '/v1/me', { token: z.body.token, body: { confirm: true } })).status, 200);
  assert.equal(asked, 0);
});

test('an account made with Apple that was taken away does not come back by signing in again', async () => {
  const env = {};
  const { call, signUp, object } = server(env);
  const pair = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify']);
  const jwk = { ...(await crypto.subtle.exportKey('jwk', pair.publicKey)), kid: 'k1' };
  const b64 = bytes => Buffer.from(bytes).toString('base64url');
  const token = async sub => {
    const claims = { iss: 'https://appleid.apple.com', aud: 'win.shadowbyte.skiapex', sub, exp: Math.floor(Date.now() / 1000) + 600 };
    const head = b64(JSON.stringify({ alg: 'RS256', kid: 'k1' })) + '.' + b64(JSON.stringify(claims));
    return head + '.' + b64(new Uint8Array(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', pair.privateKey, new TextEncoder().encode(head))));
  };
  object.jwks.set('apple', { keys: [jwk], at: Date.now() });
  const enter = async (sub, name) => call('POST', '/v1/sessions/apple', { body: { token: await token(sub), name } });

  const a = await signUp('Alessio');
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  const bruto = await enter('001.bad', 'Bruto');
  assert.equal(bruto.status, 201);
  const { body } = await call('POST', '/v1/me/invite', { token: a.token, body: {} });
  assert.equal((await call('POST', '/v1/friends', { token: bruto.body.token, body: { code: body.code } })).status, 201);
  assert.equal((await call('POST', '/v1/reports', { token: a.token, body: { id: bruto.body.account.id, reason: 'behaviour' } })).status, 201);
  const [waiting] = (await call('GET', '/v1/reports', { token: m.token })).body.reports;
  assert.equal((await call('PUT', '/v1/reports/' + waiting.key, { token: m.token, body: { action: 'account' } })).status, 200);

  const again = await enter('001.bad', 'Bruto');
  assert.equal(again.status, 403);
  assert.equal(again.body.error, 'banned');
  // Someone else gets in as ever, and is not given the name that was taken away.
  const other = await enter('001.good', 'Bruto');
  assert.equal(other.status, 201);
  assert.equal(other.body.account.name, 'Bruto2');
});

test('the reports about an account that deletes itself wait to be looked at, and it can still be kept out', async () => {
  const env = {};
  const { call, signUp, befriend, data } = server(env);
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  const waiting = async () => (await call('GET', '/v1/reports', { token: m.token })).body.reports;
  const settle = (key, action) => call('PUT', '/v1/reports/' + key, { token: m.token, body: { action } });
  await befriend(a, b);
  await befriend(c, b);
  assert.equal((await call('POST', '/v1/reports', { token: a.token, body: { id: b.id, reason: 'name', note: 'Guarda il nome.' } })).status, 201);
  assert.equal((await call('POST', '/v1/reports', { token: b.token, body: { id: a.id, reason: 'behaviour' } })).status, 201);
  assert.equal((await call('POST', '/v1/reports', { token: b.token, body: { id: c.id, reason: 'other' } })).status, 201);

  // Alessio deletes his account. The report he sent stays, without his name. The one about him
  // waits, with the name he had; nothing else of the account is left.
  assert.equal((await call('DELETE', '/v1/me', { token: a.token, body: { password: 'neve-2026' } })).status, 200);
  let left = await waiting();
  assert.equal(left.length, 3);
  const sent = left.find(r => r.about.name === 'Alex');
  assert.equal(sent.from, null);
  assert.equal(sent.note, 'Guarda il nome.');
  const about = left.find(r => r.about.name === 'Alessio');
  assert.deepEqual(about.about, { id: a.id, name: 'Alessio', photo: 0, gone: true });
  assert.equal(about.from, 'Alex');
  const rest = JSON.stringify([...data.entries()].filter(([k]) => !k.startsWith('report:')));
  assert.ok(!rest.includes(a.id) && !rest.includes('Alessio'), 'only the report says who it was');

  // Found to be nothing, a report like that goes and the name is anybody's again.
  assert.equal((await call('DELETE', '/v1/me', { token: c.token, body: { password: 'neve-2026' } })).status, 200);
  left = await waiting();
  const carla = left.find(r => r.about.name === 'Carla');
  assert.equal(carla.about.gone, true);
  assert.equal((await settle(carla.key, 'dismiss')).status, 200);
  assert.equal((await call('POST', '/v1/accounts', { body: { username: 'Carla', password: 'neve-2026' } })).status, 201);

  // Found to be true, the name does not come back: deleting the account was not a way out.
  const done = await settle(about.key, 'account');
  assert.equal(done.status, 200);
  assert.deepEqual(done.body.reports.map(r => r.about.name), ['Alex']);
  assert.equal((await call('POST', '/v1/accounts', { body: { username: 'alessio', password: 'neve-2026' } })).status, 409);
  assert.ok(data.has('banned:name:alessio'));
  const stored = JSON.stringify([...data.entries()]);
  assert.ok(!stored.includes(a.id) && !stored.includes('Alessio'), 'nothing else says who it was');
});

test('a report about an account that deleted itself is kept for a month and no longer', async () => {
  const env = {};
  const { call, signUp, befriend, data, object } = server(env);
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const c = await signUp('Carla');
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  await befriend(a, b);
  await befriend(a, c);
  assert.equal((await call('POST', '/v1/reports', { token: a.token, body: { id: b.id, reason: 'name' } })).status, 201);
  assert.equal((await call('POST', '/v1/reports', { token: a.token, body: { id: c.id, reason: 'photo' } })).status, 201);
  assert.equal(await object.state.storage.getAlarm(), null, 'nothing to wake up for yet');
  const before = Date.now();
  assert.equal((await call('DELETE', '/v1/me', { token: b.token, body: { password: 'neve-2026' } })).status, 200);
  const month = 30 * 24 * 3600 * 1000;
  const due = await object.state.storage.getAlarm();
  assert.ok(due >= before + month && due < before + month + 5 * 60 * 1000, 'the object is woken when the report is due to go');
  const about = async () => (await call('GET', '/v1/reports', { token: m.token })).body.reports.map(r => r.about.name).sort();
  const clock = Date.now;
  try {
    Date.now = () => clock() + month - 3600 * 1000;
    await object.alarm();
    assert.deepEqual(await about(), ['Alex', 'Carla'], 'not before its time');
    assert.ok(await object.state.storage.getAlarm() >= before + month, 'and the object is woken again');
    // A month on it goes by itself, whether or not anyone opens the reports. The one about an
    // account that is still there waits for as long as it takes.
    Date.now = () => clock() + month + 3600 * 1000;
    await object.alarm();
    assert.equal([...data.keys()].filter(k => k.startsWith('report:')).length, 1);
    assert.deepEqual(await about(), ['Carla']);
  } finally {
    Date.now = clock;
  }
  assert.ok(!JSON.stringify([...data.entries()]).includes(b.id), 'nothing of the account is left');
});

test('an account made with Apple that deleted itself when reported, and came back, is kept out all the same', async () => {
  const env = {};
  const { call, signUp, object, data } = server(env);
  const token = await appleTokens(object);
  const enter = async (sub, name) => call('POST', '/v1/sessions/apple', { body: { token: await token(sub), name } });
  const a = await signUp('Alessio');
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  const bruto = await enter('001.bad', 'Bruto');
  assert.equal(bruto.status, 201);
  const { body } = await call('POST', '/v1/me/invite', { token: a.token, body: {} });
  assert.equal((await call('POST', '/v1/friends', { token: bruto.body.token, body: { code: body.code } })).status, 201);
  assert.equal((await call('POST', '/v1/reports', { token: a.token, body: { id: bruto.body.account.id, reason: 'behaviour' } })).status, 201);

  // Reported, Bruto deletes the account and signs in again: a new account, of the same person
  // at Apple.
  assert.equal((await call('DELETE', '/v1/me', { token: bruto.body.token, body: { confirm: true } })).status, 200);
  const back = await enter('001.bad', 'Bruto');
  assert.equal(back.status, 201);
  assert.notEqual(back.body.account.id, bruto.body.account.id);
  const [waiting] = (await call('GET', '/v1/reports', { token: m.token })).body.reports;
  assert.deepEqual(waiting.about, { id: bruto.body.account.id, name: 'Bruto', photo: 0, gone: true }, 'the identifier from Apple is not shown');

  // The report looked at and found true: the account made since goes too, and that person at
  // Apple does not get in again.
  assert.equal((await call('PUT', '/v1/reports/' + waiting.key, { token: m.token, body: { action: 'account' } })).status, 200);
  assert.equal((await call('GET', '/v1/me', { token: back.body.token })).status, 401);
  const again = await enter('001.bad', 'Bruto');
  assert.equal(again.status, 403);
  assert.equal(again.body.error, 'banned');
  assert.ok(![...data.keys()].some(k => k.includes(back.body.account.id) || k.includes(bruto.body.account.id)));
  assert.deepEqual((await call('GET', '/v1/reports', { token: m.token })).body.reports, []);
});

test('the name of who looks at the reports cannot be taken by someone else', async () => {
  const { call, object } = server({ MODERATORS: 'Guardia' });
  const taken = await call('POST', '/v1/accounts', { body: { username: 'guardia', password: 'neve-2026' } });
  assert.equal(taken.status, 409);
  assert.equal(taken.body.error, 'username taken');
  assert.equal(await object.freeName('Guardia'), 'Guardia2', 'nor by who comes in with Apple or Google');
});

test('who looks at the reports hears of a new one at once, with no names in it', async () => {
  const sent = [];
  const env = {
    APNS_KEY: await appleKey(),
    APNS_KEY_ID: 'KEY1234567',
    APNS_TEAM_ID: 'TEAM123456',
    APNS_SEND: async (url, init) => {
      sent.push({ token: url.split('/').pop(), body: JSON.parse(init.body), expires: Number(init.headers['apns-expiration']) });
      return new Response('', { status: 200 });
    },
  };
  const { call, signUp, befriend } = server(env);
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  await call('PUT', '/v1/me/device', { token: m.token, body: { token: 'c'.repeat(64) } });
  await call('PUT', '/v1/me/device', { token: b.token, body: { token: 'b'.repeat(64) } });
  await befriend(a, b);
  sent.length = 0;
  assert.equal((await call('POST', '/v1/reports', { token: a.token, body: { id: b.id, reason: 'name' } })).status, 201);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].token, 'c'.repeat(64));
  assert.deepEqual(sent[0].body.aps.alert, { 'title-loc-key': 'Nuova segnalazione', 'loc-key': 'Apri Ski Apex per esaminarla.' });
  assert.equal(sent[0].body.kind, 'report');
  assert.ok(!/Alex|Alessio/.test(JSON.stringify(sent[0].body)));
  // Not worth showing half a day late: Apple keeps it six hours, and no longer.
  assert.ok(Math.abs(sent[0].expires - (Date.now() / 1000 + 6 * 3600)) < 10);
  // Sent again it takes the place of the one before, and nobody is told twice.
  assert.equal((await call('POST', '/v1/reports', { token: a.token, body: { id: b.id, reason: 'photo' } })).status, 201);
  assert.equal(sent.length, 1);
});

test('an announcement is made by who looks after Ski Apex, and everyone reads it', async () => {
  const env = {};
  const { call, signUp, data } = server(env);
  const a = await signUp('Alessio');
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  const words = { title: 'Neve fresca', text: 'Da stanotte il server è più veloce.' };
  const read = async who => (await call('GET', '/v1/announcements', who ? { token: who.token } : {})).body.announcements;

  assert.deepEqual(await read(), [], 'none yet, and no account is needed to ask');
  assert.equal((await call('POST', '/v1/announcements', { body: words })).status, 401);
  assert.equal((await call('POST', '/v1/announcements', { token: a.token, body: words })).status, 404, 'to anyone else there is no such thing');
  const long = 'x'.repeat(1501);
  for (const bad of [{}, { title: 'Neve' }, { text: 'Solo parole' }, { title: '  ', text: 'Niente titolo' }, { title: 'x'.repeat(81), text: 'Troppo lungo' },
    { title: 'Neve', text: long }, { ...words, titleEn: 'Only the title' }, { ...words, textEn: 'Only the words' }, { ...words, titleEn: 'Snow', textEn: long }, 'words']) {
    assert.equal((await call('POST', '/v1/announcements', { token: m.token, body: bad })).status, 400, JSON.stringify(bad).slice(0, 60));
  }
  assert.deepEqual(await read(), []);

  // Made: who looks after Ski Apex sees it with how its notification went (none here: no key
  // from Apple), everyone else its words and when.
  const made = await call('POST', '/v1/announcements', { token: m.token, body: { title: '  Neve fresca ', text: words.text + '\n' } });
  assert.equal(made.status, 201);
  const [first] = made.body.announcements;
  assert.match(first.id, /^\d{15}-[A-HJ-NP-Z2-9]{6}$/);
  assert.deepEqual(first, { id: first.id, at: first.at, ...words, notified: false, sent: 0 });
  assert.ok(Math.abs(first.at - Date.now()) < 5000);
  assert.deepEqual(await read(), [{ id: first.id, at: first.at, ...words }]);
  assert.deepEqual(await read(a), await read(), 'an account that does not look after Ski Apex is told no more');
  assert.deepEqual(await read(m), made.body.announcements);
  assert.ok(!JSON.stringify(data.get('ann:' + first.id)).includes(m.id), 'who wrote it is not kept');

  // The button pressed twice is one announcement.
  const again = await call('POST', '/v1/announcements', { token: m.token, body: words });
  assert.equal(again.status, 200);
  assert.equal(again.body.announcements.length, 1);

  // In English too: both are given, and the newest comes first.
  const both = { title: 'Manutenzione', text: 'Sabato il server si ferma per un\'ora.', titleEn: 'Maintenance', textEn: 'On Saturday the server stops for an hour.' };
  const clock = Date.now;
  try {
    Date.now = () => clock() + 1000;
    assert.equal((await call('POST', '/v1/announcements', { token: m.token, body: both })).status, 201);
  } finally {
    Date.now = clock;
  }
  const two = await read();
  assert.deepEqual(two.map(x => x.title), ['Manutenzione', 'Neve fresca']);
  assert.deepEqual([two[0].titleEn, two[0].textEn], [both.titleEn, both.textEn]);
  assert.ok(!('titleEn' in two[1]) && !('textEn' in two[1]));

  // Taken back: nobody reads it any more. Only by who looks after Ski Apex, and only one there is.
  assert.equal((await call('DELETE', '/v1/announcements/' + first.id, { token: a.token })).status, 404);
  assert.equal((await call('DELETE', '/v1/announcements/' + first.id)).status, 401);
  assert.equal((await call('DELETE', '/v1/announcements/nothing', { token: m.token })).status, 404);
  assert.equal((await call('DELETE', '/v1/announcements/000000000000001-ABCDEF', { token: m.token })).status, 404);
  const taken = await call('DELETE', '/v1/announcements/' + first.id, { token: m.token });
  assert.equal(taken.status, 200);
  assert.deepEqual(taken.body.announcements.map(x => x.title), ['Manutenzione']);
  assert.deepEqual((await read()).map(x => x.title), ['Manutenzione']);
});

test('announcements are not made without end, and only the last ones are kept', async () => {
  const env = {};
  const { call, signUp } = server(env);
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  const clock = Date.now;
  const start = clock();
  const hour = 3600 * 1000;
  const say = n => call('POST', '/v1/announcements', { token: m.token, body: { title: 'Annuncio ' + n, text: 'Parole.' } });
  try {
    // Ten in a day and no more, even when one of them was taken back.
    for (let n = 1; n <= 10; n++) {
      Date.now = () => start + n * 60 * 1000;
      assert.equal((await say(n)).status, 201);
    }
    const last = (await call('GET', '/v1/announcements')).body.announcements[0];
    assert.equal((await call('DELETE', '/v1/announcements/' + last.id, { token: m.token })).status, 200);
    Date.now = () => start + 2 * hour;
    const stopped = await say(11);
    assert.equal(stopped.status, 429);
    assert.equal(stopped.body.error, 'too many announcements');
    // A day on it is allowed again. Thirty are kept: the oldest go.
    for (let n = 11; n <= 40; n++) {
      Date.now = () => start + 24 * hour + (n - 10) * 3 * hour;
      assert.equal((await say(n)).status, 201, 'number ' + n);
    }
    const kept = (await call('GET', '/v1/announcements')).body.announcements.map(x => x.title);
    assert.equal(kept.length, 30);
    assert.equal(kept[0], 'Annuncio 40');
    assert.equal(kept[29], 'Annuncio 11');
  } finally {
    Date.now = clock;
  }
});

test('the notification of an announcement goes to every iPhone a few at a time, once each, and not to who said no', async () => {
  const sent = [];
  let gone = null;
  const env = {
    APNS_KEY: await appleKey(),
    APNS_KEY_ID: 'KEY1234567',
    APNS_TEAM_ID: 'TEAM123456',
    APNS_SEND: async (url, init) => {
      const token = url.split('/').pop();
      sent.push({ token, body: JSON.parse(init.body), expires: Number(init.headers['apns-expiration']) });
      return token === gone ? new Response(JSON.stringify({ reason: 'Unregistered' }), { status: 410 }) : new Response('', { status: 200 });
    },
  };
  const { call, signUp, data, object } = server(env);
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  // Twenty-four accounts with four iPhones each, and the one of who writes: 97 iPhones.
  const people = await crowd(call, 24);
  await call('PUT', '/v1/me/device', { token: m.token, body: { token: 'f'.repeat(64) } });
  assert.equal([...data.keys()].filter(k => k.startsWith('device:')).length, 97);

  // One of them wants no notification of the announcements: said, and said back to the app.
  const quiet = people[3];
  assert.equal((await call('PUT', '/v1/me/announcements', { body: { notify: false } })).status, 401);
  assert.equal((await call('PUT', '/v1/me/announcements', { token: quiet.token, body: { notify: 'no' } })).status, 400);
  assert.equal((await call('PUT', '/v1/me/announcements', { token: quiet.token, body: { notify: false } })).body.announcements, false);
  assert.equal((await call('GET', '/v1/me', { token: quiet.token })).body.announcements, false);
  assert.ok(!('announcements' in (await call('GET', '/v1/me', { token: people[4].token })).body), 'wanted, until one says no');
  // One changed their mind, and wants them again.
  await call('PUT', '/v1/me/announcements', { token: people[5].token, body: { notify: false } });
  assert.ok(!('announcements' in (await call('PUT', '/v1/me/announcements', { token: people[5].token, body: { notify: true } })).body));
  // And an iPhone Apple no longer knows.
  gone = phone(7, 2);

  const text = 'Da oggi ci sono gli annunci. ' + '⛷️'.repeat(150);
  const before = Date.now();
  const made = await call('POST', '/v1/announcements', { token: m.token, body: { title: 'Novità', text } });
  assert.equal(made.status, 201);
  const id = made.body.announcements[0].id;
  assert.deepEqual([made.body.announcements[0].notified, made.body.announcements[0].sent, made.body.announcements[0].pending], [true, 0, true]);
  assert.equal(sent.length, 0, 'nothing goes out while the app waits for its answer');
  const due = await object.state.storage.getAlarm();
  assert.ok(due >= before && due <= Date.now() + 5000, 'the object is woken a moment later');

  // Twenty-five iPhones at each waking, until there are no more.
  const wakings = [];
  while ((data.get('spread') || []).length) {
    const already = sent.length;
    await object.alarm();
    wakings.push(sent.length - already);
    assert.ok(wakings.length <= 6, 'it comes to an end');
  }
  assert.equal(wakings.length, 4);
  assert.ok(wakings.every(n => n <= 25), 'well under what Cloudflare lets one waking ask: ' + wakings);
  const reached = sent.map(s => s.token);
  assert.equal(new Set(reached).size, reached.length, 'nobody twice');
  assert.equal(reached.length, 93, 'all but the four of who said no');
  assert.ok(!reached.some(t => [0, 1, 2, 3].some(k => t === phone(3, k))));
  assert.ok(reached.includes('f'.repeat(64)), 'who wrote it gets it too');
  assert.ok([0, 1, 2, 3].every(k => reached.includes(phone(5, k))), 'and who wanted them again');

  // What Apple shows: the title, and the beginning of the words. Written in Italian only, as they are.
  const { aps, ...rest } = sent[0].body;
  assert.deepEqual(rest, { announcement: id }, 'the app of before reads `kind` as about the friends: there is none');
  assert.equal(aps.alert.title, 'Novità');
  assert.equal([...aps.alert.body].length, 201);
  assert.ok(aps.alert.body.startsWith('Da oggi ci sono gli annunci. ⛷️') && aps.alert.body.endsWith('…'));
  assert.ok(Buffer.byteLength(JSON.stringify(sent[0].body)) < 4096);
  // Apple keeps it a day for an iPhone that is off: it is still worth reading the morning after.
  const day = 24 * 3600;
  assert.ok(sent.every(s => s.expires >= before / 1000 + day - 5 && s.expires <= Date.now() / 1000 + day + 5), 'kept a day');

  // How it went, for who wrote it: the iPhone Apple no longer knows is not counted, and is forgotten.
  const after = (await call('GET', '/v1/announcements', { token: m.token })).body.announcements[0];
  assert.deepEqual([after.notified, after.sent, after.pending], [true, 92, undefined]);
  assert.ok(!data.has('device:' + gone));
  assert.equal((await call('GET', '/v1/me', { token: people[7].token })).body.devices, 3);
  assert.ok(!('sent' in (await call('GET', '/v1/announcements')).body.announcements[0]));
  // Woken again with nothing to send, nothing is sent.
  await object.alarm();
  assert.equal(sent.length, 93);
});

test('an announcement in two languages goes in the language of each app, one taken back stops, and one can go without a notification', async () => {
  const sent = [];
  const env = {
    APNS_KEY: await appleKey(),
    APNS_KEY_ID: 'KEY1234567',
    APNS_TEAM_ID: 'TEAM123456',
    APNS_SEND: async (url, init) => {
      sent.push({ token: url.split('/').pop(), body: JSON.parse(init.body) });
      return new Response('', { status: 200 });
    },
  };
  const { call, signUp, data, object } = server(env);
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  const people = await crowd(call, 13);
  // The app says which language it is in, with the token: two of them are in English, and one
  // of those went back to Italian. An app from before says nothing, and is sent Italian.
  const speaks = (n, lang) => call('PUT', '/v1/me/device', { token: people[n].token, body: { token: phone(n, 0), lang } });
  for (const [n, lang] of [[2, 'en'], [4, 'en'], [4, 'it']]) assert.equal((await speaks(n, lang)).status, 200);
  assert.deepEqual([data.get('user:sciatore2').lang, data.get('user:sciatore4').lang, data.get('user:sciatore1').lang], ['en', undefined, undefined]);
  assert.equal((await speaks(2)).status, 200);
  assert.equal(data.get('user:sciatore2').lang, 'en', 'an app from before on another iPhone of theirs changes nothing');
  assert.ok(!('lang' in (await call('GET', '/v1/me', { token: people[2].token })).body));
  const say = (body, at) => {
    const clock = Date.now;
    Date.now = () => clock() + at;
    return call('POST', '/v1/announcements', { token: m.token, body }).finally(() => { Date.now = clock; });
  };

  // Written in both: in English to the four iPhones of the account whose app is, in Italian to the others.
  const both = { title: 'Manutenzione', text: 'Sabato il server si ferma.', titleEn: 'Maintenance', textEn: 'On Saturday the server stops.' };
  const first = (await say(both, 0)).body.announcements[0];
  await object.alarm();
  assert.equal(sent.length, 25);
  const english = sent.filter(s => s.body.aps.alert.title === 'Maintenance');
  assert.deepEqual(english.map(s => s.token).sort(), [0, 1, 2, 3].map(k => phone(2, k)));
  assert.deepEqual(english[0].body.aps.alert, { title: 'Maintenance', body: 'On Saturday the server stops.' });
  assert.deepEqual(sent.find(s => s.token === phone(4, 0)).body.aps.alert, { title: 'Manutenzione', body: 'Sabato il server si ferma.' });
  assert.ok(sent.every(s => s.body.announcement === first.id && s.body.aps.sound === 'default'));

  // Taken back while it is going out: the ones it reached keep it, nothing more leaves.
  assert.equal((await call('GET', '/v1/announcements', { token: m.token })).body.announcements[0].pending, true);
  assert.equal((await call('DELETE', '/v1/announcements/' + first.id, { token: m.token })).status, 200);
  assert.deepEqual(data.get('spread'), []);
  await object.alarm();
  assert.equal(sent.length, 25);

  // Two waiting go one after the other, in the order they were made.
  sent.length = 0;
  const second = (await say({ title: 'Uno', text: 'Il primo.' }, 1000)).body.announcements[0];
  const third = (await say({ title: 'Due', text: 'Il secondo.' }, 2000)).body.announcements[0];
  assert.deepEqual(data.get('spread').map(turn => turn.key), ['ann:' + second.id, 'ann:' + third.id]);
  for (let n = 0; n < 6; n++) await object.alarm();
  assert.deepEqual(data.get('spread'), []);
  assert.deepEqual(sent.map(s => s.body.aps.alert.title), [...Array(52).fill('Uno'), ...Array(52).fill('Due')], 'in Italian only, it is Italian for everyone');

  // Without a notification, when who writes it says so: it is there for the apps that ask, and that is all.
  sent.length = 0;
  const silent = await say({ title: 'Piano', text: 'Senza rumore.', notify: false }, 3000);
  assert.equal(silent.status, 201);
  assert.deepEqual([silent.body.announcements[0].notified, silent.body.announcements[0].pending], [false, undefined]);
  await object.alarm();
  assert.equal(sent.length, 0);
  assert.equal((await call('GET', '/v1/announcements')).body.announcements[0].title, 'Piano');
});

test('the object wakes for an announcement going out and for a report due to go, whichever comes first', async () => {
  const env = { APNS_KEY: await appleKey(), APNS_KEY_ID: 'KEY1234567', APNS_TEAM_ID: 'TEAM123456', APNS_SEND: async () => new Response('', { status: 200 }) };
  const { call, signUp, befriend, object } = server(env);
  const a = await signUp('Alessio');
  const b = await signUp('Alex');
  const m = await signUp('Guardia');
  env.MODERATORS = 'Guardia';
  await call('PUT', '/v1/me/device', { token: a.token, body: { token: 'a'.repeat(64) } });
  await befriend(a, b);
  // A report about an account that then deletes itself: due to go in a month.
  assert.equal((await call('POST', '/v1/reports', { token: a.token, body: { id: b.id, reason: 'name' } })).status, 201);
  assert.equal((await call('DELETE', '/v1/me', { token: b.token, body: { password: 'neve-2026' } })).status, 200);
  const month = 30 * 24 * 3600 * 1000;
  const start = Date.now();
  assert.ok(await object.state.storage.getAlarm() >= start + month - 5000);
  // An announcement: the object is woken for it at once.
  assert.equal((await call('POST', '/v1/announcements', { token: m.token, body: { title: 'Novità', text: 'Parole.' } })).status, 201);
  assert.ok(await object.state.storage.getAlarm() <= Date.now() + 5000);
  // Gone out, the next waking is the one of the report again.
  await object.alarm();
  assert.ok(await object.state.storage.getAlarm() >= start + month - 5000);
  assert.equal((await call('GET', '/v1/reports', { token: m.token })).body.reports.length, 1, 'which is still there');
  assert.equal((await call('GET', '/v1/announcements', { token: m.token })).body.announcements[0].sent, 1);
});

test('a name or a label that is an insult is refused, and a surname that looks like one is not', async () => {
  const { objectionable } = await import('../src/words.js');
  for (const bad of ['Cazzo', 'cazzo99', 'M3rda', 'f.u.c.k', 'porco dio', 'PorcoDio', 'Dio cane!', 'xX_stronzo_Xx', 'figlio di puttana',
    'H1tler', 'b1tch', 'Vaffanculo', 'sei una puttana', 'Pòrcodìo', 'p.o.r.c.o.d.i.o', 'rapist', 'Frocio', 'porco_dio']) {
    assert.ok(objectionable(bad), bad);
  }
  for (const fine of ['Alessio', 'Cazzola', 'Monte Cazzola', 'Troiano', 'Ignazio', 'Scunthorpe', 'Negri', 'Studio Canepa', 'Rifugio Culatello',
    'Baita del Sole', 'Marco1990', 'sciatore', 'Figari', 'Zoccolan', 'Bocchino', 'Slutsky', 'Nigg Alm', 'Madonna di Campiglio', 'Fuchs',
    'Passo Pordoi', 'Cogne', 'a.b.c.d', 'Audio cane', '',
    // Names written as one word, as the name of an account is, and plain words with an insult inside.
    'StudioCanepa', 'RadioCanelli', 'Audiocane', 'Fisioterapista', 'Therapist', 'Puttanesca', 'AfroCity', 'Marco.Troia', 'Troia']) {
    assert.ok(!objectionable(fine), fine);
  }

  const { call, signUp, object } = server();
  const refused = await call('POST', '/v1/accounts', { body: { username: 'M3rda', password: 'neve-2026' } });
  assert.equal(refused.status, 400);
  assert.equal(refused.body.error, 'bad words');
  assert.equal((await call('POST', '/v1/accounts', { body: { username: 'Cazzola', password: 'neve-2026' } })).status, 201);
  assert.equal(await object.freeName('Stronzo Totale'), 'sciatore', 'who comes in with Apple gets a plain name instead');
  const a = await signUp('Alessio');
  const meet = label => call('PUT', '/v1/me/meeting', { token: a.token, body: { lat: 45.9, lon: 7.6, label } });
  const bad = await meet('porco dio');
  assert.equal(bad.status, 400);
  assert.equal(bad.body.error, 'bad words');
  assert.equal((await meet('Baita del Sole')).status, 201);
});

test('the pages of the site are in two languages and say who to write to', async () => {
  const { call } = server({}, { CONTACT_EMAIL: 'aiuto@example.org', OWNER_NAME: 'Mario Rossi' });
  const privacy = await call('GET', '/privacy', { headers: { 'Accept-Language': 'it-IT,it;q=0.9' } });
  assert.equal(privacy.status, 200);
  assert.ok(privacy.body.includes('<html lang="it">') && privacy.body.includes('Informativa sulla privacy'));
  assert.ok(privacy.body.includes('href="mailto:aiuto@example.org"') && privacy.body.includes('Mario Rossi'));
  const terms = await call('GET', '/terms?lang=en', { headers: { 'Accept-Language': 'it-IT' } });
  assert.ok(terms.body.includes('<html lang="en">') && terms.body.includes('Terms of use'), 'the language asked for wins');
  assert.ok(terms.body.includes('within 24 hours') && terms.body.includes('no tolerance'));
  const support = await call('GET', '/support/');
  assert.equal(support.status, 200);
  assert.ok(support.body.includes('How do I delete my account') && support.body.includes('href="/privacy?lang=en"'));
  for (const kind of ['privacy', 'terms', 'support']) {
    for (const lang of ['it', 'en']) {
      const page = await call('GET', `/${kind}?lang=${lang}`);
      assert.equal(page.status, 200);
      assert.ok(!/\$\{|undefined|\[object/.test(page.body), `${kind} ${lang} is whole`);
    }
  }
  assert.equal((await call('GET', '/privacy/other')).status, 404);
  assert.equal((await call('POST', '/privacy', { body: {} })).status, 404);
  // What is kept for the announcements is said, in both.
  assert.ok(privacy.body.includes('annunci di Ski Apex') && privacy.body.includes('la tua scelta di non riceverne'));
  assert.ok(privacy.body.includes("l'app chiede al server di Ski Apex gli ultimi annunci") && privacy.body.includes('gli annunci parlano del servizio'));
  assert.ok((await call('GET', '/privacy?lang=en')).body.includes('your choice not to get them'));

  // With nothing set, nobody's address and nobody's name are made up.
  const bare = server();
  const help = await bare.call('GET', '/support?lang=it');
  assert.ok(!help.body.includes('mailto:') && help.body.includes('/issues'));
  assert.ok((await bare.call('GET', '/privacy?lang=en')).body.includes('the developer of Ski Apex'));
  // What is not an address is not shown as one.
  const odd = server({}, { CONTACT_EMAIL: '"><script>alert(1)</script>', OWNER_NAME: '<b>x</b>' });
  const shown = (await odd.call('GET', '/privacy')).body;
  assert.ok(!shown.includes('<script>') && !shown.includes('<b>x</b>') && shown.includes('/issues'));
});

test('the page of an invitation says where the app is: the App Store once it is there', async () => {
  const page = async workerEnv => {
    const { call, signUp } = server({}, workerEnv);
    const a = await signUp('Alessio');
    const { body } = await call('POST', '/v1/me/invite', { token: a.token, body: {} });
    return (await call('GET', '/f/' + body.code, { headers: { 'Accept-Language': 'it' } })).body;
  };
  const before = await page({});
  assert.ok(before.includes('TestFlight') && !before.includes('apps.apple.com'));
  const after = await page({ STORE_URL: 'https://apps.apple.com/app/id6838224949' });
  assert.ok(after.includes('href="https://apps.apple.com/app/id6838224949"') && after.includes('App Store') && !after.includes('TestFlight'));
  const odd = await page({ STORE_URL: 'javascript:alert(1)' });
  assert.ok(odd.includes('TestFlight') && !odd.includes('javascript:'));
});
