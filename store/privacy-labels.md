# Scheda privacy dell'app (App Privacy)

Le risposte da dare a mano in App Store Connect, alla voce **Privacy dell'app** (App Privacy):
l'API non le lascia scrivere. Sono le stesse cose che dichiara `Resources/PrivacyInfo.xcprivacy`
e che spiega l'informativa su https://skiapex.tbsgaming.win/privacy: se una cambia, cambiano
tutte e tre.

**Raccogli dati da questa app?** Sì. Vale solo per chi crea un account per gli amici: senza
account il server non riceve niente di personale.

Per ogni tipo qui sotto le risposte sono sempre le stesse:

- a cosa serve: **Funzionalità dell'app** (App Functionality), e nient'altro;
- è collegato all'identità dell'utente: **Sì**;
- è usato per il tracciamento: **No**.

| Categoria in App Store Connect | Tipo da spuntare | Che cos'è in Ski Apex |
| --- | --- | --- |
| Informazioni di contatto (Contact Info) | Nome (Name) | Il nome dell'account, scelto dall'utente o preso da Accedi con Apple |
| Salute e fitness (Health & Fitness) | Fitness | I numeri della stagione per la classifica (giornate, dislivello, chilometri), i tempi sulle piste, le medaglie |
| Posizione (Location) | Posizione esatta (Precise Location) | La posizione in diretta per gli amici, finché è accesa, e il punto d'incontro |
| Posizione (Location) | Posizione approssimativa (Coarse Location) | La stazione in cui si scia quel giorno, e com'era la neve lì |
| Contenuti dell'utente (User Content) | Foto o video (Photos or Videos) | La foto del profilo |
| Contenuti dell'utente (User Content) | Altri contenuti dell'utente (Other User Content) | Il nome del punto d'incontro, com'era la neve, le segnalazioni |
| Identificativi (Identifiers) | ID utente (User ID) | L'identificativo dell'account e quello di Accedi con Apple |
| Identificativi (Identifiers) | ID dispositivo (Device ID) | Il codice per le notifiche, finché l'account è aperto su quell'iPhone |
| Altri dati (Other Data) | Altri tipi di dati (Other Data Types) | La lingua in cui si usa l'app (italiano o inglese), per mandare in quella la notifica di un annuncio, e la scelta di non ricevere quelle notifiche |

L'ultima riga, **Altri dati**, c'è dalla versione 1.1.0 (gli annunci): la scheda compilata per
la 1.0.0 non l'aveva, e va aggiunta a mano prima di mandare la 1.1.0 in revisione.

Da **non** spuntare:

- **Salute** (Health): il battito e quello che l'app scrive e legge in Salute restano
  sull'iPhone. Non arrivano al server e non entrano nella copia su iCloud.
- **Indirizzo email**, telefono, indirizzo: non vengono chiesti, nemmeno con Accedi con Apple.
- Contatti, cronologia, acquisti, dati finanziari, dati di utilizzo, diagnostica, dati
  sensibili: l'app non ne raccoglie.

Le richieste senza nome a OpenStreetMap, Open-Meteo e agli altri servizi dei dati (una zona di
mappa, il meteo di una stazione) non sono raccolta: servono a rispondere in quel momento e non
sono legate a nessuno.

L'**indirizzo dell'informativa** da mettere nella stessa pagina: https://skiapex.tbsgaming.win/privacy
