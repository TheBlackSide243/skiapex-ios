// The one step of "Connect with Strava" that needs the secret of the Strava application: the
// phone gets a code from Strava and this server changes it for the tokens, which go back to the
// phone and are not kept here. The days are then sent to Strava by the phone itself.
//
// Off until the secrets STRAVA_CLIENT_ID and STRAVA_CLIENT_SECRET are set (the numbers Strava
// gives who registers an application): without them the app does not show Strava at all.

import { sentJSON } from './sent.js';

const TOKEN_URL = 'https://www.strava.com/oauth/token';
const REVOKE_URL = 'https://www.strava.com/oauth/revoke';
// What one address may ask Strava through this server within an hour.
const TRIES_PER_HOUR = 30;
const TOKEN = /^[A-Za-z0-9._-]{8,200}$/;

function reply(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' } });
}

/// Whether the secrets of the Strava application are set.
export function stravaReady(env) {
  return Boolean(env && env.STRAVA_CLIENT_ID && env.STRAVA_CLIENT_SECRET);
}

/// What the app asks before showing Strava: whether it can be used, and with which application.
export function stravaConfig(env) {
  return reply(stravaReady(env) ? { ready: true, client: String(env.STRAVA_CLIENT_ID) } : { ready: false });
}

export class Strava {
  constructor(env) {
    this.env = env || {};
    this.now = () => Date.now();
    this.fetcher = (url, options) => fetch(url, options);
    this.tries = new Map();
  }

  async fetch(request) {
    const url = new URL(request.url);
    if (request.method !== 'POST') return reply({ error: 'not found' }, 404);
    if (!stravaReady(this.env)) return reply({ error: 'not set up' }, 503);
    if (!this.mayTry(request.headers.get('CF-Connecting-IP') || '')) return reply({ error: 'too many tries' }, 429);
    // A code or a token: a few hundred letters at most.
    const sent = await sentJSON(request, 4096);
    if (!sent || typeof sent !== 'object') return reply({ error: 'bad request' }, 400);
    if (url.pathname === '/strava/token') return this.token(sent);
    if (url.pathname === '/strava/revoke') return this.revoke(sent);
    return reply({ error: 'not found' }, 404);
  }

  mayTry(ip) {
    const now = this.now();
    if (this.tries.size > 5000) this.tries.clear();
    const recent = (this.tries.get(ip) || []).filter(t => now - t < 3600 * 1000);
    if (recent.length >= TRIES_PER_HOUR) return false;
    this.tries.set(ip, [...recent, now]);
    return true;
  }

  /// The tokens for a code just given by Strava, or new ones for a refresh token.
  async token(sent) {
    const form = new URLSearchParams({ client_id: String(this.env.STRAVA_CLIENT_ID), client_secret: String(this.env.STRAVA_CLIENT_SECRET) });
    if (typeof sent.code === 'string' && TOKEN.test(sent.code)) {
      form.set('grant_type', 'authorization_code');
      form.set('code', sent.code);
    } else if (typeof sent.refresh === 'string' && TOKEN.test(sent.refresh)) {
      form.set('grant_type', 'refresh_token');
      form.set('refresh_token', sent.refresh);
    } else {
      return reply({ error: 'bad request' }, 400);
    }
    let res, said;
    try {
      res = await this.fetcher(TOKEN_URL, {
        method: 'POST',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded', Accept: 'application/json' },
        body: form.toString(),
      });
      said = await res.json().catch(() => null);
    } catch {
      return reply({ error: 'no answer' }, 502);
    }
    if (res.status !== 200 || !said || typeof said.access_token !== 'string' || typeof said.refresh_token !== 'string') {
      // A code used twice, or a connection taken away from the side of Strava: the app asks to
      // connect again. Anything else is Strava not answering.
      const refused = res.status === 400 || res.status === 401;
      return reply({ error: refused ? 'refused' : 'no answer' }, refused ? 401 : 502);
    }
    const athlete = said.athlete && typeof said.athlete === 'object' ? said.athlete : {};
    const name = [athlete.firstname, athlete.lastname].filter(part => typeof part === 'string' && part).join(' ').slice(0, 80);
    return reply({
      access: said.access_token,
      refresh: said.refresh_token,
      expires: Number(said.expires_at) || 0,
      name: name || undefined,
    });
  }

  /// The connection is taken away on the side of Strava as well, when the app disconnects.
  async revoke(sent) {
    if (typeof sent.token !== 'string' || !TOKEN.test(sent.token)) return reply({ error: 'bad request' }, 400);
    try {
      const res = await this.fetcher(REVOKE_URL, {
        method: 'POST',
        headers: {
          Authorization: 'Basic ' + btoa(`${this.env.STRAVA_CLIENT_ID}:${this.env.STRAVA_CLIENT_SECRET}`),
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        body: new URLSearchParams({ token: sent.token }).toString(),
      });
      return res.status === 200 ? reply({ ok: true }) : reply({ error: 'no answer' }, 502);
    } catch {
      return reply({ error: 'no answer' }, 502);
    }
  }
}
