// Sign in with Apple, beyond knowing who signed in. Apple asks an app that lets people in with
// it to take that permission back when they delete their account. It is done with a token that
// Apple gives in exchange for the code the iPhone gets at sign-in, kept here and revoked on the
// day the account goes. Both calls are signed with a key of the developer account made for
// Sign in with Apple: the settings APPLE_SIGNIN_KEY (the .p8), APPLE_SIGNIN_KEY_ID and the team
// (APPLE_TEAM_ID, or the one of the notifications, APNS_TEAM_ID). Without them nothing here
// runs, and deleting an account deletes what the server has, as before.

const APPLE = 'https://appleid.apple.com';

export function appleRevokes(env) {
  return !!(env?.APPLE_SIGNIN_KEY && env.APPLE_SIGNIN_KEY_ID && (env.APPLE_TEAM_ID || env.APNS_TEAM_ID));
}

function base64url(bytes) {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

/// What tells Apple the request comes from who makes the app: good for five minutes.
async function clientSecret(env, client) {
  const now = Math.floor(Date.now() / 1000);
  const pem = String(env.APPLE_SIGNIN_KEY).replace(/-----[^-]+-----/g, '').replace(/\s+/g, '');
  const key = await crypto.subtle.importKey('pkcs8', Uint8Array.from(atob(pem), c => c.charCodeAt(0)),
    { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const part = o => base64url(new TextEncoder().encode(JSON.stringify(o)));
  const head = part({ alg: 'ES256', kid: String(env.APPLE_SIGNIN_KEY_ID) }) + '.'
    + part({ iss: String(env.APPLE_TEAM_ID || env.APNS_TEAM_ID), iat: now, exp: now + 300, aud: APPLE, sub: client });
  const signature = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(head));
  return head + '.' + base64url(new Uint8Array(signature));
}

async function ask(env, what, client, fields) {
  const send = env.APPLE_SEND || fetch;
  return send(`${APPLE}/auth/${what}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: client, client_secret: await clientSecret(env, client), ...fields }).toString(),
    signal: AbortSignal.timeout(8000),
  });
}

/// The token to revoke one day, for the code of a sign-in; null when there is none to have (no
/// key set, no code, Apple says no or does not answer). Signing in never waits on this to work.
export async function appleGrant(env, client, code) {
  if (!appleRevokes(env) || typeof client !== 'string' || typeof code !== 'string' || !code || code.length > 2000) return null;
  try {
    const res = await ask(env, 'token', client, { code, grant_type: 'authorization_code' });
    if (!res.ok) return null;
    const token = (await res.json())?.refresh_token;
    return typeof token === 'string' && token && token.length <= 4000 ? token : null;
  } catch {
    return null;
  }
}

/// Takes back what the person allowed with Sign in with Apple: true when Apple says it is done.
export async function appleRevoke(env, client, token) {
  if (!appleRevokes(env) || typeof client !== 'string' || typeof token !== 'string' || !token) return false;
  try {
    const res = await ask(env, 'revoke', client, { token, token_type_hint: 'refresh_token' });
    return res.ok;
  } catch {
    return false;
  }
}
