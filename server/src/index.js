// The Ski Apex server: accounts, friends, the leaderboards among friends and, for those who turn
// it on, where each friend is while skiing. On Cloudflare Workers with one Durable Object. It
// keeps a name, a password hash (or, for who signs in with Apple or Google, the identifier those
// give: no email), a small profile picture if one was set and, for each season, the totals of the
// days an account chose to share. No tracks and no places are ever stored; a position shared live
// is held in memory only, the last one, and forgotten ten minutes after its last update.
//
// For who chooses to tell, it also keeps where a day was skied, to the kilometer, with how the snow
// was and the numbers of the day: the snow of a ski area as the people there found it, the average
// day there, and which friends have been.
//
// For who turns on the challenge on the pistes, it keeps the pistes skied by name, where they are
// to the kilometer and the best time down each: seen by friends only. A meeting point set for the
// friends (a place chosen on the map, not where one is) is kept until it is over, a day at most,
// with who said they are coming and who said they are not. It reaches only the friends skiing
// around there that day: for that, while a day is recorded the phone says in which area it is,
// to the kilometer, and that is forgotten half a day later.
//
// The medals of the seasons (bronze, silver or gold for the days, the vertical, the kilometers…)
// are kept as the phone last said them, for the friends to see on a profile.
//
// For the notifications (a friend asks to meet, a friend answered, an invitation was accepted) it
// keeps the tokens Apple gives the iPhones of an account, a few for each, until the account signs
// out there. They are sent through Apple (APNs) only when the secrets APNS_KEY, APNS_KEY_ID and
// APNS_TEAM_ID are set: without them nothing is sent and the app says so itself when it asks.
//
// Someone can be blocked: no link, old or new, makes them a friend again until they are unblocked.
// And someone can be reported, for their name, their picture, what they called a place to meet or
// how they behave: the report is kept, with who sent it, until the accounts named in the setting
// MODERATORS have looked at it. They can take away the picture and the place to meet, or the
// account itself, whose name (or identifier from Apple or Google) is then kept so that it does
// not come back. Names and labels with plain insults are refused (src/words.js).
//
// The same accounts can tell everyone something: an announcement, a title and a few lines, in
// Italian and if wanted in English too. Every app asks for the last ones, with an account or
// without, and shows the new ones once. The iPhones of the accounts get a notification as well,
// a few at each waking of the object, unless the account said it does not want them. Two
// things are kept for this, with the account: that choice, and whether its app is in English.
//
// The pages of the site are here too (src/pages.js): /privacy, /terms and /support.
//
// It also answers the questions the app asks OpenStreetMap about the pistes, the lifts and the
// huts of a place (see `Maps`, at the bottom): it asks the public servers and keeps a copy of
// what they say, for when they are full or broken. Of who asked nothing is kept.
//
// The same object answers what the page of a ski area asks (src/snow.js): the avalanche bulletin
// of the place and which of its lifts and pistes are open, from the public sources. And it does
// the one step of "Connect with Strava" that needs a secret (src/strava.js), keeping nothing.

import { appleGrant, appleRevoke } from './apple.js';
import { esc, html, page, sitePage } from './pages.js';
import { sentBytes, sentJSON } from './sent.js';
import { Snow } from './snow.js';
import { Strava, stravaConfig } from './strava.js';
import { objectionable } from './words.js';

const CODE_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const USERNAME = /^[A-Za-z0-9_.-]{3,20}$/;
const MIN_PASSWORD = 8;
const MAX_PASSWORD = 200;
const PBKDF2_ROUNDS = 100000;
const MAX_TOKENS = 20;
const LOGIN_FAILURES = 10;
const FAILURE_WINDOW = 15 * 60 * 1000;
// How many names and addresses are counted at once before the ones with nothing recent are dropped.
const MAX_COUNTED = 5000;
const SIGNUPS_PER_HOUR = 10;
const INVITE = /^[A-HJ-NP-Z2-9]{8}$/;
const MAX_FRIENDS = 200;
const MAX_DAYS = 400;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
const POSITION_TTL = 10 * 60 * 1000;
const PHASES = ['run', 'lift', 'idle'];
const MAX_PHOTO = 100 * 1024;
// How the snow was, as told at the end of a day.
const SNOW = ['powder', 'groomed', 'hard', 'icy', 'crust', 'wet', 'wind'];
// What is told of a ski area counts within this many meters of where it is asked about.
const PLACE_RADIUS = 10000;
// How the snow was is news for a few days; the days of a ski area are kept for a season and a bit.
const SNOW_DAYS = 5;
const VISIT_DAYS = 400;
const MAX_VISITS = 600;
// One account by itself does not fill a square, nor tell of squares without end; and a day
// that is yet to come was not skied (tomorrow by the clock of Greenwich is today somewhere).
const MAX_OWN_VISITS = 100;
const MAX_PLACES = 400;
const VISIT_AHEAD = 24 * 3600 * 1000;
// The longest thing the app sends is a few hundred pistes: more than this is not the app.
const MAX_BODY = 256 * 1024;
// The friends taken away that an account remembers: its link does not bring them back.
const MAX_BLOCKED = 200;
// The people an account blocked: no link brings them back, until it unblocks them.
const MAX_BARRED = 200;
// A report: what it may be about, how long its note may be, how many one account may send in a
// day and how many wait to be looked at, at most (beyond that, see `report`).
const REPORT_REASONS = ['name', 'photo', 'meeting', 'behaviour', 'other'];
const REPORT_KEY = /^\d{15}-[A-HJ-NP-Z2-9]{6}$/;
const MAX_NOTE = 300;
const REPORTS_PER_DAY = 10;
const MAX_REPORTS = 300;
// A report about an account that deleted itself waits to be looked at this long, and no longer.
const GONE_REPORT_TIME = 30 * 24 * 3600 * 1000;
// What who looks at a report can do: nothing, take away the picture and the place to meet, or
// take away the account.
const REPORT_ACTIONS = ['dismiss', 'content', 'account'];
// An announcement, from who looks after Ski Apex to everyone: how long its title and its words
// may be (as JavaScript counts, and the app counts the same way: a sign like a face is two),
// how many are kept, how many may go out in a day, and how much of the words its notification
// carries (Apple takes four thousand bytes in all, both languages together).
const ANNOUNCEMENT_KEY = /^\d{15}-[A-HJ-NP-Z2-9]{6}$/;
const MAX_TITLE = 80;
const MAX_ANNOUNCEMENT = 1500;
const MAX_ANNOUNCEMENTS = 30;
const ANNOUNCEMENTS_PER_DAY = 10;
const NOTIFIED_WORDS = 200;
// The same words sent again within this long are a finger that slipped, not a second announcement.
const ANNOUNCEMENT_TWICE = 10 * 60 * 1000;
// Its notification goes to this many iPhones at each waking of the object (on the free plan a
// request may ask fifty things of others, and has little time of its own to do it in), with
// this pause between one waking and the next.
const SPREAD_AT_ONCE = 25;
const SPREAD_PAUSE = 2000;
// For how many seconds Apple keeps a notification for an iPhone that is off or out of reach.
// What the friends do is not worth showing half a day late; an announcement is still worth
// reading the morning after.
const NOTIFICATION_KEPT = 6 * 3600;
const ANNOUNCEMENT_KEPT = 24 * 3600;
// The keys the storage takes away in one go.
const MAX_DELETE = 100;
// The pistes of an account, for the challenge among friends; a piste of the same name within
// this many meters is the same piste.
const MAX_PISTES = 300;
const PISTE_RADIUS = 15000;
// The medals of an account, one for each season and thing they are for: seen by friends only.
const MEDALS = ['days', 'vertical', 'distance', 'runs', 'speed', 'dayVertical', 'places'];
const MAX_MEDALS = 200;
// A meeting point lasts half a day unless told otherwise, and never more than a day.
const MEETING_TTL = 12 * 3600 * 1000;
const MAX_MEETING = 24 * 3600 * 1000;
// A place to meet is for the friends skiing within this many meters of it, in the last half day.
const MEETING_RADIUS = 25000;
const PRESENCE_TTL = 12 * 3600 * 1000;
// Who signs the tokens of "Sign in with Apple" and of Google, and what they call themselves.
const PROVIDERS = {
  apple: { keys: 'https://appleid.apple.com/auth/keys', issuers: ['https://appleid.apple.com'] },
  google: { keys: 'https://www.googleapis.com/oauth2/v3/certs', issuers: ['https://accounts.google.com', 'accounts.google.com'] },
};
// The apps an Apple token may be for: the TestFlight one and the sideloaded one.
const APPLE_AUDIENCES = ['win.shadowbyte.skiapex', 'com.local.skiapex'];
// Where Apple takes the notifications, and the app they are for: the one from TestFlight, the
// only one signed to receive them.
const APNS_HOST = 'https://api.push.apple.com';
const APNS_TOPIC = 'win.shadowbyte.skiapex';
const MAX_DEVICES = 4;
// The public Overpass servers, asked in turn: the ones the app asks by itself when this one fails.
// From here they are not what they are from a phone. On 30/12/2026 the first refused every
// connection that left from Cloudflare (521, sixteen times out of sixteen, while a computer at
// home had its answer in half a second). The others said "too busy" (504) at once more often
// than not, to that computer as well, and sometimes 429: the addresses of Cloudflare are shared
// by every worker there is. The fourth now gives the name of the second as its own. So a round
// often finds nobody: see `OSM_AGAIN`.
const OSM_SERVERS = [
  'https://overpass-api.de/api/interpreter',
  'https://overpass.private.coffee/api/interpreter',
  'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
  'https://overpass.kumi.systems/api/interpreter',
];
// A slow server is not waited for: after this long the next is asked as well.
const OSM_PATIENCE = 4000;
const OSM_TIMEOUT = 45000;
// A question nobody answered is asked again by the server itself, after these pauses: five
// seconds, then longer each time, an hour in all. After the last it is forgotten, until a phone
// asks again.
const OSM_AGAIN = [5, 15, 45, 120, 300, 900, 2400].map(seconds => seconds * 1000);
// How many questions wait their turn at most, and how many are asked at each waking.
const OSM_WAITING = 40;
const OSM_AT_ONCE = 3;
// A copy is good for a week; older, it is still given while a new one is asked for. "Nothing
// here" is believed for six hours only: it may have been a server on a bad day.
const OSM_FRESH = 7 * 24 * 3600 * 1000;
const OSM_EMPTY = 6 * 3600 * 1000;
// A copy is kept in pieces of a megabyte, and not at all beyond six.
const OSM_PIECE = 1024 * 1024;
const OSM_MAX_BYTES = 6 * OSM_PIECE;
// The copies nobody asked for in 200 days go, and the oldest beyond this many.
const OSM_MAX_COPIES = 1500;
const OSM_KEEP = 200 * 24 * 3600 * 1000;
// The questions one address may have asked to the public servers within an hour.
const OSM_ASKS_PER_HOUR = 40;
// A box may be this many degrees tall and wide, a circle this many meters around.
const OSM_MAX_LAT = 0.6;
const OSM_MAX_LON = 1.2;
const OSM_MAX_AROUND = 120000;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;
    try {
      if (path === '/') return json({ name: 'Ski Apex', api: 1 });
      const site = sitePage(path, request, env);
      if (site) return site;
      const invite = path.match(/^\/f\/([^/]+)\/?$/);
      // A link pasted with the full stop or the bracket that came after it still opens.
      if (invite) return await invitePage(invite[1].toUpperCase().replace(/[^A-Z0-9]+$/, ''), request, env);
      if (path.startsWith('/v1/')) return await accounts(env).fetch(request);
      if (path === '/strava/config') return stravaConfig(env);
      const asksOthers = path === '/osm/interpreter' || path.startsWith('/snow/') || path.startsWith('/strava/');
      if (asksOthers && env.MAPS) return await maps(env).fetch(request);
      return json({ error: 'not found' }, 404);
    } catch (e) {
      console.error(e);
      return json({ error: 'server error' }, 500);
    }
  },
};

const accounts = env => env.ACCOUNTS.get(env.ACCOUNTS.idFromName('accounts'));
const maps = env => env.MAPS.get(env.MAPS.idFromName('maps'));

/// Every account, its friends and the seasons it shares.
export class Accounts {
  constructor(state, env) {
    this.state = state;
    this.env = env || {};
    this.failures = new Map();
    this.signups = new Map();
    // Where the people sharing live are now: never written to storage.
    this.positions = new Map();
    // The public keys of Apple and Google, kept for an hour.
    this.jwks = new Map();
  }

  async fetch(request) {
    const url = new URL(request.url);
    const path = url.pathname;
    const method = request.method;
    const ip = request.headers.get('CF-Connecting-IP') || '';
    const invited = path.match(/^\/v1\/invites\/([^/]+)$/);
    if (invited && method === 'GET') {
      const from = await this.invitation(invited[1]);
      return from ? json({ name: from.user.name }) : json({ error: 'no such invitation' }, 404);
    }
    if (path === '/v1/accounts' && method === 'POST') return this.signUp(await body(request), ip);
    if (path === '/v1/sessions' && method === 'POST') return this.signIn(await body(request), ip);
    const social = path.match(/^\/v1\/sessions\/(apple|google)$/);
    if (social && method === 'POST') return this.signInWith(social[1], await body(request), ip);
    // The announcements are for everyone, with an account or without. To who looks after Ski
    // Apex they also say how far the notification of each went.
    if (path === '/v1/announcements' && method === 'GET') {
      const asking = await this.byToken(request);
      return json({ announcements: await this.announcements(!!asking && this.moderates(asking.user)) });
    }
    // What was sent is read before the account is: reading it waits on the network, and in
    // that wait another request may change the account. Read after, the account in hand would
    // be the one of before, and saving it would undo what the other request did (a friend
    // just made, a new link). A picture is read by `setPhoto`, which looks the account up again.
    const sent = method === 'GET' || path === '/v1/me/photo' ? null : await body(request);
    const found = await this.byToken(request);
    if (!found) return json({ error: 'signed out' }, 401);
    const { user, hash } = found;
    if (path === '/v1/me/device' && method === 'PUT') return this.device(user, sent);
    if (path === '/v1/me/device' && method === 'DELETE') return this.undevice(user, sent);
    if (path === '/v1/sessions' && method === 'DELETE') {
      user.tokens = user.tokens.filter(t => t !== hash);
      await this.save(user);
      await this.state.storage.delete('token:' + hash);
      return json({ ok: true });
    }
    if (path === '/v1/me' && method === 'GET') return json(this.view(user));
    if (path === '/v1/me' && method === 'DELETE') {
      const b = sent;
      // The password, or for an account made with Apple or Google a plain yes: the token says who it is.
      // The tries are counted as the ones to get in: a token alone is not a way to try passwords without end.
      const tries = 'gone:' + user.id;
      if (user.hash && !this.allowed(tries)) return json({ error: 'too many attempts' }, 429);
      if (user.hash ? !(await this.check(user, b?.password)) : b?.confirm !== true) {
        if (user.hash) this.fail(tries);
        return json({ error: 'wrong password' }, 403);
      }
      this.failures.delete(tries);
      await this.erase(user);
      return json({ ok: true });
    }
    if (path === '/v1/me/photo' && method === 'PUT') return this.setPhoto(user, request);
    if (path === '/v1/me/photo' && method === 'DELETE') {
      await this.state.storage.delete('photo:' + user.id);
      user.photo = 0;
      await this.save(user);
      return json(this.view(user));
    }
    const photo = path.match(/^\/v1\/photos\/([^/]+)$/);
    if (photo && method === 'GET') return this.photo(user, photo[1]);
    if (path === '/v1/me/invite' && method === 'POST') return this.invite(user, sent?.renew === true);
    if (path === '/v1/friends' && method === 'GET') return json({ friends: await this.friendsOf(user) });
    if (path === '/v1/friends' && method === 'POST') return this.accept(user, sent?.code);
    const friend = path.match(/^\/v1\/friends\/([^/]+)$/);
    if (friend && method === 'DELETE') {
      const other = user.friends?.some(f => f.id === friend[1]) ? await this.byID(friend[1]) : null;
      if (!other) return json({ error: 'not a friend' }, 404);
      // Taken away on purpose: the link they still have does not bring them back.
      user.blocked = [...(user.blocked || []).filter(id => id !== other.id), other.id].slice(-MAX_BLOCKED);
      await this.unfriend(user, other);
      return json({ ok: true });
    }
    if (path === '/v1/blocks' && method === 'GET') return json({ blocked: await this.barredBy(user) });
    const barred = path.match(/^\/v1\/blocks\/([^/]+)$/);
    if (barred && method === 'PUT') return this.bar(user, barred[1]);
    if (barred && method === 'DELETE') return this.unbar(user, barred[1]);
    if (path === '/v1/reports' && method === 'POST') return this.report(user, sent);
    if (path === '/v1/reports' && method === 'GET') return this.reports(user);
    const reportedPhoto = path.match(/^\/v1\/reports\/photos\/([^/]+)$/);
    if (reportedPhoto && method === 'GET') return this.reportedPhoto(user, reportedPhoto[1]);
    const settled = path.match(/^\/v1\/reports\/([^/]+)$/);
    if (settled && method === 'PUT') return this.settle(user, settled[1], sent);
    if (path === '/v1/announcements' && method === 'POST') return this.announce(user, sent);
    const announced = path.match(/^\/v1\/announcements\/([^/]+)$/);
    if (announced && method === 'DELETE') return this.withdraw(user, announced[1]);
    if (path === '/v1/me/announcements' && method === 'PUT') return this.heed(user, sent);
    if (path === '/v1/me/position' && method === 'PUT') return this.place(user, sent);
    if (path === '/v1/me/position' && method === 'DELETE') {
      this.positions.delete(user.id);
      return json({ ok: true });
    }
    if (path === '/v1/friends/positions' && method === 'GET') {
      return json({ friends: await this.around(user), meetings: await this.meetings(user) });
    }
    if (path === '/v1/me/meeting' && method === 'PUT') return this.meet(user, sent);
    if (path === '/v1/me/meeting' && method === 'DELETE') {
      await this.state.storage.delete('meet:' + user.id);
      return json({ ok: true, meetings: await this.meetings(user) });
    }
    if (path === '/v1/meetings' && method === 'GET') return json({ meetings: await this.meetings(user) });
    if (path === '/v1/me/presence' && method === 'PUT') return this.present(user, sent);
    if (path === '/v1/me/presence' && method === 'DELETE') {
      await this.state.storage.delete('here:' + user.id);
      return json({ ok: true, meetings: await this.meetings(user) });
    }
    const answered = path.match(/^\/v1\/meetings\/([^/]+)\/answer$/);
    if (answered && method === 'PUT') return this.answer(user, answered[1], sent);
    if (path === '/v1/me/pistes' && method === 'PUT') return this.sharePistes(user, sent);
    if (path === '/v1/me/pistes' && method === 'DELETE') {
      await this.state.storage.delete('pistes:' + user.id);
      return json({ ok: true });
    }
    if (path === '/v1/me/medals' && method === 'PUT') return this.shareMedals(user, sent);
    if (path === '/v1/pistes' && method === 'GET') {
      return this.pisteBoard(user, url.searchParams.get('name'), Number(url.searchParams.get('lat')), Number(url.searchParams.get('lon')));
    }
    if (path === '/v1/places/visits' && method === 'PUT') return this.visit(user, sent);
    if (path === '/v1/places/visits' && method === 'DELETE') return this.unvisit(user, sent);
    if (path === '/v1/places' && method === 'GET') {
        return this.aboutPlace(user, Number(url.searchParams.get('lat')), Number(url.searchParams.get('lon')));
    }
    const season = path.match(/^\/v1\/me\/seasons\/(\d{4})$/);
    if (season && method === 'PUT') return this.share(user, Number(season[1]), sent);
    if (path === '/v1/board' && method === 'GET') return this.board(user, Number(url.searchParams.get('season')));
    return json({ error: 'not found' }, 404);
  }

  // Accounts

  async signUp(b, ip) {
    const name = typeof b?.username === 'string' ? b.username.trim() : '';
    if (!USERNAME.test(name)) return json({ error: 'bad username' }, 400);
    if (objectionable(name)) return json({ error: 'bad words' }, 400);
    if (!goodPassword(b?.password)) return json({ error: 'password too short' }, 400);
    if (!this.count(this.signups, ip, SIGNUPS_PER_HOUR, 3600 * 1000)) return json({ error: 'too many accounts' }, 429);
    const key = 'user:' + name.toLowerCase();
    if ((await this.state.storage.get(key)) || !(await this.free(name))) return json({ error: 'username taken' }, 409);
    const user = { id: crypto.randomUUID(), name, created: Date.now(), tokens: [], friends: [], seasons: [], ...(await hashPassword(b.password)) };
    await this.state.storage.put({ [key]: user, ['id:' + user.id]: name.toLowerCase() });
    return json({ token: await this.issue(user), account: this.view(user) }, 201);
  }

  async signIn(b, ip) {
    const name = typeof b?.username === 'string' ? b.username.trim().toLowerCase() : '';
    const tries = 'ip:' + ip;
    // Counted by name only when it can be the name of an account: anything else, however long,
    // is not something to remember.
    const named = USERNAME.test(name) ? 'name:' + name : null;
    if (!this.allowed(tries) || (named && !this.allowed(named))) return json({ error: 'too many attempts' }, 429);
    const user = named ? await this.state.storage.get('user:' + name) : null;
    if (!user || !(await this.check(user, b?.password))) {
      this.fail(tries);
      if (named) this.fail(named);
      return json({ error: 'wrong username or password' }, 403);
    }
    this.failures.delete(named);
    return json({ token: await this.issue(user), account: this.view(user) });
  }

  /// In with Apple or with Google: the token they gave the phone is checked against their public
  /// keys, and the account is the one of that person there, made the first time. No email is asked
  /// for or kept: only the identifier, and a name to show to friends.
  async signInWith(provider, b, ip) {
    const audiences = list(provider === 'apple' ? this.env.APPLE_AUDIENCES : this.env.GOOGLE_CLIENT_IDS)
      ?? (provider === 'apple' ? APPLE_AUDIENCES : []);
    if (!audiences.length) return json({ error: 'not set up' }, 503);
    const tries = 'ip:' + ip;
    if (!this.allowed(tries)) return json({ error: 'too many attempts' }, 429);
    const claims = await this.verify(provider, b?.token, audiences);
    if (!claims) {
      this.fail(tries);
      return json({ error: 'bad token' }, 403);
    }
    const key = `ext:${provider}:${claims.sub}`;
    // An account taken away for what it did does not come back by signing in again.
    if (await this.state.storage.get('banned:' + key)) return json({ error: 'banned' }, 403);
    // With Apple, the code of this sign-in gives the token that is revoked the day the account
    // is deleted. Asked for before the account is looked up: it waits on the network, and in
    // that wait another request may change the account.
    const client = [].concat(claims.aud).find(a => audiences.includes(a));
    const grant = provider === 'apple' ? await appleGrant(this.env, client, b?.code) : null;
    const id = await this.state.storage.get(key);
    let user = id ? await this.byID(id) : null;
    let status = 200;
    if (!user) {
      if (!this.count(this.signups, ip, SIGNUPS_PER_HOUR, 3600 * 1000)) return json({ error: 'too many accounts' }, 429);
      const name = await this.freeName(typeof b?.name === 'string' && b.name.trim() ? b.name : claims.given_name || claims.name || '');
      user = { id: crypto.randomUUID(), name, created: Date.now(), tokens: [], friends: [], seasons: [], ext: key, kind: provider };
      await this.state.storage.put({ ['user:' + name.toLowerCase()]: user, ['id:' + user.id]: name.toLowerCase(), [key]: user.id });
      status = 201;
    }
    if (grant) await this.state.storage.put('apple:' + user.id, { token: grant, client });
    return json({ token: await this.issue(user), account: this.view(user) }, status);
  }

  /// The claims of a token signed by Apple or Google for one of our apps, or null.
  async verify(provider, token, audiences) {
    if (typeof token !== 'string' || token.length > 6000) return null;
    const parts = token.split('.');
    if (parts.length !== 3) return null;
    let header, claims, signature;
    try {
      header = JSON.parse(new TextDecoder().decode(unbase64url(parts[0])));
      claims = JSON.parse(new TextDecoder().decode(unbase64url(parts[1])));
      signature = unbase64url(parts[2]);
    } catch {
      return null;
    }
    if (header?.alg !== 'RS256' || typeof header.kid !== 'string') return null;
    const jwk = await this.signingKey(provider, header.kid);
    if (!jwk) return null;
    try {
      const key = await crypto.subtle.importKey('jwk', { kty: 'RSA', n: jwk.n, e: jwk.e, alg: 'RS256', ext: true },
        { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
      const signed = new TextEncoder().encode(parts[0] + '.' + parts[1]);
      if (!(await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, signature, signed))) return null;
    } catch {
      return null;
    }
    if (!PROVIDERS[provider].issuers.includes(claims?.iss)) return null;
    const meant = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
    if (!meant.some(a => audiences.includes(a))) return null;
    if (!(typeof claims.exp === 'number' && claims.exp > Date.now() / 1000)) return null;
    if (typeof claims.sub !== 'string' || !claims.sub || claims.sub.length > 200) return null;
    return claims;
  }

  /// The public key a token says it was signed with. The keys are asked for again when an hour
  /// has passed or a new one shows up, but not more than once a minute.
  async signingKey(provider, kid) {
    let known = this.jwks.get(provider);
    const age = known ? Date.now() - known.at : Infinity;
    if (age > 3600 * 1000 || (!known.keys.some(k => k.kid === kid) && age > 60 * 1000)) {
      try {
        const res = await fetch(PROVIDERS[provider].keys);
        if (res.ok) {
          known = { keys: (await res.json()).keys || [], at: Date.now() };
          this.jwks.set(provider, known);
        }
      } catch {
        // The keys already here, if any, will do.
      }
    }
    return known?.keys.find(k => k.kid === kid) || null;
  }

  /// A name nobody has, as close as can be to the one wanted: letters without accents, dots for
  /// spaces, and a number at the end when it is taken.
  async freeName(wanted) {
    let base = String(wanted).normalize('NFD').replace(/[\u0300-\u036f]/g, '').trim().replace(/\s+/g, '.')
      .replace(/[^A-Za-z0-9_.-]/g, '').slice(0, 16);
    if (base.length < 3 || objectionable(base)) base = 'sciatore';
    for (let i = 1; i < 60; i++) {
      const name = i === 1 ? base : base + (i < 40 ? i : randomCode(4).toLowerCase());
      if (!(await this.state.storage.get('user:' + name.toLowerCase())) && (await this.free(name))) return name;
    }
    return base.slice(0, 8) + randomCode(8).toLowerCase();
  }

  /// Whether a name nobody has may be taken. Not the names of who looks at the reports: one of
  /// them given up would hand the reports to whoever took it next. Nor the names of the accounts
  /// taken away.
  async free(name) {
    return !this.moderates({ name }) && !(await this.state.storage.get('banned:name:' + name.toLowerCase()));
  }

  // Profile pictures

  /// A small JPEG, seen by you and by your friends.
  async setPhoto(user, request) {
    const bytes = await sentBytes(request, MAX_PHOTO).catch(() => new Uint8Array(0));
    if (!bytes) return json({ error: 'photo too big' }, 413);
    if (bytes.length < 100 || bytes[0] !== 0xff || bytes[1] !== 0xd8 || bytes[2] !== 0xff) return json({ error: 'bad photo' }, 400);
    // The account as it is now: the picture took its time to arrive, and the one read before
    // may be old by now.
    const now = await this.byID(user.id);
    if (!now) return json({ error: 'signed out' }, 401);
    now.photo = Date.now();
    await this.state.storage.put({ ['photo:' + now.id]: bytes, ['user:' + now.name.toLowerCase()]: now });
    return json(this.view(now));
  }

  async photo(user, id) {
    if (id !== user.id && !(user.friends || []).some(f => f.id === id)) return json({ error: 'not found' }, 404);
    const bytes = await this.state.storage.get('photo:' + id);
    if (!bytes) return json({ error: 'not found' }, 404);
    // The address changes with the picture (the app adds its version), so it can be kept for good.
    return new Response(bytes, { headers: { 'Content-Type': 'image/jpeg', 'Cache-Control': 'private, max-age=31536000, immutable' } });
  }

  /// A new token for a phone; the oldest go when there are too many.
  async issue(user) {
    const token = base64url(crypto.getRandomValues(new Uint8Array(32)));
    const hash = await sha256(token);
    user.tokens.push(hash);
    const dropped = user.tokens.length > MAX_TOKENS ? user.tokens.splice(0, user.tokens.length - MAX_TOKENS) : [];
    if (dropped.length) await this.state.storage.delete(dropped.map(t => 'token:' + t));
    await this.state.storage.put({ ['user:' + user.name.toLowerCase()]: user, ['token:' + hash]: user.name.toLowerCase() });
    return token;
  }

  async byToken(request) {
    const auth = request.headers.get('Authorization') || '';
    const token = auth.startsWith('Bearer ') ? auth.slice(7).trim() : '';
    if (!/^[A-Za-z0-9_-]{20,100}$/.test(token)) return null;
    const hash = await sha256(token);
    const name = await this.state.storage.get('token:' + hash);
    const user = name ? await this.state.storage.get('user:' + name) : null;
    return user && user.tokens.includes(hash) ? { user, hash } : null;
  }

  async byID(id) {
    const name = typeof id === 'string' ? await this.state.storage.get('id:' + id) : null;
    return name ? this.state.storage.get('user:' + name) : null;
  }

  async check(user, password) {
    if (typeof password !== 'string' || password.length > MAX_PASSWORD) return false;
    const { hash } = await hashPassword(password, user.salt);
    return same(hash, user.hash);
  }

  save(user) {
    return this.state.storage.put('user:' + user.name.toLowerCase(), user);
  }

  // Notifications

  /// Whether notifications can be sent: the key Apple gave for them is here.
  get pushes() {
    return !!(this.env.APNS_KEY && this.env.APNS_KEY_ID && this.env.APNS_TEAM_ID);
  }

  /// The token Apple gave an iPhone for the notifications of the app, kept with the account
  /// signed in there: the last few, and each with one account only. With it the app says which
  /// language it is in: an announcement written in English too goes in English to the accounts
  /// whose app, on the iPhone heard last, is. An app from before says nothing, and nothing changes.
  async device(user, b) {
    const token = typeof b?.token === 'string' ? b.token.toLowerCase() : '';
    if (!/^[0-9a-f]{64,200}$/.test(token)) return json({ error: 'bad device' }, 400);
    if (b.lang === 'en') user.lang = 'en';
    else if (typeof b.lang === 'string') delete user.lang;
    const before = await this.state.storage.get('device:' + token);
    if (before && before !== user.id) {
      const other = await this.byID(before);
      if (other) {
        other.devices = (other.devices || []).filter(t => t !== token);
        await this.save(other);
      }
    }
    const devices = [token, ...(user.devices || []).filter(t => t !== token)];
    const gone = devices.slice(MAX_DEVICES);
    user.devices = devices.slice(0, MAX_DEVICES);
    await this.state.storage.put({ ['device:' + token]: user.id, ['user:' + user.name.toLowerCase()]: user });
    if (gone.length) await this.state.storage.delete(gone.map(t => 'device:' + t));
    return json({ ok: true, push: this.pushes });
  }

  /// An iPhone that is to get no more notifications for this account: one, or with no token all.
  async undevice(user, b) {
    const token = typeof b?.token === 'string' ? b.token.toLowerCase() : null;
    const gone = (user.devices || []).filter(t => !token || t === token);
    if (gone.length) {
      user.devices = (user.devices || []).filter(t => !gone.includes(t));
      await this.save(user);
      await this.state.storage.delete(gone.map(t => 'device:' + t));
    }
    return json({ ok: true });
  }

  /// What tells Apple who is sending: signed with the key, good for an hour there, made again
  /// every forty minutes here.
  async apnsToken() {
    const now = Math.floor(Date.now() / 1000);
    if (this.apns && now - this.apns.at < 2400) return this.apns.jwt;
    const pem = String(this.env.APNS_KEY).replace(/-----[^-]+-----/g, '').replace(/\s+/g, '');
    const key = await crypto.subtle.importKey('pkcs8', Uint8Array.from(atob(pem), c => c.charCodeAt(0)),
      { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
    const part = o => base64url(new TextEncoder().encode(JSON.stringify(o)));
    const head = part({ alg: 'ES256', kid: String(this.env.APNS_KEY_ID) }) + '.' + part({ iss: String(this.env.APNS_TEAM_ID), iat: now });
    const signature = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(head));
    this.apns = { jwt: head + '.' + base64url(new Uint8Array(signature)), at: now };
    return this.apns.jwt;
  }

  /// Sends a notification to the iPhones of some accounts. `alert` is what Apple shows: its
  /// words are keys the app has in each language, with the names to put in. Gives back the ids
  /// of the accounts Apple took it for. A token Apple no longer knows is forgotten. `kept` is
  /// for how many seconds Apple holds it for an iPhone it cannot reach now.
  async push(people, alert, data = {}, kept = NOTIFICATION_KEPT) {
    const reached = new Set();
    if (!this.pushes || !people.some(p => p.devices?.length)) return reached;
    let jwt;
    try {
      jwt = await this.apnsToken();
    } catch (e) {
      console.error('apns key', e);
      return reached;
    }
    const send = this.env.APNS_SEND || fetch;
    for (const person of people) {
      for (const token of person.devices || []) {
        try {
          const res = await send(`${APNS_HOST}/3/device/${token}`, {
            method: 'POST',
            headers: {
              authorization: 'bearer ' + jwt,
              'apns-topic': APNS_TOPIC,
              'apns-push-type': 'alert',
              'apns-priority': '10',
              'apns-expiration': String(Math.floor(Date.now() / 1000) + kept),
            },
            body: JSON.stringify({ aps: { alert, sound: 'default' }, ...data }),
          });
          if (res.status === 200) {
            reached.add(person.id);
          } else {
            const why = await res.text();
            if (res.status === 410 || /BadDeviceToken|DeviceTokenNotForTopic|Unregistered/.test(why)) {
              // From the account as it is now, not as it was before Apple was asked: saved as
              // it was, whatever changed in the wait (a new friend, a new link) would be undone.
              const now = await this.byID(person.id);
              if (now?.devices?.includes(token)) {
                now.devices = now.devices.filter(t => t !== token);
                await this.save(now);
              }
              if ((await this.state.storage.get('device:' + token)) === person.id) await this.state.storage.delete('device:' + token);
              person.devices = (person.devices || []).filter(t => t !== token);
            } else {
              console.error('apns', res.status, why);
            }
          }
        } catch (e) {
          console.error('apns', e);
        }
      }
    }
    return reached;
  }

  /// An account as its owner sees it. `photo` is when the picture was set (0: none); `kind` is
  /// how one signs in: password, apple or google; `moderator` is there for who looks at the
  /// reports; `announcements` is there, false, for who wants no notification of them.
  view(user) {
    return {
      ...this.card(user),
      kind: user.kind || 'password',
      devices: (user.devices || []).length,
      ...(this.moderates(user) ? { moderator: true } : {}),
      ...(user.announcements === false ? { announcements: false } : {}),
    };
  }

  /// An account as the others see it.
  card(user) {
    return { id: user.id, name: user.name, photo: user.photo || 0 };
  }

  // Friends

  /// Your invitation link's code: the same one until you ask for a new one (the old one stops
  /// working then), so a link sent around or posted somewhere keeps working. It used to last a
  /// week, and a link handed out on its sixth day was dead the day after.
  async invite(user, renew) {
    const storage = this.state.storage;
    const current = user.invite ? await storage.get('invite:' + user.invite) : null;
    if (current && !renew) return json({ code: user.invite });
    for (let i = 0; i < 6; i++) {
      const code = randomCode(8);
      if (await storage.get('invite:' + code)) continue;
      if (user.invite) await storage.delete('invite:' + user.invite);
      user.invite = code;
      // A new link is for whoever it is given to: the friends taken away could not come back
      // with the old one, and that one is gone.
      delete user.blocked;
      await storage.put({ ['invite:' + code]: { id: user.id }, ['user:' + user.name.toLowerCase()]: user });
      return json({ code }, 201);
    }
    return json({ error: 'busy' }, 503);
  }

  /// Who an invitation is from, while it is the one that person has now. The ones made when they
  /// lasted a week still carry their `expires`: it no longer counts.
  async invitation(raw) {
    const code = typeof raw === 'string' ? raw.toUpperCase() : '';
    if (!INVITE.test(code)) return null;
    const inv = await this.state.storage.get('invite:' + code);
    if (!inv) return null;
    const user = await this.byID(inv.id);
    return user && user.invite === code ? { user } : null;
  }

  /// An invitation accepted: friends both ways, from now.
  async accept(user, code) {
    const from = await this.invitation(code);
    if (!from) return json({ error: 'no such invitation' }, 404);
    const other = from.user;
    if (other.id === user.id) return json({ error: 'that is you' }, 409);
    // Who was taken away from the friends of the one this link is of does not come back with
    // it: to them it is a link that no longer works. They can be friends again when the other
    // accepts an invitation of theirs, or gives them a new link.
    if ((other.blocked || []).includes(user.id)) return json({ error: 'no such invitation' }, 404);
    // Nor who was blocked, with any link, old or new: and they are not told why.
    if ((other.barred || []).some(x => x.id === user.id)) return json({ error: 'no such invitation' }, 404);
    // Who blocked the one this link is of unblocks them first: it is not done by a tap on a link.
    if ((user.barred || []).some(x => x.id === other.id)) return json({ error: 'blocked' }, 409);
    user.friends ||= [];
    other.friends ||= [];
    if (user.friends.some(f => f.id === other.id)) return json(this.friendView(other, user));
    if (user.friends.length >= MAX_FRIENDS || other.friends.length >= MAX_FRIENDS) return json({ error: 'too many friends' }, 409);
    const since = Date.now();
    user.friends.push({ id: other.id, since });
    other.friends.push({ id: user.id, since });
    // Accepting the invitation of someone you had taken away is changing your mind.
    if (user.blocked) user.blocked = user.blocked.filter(id => id !== other.id);
    await this.state.storage.put({ ['user:' + user.name.toLowerCase()]: user, ['user:' + other.name.toLowerCase()]: other });
    // Who sent the invitation hears that it was taken.
    await this.push([other], { 'title-loc-key': '%@ ha accettato il tuo invito', 'title-loc-args': [user.name], 'loc-key': 'Ora siete amici su Ski Apex.' },
      { kind: 'friend' });
    return json(this.friendView(other, user), 201);
  }

  async unfriend(user, other) {
    user.friends = (user.friends || []).filter(f => f.id !== other.id);
    other.friends = (other.friends || []).filter(f => f.id !== user.id);
    await this.state.storage.put({ ['user:' + user.name.toLowerCase()]: user, ['user:' + other.name.toLowerCase()]: other });
  }

  /// Your friends by name; friends whose account went are dropped on the way.
  async friendsOf(user) {
    const out = [];
    for (const f of user.friends || []) {
      const other = await this.byID(f.id);
      if (other) out.push({ ...this.friendView(other, user), medals: (await this.state.storage.get('medals:' + other.id)) || [] });
    }
    if (out.length !== (user.friends || []).length) {
      user.friends = user.friends.filter(f => out.some(o => o.id === f.id));
      await this.save(user);
    }
    return out.sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }));
  }

  friendView(other, user) {
    const since = (user.friends || []).find(f => f.id === other.id)?.since ?? null;
    return { ...this.card(other), since };
  }

  /// An account gone with everything it had: its friends lose it, its link stops working, and
  /// nothing of what it shared is left. The reports it sent stay for who has to look at them,
  /// without saying who sent them. The reports about it: taken away by who looks at them
  /// (`settled`), they are done with and go too; deleted by who had it, they wait to be looked
  /// at, with the name it had and its identifier from Apple or Google, so that deleting an
  /// account is not a way out of what it was reported for (see `settle`).
  async erase(user, settled = false) {
    for (const f of user.friends || []) {
      const other = await this.byID(f.id);
      if (other) await this.unfriend(user, other);
    }
    if (user.invite) await this.state.storage.delete('invite:' + user.invite);
    this.positions.delete(user.id);
    const seasons = (user.seasons || []).map(year => `season:${user.id}:${year}`);
    await this.forgetVisits(user);
    const reports = [];
    let kept = false;
    for (const [key, r] of await this.waiting()) {
      if (r.about.id === user.id) {
        if (settled) reports.push(key);
        else {
          const about = { id: user.id, name: user.name, ...(user.ext ? { ext: user.ext } : {}) };
          await this.state.storage.put(key, { ...r, about, gone: Date.now() });
          kept = true;
        }
      } else if (r.from?.id === user.id) await this.state.storage.put(key, { ...r, from: null });
    }
    if (kept) await this.remind();
    const apple = await this.state.storage.get('apple:' + user.id);
    const own = ['photo:' + user.id, 'pistes:' + user.id, 'medals:' + user.id, 'meet:' + user.id, 'here:' + user.id, 'apple:' + user.id,
      ...(user.ext ? [user.ext] : []), ...(user.devices || []).map(t => 'device:' + t)];
    const keys = [...user.tokens.map(t => 'token:' + t), ...seasons, ...own, ...reports, 'user:' + user.name.toLowerCase(), 'id:' + user.id];
    for (let i = 0; i < keys.length; i += MAX_DELETE) await this.state.storage.delete(keys.slice(i, i + MAX_DELETE));
    // Last, when nothing of the account is left here: what the person allowed with Sign in
    // with Apple is taken back there too. If Apple does not answer, the account is gone all the same.
    if (apple) await appleRevoke(this.env, apple.client, apple.token);
  }

  // Blocking and reporting

  /// Someone blocked: no longer a friend, and no link of yours makes them one again until you
  /// unblock them. They are not told. The link you had stops working for everyone: who is
  /// blocked may well have it, and with another account it would have let them back in. The
  /// next link is made when you ask for one.
  async bar(user, id) {
    if (id === user.id) return json({ error: 'that is you' }, 409);
    const other = await this.byID(id);
    if (!other) return json({ error: 'not found' }, 404);
    const already = (user.barred || []).some(x => x.id === other.id);
    const others = (user.barred || []).filter(x => x.id !== other.id);
    if (others.length >= MAX_BARRED) return json({ error: 'too many blocked' }, 409);
    user.barred = [...others, { id: other.id, at: Date.now() }];
    // Blocked twice is blocked once: a link made since the first time stays.
    if (!already && user.invite) {
      await this.state.storage.delete('invite:' + user.invite);
      delete user.invite;
    }
    // `unfriend` saves the two accounts, this one with the block in it.
    await this.unfriend(user, other);
    return json({ ok: true, blocked: await this.barredBy(user) });
  }

  async unbar(user, id) {
    if ((user.barred || []).some(x => x.id === id)) {
      user.barred = user.barred.filter(x => x.id !== id);
      await this.save(user);
    }
    return json({ ok: true, blocked: await this.barredBy(user) });
  }

  /// The people you blocked, by name; the ones whose account went are dropped on the way.
  async barredBy(user) {
    const out = [];
    for (const x of user.barred || []) {
      const other = await this.byID(x.id);
      if (other) out.push({ id: other.id, name: other.name, at: x.at });
    }
    if (out.length !== (user.barred || []).length) {
      user.barred = user.barred.filter(x => out.some(o => o.id === x.id));
      await this.save(user);
    }
    return out.sort((a, b) => a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }));
  }

  /// Someone reported: a friend, or someone who was one. Kept with what there was to see at that
  /// moment (the name, what they called their place to meet) for who looks at the reports, who
  /// hears of it at once. Who is reported is not told. One from each account about each person:
  /// sent again, it replaces the one before.
  async report(user, b) {
    if (!REPORT_REASONS.includes(b?.reason)) return json({ error: 'bad report' }, 400);
    const known = typeof b.id === 'string' && b.id !== user.id && ((user.friends || []).some(f => f.id === b.id)
      || (user.barred || []).some(x => x.id === b.id) || (user.blocked || []).includes(b.id));
    const other = known ? await this.byID(b.id) : null;
    if (!other) return json({ error: 'not found' }, 404);
    // Not without end from one account. The times are kept with the account and not in memory,
    // where they would be forgotten each time the object is put to sleep.
    const now = Date.now();
    const lately = (user.reported || []).filter(t => now - t < 24 * 3600 * 1000);
    if (lately.length >= REPORTS_PER_DAY) return json({ error: 'too many reports' }, 429);
    const meeting = await this.state.storage.get('meet:' + other.id);
    const entry = {
      at: now,
      from: { id: user.id, name: user.name },
      about: { id: other.id, name: other.name },
      reason: b.reason,
      note: typeof b.note === 'string' ? b.note.trim().slice(0, MAX_NOTE) : '',
      label: meeting?.label || '',
    };
    const waiting = await this.waiting();
    const gone = waiting.filter(([, r]) => r.from?.id === user.id && r.about.id === other.id).map(([key]) => key);
    const again = gone.length > 0;
    const left = waiting.filter(([key]) => !gone.includes(key));
    // No room left: what goes is the oldest report of whoever has the most waiting, so that an
    // account sending many does not push out what the others sent.
    while (left.length >= MAX_REPORTS) {
      const counts = new Map();
      for (const [, r] of left) counts.set(r.from?.id, (counts.get(r.from?.id) || 0) + 1);
      const most = [...counts].sort((x, y) => y[1] - x[1])[0][0];
      gone.push(left.splice(left.findIndex(([, r]) => r.from?.id === most), 1)[0][0]);
    }
    for (let i = 0; i < gone.length; i += MAX_DELETE) await this.state.storage.delete(gone.slice(i, i + MAX_DELETE));
    user.reported = [...lately, now];
    await this.state.storage.put({
      [`report:${String(entry.at).padStart(15, '0')}-${randomCode(6)}`]: entry,
      ['user:' + user.name.toLowerCase()]: user,
    });
    // Who looks at the reports hears of a new one, not of one sent again.
    if (!again) {
      await this.push(await this.moderators(), { 'title-loc-key': 'Nuova segnalazione', 'loc-key': 'Apri Ski Apex per esaminarla.' }, { kind: 'report' });
    }
    return json({ ok: true }, 201);
  }

  /// The reports waiting, the oldest first. One about an account that deleted itself is kept
  /// for a month from then, and no longer.
  async waiting() {
    const all = [...(await this.state.storage.list({ prefix: 'report:' }))];
    const now = Date.now();
    const old = all.filter(([, r]) => r.gone && now - r.gone >= GONE_REPORT_TIME).map(([key]) => key);
    for (let i = 0; i < old.length; i += MAX_DELETE) await this.state.storage.delete(old.slice(i, i + MAX_DELETE));
    return old.length ? all.filter(([key]) => !old.includes(key)) : all;
  }

  /// Sets `alarm` for the first thing the object has to wake up for: the notification of an
  /// announcement still going out, a moment from now, or the first of the reports about accounts
  /// that deleted themselves that is due to go (they go then, whether or not anyone opens the
  /// reports).
  async remind() {
    const due = (await this.waiting()).filter(([, r]) => r.gone).map(([, r]) => r.gone + GONE_REPORT_TIME + 60 * 1000);
    if (((await this.state.storage.get('spread')) || []).length) due.push(Date.now() + SPREAD_PAUSE);
    if (due.length) await this.state.storage.setAlarm(Math.min(...due));
  }

  async alarm() {
    await this.spread();
    await this.remind();
  }

  /// Whether an account looks at the reports: its name is in the setting MODERATORS of the worker.
  moderates(user) {
    return (list(this.env.MODERATORS) || []).some(name => name.toLowerCase() === user.name.toLowerCase());
  }

  async moderators() {
    const out = [];
    for (const name of list(this.env.MODERATORS) || []) {
      const user = await this.state.storage.get('user:' + name.toLowerCase());
      if (user) out.push(user);
    }
    return out;
  }

  /// The reports waiting, the newest first: for who looks at them only. To anyone else there is
  /// no such thing. One about who is reading says neither who sent it nor what they wrote.
  async reports(user) {
    if (!this.moderates(user)) return json({ error: 'not found' }, 404);
    const out = [];
    for (const [key, r] of await this.waiting()) {
      const about = await this.byID(r.about.id);
      const own = r.about.id === user.id;
      out.push({
        key: key.slice('report:'.length),
        at: r.at,
        reason: r.reason,
        note: own ? '' : r.note,
        label: r.label,
        from: own ? null : r.from?.name || null,
        about: { id: r.about.id, name: r.about.name, photo: about?.photo || 0, gone: !about },
        ...(own ? { own: true } : {}),
      });
    }
    return json({ reports: out.reverse() });
  }

  /// The picture of someone reported, as it is now: for who looks at the reports.
  async reportedPhoto(user, id) {
    if (!this.moderates(user)) return json({ error: 'not found' }, 404);
    const reported = (await this.waiting()).some(([, r]) => r.about.id === id);
    const bytes = reported ? await this.state.storage.get('photo:' + id) : null;
    if (!bytes) return json({ error: 'not found' }, 404);
    return new Response(bytes, { headers: { 'Content-Type': 'image/jpeg', 'Cache-Control': 'private, no-store' } });
  }

  /// A report looked at. `dismiss`: there was nothing to it. `content`: the picture and the place
  /// to meet of who was reported are taken away. `account`: the account is, with everything it
  /// had, and its name (and identifier from Apple or Google) is kept so that it does not come
  /// back. That holds for an account that deleted itself after it was reported too: the name
  /// and the identifier are the ones the report kept, and the account the same person made at
  /// Apple or Google since then, if any, goes with them. The answer has the reports still waiting.
  async settle(user, key, b) {
    if (!this.moderates(user)) return json({ error: 'not found' }, 404);
    if (!REPORT_KEY.test(key) || !REPORT_ACTIONS.includes(b?.action)) return json({ error: 'bad report' }, 400);
    const report = await this.state.storage.get('report:' + key);
    if (!report) return json({ error: 'not found' }, 404);
    const about = await this.byID(report.about.id);
    if (about && b.action === 'content') {
      about.photo = 0;
      await this.state.storage.delete(['photo:' + about.id, 'meet:' + about.id]);
      await this.save(about);
    }
    if (b.action === 'account') {
      const again = !about && report.about.ext ? await this.byID(await this.state.storage.get(report.about.ext)) : null;
      const name = about ? about.name : report.about.name;
      const ext = about ? about.ext : report.about.ext;
      // Not from here: who looks at the reports is taken out of the setting first.
      if (this.moderates({ name }) || (again && this.moderates(again))) return json({ error: 'not allowed' }, 409);
      const now = Date.now();
      await this.state.storage.put({ ['banned:name:' + name.toLowerCase()]: now, ...(ext ? { ['banned:' + ext]: now } : {}) });
      // The other reports about it go with the account.
      for (const account of [about, again]) {
        if (account) await this.erase(account, true);
      }
      if (!about) {
        const rest = (await this.waiting()).filter(([, r]) => r.about.id === report.about.id).map(([k]) => k);
        for (let i = 0; i < rest.length; i += MAX_DELETE) await this.state.storage.delete(rest.slice(i, i + MAX_DELETE));
      }
    }
    await this.state.storage.delete('report:' + key);
    return this.reports(user);
  }

  // Announcements

  /// The announcements there are, the newest first. To everyone: when each was made, its title
  /// and its words, in English too when they were written so. To who looks after Ski Apex also
  /// whether a notification went with it, to how many iPhones so far, and whether it is still
  /// going out.
  async announcements(full = false) {
    const out = [];
    for (const [key, a] of await this.state.storage.list({ prefix: 'ann:' })) {
      out.push({
        id: key.slice('ann:'.length),
        at: a.at,
        title: a.title,
        text: a.text,
        ...(a.titleEn ? { titleEn: a.titleEn, textEn: a.textEn } : {}),
        ...(full ? { notified: !!a.notify, sent: a.sent || 0, ...(a.notify && !a.done ? { pending: true } : {}) } : {}),
      });
    }
    return out.reverse();
  }

  /// Something told to everyone, by who looks after Ski Apex: to anyone else there is no such
  /// thing. A title and a few lines; in English too, or not at all. It is there at once for the
  /// apps that ask. Its notification, unless it was asked to go without one, leaves a moment
  /// later (see `spread`). The answer has the announcements as they are now.
  async announce(user, b) {
    if (!this.moderates(user)) return json({ error: 'not found' }, 404);
    const words = x => (typeof x === 'string' ? x.trim() : '');
    const title = words(b?.title), text = words(b?.text), titleEn = words(b?.titleEn), textEn = words(b?.textEn);
    const fits = title && text && title.length <= MAX_TITLE && text.length <= MAX_ANNOUNCEMENT
      && !titleEn === !textEn && titleEn.length <= MAX_TITLE && textEn.length <= MAX_ANNOUNCEMENT;
    if (!fits) return json({ error: 'bad announcement' }, 400);
    const storage = this.state.storage;
    const now = Date.now();
    const all = [...(await storage.list({ prefix: 'ann:' }))];
    // The same words again a moment later: the button was pressed twice. One announcement.
    if (all.some(([, a]) => now - a.at < ANNOUNCEMENT_TWICE && a.title === title && a.text === text)) {
      return json({ ok: true, announcements: await this.announcements(true) });
    }
    // Not without end, whoever is writing. The times are kept apart from the announcements, so
    // that one taken back still counts.
    const lately = ((await storage.get('announced')) || []).filter(t => now - t < 24 * 3600 * 1000);
    if (lately.length >= ANNOUNCEMENTS_PER_DAY) return json({ error: 'too many announcements' }, 429);
    const notify = b.notify !== false && this.pushes;
    const key = `ann:${String(now).padStart(15, '0')}-${randomCode(6)}`;
    // The oldest go when there are too many, and what was left of their notifications with them.
    const old = all.slice(0, Math.max(0, all.length + 1 - MAX_ANNOUNCEMENTS)).map(([k]) => k);
    const queue = ((await storage.get('spread')) || []).filter(turn => !old.includes(turn.key));
    await storage.put({
      [key]: { at: now, title, text, titleEn, textEn, notify, sent: 0, done: !notify },
      announced: [...lately, now],
      spread: notify ? [...queue, { key, after: '' }] : queue,
    });
    if (old.length) await storage.delete(old);
    await this.remind();
    return json({ ok: true, announcements: await this.announcements(true) }, 201);
  }

  /// An announcement taken back: the apps that have not shown it yet never will, and its
  /// notification stops where it got to. On the iPhones it reached already, it stays.
  async withdraw(user, id) {
    if (!this.moderates(user)) return json({ error: 'not found' }, 404);
    const storage = this.state.storage;
    const key = 'ann:' + id;
    if (!ANNOUNCEMENT_KEY.test(id) || !(await storage.get(key))) return json({ error: 'not found' }, 404);
    await storage.put('spread', ((await storage.get('spread')) || []).filter(turn => turn.key !== key));
    await storage.delete(key);
    return json({ ok: true, announcements: await this.announcements(true) });
  }

  /// Whether the notifications of the announcements are wanted on the iPhones of this account.
  /// They are, until it says no. The announcements themselves are shown in the app all the same.
  async heed(user, b) {
    if (typeof b?.notify !== 'boolean') return json({ error: 'bad choice' }, 400);
    if (b.notify) delete user.announcements;
    else user.announcements = false;
    await this.save(user);
    return json(this.view(user));
  }

  /// The notification of an announcement goes out: to the iPhones of every account that did not
  /// say no, a few at each waking of the object (`SPREAD_AT_ONCE`), in the order of their
  /// tokens. Where it got to is written down before those few are sent: if the object stops in
  /// the middle, they miss the notification (the app shows them the announcement all the same)
  /// and nobody gets it twice. One announcement at a time, in the order they were made.
  async spread() {
    const storage = this.state.storage;
    const queue = (await storage.get('spread')) || [];
    const turn = queue[0];
    if (!turn) return;
    const entry = await storage.get(turn.key);
    const devices = entry && this.pushes
      ? [...(await storage.list({ prefix: 'device:', limit: SPREAD_AT_ONCE, ...(turn.after ? { startAfter: turn.after } : {}) }))]
      : [];
    // The last ones, or nobody at all (the announcement was taken back, or the key of Apple was).
    const last = devices.length < SPREAD_AT_ONCE;
    if (!last) await storage.put('spread', [{ ...turn, after: devices[devices.length - 1][0] }, ...queue.slice(1)]);
    else await storage.put('spread', queue.slice(1));
    if (!entry) return;
    const id = turn.key.slice('ann:'.length);
    let sent = 0;
    for (const [key, owner] of devices) {
      const token = key.slice('device:'.length);
      const person = await this.byID(owner);
      if (!person || person.announcements === false || !person.devices?.includes(token)) continue;
      // Taken back while the ones before were leaving: nothing more goes out.
      if (!(await storage.get(turn.key))) return;
      // No `kind`, which the app of before reads as "about the friends": touched, it just opens.
      sent += (await this.push([{ id: owner, devices: [token] }], announcementAlert(entry, person.lang === 'en'), { announcement: id }, ANNOUNCEMENT_KEPT)).size;
    }
    // The announcement as it is now: Apple took its time, and it may have been taken back.
    const now = await storage.get(turn.key);
    if (now) await storage.put(turn.key, { ...now, sent: (now.sent || 0) + sent, ...(last ? { done: true } : {}) });
  }

  // Seasons and leaderboards

  /// The days of a season as the phone has them now: they replace what was there, so sending them
  /// again changes nothing and a day deleted on the phone goes from the totals too. Only the
  /// totals are kept.
  async share(user, year, b) {
    if (!(year >= 2000 && year <= 2100)) return json({ error: 'bad season' }, 400);
    if (!Array.isArray(b?.days) || b.days.length > MAX_DAYS) return json({ error: 'bad days' }, 400);
    const dates = new Set();
    const totals = { days: 0, vertical: 0, runs: 0, distance: 0, time: 0, maxSpeed: 0, updated: Date.now() };
    for (const d of b.days) {
      if (typeof d?.date !== 'string' || !DATE.test(d.date)) return json({ error: 'bad day' }, 400);
      dates.add(d.date);
      totals.vertical += number(d.vertical, 0, 60000);
      totals.runs += Math.round(number(d.runs, 0, 300));
      totals.distance += number(d.distance, 0, 500000);
      totals.time += number(d.time, 0, 24 * 3600);
      totals.maxSpeed = Math.max(totals.maxSpeed, number(d.maxSpeed, 0, 70));
    }
    totals.days = dates.size;
    user.seasons = [...new Set([...(user.seasons || []), year])];
    await this.state.storage.put({ [`season:${user.id}:${year}`]: totals, ['user:' + user.name.toLowerCase()]: user });
    return json({ season: year, ...totals });
  }

  /// A season of you and your friends, one row each: the phone sorts it by what it shows.
  async board(user, year) {
    if (!(year >= 2000 && year <= 2100)) return json({ error: 'bad season' }, 400);
    const rows = [];
    const people = [user];
    for (const f of user.friends || []) {
      const other = await this.byID(f.id);
      if (other) people.push(other);
    }
    for (const person of people) {
      const t = (await this.state.storage.get(`season:${person.id}:${year}`)) || {};
      rows.push({
        id: person.id,
        name: person.name,
        photo: person.photo || 0,
        me: person.id === user.id,
        days: t.days || 0,
        vertical: t.vertical || 0,
        runs: t.runs || 0,
        distance: t.distance || 0,
        time: t.time || 0,
        maxSpeed: t.maxSpeed || 0,
      });
    }
    return json({ season: year, rows });
  }

  // Medals

  /// The medals of an account as the phone has them now: they replace what was there. For each,
  /// what it is for, the season, and bronze, silver or gold. Friends see them on its profile.
  async shareMedals(user, b) {
    if (!Array.isArray(b?.medals) || b.medals.length > MAX_MEDALS) return json({ error: 'bad medals' }, 400);
    const kept = new Map();
    for (const m of b.medals) {
      if (!MEDALS.includes(m?.k)) return json({ error: 'bad medal' }, 400);
      if (!Number.isInteger(m.s) || m.s < 2000 || m.s > 2100) return json({ error: 'bad season' }, 400);
      if (![1, 2, 3].includes(m.l)) return json({ error: 'bad medal' }, 400);
      kept.set(m.k + ':' + m.s, { k: m.k, s: m.s, l: m.l });
    }
    const medals = [...kept.values()];
    await this.state.storage.put('medals:' + user.id, medals);
    return json({ ok: true, medals: medals.length });
  }

  // The challenge on the pistes

  /// The pistes of an account as the phone has them now: they replace what was there. For each,
  /// its name, where it is to the kilometer, the best time down the whole of it, the top speed
  /// and how many times it was skied.
  async sharePistes(user, b) {
    if (!Array.isArray(b?.pistes) || b.pistes.length > MAX_PISTES) return json({ error: 'bad pistes' }, 400);
    const kept = [];
    for (const p of b.pistes) {
      if (typeof p?.name !== 'string' || !p.name.trim()) return json({ error: 'bad piste' }, 400);
      if (typeof p.lat !== 'number' || typeof p.lon !== 'number' || !(Math.abs(p.lat) <= 90) || !(Math.abs(p.lon) <= 180)) {
        return json({ error: 'bad position' }, 400);
      }
      if (typeof p.date !== 'string' || !DATE.test(p.date)) return json({ error: 'bad day' }, 400);
      // A name too long to be asked about is left out: it is no reason to refuse the others,
      // which would never get here again.
      if (p.name.length > 120) continue;
      kept.push({
        n: p.name.trim(),
        la: Math.round(p.lat * 100) / 100,
        lo: Math.round(p.lon * 100) / 100,
        b: number(p.best, 5, 7200),
        v: number(p.speed, 0, 70),
        r: Math.round(number(p.runs, 1, 5000)),
        d: p.date,
      });
    }
    await this.state.storage.put('pistes:' + user.id, kept);
    return json({ ok: true, pistes: kept.length });
  }

  /// One piste among you and your friends: who skied it, the best time of each, the fastest first.
  async pisteBoard(user, name, lat, lon) {
    if (typeof name !== 'string' || !name.trim() || name.length > 120) return json({ error: 'bad piste' }, 400);
    if (!(Math.abs(lat) <= 90) || !(Math.abs(lon) <= 180)) return json({ error: 'bad position' }, 400);
    const people = [user];
    for (const f of user.friends || []) {
      const other = await this.byID(f.id);
      if (other) people.push(other);
    }
    const rows = [];
    for (const person of people) {
      const theirs = ((await this.state.storage.get('pistes:' + person.id)) || [])
        .filter(p => p.n === name.trim() && meters(lat, lon, p.la, p.lo) <= PISTE_RADIUS)
        .sort((a, b) => a.b - b.b)[0];
      if (theirs) rows.push({ ...this.card(person), me: person.id === user.id, best: theirs.b, speed: theirs.v, runs: theirs.r, date: theirs.d });
    }
    return json({ rows: rows.sort((a, b) => a.best - b.best) });
  }

  // Meeting points

  /// A place to meet, for your friends: where, what it is called and, if you say so, at what time.
  /// One for each account: a new one replaces the one before.
  async meet(user, b) {
    if (typeof b?.lat !== 'number' || typeof b?.lon !== 'number' || !(Math.abs(b.lat) <= 90) || !(Math.abs(b.lon) <= 180)) {
      return json({ error: 'bad position' }, 400);
    }
    const now = Date.now();
    const label = typeof b.label === 'string' ? b.label.trim().slice(0, 80) : '';
    // Friends read it, in a notification too.
    if (label && objectionable(label)) return json({ error: 'bad words' }, 400);
    const when = typeof b.when === 'number' && b.when > now - 3600 * 1000 && b.when < now + MAX_MEETING ? Math.round(b.when) : null;
    // Over an hour after its time; half a day after it was set when it has none.
    const until = when ? when + 3600 * 1000 : now + MEETING_TTL;
    const m = { lat: b.lat, lon: b.lon, label, when, until, at: now, answers: {}, pushed: {} };
    await this.state.storage.put('meet:' + user.id, m);
    // A notification to the friends it is for, now: the ones skiing around there today.
    const asked = [];
    for (const f of user.friends || []) {
      const friend = await this.byID(f.id);
      if (friend?.devices?.length && await this.invited(friend, m, now)) asked.push(friend);
    }
    const alert = { 'title-loc-key': '%@ propone di trovarvi', 'title-loc-args': [user.name] };
    if (label) {
      alert['loc-key'] = '%@. Apri Ski Apex per dire se ci sei.';
      alert['loc-args'] = [label];
    } else {
      alert['loc-key'] = 'Apri Ski Apex per dire se ci sei.';
    }
    const reached = await this.push(asked, alert, { kind: 'meeting' });
    if (reached.size) {
      // On the place as it is now: while Apple was asked a friend may have answered already,
      // and the place may have been changed or taken away.
      const now = await this.state.storage.get('meet:' + user.id);
      if (now && now.at === m.at) {
        now.pushed = { ...(now.pushed || {}) };
        for (const id of reached) now.pushed[id] = true;
        await this.state.storage.put('meet:' + user.id, now);
      }
    }
    return json({ ok: true, meetings: await this.meetings(user) }, 201);
  }

  /// Where you are skiing today, to the kilometer: said by the phone while a day is recorded, so
  /// that the places to meet of the friends skiing around reach you. Forgotten half a day later.
  /// The answer has the places to meet, yours and the ones you are asked to.
  async present(user, b) {
    if (typeof b?.lat !== 'number' || typeof b?.lon !== 'number' || !(Math.abs(b.lat) <= 90) || !(Math.abs(b.lon) <= 180)) {
      return json({ error: 'bad position' }, 400);
    }
    await this.state.storage.put('here:' + user.id, { la: Math.round(b.lat * 100) / 100, lo: Math.round(b.lon * 100) / 100, at: Date.now() });
    return json({ ok: true, meetings: await this.meetings(user) });
  }

  /// Whether a place to meet is for someone: they are skiing around it today, or they answered it.
  async invited(person, m, now) {
    if (m.answers?.[person.id]) return true;
    const here = await this.state.storage.get('here:' + person.id);
    if (!here) return false;
    if (now - here.at > PRESENCE_TTL) {
      await this.state.storage.delete('here:' + person.id);
      return false;
    }
    return meters(m.lat, m.lon, here.la, here.lo) <= MEETING_RADIUS;
  }

  /// Your answer to the place to meet of a friend: you are coming, or you are not. It can be
  /// changed; a new place set by the friend is a new question.
  async answer(user, owner, b) {
    if (typeof b?.coming !== 'boolean') return json({ error: 'bad answer' }, 400);
    const m = user.friends?.some(f => f.id === owner) ? await this.state.storage.get('meet:' + owner) : null;
    if (!m || m.until <= Date.now() || !(await this.invited(user, m, Date.now()))) return json({ error: 'no such meeting' }, 404);
    const said = b.coming ? 'yes' : 'no';
    const before = m.answers?.[user.id];
    const entry = { a: said, at: Date.now() };
    // The same answer again: what is known of its notification stays.
    if (before?.a === said && before.p) entry.p = true;
    // Written before Apple is asked: asking waits, and the answer of another friend that came
    // in the wait would be written over.
    m.answers = { ...(m.answers || {}), [user.id]: entry };
    await this.state.storage.put('meet:' + owner, m);
    // Whose place it is hears the answer, and a change of mind: not the same answer twice.
    if (before?.a !== said) {
      const whose = await this.byID(owner);
      if (whose) {
        const alert = { 'title-loc-key': b.coming ? '%@ ci sarà' : '%@ non viene', 'title-loc-args': [user.name] };
        if (m.label) alert.body = m.label;
        if ((await this.push([whose], alert, { kind: 'meeting' })).size) {
          // Marked on the place as it is now, and only if this is still the answer.
          const now = await this.state.storage.get('meet:' + owner);
          const mine = now && now.at === m.at ? now.answers?.[user.id] : null;
          if (mine && mine.a === said && mine.at === entry.at) {
            mine.p = true;
            await this.state.storage.put('meet:' + owner, now);
          }
        }
      }
    }
    return json({ ok: true, meetings: await this.meetings(user) });
  }

  /// Your meeting point, and the ones of your friends you are asked to (you are skiing around
  /// there today), that are not over yet: the newest first.
  async meetings(user) {
    const now = Date.now();
    const out = [];
    const people = [user];
    for (const f of user.friends || []) {
      const other = await this.byID(f.id);
      if (other) people.push(other);
    }
    for (const person of people) {
      const m = await this.state.storage.get('meet:' + person.id);
      if (!m) continue;
      if (m.until <= now) {
        await this.state.storage.delete('meet:' + person.id);
        continue;
      }
      const answers = m.answers || {};
      const mine = person.id === user.id;
      // A friend's place is for you only if you are skiing around it today.
      if (!mine && !(await this.invited(user, m, now))) continue;
      const view = { ...this.card(person), mine, lat: m.lat, lon: m.lon, label: m.label, when: m.when, until: m.until, at: m.at };
      if (mine) {
        // Whose place it is sees the friends it reached with what each said: coming first, then
        // not coming, then who has not answered yet.
        const order = { yes: 0, no: 1 };
        const asked = [];
        for (const friend of people.slice(1)) if (await this.invited(friend, m, now)) asked.push(friend);
        // `pushed`: a notification went out for it, so the app says nothing more of it.
        view.answers = asked
          .map(friend => ({ ...this.card(friend), answer: answers[friend.id]?.a || null, pushed: !!answers[friend.id]?.p }))
          .sort((a, b) => (order[a.answer] ?? 2) - (order[b.answer] ?? 2) || a.name.localeCompare(b.name, undefined, { sensitivity: 'base' }));
      } else {
        // The others see what they said themselves.
        view.answer = answers[user.id]?.a || null;
        view.pushed = !!m.pushed?.[user.id];
      }
      out.push(view);
    }
    return out.sort((a, b) => b.at - a.at);
  }

  // Ski areas: how the snow was, the average day, the friends who have been

  /// A day told: where (to the kilometer), when, and what the phone chose to tell of it: how the
  /// snow was, its numbers for the averages, and whether friends may see you were there. One for
  /// each day and place: told again, it replaces the one before.
  async visit(user, b) {
    if (typeof b?.date !== 'string' || !DATE.test(b.date)) return json({ error: 'bad day' }, 400);
    // A day of the calendar, and not one that is yet to come: told, a day of next year would
    // be the latest snow of the place until then.
    if (!(Date.parse(b.date) <= Date.now() + VISIT_AHEAD)) return json({ error: 'bad day' }, 400);
    if (typeof b.lat !== 'number' || typeof b.lon !== 'number' || !(Math.abs(b.lat) <= 90) || !(Math.abs(b.lon) <= 180)) {
      return json({ error: 'bad position' }, 400);
    }
    if (b.snow != null && !SNOW.includes(b.snow)) return json({ error: 'bad snow' }, 400);
    const lat = Math.round(b.lat * 100) / 100;
    const lon = Math.round(b.lon * 100) / 100;
    const key = cellKey(lat, lon);
    if (!(user.places || []).includes(key) && (user.places || []).length >= MAX_PLACES) return json({ error: 'too many places' }, 409);
    const entry = { u: user.id, d: b.date, la: lat, lo: lon, s: b.snow || null, f: b.friends === true, at: Date.now() };
    if (b.stats && typeof b.stats === 'object') {
      entry.n = {
        v: number(b.stats.vertical, 0, 60000),
        di: number(b.stats.distance, 0, 500000),
        rt: number(b.stats.runTime, 0, 24 * 3600),
        lt: number(b.stats.liftTime, 0, 24 * 3600),
        sp: number(b.stats.avgSpeed, 0, 70),
        r: Math.round(number(b.stats.runs, 0, 300)),
      };
    }
    const old = Date.now() - VISIT_DAYS * 24 * 3600 * 1000;
    let visits = ((await this.state.storage.get(key)) || []).filter(v => !(v.u === user.id && v.d === b.date) && v.at > old);
    visits.push(entry);
    // One account does not fill a square by itself, pushing out what the others told: beyond
    // so many of its days there, its oldest go.
    const mine = visits.filter(v => v.u === user.id).sort((x, y) => (x.d < y.d ? -1 : x.d > y.d ? 1 : x.at - y.at));
    if (mine.length > MAX_OWN_VISITS) {
      const over = new Set(mine.slice(0, mine.length - MAX_OWN_VISITS));
      visits = visits.filter(v => !over.has(v));
    }
    user.places = [...new Set([...(user.places || []), key])];
    await this.state.storage.put({ [key]: visits.slice(-MAX_VISITS), ['user:' + user.name.toLowerCase()]: user });
    return json({ ok: true }, 201);
  }

  /// A day taken back: deleted on the phone, or told by mistake.
  async unvisit(user, b) {
    if (typeof b?.date !== 'string' || !DATE.test(b.date)) return json({ error: 'bad day' }, 400);
    for (const key of user.places || []) {
      const visits = (await this.state.storage.get(key)) || [];
      const left = visits.filter(v => !(v.u === user.id && v.d === b.date));
      if (left.length !== visits.length) await this.state.storage.put(key, left);
    }
    return json({ ok: true });
  }

  async forgetVisits(user) {
    for (const key of user.places || []) {
      const visits = (await this.state.storage.get(key)) || [];
      const left = visits.filter(v => v.u !== user.id);
      if (left.length) await this.state.storage.put(key, left);
      else await this.state.storage.delete(key);
    }
  }

  /// What is known of a ski area: how the snow was in the last days, the average day of who
  /// skied there this winter, and which of your friends have been. No names but your friends'.
  async aboutPlace(user, lat, lon) {
    if (!(Math.abs(lat) <= 90) || !(Math.abs(lon) <= 180)) return json({ error: 'bad position' }, 400);
    const around = [];
    for (const dy of [-1, 0, 1]) {
      for (const dx of [-1, 0, 1]) {
        for (const v of (await this.state.storage.get(cellKey(lat + dy * 0.1, lon + dx * 0.1))) || []) {
          if (meters(lat, lon, v.la, v.lo) <= PLACE_RADIUS) around.push(v);
        }
      }
    }
    const now = Date.now();
    const day = 24 * 3600 * 1000;
    // How the snow was: the kinds told in the last days, the most told first, and the last one.
    const told = around.filter(v => v.s && now - Date.parse(v.d) < (SNOW_DAYS + 1) * day).sort((a, b) => (a.d < b.d ? 1 : a.d > b.d ? -1 : b.at - a.at));
    const counts = {};
    for (const v of told) counts[v.s] = (counts[v.s] || 0) + 1;
    const snow = Object.entries(counts).map(([kind, count]) => ({ kind, count })).sort((a, b) => b.count - a.count);
    // The average day, of the days told with their numbers in the last year.
    const counted = around.filter(v => v.n);
    const mean = pick => (counted.length ? counted.reduce((sum, v) => sum + pick(v.n), 0) / counted.length : 0);
    const averages = counted.length
      ? { days: counted.length, vertical: mean(n => n.v), distance: mean(n => n.di), runTime: mean(n => n.rt), liftTime: mean(n => n.lt),
          avgSpeed: mean(n => n.sp), runs: mean(n => n.r) }
      : null;
    // The friends who said they were here.
    const friends = [];
    for (const f of user.friends || []) {
      const theirs = around.filter(v => v.u === f.id && v.f);
      if (!theirs.length) continue;
      const other = await this.byID(f.id);
      if (other) friends.push({ ...this.card(other), days: theirs.length, last: theirs.map(v => v.d).sort().pop() });
    }
    return json({
      snow,
      latest: told.length ? { kind: told[0].s, date: told[0].d } : null,
      reports: told.length,
      averages,
      friends: friends.sort((a, b) => (a.last < b.last ? 1 : -1)),
      mine: around.filter(v => v.u === user.id).length,
    });
  }

  // Live positions

  /// Where you are now, for your friends: the last one only, in memory. The answer has the friends
  /// who are sharing, so that a phone in a pocket asks once for both.
  async place(user, b) {
    if (typeof b?.lat !== 'number' || typeof b?.lon !== 'number' || !(Math.abs(b.lat) <= 90) || !(Math.abs(b.lon) <= 180)) {
      return json({ error: 'bad position' }, 400);
    }
    this.positions.set(user.id, {
      lat: b.lat,
      lon: b.lon,
      alt: number(b.alt, -500, 9000),
      speed: number(b.speed, 0, 70),
      phase: PHASES.includes(b.phase) ? b.phase : 'idle',
      at: Date.now(),
    });
    return json({ ok: true, friends: await this.around(user), meetings: await this.meetings(user) });
  }

  /// Your friends who are sharing right now; the ones not heard from for ten minutes are forgotten.
  async around(user) {
    const now = Date.now();
    for (const [id, p] of this.positions) if (now - p.at > POSITION_TTL) this.positions.delete(id);
    const out = [];
    for (const f of user.friends || []) {
      const p = this.positions.get(f.id);
      if (!p) continue;
      const other = await this.byID(f.id);
      if (other) out.push({ ...this.card(other), ...p });
    }
    return out;
  }

  // Too many tries

  allowed(key) {
    const now = Date.now();
    const recent = (this.failures.get(key) || []).filter(t => now - t < FAILURE_WINDOW);
    // With nothing recent nothing is kept: who only asked is not remembered.
    if (recent.length) this.failures.set(key, recent); else this.failures.delete(key);
    return recent.length < LOGIN_FAILURES;
  }

  fail(key) {
    this.tidy(this.failures, FAILURE_WINDOW);
    this.failures.set(key, [...(this.failures.get(key) || []), Date.now()]);
  }

  count(map, key, max, window) {
    const now = Date.now();
    const recent = (map.get(key) || []).filter(t => now - t < window);
    if (recent.length >= max) return false;
    this.tidy(map, window);
    recent.push(now);
    map.set(key, recent);
    return true;
  }

  /// A list of tries grown long loses the names and addresses with nothing recent: they are
  /// kept in memory only, and would stay there for as long as the object lives.
  tidy(map, window) {
    if (map.size < MAX_COUNTED) return;
    const now = Date.now();
    for (const [key, times] of map) if (!times.some(t => now - t < window)) map.delete(key);
  }
}

// The page of an invitation link

const PAGE_TEXT = {
  it: {
    title: name => `${name} ti invita su Ski Apex`,
    body: 'Apri l\'invito nell\'app per diventare amici e confrontare le vostre stagioni sugli sci: giorni sulla neve, dislivello, chilometri.',
    open: 'Apri in Ski Apex',
    app: 'Non hai ancora l\'app? Ski Apex è su TestFlight e su GitHub.',
    store: 'Non hai ancora l\'app?',
    get: 'Scarica Ski Apex dall\'App Store',
    goneTitle: 'Invito non più valido',
    gone: 'Chi te l\'ha mandato ha cambiato link, oppure il link è arrivato incompleto. Chiedigliene uno nuovo.',
  },
  en: {
    title: name => `${name} invites you to Ski Apex`,
    body: 'Open the invitation in the app to become friends and compare your seasons on skis: days on the snow, vertical, distance.',
    open: 'Open in Ski Apex',
    app: 'No app yet? Ski Apex is on TestFlight and on GitHub.',
    store: 'No app yet?',
    get: 'Get Ski Apex on the App Store',
    goneTitle: 'Invitation no longer valid',
    gone: 'Whoever sent it changed their link, or the link came through incomplete. Ask them for a new one.',
  },
};

async function invitePage(code, request, env) {
  const lang = /^it\b/i.test(request.headers.get('Accept-Language') || '') ? 'it' : 'en';
  const t = PAGE_TEXT[lang];
  const res = INVITE.test(code) ? await accounts(env).fetch(new Request(`https://accounts/v1/invites/${code}`)) : null;
  if (!res?.ok) {
    return html(page(lang, t.goneTitle, `<h1>${esc(t.goneTitle)}</h1><p>${esc(t.gone)}</p>`), 404);
  }
  const { name } = await res.json();
  const title = t.title(name);
  // Where the app is found: on the App Store once the setting STORE_URL of the worker says so,
  // and until then where it has been so far.
  const store = typeof env.STORE_URL === 'string' && /^https:\/\/apps\.apple\.com\/[\w./?=&-]+$/.test(env.STORE_URL.trim()) ? env.STORE_URL.trim() : null;
  const where = store
    ? `${esc(t.store)} <a href="${esc(store)}">${esc(t.get)}</a>`
    : `${esc(t.app)} <a href="https://github.com/TheBlackSide243/skiapex-ios">github.com/TheBlackSide243/skiapex-ios</a>`;
  return html(page(lang, title, `
<p class="kicker">SKI APEX</p>
<h1>${esc(title)}</h1>
<p>${esc(t.body)}</p>
<p><a class="open" href="skiapex://friend/${code}">${esc(t.open)}</a></p>
<p class="code">${code}</p>
<p class="small">${where}</p>`));
}

// Helpers

function json(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

function randomCode(length) {
  const bytes = crypto.getRandomValues(new Uint8Array(length));
  return [...bytes].map(b => CODE_CHARS[b % CODE_CHARS.length]).join('');
}

/// A number from the phone, kept between two limits; anything else is the lower one.
function number(x, lo, hi) {
  return typeof x === 'number' && Number.isFinite(x) ? Math.min(hi, Math.max(lo, x)) : lo;
}

/// What the app sent, as JSON: null for anything else, and for what is too long to be the app.
function body(request) {
  return sentJSON(request, MAX_BODY);
}

function goodPassword(p) {
  return typeof p === 'string' && p.length >= MIN_PASSWORD && p.length <= MAX_PASSWORD;
}

/// A password as a PBKDF2-SHA256 hash with a random salt (or the stored one, to check it).
async function hashPassword(password, saltHex) {
  const salt = saltHex ? Uint8Array.from(saltHex.match(/../g).map(h => parseInt(h, 16))) : crypto.getRandomValues(new Uint8Array(16));
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(password), 'PBKDF2', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt, iterations: PBKDF2_ROUNDS }, key, 256);
  return { salt: hex(salt), hash: hex(new Uint8Array(bits)) };
}

/// Two hashes compared in a time that does not depend on where they differ.
function same(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

async function sha256(s) {
  return hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s))));
}

function hex(bytes) {
  return [...bytes].map(b => b.toString(16).padStart(2, '0')).join('');
}

/// The square of a tenth of a degree a place is in: what is told of it is kept together.
function cellKey(lat, lon) {
  return `place:${Math.floor(lat * 10)}:${Math.floor(lon * 10)}`;
}

/// Meters between two places.
function meters(lat1, lon1, lat2, lon2) {
  const rad = Math.PI / 180;
  const h = Math.sin((lat2 - lat1) * rad / 2) ** 2 + Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin((lon2 - lon1) * rad / 2) ** 2;
  return 2 * 6371000 * Math.asin(Math.min(1, Math.sqrt(h)));
}

function unbase64url(s) {
  const text = atob(String(s).replace(/-/g, '+').replace(/_/g, '/'));
  return Uint8Array.from(text, c => c.charCodeAt(0));
}

/// A list written with commas in a setting of the worker, or null when there is none.
function list(value) {
  if (typeof value !== 'string') return null;
  const items = value.split(',').map(s => s.trim()).filter(Boolean);
  return items.length ? items : null;
}

function base64url(bytes) {
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

/// What Apple shows for an announcement: its title, and the beginning of its words (the rest is
/// in the app). As they were written, not as keys the app would have to know: in English for
/// an app in English when they were written in English too, in Italian for everyone else.
function announcementAlert(a, english) {
  const inEnglish = english && a.titleEn;
  return { title: inEnglish ? a.titleEn : a.title, body: clip(inEnglish ? a.textEn : a.text, NOTIFIED_WORDS) };
}

/// The first signs of some words, with "…" where they were cut: whole signs, never half of one
/// that JavaScript counts as two.
function clip(words, most) {
  const signs = Array.from(words);
  return signs.length <= most ? words : signs.slice(0, most).join('').trimEnd() + '…';
}

// MARK: The pistes of OpenStreetMap, with a copy kept

const OSM_NUMBER = '-?\\d{1,3}(?:\\.\\d{1,6})?';
const OSM_BOX = `${OSM_NUMBER},${OSM_NUMBER},${OSM_NUMBER},${OSM_NUMBER}`;
const OSM_AROUND = `around:\\d{1,6},${OSM_NUMBER},${OSM_NUMBER}`;
const OSM_TAG = '\\["(?:piste:type|aerialway|site|landuse|tourism|amenity|name)"(?:="[a-z_]{1,30}"|~"\\^\\([a-z_|]{1,80}\\)\\$")?\\]';
const OSM_LINE = `(?:way|node|relation|nwr)(?:${OSM_TAG}){1,3}\\((?:${OSM_BOX}|${OSM_AROUND})\\);`;
const OSM_PART = `\\((?:${OSM_LINE}){1,4}\\);out(?:tags)?(?:geom|center)(?:\\d{1,4})?;`;
const OSM_QUESTION = new RegExp(`^\\[out:json\\]\\[timeout:\\d{1,2}\\];(?:${OSM_PART}){1,3}$`);
const OSM_PLACE = new RegExp(`\\((?:(${OSM_NUMBER}),(${OSM_NUMBER}),(${OSM_NUMBER}),(${OSM_NUMBER})|around:(\\d{1,6}),(${OSM_NUMBER}),(${OSM_NUMBER}))\\)`, 'g');

/// A question of the app about the pistes of a place, without its spaces; null for anything
/// else. This is not an Overpass server for whoever passes by: only pistes, lifts, ski areas,
/// huts and places to eat, and only around one place.
export function mapQuestion(query) {
  if (typeof query !== 'string' || query.length > 2000) return null;
  const asked = query.replace(/\s+/g, '');
  if (!OSM_QUESTION.test(asked)) return null;
  for (const place of asked.matchAll(OSM_PLACE)) {
    if (place[5] !== undefined) {
      const lat = Number(place[6]), lon = Number(place[7]);
      if (Number(place[5]) > OSM_MAX_AROUND || Math.abs(lat) > 90 || Math.abs(lon) > 180) return null;
    } else {
      const [south, west, north, east] = place.slice(1, 5).map(Number);
      if (!(south < north && west < east) || Math.abs(south) > 90 || Math.abs(north) > 90 || Math.abs(west) > 180 || Math.abs(east) > 180) return null;
      if (north - south > OSM_MAX_LAT || east - west > OSM_MAX_LON) return null;
    }
  }
  return asked;
}

/// A question as the public servers are to read it: written again from what was checked, in
/// the words of the app. What was sent is not passed on as it came: its spaces are not looked
/// at when it is checked, and put inside a name they made it ask for something else, whose
/// answer was then kept as the answer to the real question.
export function mapWords(asked) {
  return asked
    .replace(/^(\[out:json\]\[timeout:\d{1,2}\];)/, '$1\n')
    .replace(/\);out(tags)?(geom|center)(\d{1,4})?;/g, (_, tags, shape, most) => `);\nout${tags ? ' tags' : ''} ${shape}${most ? ' ' + most : ''};\n`)
    .trimEnd();
}

/// What an answer of Overpass is: null when it is not data (the error page of a broken server,
/// a question that ran out of time, half an answer), else whether it has anything in it. A long
/// one is judged by its two ends, not to read megabytes twice.
export function mapAnswer(bytes) {
  if (!bytes || bytes.length < 20) return null;
  const text = new TextDecoder();
  if (bytes.length <= 256 * 1024) {
    try {
      const root = JSON.parse(text.decode(bytes));
      if (!root || !Array.isArray(root.elements)) return null;
      if (typeof root.remark === 'string' && /error/i.test(root.remark)) return null;
      return { empty: root.elements.length === 0 };
    } catch {
      return null;
    }
  }
  const head = text.decode(bytes.subarray(0, 2000));
  const tail = text.decode(bytes.subarray(bytes.length - 2000));
  if (!head.trimStart().startsWith('{') || !/"elements"\s*:\s*\[/.test(head) || !tail.trimEnd().endsWith('}')) return null;
  const failed = /"remark"\s*:\s*"[^"]*error/i;
  if (failed.test(head) || failed.test(tail)) return null;
  return { empty: false };
}

/// The first good answer among the servers: asked in turn, but when one fails or is slow the
/// next is asked as well, and whichever answers first with data is taken.
function firstAnswer(servers, patience, ask) {
  return new Promise(resolve => {
    const stops = [];
    let next = 0, asking = 0, done = false, timer;
    const finish = found => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      for (const stop of stops) stop.abort();
      resolve(found);
    };
    const askNext = () => {
      if (done || next >= servers.length) return;
      const server = servers[next++];
      const stop = new AbortController();
      stops.push(stop);
      asking++;
      clearTimeout(timer);
      if (next < servers.length) timer = setTimeout(askNext, patience);
      ask(server, stop).catch(() => null).then(found => {
        asking--;
        if (found) finish(found);
        else if (next < servers.length) askNext();
        else if (asking === 0) finish(null);
      });
    };
    if (servers.length) askNext();
    else finish(null);
  });
}

/// The pistes as OpenStreetMap has them, with a copy kept: the app asks here first. A question
/// already answered is given from the copy; a new one is asked to the public servers and what
/// they say is kept. Kept are the question, as its hash, and the answer: not who asked, not when
/// they were there. The public servers see this server, not the phone. One that none of them
/// answered waits, written out, to be asked again by the server itself: an hour at most.
export class Maps {
  constructor(state, env) {
    this.state = state;
    this.env = env || {};
    this.servers = OSM_SERVERS;
    this.patience = OSM_PATIENCE;
    this.timeout = OSM_TIMEOUT;
    this.now = () => Date.now();
    // The questions on their way to the public servers, each once; who asked how many, in
    // memory only; how many copies were made since the object woke up.
    this.asking = new Map();
    this.asks = new Map();
    this.made = 0;
    this.snow = new Snow(state, this.env);
    this.strava = new Strava(this.env);
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (url.pathname.startsWith('/snow/')) return this.snow.fetch(request);
    if (url.pathname.startsWith('/strava/')) return this.strava.fetch(request);
    if (url.pathname !== '/osm/interpreter' || request.method !== 'POST') return json({ error: 'not found' }, 404);
    const form = await sentBytes(request, 8000).catch(() => new Uint8Array(0));
    if (!form) return json({ error: 'too long' }, 413);
    const asked = mapQuestion(new URLSearchParams(new TextDecoder().decode(form)).get('data'));
    if (!asked) return json({ error: 'not a map question' }, 400);
    // What the public servers are asked: the question as it was checked (see `mapWords`).
    const query = mapWords(asked);
    const key = await sha256(asked);
    const ip = request.headers.get('CF-Connecting-IP') || '';
    const now = this.now();
    const copy = await this.read(key);
    if (copy) {
      if (now - copy.about.used > 24 * 3600 * 1000) await this.state.storage.put('osmi:' + key, { ...copy.about, used: now });
      if (now - copy.about.at < (copy.about.empty ? OSM_EMPTY : OSM_FRESH)) return mapData(copy.bytes, 'kept', copy.about.at);
      if (!copy.about.empty) {
        // Old, but better than waiting: it is given now, and a new one asked for meanwhile.
        if (this.mayAsk(key, ip)) this.ask(key, query).catch(() => null);
        return mapData(copy.bytes, 'old', copy.about.at);
      }
    }
    if (!this.mayAsk(key, ip)) return json({ error: 'too many questions' }, 429);
    const bytes = await this.ask(key, query);
    return bytes ? mapData(bytes, 'new', now) : json({ error: 'no answer' }, 502);
  }

  /// Whether this address may send one more question to the public servers; one already on
  /// its way costs nothing.
  mayAsk(key, ip) {
    if (this.asking.has(key)) return true;
    const now = this.now();
    if (this.asks.size > 5000) this.asks.clear();
    const recent = (this.asks.get(ip) || []).filter(t => now - t < 3600 * 1000);
    if (recent.length >= OSM_ASKS_PER_HOUR) return false;
    this.asks.set(ip, [...recent, now]);
    return true;
  }

  /// Asks the public servers and keeps what they say. It goes on when who asked has left. A
  /// question none of them answered is put by, to be asked again (see `alarm`).
  ask(key, query) {
    let going = this.asking.get(key);
    if (!going) {
      const said = [];
      going = firstAnswer(this.servers, this.patience, (server, stop) => this.answer(server, query, stop, said))
        .then(async found => {
          try {
            if (found) {
              await this.keep(key, found.bytes, found.empty);
              await this.state.storage.delete('osmw:' + key);
            } else {
              // For the log of the worker: what each server said. Not the question, not who asked.
              console.log('No public server answered: ' + said.join(', '));
              await this.wait(key, query);
            }
          } catch (e) {
            console.error(e);
          }
          return found ? found.bytes : null;
        })
        .finally(() => this.asking.delete(key));
      this.asking.set(key, going);
      if (this.state.waitUntil) this.state.waitUntil(going);
    }
    return going;
  }

  /// What one public server says, when it is data; when it is not, `said` takes note of what
  /// it was.
  async answer(server, query, stop, said = []) {
    const late = setTimeout(() => stop.abort(), this.timeout);
    const host = new URL(server).host;
    try {
      const res = await fetch(server, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=utf-8', 'User-Agent': 'SkiApex server' },
        body: 'data=' + encodeURIComponent(query),
        signal: stop.signal,
      });
      if (res.status !== 200) {
        said.push(`${host} ${res.status}`);
        return null;
      }
      const bytes = new Uint8Array(await res.arrayBuffer());
      const what = mapAnswer(bytes);
      if (!what) said.push(`${host} not data`);
      return what ? { bytes, empty: what.empty } : null;
    } catch (e) {
      said.push(`${host} no reply`);
      throw e;
    } finally {
      clearTimeout(late);
    }
  }

  /// Puts a question by, to be asked again: once, however many times it fails meanwhile, and
  /// only so many of them. Written is the question, not who asked.
  async wait(key, query) {
    const storage = this.state.storage;
    const waiting = await storage.list({ prefix: 'osmw:' });
    if (!waiting.has('osmw:' + key) && waiting.size < OSM_WAITING) {
      const put = { query, tries: 0, at: this.now() + OSM_AGAIN[0] };
      await storage.put('osmw:' + key, put);
      waiting.set('osmw:' + key, put);
    }
    await this.wake(waiting);
  }

  /// Has the object woken when the first of the questions put by is to be asked again. From
  /// `alarm` what was set meanwhile is replaced: a question that failed just now set it, before
  /// its next time was written.
  async wake(waiting, replace = false) {
    const storage = this.state.storage;
    if (!waiting.size) {
      if (replace) await storage.deleteAlarm();
      return;
    }
    const first = Math.max(this.now() + 1000, Math.min(...[...waiting.values()].map(w => w.at)));
    const set = replace ? null : await storage.getAlarm();
    if (set === null || set > first) await storage.setAlarm(first);
  }

  /// The waking the object asked for: the questions put by whose time has come are asked again,
  /// a few at a time. One that is answered is kept like any other. One that is not waits longer
  /// each time, and after the last pause it is forgotten until a phone asks again.
  async alarm() {
    const storage = this.state.storage;
    const now = this.now();
    const due = [...(await storage.list({ prefix: 'osmw:' }))]
      .map(([name, waiting]) => ({ key: name.slice(5), ...waiting }))
      .filter(waiting => waiting.at <= now)
      .sort((a, b) => a.at - b.at)
      .slice(0, OSM_AT_ONCE);
    await Promise.all(due.map(async ({ key, query, tries }) => {
      try {
        if (await this.ask(key, query)) return;
        if (tries + 1 >= OSM_AGAIN.length) await storage.delete('osmw:' + key);
        else await storage.put('osmw:' + key, { query, tries: tries + 1, at: this.now() + OSM_AGAIN[tries + 1] });
      } catch (e) {
        console.error(e);
      }
    }));
    await this.wake(await storage.list({ prefix: 'osmw:' }), true);
  }

  /// The copy of an answer, put back together; null when there is none, or a piece is missing.
  async read(key) {
    const about = await this.state.storage.get('osmi:' + key);
    if (!about) return null;
    const bytes = new Uint8Array(about.bytes);
    let at = 0;
    for (let i = 0; i < about.pieces; i++) {
      const piece = await this.state.storage.get(`osmd:${key}:${about.at}:${i}`);
      if (!piece || at + piece.length > bytes.length) return null;
      bytes.set(piece, at);
      at += piece.length;
    }
    return at === bytes.length ? { about, bytes } : null;
  }

  /// Keeps an answer: its pieces first, then what says they are there, then the old ones go.
  async keep(key, bytes, empty) {
    if (bytes.length > OSM_MAX_BYTES) return;
    const storage = this.state.storage;
    const before = await storage.get('osmi:' + key);
    const now = this.now();
    const at = before && before.at >= now ? before.at + 1 : now;
    const pieces = Math.max(1, Math.ceil(bytes.length / OSM_PIECE));
    for (let i = 0; i < pieces; i++) await storage.put(`osmd:${key}:${at}:${i}`, bytes.slice(i * OSM_PIECE, (i + 1) * OSM_PIECE));
    await storage.put('osmi:' + key, { at, used: now, bytes: bytes.length, pieces, empty });
    if (before) await storage.delete(Array.from({ length: before.pieces }, (_, i) => `osmd:${key}:${before.at}:${i}`));
    else if (this.made++ % 25 === 0) await this.tidy(now);
  }

  /// The copies nobody asked for in a long time go, and the least asked for beyond the most kept.
  async tidy(now) {
    const storage = this.state.storage;
    const all = [...(await storage.list({ prefix: 'osmi:' }))].map(([name, about]) => ({ key: name.slice(5), ...about }));
    all.sort((a, b) => a.used - b.used);
    const over = Math.max(0, all.length - OSM_MAX_COPIES);
    for (const [i, copy] of all.entries()) {
      if (i >= over && now - copy.used <= OSM_KEEP) continue;
      await storage.delete(['osmi:' + copy.key, ...Array.from({ length: copy.pieces }, (_, n) => `osmd:${copy.key}:${copy.at}:${n}`)]);
    }
  }
}

/// An answer of OpenStreetMap as the app expects it, with where it came from: `new` from a
/// public server just now, `kept` from the copy, `old` from a copy past its week.
function mapData(bytes, copy, at) {
  return new Response(bytes, {
    headers: {
      'Content-Type': 'application/json',
      'Cache-Control': 'no-store',
      'X-Copy': copy,
      'X-Copy-Date': new Date(at).toISOString(),
    },
  });
}
