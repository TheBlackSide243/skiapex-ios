# La pagina di Ski Apex sull'App Store

Quello che serve per mandare Ski Apex alla revisione di Apple. Da qui non parte niente da solo:
i testi si caricano a mano con un comando, e l'invio in revisione si fa da App Store Connect.

## Cosa c'è qui

| File | Che cos'è |
| --- | --- |
| `name.*.txt`, `subtitle.*.txt` | Nome e sottotitolo (30 caratteri al massimo) |
| `promo.*.txt` | Testo promozionale (170), si può cambiare senza una nuova revisione |
| `description.*.txt` | Descrizione (4000) |
| `whats-new.*.txt` | Novità di questa versione (4000): quello che l'App Store mostra a chi aggiorna. Apple lo chiede dalla seconda versione in poi |
| `keywords.*.txt` | Parole chiave (100, separate da virgole) |
| `review-notes.txt` | Note per chi fa la revisione, in inglese. Senza nomi utente né password |
| `listing.json` | Versione, categorie, indirizzi di assistenza e informativa, risposte per l'età |
| `screenshots/it`, `screenshots/en` | Le schermate, nell'ordine dei nomi dei file |
| `privacy-labels.md` | Le risposte da dare a mano alla scheda privacy |

`it` è l'italiano, `en` l'inglese (su App Store Connect «Inglese (Stati Uniti)»).

Le schermate si rifanno dal flusso **Screenshots** di GitHub Actions con `store` acceso:
otto dell'iPhone e una dell'Apple Watch per lingua, con giornate inventate. Dall'archivio che
il flusso lascia si copiano qui, rinominate `01-…`, `02-…` nell'ordine in cui devono comparire.

## Come arrivano su App Store Connect

Dal flusso **App Store Connect setup** di GitHub Actions, scegliendo cosa fare:

- `store-check` legge cosa c'è su App Store Connect e dice cosa manca o è diverso da questi
  file. Non cambia niente.
- `store-texts` scrive testi, indirizzi, categorie, risposte per la classificazione per età e
  note per la revisione sulla versione in preparazione (se non c'è, la crea). Dalla seconda
  versione scrive anche le novità di `whats-new.*.txt`.
- `store-screenshots` mette le schermate di `screenshots/` al posto di quelle che ci sono.

Nessuno dei tre manda l'app in revisione.

## Cosa si fa a mano su App Store Connect

1. **Privacy dell'app**: le risposte sono in `privacy-labels.md`.
2. **Classificazione per età**: le risposte sono in `listing.json` (`ageRating`) e le scrive
   `store-texts`; qui vanno solo controllate. L'app non ha violenza, giochi d'azzardo,
   pubblicità, acquisti, chat né navigazione libera sul web. Ha invece contenuti creati dagli
   utenti (nome, foto del profilo e nome del punto d'incontro, visti solo dagli amici),
   posizione condivisa con gli amici e numeri di attività fisica (calorie, battito): a queste
   tre domande la risposta è Sì.
3. **Prezzo e disponibilità**: gratis, nei paesi che vuoi.
4. **Diritti sui contenuti**: l'app mostra contenuti di altri con licenze che lo permettono
   (OpenStreetMap ODbL, Open-Meteo CC BY 4.0, bollettini valanghe europei, Open Data Hub CC0),
   tutti citati in Impostazioni, Riconoscimenti.
5. **Dichiarazione per l'Unione Europea** (Digital Services Act): se sei un commerciante o no.
   È una dichiarazione tua.
6. **Riga del copyright**, per esempio «2027» seguito dal tuo nome.
7. **Account per il revisore** (facoltativo): le note per il revisore non ne parlano, perché un
   account si crea nell'app in pochi secondi. Con due account di prova amici tra loro il revisore
   vede subito Segnala e Blocca, che stanno solo nel menu di un amico. Se li dai: spunta «Accesso
   necessario», scrivi nome e password del primo solo su App Store Connect, nella sezione della
   revisione (mai in questi file), e dillo nelle note.
8. **Build**: scegli la build caricata da TestFlight, poi **Aggiungi per la revisione**.

## Prima dell'invio, sul server

Le pagine citate qui sopra (`/support`, `/privacy`, `/terms`) esistono solo dopo aver
pubblicato il server di questa versione. Vanno anche impostati, con `wrangler secret put`:

- `CONTACT_EMAIL`: l'indirizzo che l'informativa e la pagina di assistenza mostrano;
- `OWNER_NAME`: il nome del titolare dei dati, nell'informativa;
- `MODERATORS`: il nome del tuo account in Ski Apex, per ricevere le segnalazioni e vederle in
  Profilo, Segnalazioni. L'account va creato prima di scrivere il nome qui.

Consigliato: `APPLE_SIGNIN_KEY` e `APPLE_SIGNIN_KEY_ID`, una chiave «Sign in with Apple» da creare
su developer.apple.com (Keys). Con quella, quando qualcuno elimina un account fatto con «Accedi
con Apple», il server lo dice anche ad Apple, come chiedono le sue regole; senza, l'account
viene cancellato lo stesso ma sull'iPhone l'app resta nell'elenco di quelle che usano l'ID Apple.

Dopo l'approvazione: `STORE_URL` con l'indirizzo dell'app sull'App Store, così la pagina di un
invito porta lì.

## SnowitPass

La build che va su TestFlight e sull'App Store non nomina SnowitPass e non porta le sue
tariffe: sono di Snowit, lette dalle sue pagine pubbliche, e Apple può chiedere il permesso di
chi le pubblica. Lo skipass resta, con stagionale e giornalieri ai prezzi scritti a mano. Per
riaccenderlo, avuto il sì di Snowit: `SNOWIT_TARIFFS: 'YES'` in
`.github/workflows/testflight.yml`. La build di Feather lo ha sempre.

## Un caffè per Ski Apex

In Impostazioni c'è una pagina con i link a Ko-fi e a PayPal di chi fa l'app. È un regalo da
una persona a un'altra (regola 3.2.1 vii di App Review): non sblocca niente, e deve restare così.

Nei testi dello store Apple non vuole inviti a pagare fuori dall'app (regola 3.1.1 a): in nome,
sottotitolo, testo promozionale, descrizione, parole chiave e novità non se ne parla, e un test
lo controlla (`GiftTests`). Le note per il revisore invece dicono che cos'è.

Le regole non nominano i regali a chi fa l'app, e Apple ha già rifiutato link così in altre
app. Se la rifiuta qui: si tolgono la riga e la pagina, oppure il caffè diventa un acquisto
in-app.
