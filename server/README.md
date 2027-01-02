# Ski Apex server

Accounts, friends and the leaderboards among friends, for the **Amici** tab of the app, the
pistes of OpenStreetMap with a copy kept, the avalanche bulletin and the open lifts of a ski area,
and the way to Strava. A Cloudflare Worker with two Durable Objects (SQLite-backed:
it runs on the free plan).

## What it keeps

- For each account: a name, a password hash (PBKDF2-SHA256 with a random salt), the hashes of the
  tokens of the phones signed in, the list of friends, an invitation code.
- For each season an account shares: the **totals** only — days on the snow, vertical, runs,
  distance, time, top speed.
- The people an account blocked, and the reports waiting to be looked at: who sent each, who it
  is about, why, and a note. Of an account taken away for what it did, its name (or the
  identifier Apple or Google gave) so that it does not come back. A report about an account
  that deleted itself waits to be looked at, with the name it had and that identifier, for
  thirty days at most.
- The announcements made to everyone, the last thirty. With an account, for their notifications:
  whether it said it wants none, and whether its app is in English.

It never receives the tracks or the places of the days. A position shared live (off unless turned on in
the app, sent only while a day is recorded) is held **in memory only**: the last one, never written to
storage, forgotten ten minutes after its last update or as soon as the app takes it back. Deleting the
account from the app deletes all of it.

## The pistes, with a copy kept

The app asks OpenStreetMap for the pistes, the lifts, the ski areas and the huts of a place through
the public Overpass servers, which are often full or broken. So it asks here first, at
`POST /osm/interpreter` (the question as Overpass takes it, `data=<query>`; no account):

- a question already answered is given from the copy, at once;
- a new one is asked to the public servers (in turn; when one fails or takes more than four seconds
  the next is asked as well) and what they say is kept. The asking goes on when the phone has left,
  so the next time the answer is here;
- when none of them answers, the phone is told at once (502) and asks them itself, and the question
  is put by: this server asks it again by itself after five seconds, then at longer and longer
  pauses, for an hour in all, so the answer is here the next time. It happens often: from
  Cloudflare the main public server takes no connection at all (seen on 30/12/2026), and the
  others are slow and often full. Forty questions wait at most, three are asked at a time;
- a copy is good for a week. Older, it is still given, and renewed meanwhile: with every public
  server down, a place asked about once still has its pistes. "Nothing here" is believed for six
  hours only;
- anything that is not one of the questions of the app (pistes, lifts, ski areas, huts and places to
  eat, around one place) is refused: this is not an Overpass server for whoever passes by. One
  address may send forty new questions an hour.

Kept are the question, as its hash, and the answer: map data. A question waiting to be asked
again is kept written out, until it is answered or its hour is over. Not who asked, not when they
were there, no address. The answer says where it came from in `X-Copy`: `new`, `kept` or `old`. The
copies nobody asked for in 200 days are deleted. When this server does not answer, the app asks the
public ones itself, as before. When no public server answers a question, the log of the worker says
what each one said (`overpass-api.de 521, …`): not the question.

## The avalanche bulletin and the open lifts

The page of a ski area in the app shows the avalanche bulletin of its region and, where it is
published, which lifts and pistes are open. Both are asked here, with no account:

- `GET /snow/avalanche?lat=&lon=&lang=` → the bulletin valid now for the region the point is in:
  the danger level and its bands of altitude, the avalanche problems with their aspects, the
  tendency, the headline and the text, and who published it. From the bulletins the European
  avalanche warning services (EAWS) publish as open data at avalanche.report, found through the
  outlines of their regions at regions.avalanches.org. `{none: true}` where no service publishes a
  bulletin, or none is valid now. `lang` (`it`, `en`…): the text comes in that language where the
  service writes it, otherwise as the service gives it.
- `GET /snow/lifts?lat=&lon=` → how many lifts and pistes within 8 km are open, and the closed
  ones by name. From the Open Data Hub of South Tyrol (the data of Dolomiti Superski, CC0): only
  that area has it, everywhere else the answer is `{none: true}`.

A bulletin is kept thirty minutes, the lifts five, the region of a point thirty days. With a
source down, the last copy is given. One address may make the server ask the sources sixty times
an hour. Kept are the answers of the sources and, for a point rounded to about a hundred meters,
the region it is in: not who asked, no address.

The table of the areas in `src/snow.js` is made by `node scripts/avalanche-areas.mjs`, to run
again when a service joins.

## API

All under `/v1`, JSON in and out. Signed-in calls carry `Authorization: Bearer <token>`.

| Call | What it does |
|---|---|
| `POST /v1/accounts` `{username, password}` | new account → `{token, account}` |
| `POST /v1/sessions` `{username, password}` | sign in → `{token, account}` |
| `DELETE /v1/sessions` | sign this phone out |
| `GET /v1/me` · `DELETE /v1/me` `{password}` | the account · delete it and what it shared |
| `POST /v1/me/invite` `{renew?}` | the code of the invitation link, the same until `renew` (the old one stops working) |
| `GET /v1/invites/<code>` | who an invitation is from (no sign-in) |
| `GET /v1/friends` · `POST /v1/friends` `{code}` · `DELETE /v1/friends/<id>` | friends: list, accept an invitation, remove (who is removed cannot come back with the link they have: only when you accept an invitation of theirs, or give them a new link) |
| `PUT /v1/me/seasons/<year>` `{days: [{date, vertical, runs, distance, time, maxSpeed}]}` | the days of a season as the phone has them now; they replace what was there |
| `GET /v1/board?season=<year>` | one row for you and each friend |
| `PUT /v1/me/medals` `{medals: [{k, s, l}]}` | the medals of your seasons as the phone has them now (what for, the year the season began, 1 bronze to 3 gold); friends get them with `GET /v1/friends` |
| `PUT /v1/me/position` `{lat, lon, alt, speed, phase}` · `DELETE /v1/me/position` | where you are now, for your friends · take it back |
| `GET /v1/friends/positions` | the friends sharing right now, with their last position |
| `POST /v1/sessions/apple` · `POST /v1/sessions/google` `{token, name?}` | in with the token Apple or Google gave the phone; the account is made the first time |
| `PUT /v1/me/photo` (a JPEG up to 100 KB) · `DELETE /v1/me/photo` | your profile picture · take it off |
| `GET /v1/photos/<id>` | the picture of an account: yours or a friend's |
| `PUT /v1/places/visits` `{date, lat, lon, snow?, friends?, stats?}` · `DELETE /v1/places/visits` `{date}` | a day told: where (kept to the kilometer), how the snow was, its numbers · taken back |
| `GET /v1/places?lat=&lon=` | a ski area: the snow of the last five days as people found it, the average day, the friends who have been |

| `GET /v1/blocks` · `PUT /v1/blocks/<id>` · `DELETE /v1/blocks/<id>` | the people you blocked · block (no link of yours brings them back, and the link you had stops working for everyone; they are not told) · unblock |
| `POST /v1/reports` `{id, reason, note?}` | report a friend, or someone who was one: `reason` is `name`, `photo`, `meeting`, `behaviour` or `other`; ten a day |

`/f/<code>` is the page of an invitation link: it opens the app with `skiapex://friend/<code>`.
It says the app is on the App Store once the setting `STORE_URL` has its address there.

## The pages of the site

`/privacy`, `/terms` and `/support` (`src/pages.js`): what happens to the data, the terms of use
and where to ask for help, in Italian and in English (`?lang=it`, `?lang=en`, or the language of
the browser). The app links to them and so does its page on the App Store. Who to write to is a
setting, not a line of the source:

```
npx wrangler secret put CONTACT_EMAIL   # the address shown on the three pages
npx wrangler secret put OWNER_NAME      # who answers for the data, on the privacy policy
npx wrangler secret put STORE_URL       # https://apps.apple.com/app/id…, once the app is there
```

They are not secrets, but set this way they stay out of the repository and are kept from one
deploy to the next. Without `CONTACT_EMAIL` the pages send to the issues of the repository;
without `OWNER_NAME` they say "the developer of Ski Apex, named on the page of the app on the
App Store".

## Reports

What people write for others to read is little: the name of an account, its picture, what a
place to meet is called. Names and labels with plain insults are refused (`src/words.js`, a
short list on purpose). Anything else is what the reports are for: in the app, next to each
friend, **Segnala** and **Blocca**.

The reports are looked at inside the app, by the accounts named in the setting `MODERATORS`
(names of accounts, with commas):

```
npx wrangler secret put MODERATORS
```

Make the account first, then name it: a name in the list that nobody has cannot be taken by
anyone, so that a moderator's name given up does not hand the reports to whoever takes it next.
A notification tells the moderators of each new report.

| Call | What it does |
| --- | --- |
| `GET /v1/me` | has `moderator: true` for those accounts |
| `GET /v1/reports` | the reports waiting, the newest first: who sent each, who it is about, why, the note, what their place to meet was called |
| `GET /v1/reports/photos/<id>` | the picture, as it is now, of someone reported |
| `PUT /v1/reports/<key>` `{action}` | `dismiss`: nothing to it · `content`: their picture and place to meet are taken away · `account`: the account is, with everything it had, and does not come back |

To anyone else these three answer "not found". A report goes when it has been looked at. One
about an account that deleted itself waits all the same, for thirty days at most: `account`
then keeps its name and its sign-in from coming back, and takes away the account the same
person made with Apple or Google since. One about the moderator reading does not say who sent
it. Beyond three hundred waiting, what goes is the oldest of whoever sent the most.

## Announcements

The same accounts can tell everyone something: a title and a few lines, written in the app
(Profile, **Annunci a tutti**), in Italian and if wanted in English too. Every app asks for the last ones
when it opens, with an account or without, and shows the new ones once; they stay in Settings,
**Annunci**.

| Call | What it does |
| --- | --- |
| `GET /v1/announcements` | the last thirty, the newest first: `{id, at, title, text, titleEn?, textEn?}`. No sign-in. To a moderator also `notified`, `sent` (the iPhones Apple took the notification for) and `pending` while it is going out |
| `POST /v1/announcements` `{title, text, titleEn?, textEn?, notify?}` | a new one: a title up to 80 signs, words up to 1500, English both or neither; `notify: false` for no notification. Ten a day; the same words again within ten minutes are one |
| `DELETE /v1/announcements/<id>` | taken back: no app shows it again, and its notification stops where it got to |
| `PUT /v1/me/announcements` `{notify}` | whether this account wants the notifications of the announcements (it does, until it says no) |

The second and the third answer "not found" to anyone who is not a moderator.

The notification goes to the iPhones of every account that did not say no: its title and the
first two hundred signs of its words, in English to the accounts whose app is in English (the
app says so with its token, `PUT /v1/me/device` `{token, lang}`) when it was written in English
too. Apple keeps it a day for an iPhone that is off (six hours, what the friends do). On the
free plan one request may ask fifty things of others, so it goes out twenty-five
iPhones at each waking of the object (its alarm), two seconds apart, and where it got to is
written down first: if a waking stops in the middle those few miss the notification, and nobody
gets it twice. Without an account there is no notification: the app shows the announcement
when it is opened.

## Run the tests

```
npm test
```

Node 20 or later, no dependencies: the Durable Object is replaced by an in-memory stand-in.

## Deploy

```
npx wrangler deploy
```

from this folder, signed in to Cloudflare (`npx wrangler login`), or with Workers Builds connected
to the repository with `server` as the root directory. The app looks for the server at
`https://skiapex.tbsgaming.win`; start it with `-server <url>` to use another one.

## Signing in with Apple and Google

Nothing to set for Apple: the tokens accepted are the ones made for the two apps
(`win.shadowbyte.skiapex`, `com.local.skiapex`); the variable `APPLE_AUDIENCES` (a list with
commas) replaces them. Google is off until the worker knows the app's OAuth client ID:

```
npx wrangler deploy --var GOOGLE_CLIENT_IDS:<id>.apps.googleusercontent.com
```

(or `[vars]` in `wrangler.toml`). The same ID goes in the app, in the build setting
`GOOGLE_CLIENT_ID` of `project.yml`: it is public, not a secret. Only an identifier and a name
are kept of who signs in this way: no email.

## Strava

The app can send a day to Strava as an activity. The file goes from the phone straight to Strava:
this server only stands between the two for the one thing a phone must not carry, the secret of
the Strava API application.

| Call | What it does |
|---|---|
| `GET /strava/config` | `{ready, client}`: whether Strava is set up, and the client ID for the app |
| `POST /strava/token` `{code}` or `{refresh}` | the code Strava gave the phone, or a refresh token, for an access token → `{access, refresh, expires, name?}` |
| `POST /strava/revoke` `{token}` | the access taken back at Strava |

Nothing is kept: no token, no name. Off (503) until the worker has the two secrets of an API
application made at strava.com/settings/api, with `skiapex.tbsgaming.win` as its Authorization
Callback Domain:

```
npx wrangler secret put STRAVA_CLIENT_ID
npx wrangler secret put STRAVA_CLIENT_SECRET
```

One address may ask thirty times an hour.

## Notifications

When a friend asks to meet, answers, or accepts an invitation, and when an announcement is made
to everyone, the worker sends a notification to the iPhones of who it is for, through Apple
(APNs). The app from TestFlight gives the worker the
token Apple gave it (`PUT /v1/me/device`), and takes it back when the account signs out there
(`DELETE /v1/me/device`). A token Apple no longer knows is forgotten.

It needs a key for the Apple Push Notifications service, made on developer.apple.com (Keys), set
as three secrets of the worker. Without them nothing is sent, and the app goes on saying these
things by itself while it is open or recording.

```
npx wrangler secret put APNS_KEY       # the contents of the .p8 file
npx wrangler secret put APNS_KEY_ID    # the ten characters of the key
npx wrangler secret put APNS_TEAM_ID   # the ten characters of the team
```

## Sign in with Apple, taken back when an account is deleted

Apple asks an app that lets people in with Sign in with Apple to revoke that permission when they
delete their account. The app sends, with the token of a sign-in, the code Apple gave it; the
worker exchanges it for a token it keeps (`apple:<id>`, never sent to anyone) and revokes it when
the account is deleted or taken away.

It needs a key for Sign in with Apple, made on developer.apple.com (Keys, with the app's
identifier as the primary one), set as secrets of the worker. Without them nothing is asked of
Apple and deleting an account deletes what the worker has, as before.

```
npx wrangler secret put APPLE_SIGNIN_KEY      # the contents of the .p8 file
npx wrangler secret put APPLE_SIGNIN_KEY_ID   # the ten characters of the key
npx wrangler secret put APPLE_TEAM_ID         # the ten characters of the team (APNS_TEAM_ID is used if this is not set)
```

An account that signed in before the key was set has no token to revoke until it signs in again.
