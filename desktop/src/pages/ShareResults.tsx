// Sharing results: the question on Today (a card in the page, never a
// window over it), its switch in Settings › Data, and the words about what
// leaves the computer, said the same everywhere. Nothing is sent before a
// yes; the engine makes the card and sends it (crates/capital-engine/src/
// share.rs). When the question may be put is `asksToShare` (start.ts). The
// Mac app's Views/ShareResultsView.swift is the same.

import "./Dashboard.css";
import "./Connect.css";
import { useState } from "preact/hooks";
import { L, Lf } from "../i18n";
import * as Fmt from "../format";
import { act, store, useLoad, useStore } from "../store";
import { engine } from "../generated/engine";
import { Confirm, Dialog, Panel, SettingRow, SettingsGroup, Spinner, Toggle } from "../components/ui";
import { asksToShare } from "../start";

/** What leaves the computer, in one line. */
export const privacyTitle = () => L("Nulla esce dal tuo computer senza il tuo sì", "Nothing leaves your computer unless you say yes");

/** What that means, for a "?" or a note. */
export function privacyLines(): string[] {
  return [
    L(
      "L'app scarica prezzi, aggiornamenti e dati di gioco: in quelle richieste non c'è niente di tuo.",
      "The app downloads prices, updates and game data: those requests carry nothing of yours.",
    ),
    L(
      "Qualcosa di tuo esce solo dove lo accendi tu: l'account Battle.net che colleghi, le notifiche che imposti, i risultati che scegli di condividere.",
      "Something of yours goes out only where you switch it on: the Battle.net account you link, the notifications you set up, the results you choose to share.",
    ),
  ];
}

/** What a yes sends, in one sentence. */
const whatIsSent = () =>
  L(
    "Una volta al giorno l'app manda com'è andata rispetto a quanto aveva detto (farming, vendite, obiettivo), con la regione, il tipo di casa e il livello a fasce di cinque. Mai nomi, reame o l'oro che possiedi.",
    "Once a day the app sends how things went against what it had said (farming, sales, the goal), with the region, the kind of house and the level in bands of five. Never names, the realm or the gold you own.",
  );

/** How many cards the text of `share_preview` holds: what a yes would send now. */
const cardsIn = (text: string): number => (JSON.parse(text) as { cards: unknown[] }).cards.length;

/** Exactly what is sent, readable. */
function SentDialog(p: { onClose: () => void }) {
  const preview = useLoad(() => engine.sharePreview(), []);
  return (
    <Dialog onClose={p.onClose} wide>
      <h2>{L("Cosa viene mandato", "What is sent")}</h2>
      <div class="dx-callout">{whatIsSent()}</div>
      {preview.data !== undefined && cardsIn(preview.data) === 0 && (
        <div class="dx-callout">
          {L(
            "Per ora non c'è niente da mandare. Qui entra quello che giochi in questa settimana: sessioni di farming di almeno dieci minuti, aste finite, consigli seguiti, obiettivi conclusi.",
            "There is nothing to send for now. What you play this week goes in here: farming sessions of at least ten minutes, auctions that ended, advice you followed, goals that ended.",
          )}
        </div>
      )}
      {preview.data !== undefined ? <pre class="selectable error-detail-text cn-sent">{preview.data}</pre> : <Spinner />}
      <div class="row" style={{ justifyContent: "flex-end" }}>
        <button class="btn" autoFocus onClick={p.onClose}>
          {L("Chiudi", "Close")}
        </button>
      </div>
    </Dialog>
  );
}

/** The question, once: what it is for, what is sent, two equal answers. Never again after one of them. */
export function ShareCard() {
  const { app } = useStore();
  const status = useLoad(() => engine.shareStatus(), [], { quiet: true });
  const maybe = !!status.data?.open && !status.data.asked && !app?.demo;
  const cards = useLoad(async () => (maybe ? cardsIn(await engine.sharePreview()) : undefined), [maybe], { quiet: true });
  const [sent, setSent] = useState(false);
  if (!asksToShare(status.data, !!app?.demo, cards.data)) return null;
  const answer = async (yes: boolean) => {
    if (!(await act(() => engine.shareAnswer(yes)))) return;
    store.notice(yes ? L("Grazie. Lo spegni quando vuoi in Impostazioni › Dati.", "Thank you. You can switch it off in Settings › Data.") : L("Va bene, non lo chiederemo più.", "All right, we will not ask again."));
    status.reload();
  };
  return (
    <Panel title={L("Condividi i tuoi risultati?", "Share your results?")}>
      <div class="col" style={{ gap: "10px" }}>
        <div class="dx-callout">
          {L("I risultati veri dei giocatori servono a controllare e correggere i consigli, per tutti.", "Players' real results are what the advice is checked and corrected with, for everyone.")} {whatIsSent()}{" "}
          {L("Lo spegni quando vuoi, e puoi far cancellare tutto.", "You can switch it off at any time, and have everything deleted.")}
        </div>
        <div class="row wrap">
          <button class="btn cn-answer" onClick={() => void answer(true)}>
            {L("Condividi i miei risultati", "Share my results")}
          </button>
          <button class="btn cn-answer" onClick={() => void answer(false)}>
            {L("No, grazie", "No, thanks")}
          </button>
          <button class="btn link" onClick={() => setSent(true)}>
            {L("Vedi cosa viene mandato", "See what is sent")}
          </button>
        </div>
      </div>
      {sent && <SentDialog onClose={() => setSent(false)} />}
    </Panel>
  );
}

/** Settings › Data: the switch, what is sent, stop and delete. */
export function ShareGroup() {
  const { app } = useStore();
  const status = useLoad(() => engine.shareStatus(), [], { quiet: true });
  const [sent, setSent] = useState(false);
  const [asking, setAsking] = useState(false);
  const s = status.data;
  const usable = !!s && !app?.demo && (s.open || s.on);
  const change = (fn: () => Promise<unknown>) => void act(fn).then(() => status.reload());
  let helper: string;
  if (app?.demo) helper = L("Non disponibile nella demo.", "Not available in the demo.");
  else if (!s?.open) helper = s?.on ? L("Il sito al momento non prende risultati: non viene mandato niente.", "The site is not taking results at the moment: nothing is sent.") : L("Non ancora disponibile: non viene mandato niente.", "Not available yet: nothing is sent.");
  else if (s.on) helper = s.last_sent !== null ? Lf("Ultimo invio: {age}.", "Last sent: {age}.", { age: Fmt.age(s.last_sent) }) : L("Il primo invio parte entro un giorno.", "The first one goes within a day.");
  else helper = L("Spento: non viene mandato niente.", "Off: nothing is sent.");
  return (
    <SettingsGroup title={L("I tuoi risultati", "Your results")} help={[privacyTitle() + ".", ...privacyLines(), whatIsSent()]}>
      <SettingRow label={L("Condividi i miei risultati", "Share my results")} helper={helper}>
        <Toggle checked={!!s?.on} disabled={!usable} onChange={(on) => change(() => engine.shareAnswer(on))} />
      </SettingRow>
      {usable && (
        <SettingRow label={L("Cosa viene mandato", "What is sent")} helper={L("Il testo esatto, prima di dire di sì.", "The exact text, before you say yes.")}>
          <button class="btn" onClick={() => setSent(true)}>
            {L("Vedi cosa viene mandato", "See what is sent")}
          </button>
        </SettingRow>
      )}
      {!!s && !app?.demo && (s.on || s.cards > 0) && (
        <SettingRow label={L("Ferma e cancella", "Stop and delete")} helper={L("Spegne la condivisione e chiede al sito di cancellare quello che hai mandato.", "Turns sharing off and asks the site to delete what you sent.")}>
          <button class="btn destructive" onClick={() => setAsking(true)}>
            {L("Ferma e cancella i miei risultati", "Stop and delete my results")}
          </button>
        </SettingRow>
      )}
      {sent && <SentDialog onClose={() => setSent(false)} />}
      {asking && (
        <Confirm
          title={L("Fermare e cancellare i tuoi risultati?", "Stop and delete your results?")}
          body={L("Non viene mandato più niente e il sito cancella quello che ha ricevuto da te. I dati sul tuo computer restano.", "Nothing more is sent and the site deletes what it received from you. The data on your computer stay.")}
          confirm={L("Ferma e cancella i miei risultati", "Stop and delete my results")}
          onConfirm={() => change(() => engine.shareDelete())}
          onClose={() => setAsking(false)}
        />
      )}
    </SettingsGroup>
  );
}
