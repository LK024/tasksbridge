# TasksBridge

App per la barra dei menu di macOS che porta **Google Tasks** e **Google Calendar** nelle parti di sistema del Mac: Promemoria, widget, barra dei menu e Live Activity. Non ha server: tutto avviene sul Mac.

È un progetto personale, con interfaccia in italiano.

## Cosa fa

**Google Tasks in Promemoria**
- Ogni lista Google diventa una lista in Promemoria (nell'account predefinito, di solito iCloud).
- Titolo, note, data e stato di completamento arrivano da Google. Con la connessione facoltativa descritta sotto arrivano anche gli **orari** dei task. I sottotask finiscono nella stessa lista, come "Task principale › sottotask".
- Se spunti un promemoria, il task viene completato anche su Google, e viceversa. Tutto il resto va solo da Google ad Apple: le modifiche fatte in Promemoria a titolo, data o note vengono sovrascritte.
- Sincronizza ogni 10 minuti (si può cambiare), al risveglio del Mac, pochi secondi dopo che spunti qualcosa e quando premi "Sincronizza ora".

**Widget Agenda**
- Eventi e task dei prossimi giorni, in tre dimensioni. I task si spuntano dal widget.
- Un clic apre l'evento o il task nella web app di Google (PWA di Chrome, se installata).

**Evento nella barra dei menu**
- Un'icona annuncia l'evento in arrivo, fino a 30 minuti prima. Al clic mostra dettagli, partecipanti, descrizione con link e il pulsante per entrare nella chiamata (Meet, Zoom o Teams).
- Da macOS 27.3, quando l'evento inizia l'icona lascia il posto a una **Live Activity** con titolo e tempo rimanente, fino alla fine. Sulle versioni precedenti resta l'icona.
- Meet si apre con l'account Google a cui appartiene l'evento.

**Spotlight e Comandi Rapidi**: "Sincronizza TasksBridge".

## Requisiti

- macOS 15 o successivo (27.3 per le Live Activity).
- Xcode 27.3 o successivo per compilare.
- Un account sviluppatore Apple, anche gratuito, e un progetto Google Cloud tuo.
- Per gli eventi, l'account Google aggiunto in Impostazioni di Sistema → Account Internet, con i Calendari attivi.

## 1. Progetto Google Cloud (una volta sola)

1. Apri <https://console.cloud.google.com/> e crea un nuovo progetto, per esempio `TasksBridge`.
2. **API e servizi → Libreria**: cerca **Google Tasks API** e premi **Abilita**. Fai lo stesso con **Google Calendar API**, che serve solo a leggere l'elenco dei calendari.
3. **Google Auth Platform** (la vecchia "Schermata consenso OAuth") → **Inizia**:
   - Nome app: `TasksBridge`. Email di assistenza: la tua.
   - Pubblico: **Esterno**.
   - Dati di contatto: la tua email. Accetta e premi **Crea**.
4. **Google Auth Platform → Pubblico** → **Pubblica app** (lo stato diventa "In produzione").
   Serve perché in modalità "Test" Google fa scadere l'accesso ogni 7 giorni. L'app non va verificata da Google per uso personale.
5. **Google Auth Platform → Client** → **Crea client**:
   - Tipo di applicazione: **App desktop**. Nome: `TasksBridge Mac`.
   - Premi **Crea** e copia **ID client** e **Client secret**.

## 2. Compilare e avviare

Il progetto è firmato con il team dell'autore. Per compilarlo con il tuo, sostituisci `X5GCB9AMNH` con il tuo Team ID e `com.luigiquitadamo` con un identificativo tuo in questi file:

- `tools/gen_project.py`
- `TasksBridge.entitlements` e `TasksBridgeWidgets.entitlements`
- `Shared/Agenda.swift`
- `Info.plist` e `tools/install.sh` (solo l'identificativo)

Poi rigenera il progetto e installa l'app in `/Applications`:

```bash
python3 tools/gen_project.py
```

```bash
tools/install.sh
```

Usa `install.sh` anche per gli aggiornamenti: lascia registrata una sola copia dell'app. Con due copie macOS può smettere di mostrare il widget.

## 3. Primo avvio

1. macOS chiede l'accesso a **Promemoria** e al **Calendario**: consentilo. Al primo clic su un evento può chiedere anche il permesso di controllare Chrome.
2. Clicca l'icona nella barra dei menu → **Mostra TasksBridge**.
3. Incolla **Client ID** e **Client secret** e premi **Accedi con Google**.
4. Nel browser scegli il tuo account. Google mostra "Google non ha verificato questa app": è normale, perché l'app è tua. Premi **Avanzate → Vai a TasksBridge**, poi **Continua**.
5. Torna all'app: parte la prima sincronizzazione e le liste compaiono in Promemoria.
6. Per il widget, aggiungi **Agenda** dalla galleria dei widget. In quello di Promemoria, invece, scegli la lista **Tutti** o **Programmati** per vedere tutte le liste insieme, oppure una lista sola.

## Orari dei task (facoltativo, via server MCP)

La Google Tasks API (REST) dà solo la **data** del task: l'orario programmato e la "scadenza" (deadline) si perdono, e i promemoria restano giornalieri. Il server MCP ufficiale di Google Tasks (`tasksmcp.googleapis.com`) espone invece `scheduledDate` e `scheduledTime`. TasksBridge può leggerli con una seconda connessione, **in sola lettura e del tutto facoltativa**: senza, tutto funziona come prima.

Come si attiva:

1. Nel progetto Google Cloud, **API e servizi → Libreria**: cerca `tasksmcp.googleapis.com` e premi **Abilita**.
2. **Google Auth Platform → Client → Crea client**: tipo **App desktop**, nome per esempio `TasksBridge MCP`, e attiva l'opzione **«Use this client for an AI-powered agent»**. I client senza questa opzione vengono bloccati sugli endpoint MCP, e Google consiglia client separati per i flussi agent e non-agent: per questo non si riusa il client principale.
3. Nelle impostazioni di TasksBridge, sezione **Orari dei task (facoltativo)**: incolla ID client e secret del nuovo client e premi **Accedi per gli orari**. L'accesso chiede solo lo scope in sola lettura `tasks.readonly`; credenziali e token restano nel Portachiavi, separati da quelli principali.

Come funziona, e i limiti:

- La REST resta la fonte di verità per identità, stato, completamenti e liste. Il server MCP serve solo ad arricchire gli orari: i suoi ID non sono intercambiabili con quelli REST, quindi un task MCP viene abbinato a uno REST solo in modo univoco (link identico, oppure titolo+data+stato unici da entrambi i lati; dall'abbinamento successivo si riusa l'ID MCP registrato). Gli abbinamenti ambigui vengono saltati e scritti nel log, mai indovinati: nessun duplicato, al massimo un orario mancante.
- Se MCP non è configurato o la chiamata fallisce, la sincronizzazione è identica a prima e gli orari già noti non vengono cancellati. Se il server chiede un'approvazione interattiva durante una sincronizzazione in background, l'arricchimento fallisce e si ricade sui soli dati REST.
- La **deadline** (`deadlineDate`) non viene mappata: Promemoria ha una sola data di scadenza, e quella usata resta la data programmata.
- Il widget Agenda continua a mostrare i task come giornalieri; l'orario compare in Promemoria.

## Note

- Senza la connessione MCP, la Google Tasks API dà solo la **data** del task, non l'orario e non la "scadenza" (deadline). I promemoria sono quindi giornalieri.
- Le liste disattivate nelle impostazioni vengono tolte da Promemoria. Su Google non cambia nulla.
- Se cancelli un promemoria creato dall'app, ricompare al giro successivo: per farlo sparire, cancella il task su Google.
- Lo stato della sincronizzazione è in `~/Library/Application Support/TasksBridge/state.json`. Le credenziali sono nel Portachiavi.

## Privacy

L'app non raccoglie né invia dati a terzi: [informativa sulla privacy](https://lk024.github.io/tasksbridge/privacy.html). `index.html` e `privacy.html` in questa cartella sono le pagine di quel sito.

Progetto indipendente, non affiliato a Google né ad Apple.

## Licenza

[MIT](LICENSE): puoi usare, modificare e ridistribuire il codice, mantenendo la nota di copyright.
