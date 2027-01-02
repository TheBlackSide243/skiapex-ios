// The pages of Ski Apex on the web: what happens to the data (/privacy), the terms of use
// (/terms) and where to ask for help (/support). The app links to them, and so does its page on
// the App Store. Plain pages in Italian and in English, with no scripts, no pictures and nothing
// asked of who reads them.
//
// Who to write to is a setting of the worker, not a line of this file: CONTACT_EMAIL, an address
// to show, and OWNER_NAME, who answers for the data. Without them the pages send to the issues of
// the repository and name "the developer of Ski Apex".

const SOURCE = 'https://github.com/TheBlackSide243/skiapex-ios';
/// Ski Apex on the App Store: shown on the page of an invitation once STORE_URL is set.
export const STORE = 'https://apps.apple.com/app/id6838224949';
/// When the words below were last changed.
const UPDATED = { it: '2 gennaio 2027', en: '2 January 2027' };

const NAMES = {
  privacy: { it: 'Informativa sulla privacy', en: 'Privacy policy' },
  terms: { it: 'Condizioni d\'uso', en: 'Terms of use' },
  support: { it: 'Assistenza', en: 'Support' },
};

/// One of the three pages, when the address is one of them; null otherwise.
export function sitePage(path, request, env) {
  const found = path.match(/^\/(privacy|terms|support)\/?$/);
  if (!found) return null;
  if (request.method !== 'GET' && request.method !== 'HEAD') return null;
  const lang = language(request);
  const kind = found[1];
  const who = people(env, lang);
  const body = { privacy, terms, support }[kind](lang, who);
  return html(article(lang, kind, body), 200, 'public, max-age=3600');
}

/// `?lang=it` or `?lang=en` when asked (the App Store wants one address for each language),
/// otherwise the language of the browser: Italian for Italian, English for everyone else.
function language(request) {
  const asked = new URL(request.url).searchParams.get('lang');
  if (asked === 'it' || asked === 'en') return asked;
  return /^it\b/i.test(request.headers.get('Accept-Language') || '') ? 'it' : 'en';
}

/// Who answers for Ski Apex and how to reach them, as HTML: from the settings of the worker.
function people(env, lang) {
  const mail = typeof env?.CONTACT_EMAIL === 'string' ? env.CONTACT_EMAIL.trim() : '';
  const name = typeof env?.OWNER_NAME === 'string' ? env.OWNER_NAME.trim().slice(0, 80) : '';
  const issues = `<a href="${SOURCE}/issues">${lang === 'it' ? 'la pagina delle segnalazioni di Ski Apex su GitHub' : 'the issues page of Ski Apex on GitHub'}</a>`;
  return {
    contact: /^[^\s@<>"']+@[^\s@<>"']+\.[^\s@<>"']+$/.test(mail) && mail.length <= 120 ? `<a href="mailto:${esc(mail)}">${esc(mail)}</a>` : issues,
    owner: name ? esc(name) : (lang === 'it'
      ? 'lo sviluppatore di Ski Apex, il cui nome è sulla pagina dell\'app nell\'App Store'
      : 'the developer of Ski Apex, named on the page of the app on the App Store'),
  };
}

function privacy(lang, who) {
  if (lang === 'it') {
    return `
<p class="lead">Ski Apex registra le tue giornate sugli sci sul tuo iPhone. Senza un account non sappiamo chi sei e le giornate non lasciano il telefono. Con un account per gli amici, al server di Ski Apex arriva solo quello che serve per le classifiche e per trovarsi in pista. Niente pubblicità, niente tracciamento, niente dati venduti.</p>

<h2>Chi tratta i dati</h2>
<p>Il titolare del trattamento è ${who.owner}. Per qualsiasi domanda sui tuoi dati: ${who.contact}.</p>

<h2>Quello che resta sul tuo iPhone</h2>
<ul>
<li>Le giornate: tracce GPS, discese, risalite, velocità, quota, curve e salti contati dai sensori di movimento. Le foto della giornata sono lette dalla tua libreria e non vengono copiate.</li>
<li>Il battito, letto da Salute di Apple se lo permetti: resta nella giornata, sul tuo iPhone. Non va al server, non va agli amici e non va nella copia su iCloud.</li>
<li>Attrezzatura, peso per la stima delle calorie, obiettivi, skipass e costi, preferenze.</li>
<li>Se accendi «Copia le giornate su iCloud», le giornate vanno, senza il battito, nel tuo spazio iCloud, che è di Apple: noi non possiamo leggerle.</li>
<li>Se scegli di salvare le giornate in Salute, vanno nell'app Salute di Apple come allenamenti.</li>
</ul>

<h2>Quello che arriva al server di Ski Apex, solo con un account</h2>
<p>L'account non è obbligatorio: serve per gli amici. Se lo crei, il server conserva:</p>
<ul>
<li>il nome dell'account e, se accedi con una password, la sua impronta non reversibile; se accedi con Apple o con Google, l'identificativo che loro ci danno e il nome: nessuna email. Con Apple anche un codice che serve solo a dire ad Apple, quando elimini l'account, che qui non usi più «Accedi con Apple»;</li>
<li>la foto del profilo, se la metti: la vedono i tuoi amici;</li>
<li>i totali della stagione (giorni, dislivello, chilometri, discese, velocità massima, tempo) e le medaglie: li vedono i tuoi amici;</li>
<li>chi sono i tuoi amici e da quando, e le persone che hai tolto o bloccato;</li>
<li>la zona in cui scii, al chilometro, mentre registri una giornata: serve a farti arrivare i punti d'incontro degli amici che sciano lì, e viene cancellata dopo mezza giornata. Si spegne in Amici;</li>
<li>la posizione in diretta, solo se la accendi e solo mentre registri: il server tiene l'ultima in memoria per i tuoi amici, non la salva e la dimentica dopo dieci minuti;</li>
<li>i punti d'incontro che mandi (il posto scelto sulla mappa, non dove sei) e le risposte: cancellati dopo l'orario, al massimo dopo un giorno;</li>
<li>la sfida sulle piste, solo se la accendi: nomi delle piste sciate, dove sono al chilometro, tempo migliore, velocità massima e numero di discese. Spegnendola vengono cancellati;</li>
<li>«Com'era la neve», solo se lo dici a fine giornata: la zona della stazione al chilometro, com'era la neve e i numeri della giornata. Gli altri vedono dati senza nomi; i tuoi amici vedono che ci sei stato solo se lo lasci acceso. Restano per circa 400 giorni;</li>
<li>il codice che Apple dà al tuo iPhone per le notifiche, per avvisarti degli inviti degli amici e degli annunci di Ski Apex;</li>
<li>per gli annunci: in che lingua usi l'app (italiano o inglese), per mandarti la notifica in quella, e la tua scelta di non riceverne, se la fai;</li>
<li>le segnalazioni: chi ha segnalato, chi è stato segnalato, il motivo e la nota, finché non sono state esaminate.</li>
</ul>

<h2>Richieste fatte senza il tuo nome</h2>
<p>Anche senza account l'app chiede dati a servizi esterni, senza dire chi sei:</p>
<ul>
<li>nomi di piste, impianti e rifugi: la zona della giornata o della mappa va al server di Ski Apex, che la chiede ai server pubblici di OpenStreetMap e ne tiene una copia; di chi ha chiesto non conserva niente;</li>
<li>meteo, neve prevista e quote: la zona va a Open-Meteo;</li>
<li>mappa invernale: i riquadri della zona che guardi, chiesti a un archivio pubblico di quote (AWS Open Data);</li>
<li>ricerca delle stazioni: il testo che scrivi va a Photon di komoot;</li>
<li>bollettino valanghe e impianti aperti: il posto della stazione che apri, non il tuo, va al server di Ski Apex, che lo chiede ai servizi valanghe europei e a Open Data Hub;</li>
<li>annunci: quando si apre, l'app chiede al server di Ski Apex gli ultimi annunci, uguali per tutti, senza dire chi sei;</li>
<li>la mappa di base è Mappe di Apple.</li>
</ul>
<p>Come ogni servizio su internet, questi server e il nostro vedono l'indirizzo IP da cui arriva la richiesta. Il server di Ski Apex gira su Cloudflare, che tiene per un tempo limitato registri tecnici (orario, indirizzo chiesto, esito) per far funzionare e proteggere il servizio. Le richieste per i nomi delle piste, il meteo, la mappa invernale e, senza account, gli annunci si spengono da Impostazioni, Integrazioni.</p>

<h2>A cosa servono e su che base</h2>
<p>Usiamo questi dati solo per far funzionare quello che hai chiesto (account, amici, classifiche, inviti, notifiche, annunci sul servizio) e per tenere il servizio sicuro (limiti ai tentativi di accesso, segnalazioni). La base è il servizio che chiedi creando un account e, per quello che accendi tu (posizione in diretta, sfida, neve), il tuo consenso, che ritiri spegnendolo. Non facciamo profilazione, pubblicità o analisi del comportamento: gli annunci parlano del servizio, e le loro notifiche si spengono da Impostazioni, Annunci.</p>

<h2>Con chi sono condivisi</h2>
<p>Con nessuno per scopi suoi. Li trattano per nostro conto Cloudflare, dove gira il server, e Apple, che consegna le notifiche. I tuoi amici vedono quello che è scritto sopra. Potremmo doverli dare a un'autorità se la legge lo impone.</p>

<h2>Dove sono</h2>
<p>Il server gira sulla rete di Cloudflare, che può trattare i dati anche fuori dall'Unione Europea, con le garanzie previste dalla legge (clausole contrattuali standard).</p>

<h2>Per quanto tempo</h2>
<p>Finché hai l'account. «Elimina l'account», nel tuo Profilo dentro l'app, cancella subito dal server tutto quello che aveva: nome, foto, amici, totali, piste, neve, codici delle notifiche. Fa eccezione una segnalazione su di te non ancora esaminata: resta, con il nome che avevi e l'identificativo di accesso, finché non viene esaminata e al massimo per 30 giorni. Di un account escluso perché ha violato le Condizioni d'uso resta solo il segno che serve a non farlo rientrare (il nome o l'identificativo di accesso). Le altre scadenze sono scritte sopra.</p>

<h2>I tuoi diritti</h2>
<p>Puoi vedere e correggere i tuoi dati nell'app e cancellarli eliminando l'account. Puoi chiederci copia, rettifica, cancellazione, limitazione od opposizione scrivendo a: ${who.contact}. Se sei nell'Unione Europea puoi anche rivolgerti all'autorità di controllo del tuo paese (in Italia il Garante per la protezione dei dati personali).</p>

<h2>Minori</h2>
<p>Ski Apex non è rivolta ai bambini. Per creare un account devi avere almeno 14 anni, o l'età più alta che la legge del tuo paese chiede per dare il consenso da soli.</p>

<h2>Modifiche</h2>
<p>Se questa informativa cambia in modo importante lo diciamo nell'app, tra le Novità. La data in cima dice a quando risale.</p>`;
  }
  return `
<p class="lead">Ski Apex records your days on skis on your iPhone. Without an account we do not know who you are and your days do not leave the phone. With an account for friends, the Ski Apex server gets only what the leaderboards and meeting on the slopes need. No ads, no tracking, no data sold.</p>

<h2>Who handles the data</h2>
<p>The data controller is ${who.owner}. For any question about your data: ${who.contact}.</p>

<h2>What stays on your iPhone</h2>
<ul>
<li>Your days: GPS tracks, runs, lifts, speed, altitude, and the turns and jumps counted by the motion sensors. The pictures of a day are read from your library and are not copied.</li>
<li>Your heart rate, read from Apple Health if you allow it: it stays in the day, on your iPhone. It does not go to the server, to your friends or to the copy in iCloud.</li>
<li>Your gear, your weight for the calorie estimate, goals, ski pass and costs, settings.</li>
<li>If you turn on "Copy days to iCloud", your days go, without the heart rate, to your own iCloud storage, which is Apple's: we cannot read them.</li>
<li>If you choose to save days to Health, they go to Apple's Health app as workouts.</li>
</ul>

<h2>What reaches the Ski Apex server, only with an account</h2>
<p>An account is not required: it is for friends. If you make one, the server keeps:</p>
<ul>
<li>the name of the account and, if you sign in with a password, a one-way hash of it; if you sign in with Apple or Google, the identifier they give us and the name: no email. With Apple also a token used only to tell Apple, when you delete your account, that you no longer use Sign in with Apple here;</li>
<li>your profile picture, if you set one: your friends see it;</li>
<li>the totals of your season (days, vertical, distance, runs, top speed, time) and your medals: your friends see them;</li>
<li>who your friends are and since when, and the people you removed or blocked;</li>
<li>the area you ski in, to the kilometer, while you record a day: so that the meeting points of the friends skiing there reach you. It is deleted half a day later. You can turn it off in Friends;</li>
<li>your live position, only if you turn it on and only while you record: the server holds the last one in memory for your friends, does not store it and forgets it after ten minutes;</li>
<li>the meeting points you send (the place you chose on the map, not where you are) and the answers: deleted after their time, a day at most;</li>
<li>the challenge on the pistes, only if you turn it on: the names of the pistes you skied, where they are to the kilometer, your best time, top speed and number of runs. Turning it off deletes them;</li>
<li>"How the snow was", only if you say so at the end of a day: the area of the resort to the kilometer, how the snow was and the numbers of the day. Others see data without names; your friends see you were there only if you leave that on. Kept for about 400 days;</li>
<li>the token Apple gives your iPhone for notifications, to tell you about your friends' invitations and about the announcements of Ski Apex;</li>
<li>for the announcements: the language you use the app in (Italian or English), to send you the notification in it, and your choice not to get them, if you make it;</li>
<li>reports: who reported, who was reported, the reason and the note, until they have been looked at.</li>
</ul>

<h2>Requests made without your name</h2>
<p>Even without an account the app asks outside services for data, without saying who you are:</p>
<ul>
<li>names of pistes, lifts and huts: the area of the day or of the map goes to the Ski Apex server, which asks the public OpenStreetMap servers and keeps a copy; nothing is kept about who asked;</li>
<li>weather, forecast snow and elevations: the area goes to Open-Meteo;</li>
<li>winter map: the tiles of the area you look at, asked of a public elevation archive (AWS Open Data);</li>
<li>resort search: the text you type goes to Photon by komoot;</li>
<li>avalanche bulletin and open lifts: the place of the resort you open, not yours, goes to the Ski Apex server, which asks the European avalanche warning services and Open Data Hub;</li>
<li>announcements: when it opens, the app asks the Ski Apex server for the latest announcements, the same for everyone, without saying who you are;</li>
<li>the base map is Apple Maps.</li>
</ul>
<p>Like any service on the internet, these servers and ours see the IP address a request comes from. The Ski Apex server runs on Cloudflare, which keeps technical logs (time, address asked, outcome) for a limited time to run and protect the service. The requests for piste names, weather, the winter map and, without an account, the announcements can be turned off in Settings, Integrations.</p>

<h2>What it is for, and on what basis</h2>
<p>We use this data only to make what you asked for work (account, friends, leaderboards, invitations, notifications, announcements about the service) and to keep the service safe (limits on sign-in attempts, reports). The basis is the service you ask for by making an account and, for what you turn on yourself (live position, challenge, snow), your consent, which you withdraw by turning it off. We do no profiling, no advertising and no behavioral analytics: the announcements are about the service, and their notifications can be turned off in Settings, Announcements.</p>

<h2>Who it is shared with</h2>
<p>Nobody, for purposes of their own. It is processed on our behalf by Cloudflare, where the server runs, and by Apple, which delivers the notifications. Your friends see what is described above. We may have to give it to an authority if the law requires it.</p>

<h2>Where it is</h2>
<p>The server runs on Cloudflare's network, which may process data outside the European Union too, with the safeguards the law provides (standard contractual clauses).</p>

<h2>For how long</h2>
<p>For as long as you have the account. "Delete account", in your Profile inside the app, deletes from the server at once everything it had: name, picture, friends, totals, pistes, snow, notification tokens. The one exception is a report about you that has not been looked at yet: it stays, with the name you had and the sign-in identifier, until it has been looked at, and for 30 days at most. Of an account removed for breaking the Terms of use only the mark that keeps it from coming back is kept (the name or the sign-in identifier). The other time limits are given above.</p>

<h2>Your rights</h2>
<p>You can see and correct your data in the app and delete it by deleting the account. You can ask us for a copy, correction, deletion, restriction or to object by writing to: ${who.contact}. If you are in the European Union you can also turn to the supervisory authority of your country.</p>

<h2>Children</h2>
<p>Ski Apex is not directed to children. To make an account you must be at least 14, or the higher age the law of your country asks for to consent on your own.</p>

<h2>Changes</h2>
<p>If this policy changes in an important way we say so in the app, under What's new. The date at the top says when it is from.</p>`;
}

function terms(lang, who) {
  if (lang === 'it') {
    return `
<p class="lead">Usando Ski Apex accetti queste condizioni. Se non sei d'accordo, non usarla.</p>

<h2>Cos'è</h2>
<p>Ski Apex è un'app gratuita che registra le tue giornate sugli sci o in snowboard e, con un account, le confronta con quelle dei tuoi amici. La fa ${who.owner}.</p>

<h2>La sicurezza viene prima</h2>
<ul>
<li>Sciare è pericoloso. Ski Apex è un diario, non uno strumento di sicurezza: non usarla per decidere dove o quando sciare.</li>
<li>Il bollettino valanghe, gli impianti e le piste aperti, i nomi e i colori delle piste, il meteo, le quote e le velocità vengono da fonti esterne o da stime: possono essere sbagliati, incompleti o vecchi. Valgono sempre il bollettino ufficiale, la segnaletica e le indicazioni dei gestori e del soccorso.</li>
<li>Non guardare il telefono mentre scii. Rispetta le regole della stazione e le leggi del posto.</li>
<li>Curve, salti, calorie, sforzo e costi dello skipass sono stime.</li>
</ul>

<h2>Account e amici</h2>
<ul>
<li>L'account è facoltativo e personale. Devi avere almeno 14 anni, o l'età più alta richiesta dalla legge del tuo paese. Tieni al sicuro la password.</li>
<li>Si diventa amici solo scambiandosi un invito. Puoi togliere, bloccare o segnalare una persona in qualsiasi momento.</li>
</ul>

<h2>Cosa non puoi fare</h2>
<p>Non c'è nessuna tolleranza per i contenuti offensivi e per chi abusa degli altri. Non puoi:</p>
<ul>
<li>usare un nome o una foto offensivi, osceni, violenti, d'odio o discriminatori, o che sfruttano minori;</li>
<li>molestare, minacciare o perseguitare altre persone, anche con inviti o punti d'incontro;</li>
<li>fingerti un'altra persona, o usare la foto di qualcuno senza il suo permesso;</li>
<li>usare l'app o il server per attività illegali, o cercare di forzarli, sovraccaricarli o leggere i dati di altri;</li>
<li>rivendere l'app o il servizio.</li>
</ul>

<h2>Segnalazioni e conseguenze</h2>
<p>Nell'app, dal menu accanto a ogni amico, puoi segnalarlo e bloccarlo. Esaminiamo ogni segnalazione entro 24 ore: i contenuti che violano queste condizioni vengono rimossi e chi li ha messi viene escluso da Ski Apex, senza preavviso. Puoi segnalare anche scrivendo a: ${who.contact}.</p>

<h2>I tuoi contenuti</h2>
<p>Le giornate sono tue. Con l'account ci dai solo il permesso di mostrare ai tuoi amici quello che scegli di condividere (nome, foto, totali, posizione se la accendi), per far funzionare il servizio.</p>

<h2>Dati di altri</h2>
<p>Mappe e nomi: © i contributori di OpenStreetMap (licenza ODbL). Meteo e quote: Open-Meteo (CC BY 4.0). Bollettini valanghe: i servizi valanghe europei (EAWS), da avalanche.report. Impianti e piste aperti: Open Data Hub. Mappa di base: Apple.</p>

<h2>Nessuna garanzia</h2>
<p>Ski Apex è offerta così com'è, gratis, senza garanzia che funzioni sempre, che i dati siano esatti o che il server resti attivo. Nei limiti consentiti dalla legge non rispondiamo dei danni che derivano dall'uso dell'app. Restano i diritti che la legge dà ai consumatori e che non si possono escludere.</p>

<h2>Fine del servizio</h2>
<p>Puoi smettere quando vuoi ed eliminare l'account dal Profilo. Possiamo sospendere o chiudere un account che viola queste condizioni, e cambiare o chiudere il servizio.</p>

<h2>Apple</h2>
<p>L'app si scarica dall'App Store: vale anche il contratto di licenza standard di Apple per le app. Apple non è responsabile dell'app né della sua assistenza.</p>

<h2>Legge e modifiche</h2>
<p>Queste condizioni sono regolate dalla legge italiana, salvi i diritti che la legge del tuo paese ti dà come consumatore e che non si possono escludere. Se cambiano in modo importante lo diciamo nell'app.</p>

<h2>Contatti</h2>
<p>Per domande o segnalazioni: ${who.contact}.</p>`;
  }
  return `
<p class="lead">By using Ski Apex you accept these terms. If you do not agree, do not use it.</p>

<h2>What it is</h2>
<p>Ski Apex is a free app that records your days on skis or on a snowboard and, with an account, compares them with your friends'. It is made by ${who.owner}.</p>

<h2>Safety first</h2>
<ul>
<li>Skiing is dangerous. Ski Apex is a diary, not a safety tool: do not use it to decide where or when to ski.</li>
<li>The avalanche bulletin, the open lifts and pistes, the names and colors of the pistes, the weather, the elevations and the speeds come from outside sources or from estimates: they may be wrong, incomplete or old. The official bulletin, the signs and the instructions of the resort and of the rescue services always come first.</li>
<li>Do not look at your phone while you ski. Follow the rules of the resort and the laws of the place.</li>
<li>Turns, jumps, calories, effort and ski pass costs are estimates.</li>
</ul>

<h2>Account and friends</h2>
<ul>
<li>The account is optional and personal. You must be at least 14, or the higher age the law of your country requires. Keep your password safe.</li>
<li>People become friends only by exchanging an invitation. You can remove, block or report a person at any time.</li>
</ul>

<h2>What you may not do</h2>
<p>There is no tolerance for objectionable content or for people who abuse others. You may not:</p>
<ul>
<li>use a name or a picture that is offensive, obscene, violent, hateful or discriminatory, or that exploits minors;</li>
<li>harass, threaten or stalk other people, also with invitations or meeting points;</li>
<li>pretend to be someone else, or use someone's picture without their permission;</li>
<li>use the app or the server for anything illegal, or try to break into them, overload them or read other people's data;</li>
<li>resell the app or the service.</li>
</ul>

<h2>Reports and consequences</h2>
<p>In the app, from the menu next to each friend, you can report and block them. We look at every report within 24 hours: content that breaks these terms is removed and whoever posted it is removed from Ski Apex, without notice. You can also report by writing to: ${who.contact}.</p>

<h2>Your content</h2>
<p>Your days are yours. With an account you only give us permission to show your friends what you choose to share (name, picture, totals, position if you turn it on), to make the service work.</p>

<h2>Other people's data</h2>
<p>Maps and names: © OpenStreetMap contributors (ODbL license). Weather and elevations: Open-Meteo (CC BY 4.0). Avalanche bulletins: the European avalanche warning services (EAWS), from avalanche.report. Open lifts and pistes: Open Data Hub. Base map: Apple.</p>

<h2>No warranty</h2>
<p>Ski Apex is offered as it is, free of charge, with no warranty that it always works, that the data is exact or that the server stays up. As far as the law allows, we are not liable for damage that comes from using the app. The rights the law gives consumers, which cannot be excluded, remain.</p>

<h2>End of the service</h2>
<p>You can stop whenever you like and delete your account from your Profile. We may suspend or close an account that breaks these terms, and change or close the service.</p>

<h2>Apple</h2>
<p>The app is downloaded from the App Store: Apple's standard license agreement for apps applies too. Apple is not responsible for the app or for its support.</p>

<h2>Law and changes</h2>
<p>These terms are governed by Italian law, without prejudice to the rights the law of your country gives you as a consumer and that cannot be excluded. If they change in an important way we say so in the app.</p>

<h2>Contact</h2>
<p>For questions or reports: ${who.contact}.</p>`;
}

function support(lang, who) {
  if (lang === 'it') {
    return `
<p class="lead">Serve aiuto, hai trovato un errore o vuoi proporre qualcosa? Scrivi a: ${who.contact}. Rispondiamo di solito entro pochi giorni; alle segnalazioni su persone o contenuti offensivi, entro 24 ore.</p>

<h2>Domande frequenti</h2>
<h3>La registrazione si ferma con lo schermo spento</h3>
<p>Nelle Impostazioni di iPhone apri Ski Apex, poi Posizione: scegli «Mentre usi l'app» e lascia accesa «Posizione esatta». Avvia la giornata da Registra prima di mettere il telefono in tasca.</p>
<h3>Voglio provare l'app senza neve</h3>
<p>In Impostazioni, Aiuto e prova, tocca «Crea una giornata di prova».</p>
<h3>Sull'Apple Watch non c'è</h3>
<p>Apri l'app Watch dell'iPhone: tra le app disponibili tocca Installa accanto a Ski Apex.</p>
<h3>Le piste non hanno il nome</h3>
<p>I nomi vengono da OpenStreetMap e possono arrivare qualche minuto dopo la fine della giornata. Controlla che «Nomi delle piste e meteo» sia acceso in Impostazioni, Integrazioni.</p>
<h3>Come sposto le giornate su un altro iPhone</h3>
<p>In Impostazioni, Copia di sicurezza: con «Copia le giornate su iCloud» oppure con un file da ripristinare sull'altro telefono.</p>
<h3>Come segnalo o blocco una persona</h3>
<p>In Amici tocca i tre puntini accanto al suo nome, poi «Segnala» o «Blocca». Chi è bloccato non può più tornare tra i tuoi amici finché non lo sblocchi dal tuo Profilo. Quando blocchi qualcuno, il link di invito che avevi smette di funzionare per tutti: per invitare ne crei uno nuovo. Se qualcuno che non vuoi continua a rientrare con il tuo link, cambialo: in Amici, «Cambia link».</p>
<h3>Cosa sono gli annunci e come spengo le loro notifiche</h3>
<p>Quando c'è qualcosa da dire a tutti (una novità, un avviso, un problema al server) chi gestisce Ski Apex lo scrive in un annuncio: lo vedi all'apertura dell'app e lo ritrovi in Impostazioni, Annunci. Con un account arriva anche come notifica: per non riceverla, in Impostazioni, Annunci spegni «Avvisami con una notifica».</p>
<h3>Come elimino l'account</h3>
<p>In Impostazioni tocca il tuo profilo in alto, poi «Elimina l'account». Il server cancella subito tutto quello che aveva. Le giornate restano sul tuo iPhone.</p>`;
  }
  return `
<p class="lead">Need help, found a bug or have an idea? Write to: ${who.contact}. We usually answer within a few days; reports about people or objectionable content, within 24 hours.</p>

<h2>Frequent questions</h2>
<h3>Recording stops with the screen off</h3>
<p>In the Settings of the iPhone open Ski Apex, then Location: choose "While Using the App" and leave "Precise Location" on. Start the day from Record before putting the phone in your pocket.</p>
<h3>I want to try the app without snow</h3>
<p>In Settings, Help and sample day, tap "Make a sample day".</p>
<h3>It is not on my Apple Watch</h3>
<p>Open the Watch app on the iPhone: among the available apps, tap Install next to Ski Apex.</p>
<h3>The pistes have no names</h3>
<p>The names come from OpenStreetMap and may arrive a few minutes after the day ends. Check that "Piste names and weather" is on in Settings, Integrations.</p>
<h3>How do I move my days to another iPhone</h3>
<p>In Settings, Backup: with "Copy days to iCloud", or with a file to restore on the other phone.</p>
<h3>How do I report or block a person</h3>
<p>In Friends tap the three dots next to their name, then "Report" or "Block". A blocked person cannot become your friend again until you unblock them from your Profile. When you block someone, the invitation link you had stops working for everyone: to invite people you make a new one. If someone you do not want keeps coming back with your link, change it: in Friends, "Change the link".</p>
<h3>What are the announcements, and how do I turn their notifications off</h3>
<p>When there is something to tell everyone (something new, a notice, a problem with the server) the people who run Ski Apex write an announcement: you see it when you open the app and you find it again in Settings, Announcements. With an account it also comes as a notification: to stop getting it, in Settings, Announcements turn off "Tell me with a notification".</p>
<h3>How do I delete my account</h3>
<p>In Settings tap your profile at the top, then "Delete account". The server deletes at once everything it had. Your days stay on your iPhone.</p>`;
}

/// One of the pages: its name, when it is from, its words, and the way to the other two and to
/// the other language.
function article(lang, kind, body) {
  const title = `${NAMES[kind][lang]} · Ski Apex`;
  const other = lang === 'it' ? 'en' : 'it';
  const links = Object.keys(NAMES).filter(k => k !== kind)
    .map(k => `<a href="/${k}?lang=${lang}">${esc(NAMES[k][lang])}</a>`).join(' · ');
  return `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta property="og:title" content="${esc(title)}">
<title>${esc(title)}</title>
<style>
  :root { color-scheme: dark; }
  body { margin: 0; background: #0b1626; color: #f2f6fb; font: 16px/1.6 system-ui, -apple-system, sans-serif; }
  main { max-width: 44rem; margin: 0 auto; padding: 2rem 1.25rem 4rem; }
  .kicker { color: #5ccfff; font: 700 .8rem ui-monospace, SFMono-Regular, Menlo, monospace; letter-spacing: .12em; margin: 0; }
  h1 { font: 600 1.9rem/1.2 ui-monospace, SFMono-Regular, Menlo, monospace; margin: .4rem 0 .3rem; }
  h2 { font-size: 1.15rem; margin: 2.2rem 0 .5rem; }
  h3 { font-size: 1rem; margin: 1.4rem 0 .2rem; }
  p, li { color: #c3cfde; }
  .lead { color: #f2f6fb; font-size: 1.05rem; }
  .when, .more { color: #98a9bf; font-size: .9rem; }
  .more { margin-top: 3rem; padding-top: 1rem; border-top: 1px solid rgba(255,255,255,.12); }
  ul { padding-left: 1.2rem; }
  li { margin: .35rem 0; }
  a { color: #5ccfff; }
</style>
</head>
<body><main>
<p class="kicker">SKI APEX</p>
<h1>${esc(NAMES[kind][lang])}</h1>
<p class="when">${lang === 'it' ? 'Ultimo aggiornamento' : 'Last updated'}: ${UPDATED[lang]} · <a href="/${kind}?lang=${other}">${other === 'it' ? 'Italiano' : 'English'}</a></p>
${body}
<p class="more">${links}</p>
</main></body>
</html>`;
}

/// The card of an invitation link, and of what is said when a link is old.
export function page(lang, title, body) {
  return `<!doctype html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<meta property="og:title" content="${esc(title)}">
<title>${esc(title)}</title>
<style>
  :root { color-scheme: dark; }
  body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: #0b1626; color: #f2f6fb;
         font: 16px/1.5 ui-monospace, SFMono-Regular, Menlo, monospace; }
  main { max-width: 30rem; margin: 1rem; padding: 2rem; background: #15253c; border: 1px solid rgba(255,255,255,.12); border-radius: 22px; }
  h1 { font-size: 1.5rem; line-height: 1.25; margin: .2rem 0 1rem; }
  p { color: #98a9bf; font-family: system-ui, sans-serif; }
  .kicker { color: #5ccfff; font: 700 .8rem ui-monospace, monospace; letter-spacing: .12em; margin: 0; }
  .open { display: block; text-align: center; padding: 1rem; border-radius: 999px; background: #5ccfff; color: #07121f;
          font: 600 1rem ui-monospace, monospace; text-decoration: none; }
  .code { text-align: center; font: 600 1.3rem ui-monospace, monospace; letter-spacing: .2em; color: #f2f6fb; }
  .small { font-size: .85rem; }
  a { color: #5ccfff; }
</style>
</head>
<body><main>${body}</main></body>
</html>`;
}

export function html(body, status = 200, cache = null) {
  return new Response(body, {
    status,
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'",
      ...(cache ? { 'Cache-Control': cache } : {}),
    },
  });
}

export function esc(s) {
  return String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}
