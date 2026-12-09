// Settings, as the Mac app's SettingsView: market, price source and
// Battle.net keys, the account, the game and the addon, notifications
// outside the app, strategy, score, fees, the app itself, local data,
// version, legal. Credentials and channel addresses go to Windows'
// Credential Manager through the app layer and never come back here.

import type { ComponentChildren } from "preact";
import { useEffect, useState } from "preact/hooks";
import { Check, CircleCheck, Copy, FolderOpen, KeyRound, OctagonX } from "lucide-preact";
import { call } from "../bridge";
import { L } from "../i18n";
import * as Fmt from "../format";
import { act, store, useLoad, useStore } from "../store";
import { engine, type AddonDiagnosticsInfo, type AppSettings, type UpdateInfo } from "../generated/engine";
import { Panel, Select, Spinner, Toggle } from "../components/ui";

function Section(p: { title: string; children: ComponentChildren }) {
  return (
    <Panel title={p.title} style={{ maxWidth: "860px" }}>
      {p.children}
    </Panel>
  );
}

function Field(p: { label: ComponentChildren; children: ComponentChildren; detail?: ComponentChildren }) {
  return (
    <div class="row" style={{ alignItems: "center", gap: "16px", minHeight: "32px" }}>
      <div class="grow">
        <div>{p.label}</div>
        {p.detail && <div class="caption">{p.detail}</div>}
      </div>
      <div class="row" style={{ gap: "8px" }}>
        {p.children}
      </div>
    </div>
  );
}

function Note(p: { children: ComponentChildren; color?: string }) {
  return (
    <div class="caption" style={p.color ? { color: p.color } : undefined}>
      {p.children}
    </div>
  );
}

function Slider(p: { label: string; value: number; min: number; max: number; step?: number; onChange: (v: number) => void }) {
  return (
    <Field label={p.label}>
      <input type="range" min={p.min} max={p.max} step={p.step ?? 0.01} value={p.value} style={{ width: "220px", accentColor: "var(--gold)" }} onInput={(e) => p.onChange(Number((e.target as HTMLInputElement).value))} />
      <span class="num" style={{ width: "48px" }}>
        {Fmt.ratio(p.value)}
      </span>
    </Field>
  );
}

function Stepper(p: { label: string; value: number; min: number; max: number; step: number; onChange: (v: number) => void }) {
  const clamp = (v: number) => Math.min(p.max, Math.max(p.min, v));
  return (
    <Field label={p.label}>
      <div class="segmented">
        <button onClick={() => p.onChange(clamp(p.value - p.step))} aria-label="−">
          −
        </button>
        <button onClick={() => p.onChange(clamp(p.value + p.step))} aria-label="+">
          +
        </button>
      </div>
    </Field>
  );
}

const same = (a: AppSettings | null, b: AppSettings | null | undefined) => JSON.stringify(a) === JSON.stringify(b);

export function SettingsPage() {
  const { app, nav } = useStore();
  const [draft, setDraft] = useState<AppSettings | null>(app?.settings ?? null);
  const [clientId, setClientId] = useState("");
  const [clientSecret, setClientSecret] = useState("");
  const [savedId, setSavedId] = useState<string | null>(null);
  const [discord, setDiscord] = useState("");
  const [ntfy, setNtfy] = useState("");
  const [channels, setChannels] = useState(0);
  const [channelsSaved, setChannelsSaved] = useState(false);
  const stats = useLoad(() => engine.databaseStats(), [], { quiet: true });
  const diagnostics = useLoad(() => engine.addonDiagnostics(), [], { quiet: true });
  const redirect = useLoad(() => engine.battlenetRedirectUri(), [], { quiet: true });

  useEffect(() => {
    if (!draft && app?.settings) setDraft(app.settings);
  }, [app?.settings]);
  useEffect(() => {
    void call<string | null>("app.credentials_id").then(setSavedId).catch(() => undefined);
    void call<number>("app.channels").then(setChannels).catch(() => undefined);
  }, [app?.has_credentials, app?.revision]);

  if (!app || !draft) return <div class="page" />;
  const set = (patch: Partial<AppSettings>) => setDraft({ ...draft, ...patch });
  const dirty = !same(draft, app.settings);
  const apply = () =>
    void act(async () => {
      await call("app.save_settings", { settings: draft });
      await call("app.refresh", { force: false });
    });
  const Apply = () => (
    <div class="row" style={{ justifyContent: "flex-end" }}>
      <button class="btn primary" disabled={!dirty} onClick={apply}>
        {L("Applica", "Apply")}
      </button>
    </div>
  );

  const addonStatus = (() => {
    switch (app.addon_status) {
      case "current":
        return L("installato e aggiornato", "installed and up to date");
      case "outdated":
        return L("da aggiornare", "out of date");
      case "missing":
        return L("non installato: premi Installa", "not installed: press Install");
      default:
        return L("da controllare", "not checked yet");
    }
  })();
  const syncDetail = !app.wow_folder
    ? L("Scegli prima la cartella _forever_.", "Choose the _forever_ folder first.")
    : !app.last_game_sync
      ? L("In attesa del primo salvataggio del gioco (logout o /reload).", "Waiting for the game's first save (logout or /reload).")
      : L(`Ultimo salvataggio del gioco importato: ${Fmt.date(app.last_game_sync)}.`, `Last game save imported: ${Fmt.date(app.last_game_sync)}.`);

  return (
    <div class="page">
      <Section title={L("Mercato", "Market")}>
        <Field label={L("Regione", "Region")}>
          <Select
            value={draft.region}
            width={200}
            options={[
              { value: "eu", label: "Europa (EU)" },
              { value: "us", label: "Americhe (US)" },
              { value: "kr", label: "Korea (KR)" },
              { value: "tw", label: "Taiwan (TW)" },
            ]}
            onChange={(region) => set({ region })}
          />
        </Field>
        <Field label="Ruleset">
          <Select
            value={draft.ruleset}
            width={200}
            options={["normal", "pvp", "rp", "rp-pvp"].map((r) => ({ value: r, label: Fmt.ruleset(r) }))}
            onChange={(ruleset) => set({ ruleset })}
          />
        </Field>
        <Field label={L("Casa d'aste", "Auction house")}>
          <Select
            value={draft.house}
            width={200}
            options={[
              { value: "alliance", label: L("Alleanza", "Alliance") },
              { value: "horde", label: L("Orda", "Horde") },
              { value: "neutral", label: L("Blackwater (neutrale)", "Blackwater (neutral)") },
            ]}
            onChange={(house) => set({ house })}
          />
        </Field>
        <Apply />
      </Section>

      <Section title={L("Fonte dei prezzi", "Price source")}>
        <Field label={L("Fonte", "Source")}>
          <Select
            value={draft.source}
            width={420}
            options={[
              { value: "auto", label: L("Automatica (Umbral Market: volumi e storico subito)", "Automatic (Umbral Market: volumes and history at once)") },
              { value: "blizzard", label: "Blizzard API" },
              { value: "umbral", label: "Umbral Market" },
            ]}
            onChange={(source) => set({ source })}
          />
        </Field>
        <Note>
          {L(
            "Umbral Market non richiede chiavi: prezzi orari, volumi di vendita stimati (TradeSkillMaster), variazioni e 90 giorni di storico. Con le credenziali Battle.net l'app collega l'account e scansiona ogni ora anche le aste ufficiali della tua casa: confrontando una scansione con la precedente ricava le vendite reali, che dopo 6 ore si affiancano alle stime TSM e dopo 3 giorni le sostituiscono. Scegliendo Blizzard API anche i prezzi arrivano dalle aste ufficiali.",
            "Umbral Market needs no key: hourly prices, estimated sales volumes (TradeSkillMaster), changes and 90 days of history. With Battle.net credentials the app links the account and also scans your house's official auctions every hour: comparing each scan with the previous one it derives real sales, which join the TSM estimates after 6 hours and replace them after 3 days. With Blizzard API the prices come from the official auctions too.",
          )}
        </Note>
        {app.has_credentials ? (
          <Field
            label={
              <span class="row profit" style={{ gap: "6px" }}>
                <KeyRound size={15} />
                {L("Credenziali Battle.net in Gestione credenziali di Windows", "Battle.net credentials in Windows Credential Manager")}
              </span>
            }
            detail={savedId ? `Client ID ${savedId.slice(0, 6)}…` : undefined}
          >
            <button class="btn danger" onClick={() => void act(() => call("app.delete_credentials"))}>
              {L("Rimuovi", "Remove")}
            </button>
          </Field>
        ) : (
          <>
            <div class="row">
              <input type="text" placeholder="Client ID" value={clientId} class="grow" onInput={(e) => setClientId((e.target as HTMLInputElement).value)} />
              <input type="password" placeholder="Client Secret" value={clientSecret} class="grow" onInput={(e) => setClientSecret((e.target as HTMLInputElement).value)} />
            </div>
            <div class="row">
              <a onClick={() => void call("app.open_url", { url: "https://develop.battle.net/access/clients" })}>{L("Crea un client su develop.battle.net", "Create a client at develop.battle.net")}</a>
              <div class="grow" />
              <button
                class="btn primary"
                disabled={!clientId || !clientSecret}
                onClick={() =>
                  void act(async () => {
                    await call("app.save_credentials", { client_id: clientId, client_secret: clientSecret });
                    setClientId("");
                    setClientSecret("");
                  })
                }
              >
                {L("Salva in modo sicuro", "Save securely")}
              </button>
            </div>
            <Note>
              {L(
                "Le credenziali sono tue e restano solo in Gestione credenziali di Windows: non vengono mai scritte nel database, nei log o inviate altrove che a oauth.battle.net. Nessuna password Battle.net è richiesta.",
                "The credentials are yours and stay only in Windows Credential Manager: never written to the database or logs, never sent anywhere but oauth.battle.net. No Battle.net password is ever asked.",
              )}
            </Note>
          </>
        )}
      </Section>

      <Section title={L("Account Battle.net", "Battle.net account")}>
        <Note>
          {L(
            "Collega l'account per vedere subito tutti i tuoi personaggi, con livelli, professioni e ricette conosciute, anche quelli con cui non hai ancora giocato con l'addon. Oro, borse e aste arrivano dall'addon.",
            "Link your account to see all your characters right away, with levels, professions and known recipes, including those you have not played with the addon yet. Gold, bags and auctions come from the addon.",
          )}
        </Note>
        <Field label={L("URL di reindirizzamento", "Redirect URL")}>
          <code class="selectable">{redirect.data ?? "…"}</code>
          <button class="btn icon" title={L("Copia", "Copy")} onClick={() => redirect.data && void navigator.clipboard.writeText(redirect.data).then(() => store.notice(L("Copiato.", "Copied.")))}>
            <Copy size={15} />
          </button>
        </Field>
        <Note>{L('Una sola volta: aggiungi questo URL tra i "Redirect URLs" del tuo client su develop.battle.net.', 'Once: add this URL to the "Redirect URLs" of your client at develop.battle.net.')}</Note>
        <div class="row">
          {app.linking_battlenet ? (
            <>
              <Spinner />
              <span class="muted">{L("In attesa del login nel browser…", "Waiting for the login in the browser…")}</span>
              <div class="grow" />
              <button class="btn" onClick={() => void call("app.cancel_link")}>
                {L("Annulla", "Cancel")}
              </button>
            </>
          ) : (
            <>
              <button class="btn primary" disabled={!app.has_credentials || app.demo} onClick={() => void act(() => call("app.link_battlenet"))}>
                {L("Collega account Battle.net", "Link Battle.net account")}
              </button>
              <button class="btn" disabled={!app.has_credentials || app.demo} onClick={() => void act(() => call("app.sync_profiles"))}>
                {L("Aggiorna profili", "Refresh profiles")}
              </button>
            </>
          )}
        </div>
        <Note>
          {L(
            "Il login avviene sul sito di Blizzard: l'app non vede mai la tua password. Riceve un permesso di sola lettura del profilo WoW, usato una volta per l'elenco dei personaggi e poi scartato; i profili si aggiornano in seguito con le tue credenziali API, ogni sei ore. I dati del profilo scadono dopo 30 giorni senza aggiornamento, come richiedono i termini Blizzard.",
            "You log in on Blizzard's site: the app never sees your password. It receives read-only access to your WoW profile, used once for the character list and then discarded; profiles then refresh with your API credentials every six hours. Profile data expires after 30 days without a refresh, as Blizzard's terms require.",
          )}
        </Note>
      </Section>

      <Section title="World of Warcraft">
        <Field label={L("Cartella _forever_", "_forever_ folder")} detail={<span class="selectable">{app.wow_folder ?? L("non scelta", "not chosen")}</span>}>
          <button class="btn" onClick={() => void act(() => call("app.detect_game_folder"))} title={L("Cerca il gioco dove si installa di solito", "Look for the game where it is usually installed")}>
            {L("Trova", "Find")}
          </button>
          <button class="btn" onClick={() => void act(() => call("app.choose_game_folder"))}>
            <FolderOpen size={15} />
            {L("Scegli…", "Choose…")}
          </button>
        </Field>
        {app.wow_folder && (
          <Field label="Addon">
            <span style={{ color: app.addon_status === "current" ? "var(--profit)" : "var(--caution)" }}>{addonStatus}</span>
          </Field>
        )}
        <Field label={L("Sincronizza automaticamente col gioco", "Sync with the game automatically")} detail={syncDetail}>
          <Toggle checked={app.auto_sync} onChange={(on) => void act(() => call("app.set_auto_sync", { on }))} />
        </Field>
        <div class="row wrap">
          <button class="btn" disabled={!app.wow_folder} onClick={() => void act(() => call("app.install_addon"))}>
            {L("Installa / aggiorna l'addon", "Install / update the addon")}
          </button>
          <button class="btn" disabled={!app.wow_folder} onClick={() => void act(() => call("app.import_game"))}>
            {L("Importa ora", "Import now")}
          </button>
          <button class="btn" disabled={!app.wow_folder || app.demo} onClick={() => void act(() => call("app.export_addon_data", { character_id: null }))}>
            {L("Esporta ora", "Export now")}
          </button>
        </div>
        <AddonHealth d={diagnostics.data ?? null} hasFolder={!!app.wow_folder} built={app.addon_build} versionLine={`${app.app_version} (build ${app.build})${app.commit ? ` · ${app.commit}` : ""}`} />
        <Note>
          {L(
            "L'addon registra i tuoi dati in gioco; il client li scrive su disco al logout o con /reload. Con la sincronizzazione automatica l'app li importa appena il gioco li salva e prepara Data/AppData.lua nella cartella dell'addon (prezzi nei tooltip, lista della spesa, vendite, craft e percorsi), anche dopo ogni aggiornamento del mercato: in gioco basta /reload. L'addon si aggiorna da solo quando aggiorni l'app. L'app non scrive mai i SavedVariables.",
            "The addon records your data in game; the client writes it to disk at logout or /reload. With automatic sync the app imports it as soon as the game saves it and prepares Data/AppData.lua in the addon folder (tooltip prices, shopping list, posts, crafts and routes), also after every market refresh: in game, /reload is enough. The addon updates itself when you update the app. The app never writes SavedVariables.",
          )}
        </Note>
      </Section>

      <Section title={L("Notifiche fuori dall'app", "Notifications outside the app")}>
        <Note>
          {L(
            "Le aste superate, i cooldown pronti, le occasioni e le soglie dei tuoi oggetti arrivano anche sul telefono o su Discord, una volta sola per avviso. L'app li invia direttamente, senza server intermedi.",
            "Undercut auctions, ready cooldowns, bargains and your item thresholds also reach your phone or Discord, once per alert. The app sends them directly, with no server in between.",
          )}
        </Note>
        {[
          { title: "Discord webhook", value: discord, set: setDiscord, prompt: "https://discord.com/api/webhooks/…" },
          { title: "ntfy", value: ntfy, set: setNtfy, prompt: "https://ntfy.sh/" + L("argomento-segreto", "secret-topic") },
        ].map((c) => (
          <div class="row" key={c.title}>
            <span style={{ width: "130px" }}>{c.title}</span>
            <input type="password" class="grow" placeholder={c.prompt} value={c.value} onInput={(e) => c.set((e.target as HTMLInputElement).value)} />
            <button class="btn" disabled={!c.value.startsWith("https://")} onClick={() => void act(() => call("app.test_channel", { url: c.value }))}>
              {L("Prova", "Test")}
            </button>
          </div>
        ))}
        <div class="row">
          <button
            class="btn primary"
            onClick={() =>
              void act(async () => {
                await call("app.save_channels", { urls: [discord, ntfy] });
                setChannelsSaved(true);
                setChannels(await call<number>("app.channels"));
              })
            }
          >
            {L("Salva in modo sicuro", "Save securely")}
          </button>
          {channelsSaved && (
            <span class="row profit" style={{ gap: "4px" }}>
              <Check size={15} />
              {L("Salvato", "Saved")}
            </span>
          )}
          {!channelsSaved && channels > 0 && <span class="caption">{L(`${channels} indirizzi salvati (non vengono mostrati).`, `${channels} addresses saved (not shown).`)}</span>}
          <div class="grow" />
          <a onClick={() => void call("app.open_url", { url: "https://ntfy.sh" })}>{L("Cos'è ntfy", "What is ntfy")}</a>
        </div>
        <Note>
          {L(
            "Gli indirizzi restano in Gestione credenziali di Windows: chi conosce un webhook può scriverci. Per ntfy scegli un argomento lungo e difficile da indovinare, poi iscriviti dall'app ntfy sul telefono.",
            "The addresses stay in Windows Credential Manager: whoever knows a webhook can post to it. For ntfy pick a long, hard-to-guess topic, then subscribe from the ntfy app on your phone.",
          )}
        </Note>
      </Section>

      <Section title={L("Strategia", "Strategy")}>
        <Field label={L("Prezzo di vendita", "Sale price")}>
          <Select
            value={draft.sell_strategy}
            width={320}
            options={[
              { value: "conservative", label: L("Prudente (min tra sottoquota e mercato)", "Conservative (min of undercut and market)") },
              { value: "undercut_min", label: L("Sottoquota il minimo", "Undercut the minimum") },
              { value: "market_value", label: L("Valore di mercato", "Market value") },
            ]}
            onChange={(sell_strategy) => set({ sell_strategy })}
          />
        </Field>
        <Field label={L("Durata delle aste", "Listing duration")}>
          <Select
            value={draft.listing_duration}
            width={120}
            options={[
              { value: "short", label: "2 h" },
              { value: "medium", label: "8 h" },
              { value: "long", label: "24 h" },
            ]}
            onChange={(listing_duration) => set({ listing_duration })}
          />
        </Field>
        <Slider label={L("Quota del volume giornaliero", "Share of daily volume")} value={draft.market_share} min={0.02} max={0.5} onChange={(market_share) => set({ market_share })} />
        <Slider label={L("Riserva di oro mai spesa", "Gold reserve never spent")} value={draft.planner_reserve} min={0} max={0.8} onChange={(planner_reserve) => set({ planner_reserve })} />
        <Slider label={L("Sconto minimo per un'occasione", "Minimum bargain discount")} value={draft.flip_min_discount} min={0.05} max={0.6} onChange={(flip_min_discount) => set({ flip_min_discount })} />
        <Stepper
          label={L(`Craft massimi per ricetta: ${draft.planner_max_crafts}`, `Max crafts per recipe: ${draft.planner_max_crafts}`)}
          value={draft.planner_max_crafts}
          min={1}
          max={500}
          step={1}
          onChange={(planner_max_crafts) => set({ planner_max_crafts })}
        />
        <Apply />
      </Section>

      <Section title={L("Punteggio delle operazioni tra mercati", "Score of the trades between markets")}>
        <Slider label={L("Margine", "Margin")} value={draft.score_margin} min={0} max={1} onChange={(score_margin) => set({ score_margin })} />
        <Slider label={L("Resa al giorno", "Return a day")} value={draft.score_daily_return} min={0} max={1} onChange={(score_daily_return) => set({ score_daily_return })} />
        <Slider label={L("Liquidità", "Liquidity")} value={draft.score_liquidity} min={0} max={1} onChange={(score_liquidity) => set({ score_liquidity })} />
        <Slider label={L("Affidabilità dei dati", "Data confidence")} value={draft.score_confidence} min={0} max={1} onChange={(score_confidence) => set({ score_confidence })} />
        <Slider label={L("Tempo di vendita", "Time to sell")} value={draft.score_time} min={0} max={1} onChange={(score_time) => set({ score_time })} />
        <Slider label={L("Stabilità del prezzo", "Price stability")} value={draft.score_stability} min={0} max={1} onChange={(score_stability) => set({ score_stability })} />
        <Slider label={L("Spazio nel mercato", "Room in the market")} value={draft.score_room} min={0} max={1} onChange={(score_room) => set({ score_room })} />
        <Note>
          {L(
            "Sono proporzioni: il punteggio le riporta a 100 in tutto, quindi conta quanto pesa una voce rispetto alle altre. Tutte a zero: i valori predefiniti (20, 20, 20, 15, 10, 5, 10).",
            "They are proportions: the score brings them to 100 in all, so what counts is how much one weighs against the others. All at zero: the defaults (20, 20, 20, 15, 10, 5, 10).",
          )}
        </Note>
        <Apply />
      </Section>

      <Section title={L("Commissioni d'asta", "Auction fees")}>
        <Stepper
          label={L(`Taglio fazione: ${Fmt.percent(draft.faction_cut_bps / 100, false)}`, `Faction cut: ${Fmt.percent(draft.faction_cut_bps / 100, false)}`)}
          value={draft.faction_cut_bps}
          min={0}
          max={5000}
          step={50}
          onChange={(faction_cut_bps) => set({ faction_cut_bps })}
        />
        <Stepper
          label={L(`Taglio Blackwater: ${Fmt.percent(draft.neutral_cut_bps / 100, false)}`, `Blackwater cut: ${Fmt.percent(draft.neutral_cut_bps / 100, false)}`)}
          value={draft.neutral_cut_bps}
          min={0}
          max={5000}
          step={50}
          onChange={(neutral_cut_bps) => set({ neutral_cut_bps })}
        />
        <Note>
          {L(
            "Valori dal client di Forever: 5% sulle case di fazione, 15% a Blackwater; deposito 5/20/60% del prezzo del mercante per 2/8/24 ore. Correggili se Blizzard li cambia.",
            "Values from the Forever client: 5% on faction houses, 15% at Blackwater; deposit 5/20/60% of the vendor price for 2/8/24 hours. Correct them if Blizzard changes them.",
          )}
        </Note>
        <Apply />
      </Section>

      <Section title="App">
        <Field label={L("Lingua", "Language")}>
          <Select
            value={draft.language}
            width={160}
            options={[
              { value: "it", label: "Italiano" },
              { value: "en", label: "English" },
            ]}
            onChange={(language) => set({ language })}
          />
        </Field>
        <Field label={L("Aspetto", "Appearance")}>
          <Select
            value={nav.appearance}
            width={160}
            options={[
              { value: "dark", label: L("Scuro", "Dark") },
              { value: "light", label: L("Chiaro", "Light") },
              { value: "system", label: L("Sistema", "System") },
            ]}
            onChange={(appearance) => store.setNav({ appearance })}
          />
        </Field>
        <Stepper
          label={L(`Aggiorna ogni ${draft.refresh_interval_minutes} minuti`, `Refresh every ${draft.refresh_interval_minutes} minutes`)}
          value={draft.refresh_interval_minutes}
          min={15}
          max={1440}
          step={15}
          onChange={(refresh_interval_minutes) => set({ refresh_interval_minutes })}
        />
        <Stepper
          label={L(`Conserva ${draft.history_days} giorni di storico`, `Keep ${draft.history_days} days of history`)}
          value={draft.history_days}
          min={7}
          max={400}
          step={1}
          onChange={(history_days) => set({ history_days })}
        />
        {draft.history_days > 30 && (
          <Note color="var(--caution)">
            {L(
              "Oltre 30 giorni: i dati di mercato derivano dall'API Blizzard, i cui termini ne limitano la conservazione a 30 giorni. Lascia 30 se distribuisci l'app.",
              "Beyond 30 days: market data derives from the Blizzard API, whose terms limit retention to 30 days. Keep 30 if you distribute the app.",
            )}
          </Note>
        )}
        <Field label={L("Notifiche per occasioni e soglie", "Notifications for bargains and thresholds")}>
          <Toggle checked={draft.notifications} onChange={(notifications) => set({ notifications })} />
        </Field>
        {app.autostart !== null && (
          <Field
            label={L("Avvia con Windows", "Start with Windows")}
            detail={L(
              "L'app parte ridotta nell'area di notifica e tiene aggiornati prezzi e addon mentre giochi. Chiudendo la finestra resta lì; per uscire usa Esci dal menu dell'icona.",
              "The app starts minimized to the notification area and keeps prices and the addon up to date while you play. Closing the window keeps it there; to quit, use Quit in the icon's menu.",
            )}
          >
            <Toggle checked={!!app.autostart} onChange={(on) => void act(() => call("app.set_autostart", { on }))} />
          </Field>
        )}
        <Field label={L("Modalità demo (dati fittizi)", "Demo mode (fictional data)")}>
          <Toggle checked={app.demo} onChange={(on) => void act(() => call("app.set_demo", { on }))} />
        </Field>
        <Apply />
      </Section>

      <Section title={L("Dati locali", "Local data")}>
        {(stats.data ?? []).map((t) => (
          <div class="row" key={t.table}>
            <code class="grow">{t.table}</code>
            <span class="num muted">{t.rows}</span>
          </div>
        ))}
        <div class="row">
          <button class="btn" onClick={() => void act(() => call("app.maintenance"))}>
            {L("Manutenzione", "Maintenance")}
          </button>
          <button class="btn" onClick={() => void act(() => call("app.show_data_folder"))}>
            {L("Mostra in Esplora file", "Show in File Explorer")}
          </button>
        </div>
        <Note>
          {L(
            "Tutto resta su questo PC. Nessuna telemetria. I dati ottenuti dall'API Blizzard vengono cancellati dopo 30 giorni, come richiesto dai termini di Blizzard.",
            "Everything stays on this PC. No telemetry. Data obtained from the Blizzard API is deleted after 30 days, as Blizzard's terms require.",
          )}
        </Note>
      </Section>

      <Section title={L("Versione e aggiornamenti", "Version and updates")}>
        <Field label={L("Versione", "Version")}>
          <span class="selectable">
            {app.app_version} (build {app.build}){app.commit ? ` · ${app.commit}` : ""}
          </span>
        </Field>
        <UpdateBox />
      </Section>

      <Section title={L("Note legali e fonti", "Legal and sources")}>
        <div class="caption" style={{ color: "var(--text)" }}>
          {L(
            "Azeroth Capital è un progetto indipendente, non affiliato né approvato da Blizzard Entertainment. World of Warcraft è un marchio di Blizzard Entertainment, Inc.",
            "Azeroth Capital is an independent project, not affiliated with or endorsed by Blizzard Entertainment. World of Warcraft is a trademark of Blizzard Entertainment, Inc.",
          )}
        </div>
        <a class="caption" onClick={() => void call("app.open_url", { url: "https://umbralmarket.com/forever" })}>
          Data by Umbral Market
        </a>
        <Note>{L("Volumi di vendita stimati: TradeSkillMaster (tramite Umbral Market).", "Estimated sales volumes: TradeSkillMaster (through Umbral Market).")}</Note>
        <Note>
          {L(
            "Nessuna automazione: l'addon prepara acquisti, vendite e annullamenti, ma ognuno parte solo da un tuo clic, un'azione per clic.",
            "No automation: the addon prepares purchases, posts and cancellations, but each one starts only from your click, one action per click.",
          )}
        </Note>
        <Note>{L("Carattere Cinzel: SIL Open Font License. Icone: Lucide (ISC).", "Cinzel typeface: SIL Open Font License. Icons: Lucide (ISC).")}</Note>
      </Section>
    </div>
  );
}

/** The in-app update: the latest release against this app. */
function UpdateBox() {
  const { app } = useStore();
  const [info, setInfo] = useState<UpdateInfo | null>(app?.update ?? null);
  const [checking, setChecking] = useState(false);
  const check = () => {
    setChecking(true);
    void call<UpdateInfo>("app.check_update")
      .then(setInfo)
      .catch((e: Error) => store.fail(e.message))
      .finally(() => setChecking(false));
  };
  const available = app?.platform === "windows";
  return (
    <div class="col">
      <div class="row wrap">
        <button class="btn" disabled={checking} onClick={check}>
          {checking ? <Spinner /> : null}
          {L("Cerca aggiornamenti", "Check for updates")}
        </button>
        {info && !info.newer && <span class="profit">{L("È l'ultima versione.", "This is the latest version.")}</span>}
        {info?.newer && (
          <>
            <span class="gold strong">{L(`Disponibile la ${info.latest}.`, `Version ${info.latest} is available.`)}</span>
            <a onClick={() => void call("app.open_url", { url: info.page })}>{L("Novità", "What's new")}</a>
            {available && (
              <button class="btn primary" disabled={app?.updating} onClick={() => void act(() => call("app.install_update"))}>
                {app?.updating ? <Spinner /> : null}
                {L("Aggiorna ora", "Update now")}
              </button>
            )}
          </>
        )}
      </div>
      <Note>
        {L(
          "L'app controlla da sola una volta al giorno. «Aggiorna ora» scarica il programma d'installazione dell'ultima versione da GitHub, ne verifica l'impronta con l'elenco della versione, chiude l'app e avvia l'installazione. I tuoi dati restano.",
          "The app checks by itself once a day. “Update now” downloads the latest version's installer from GitHub, checks its fingerprint against the release's list, closes the app and starts the installation. Your data stays.",
        )}
      </Note>
    </div>
  );
}

function AddonHealth(p: { d: AddonDiagnosticsInfo | null; hasFolder: boolean; built: string | null; versionLine: string }) {
  const [open, setOpen] = useState(false);
  const d = p.d;
  if (!d || (d.total === 0 && d.errors.length === 0)) {
    return p.hasFolder ? (
      <Note>{L("L'addon fa l'autodiagnosi a ogni login: il rapporto arriva qui al primo /reload o logout.", "The addon runs its self-test at each login: the report arrives here at the first /reload or logout.")}</Note>
    ) : null;
  }
  const fine = d.passed === d.total && d.errors.length === 0;
  const report = () => {
    const at = d.selftest_at ? Fmt.date(d.selftest_at) : "?";
    const lines = [`Azeroth Capital ${p.versionLine}`, `addon ${d.addon_build ?? "?"} · self-test ${at} · ${d.passed}/${d.total}`];
    if (p.built && d.addon_build !== p.built) lines.push(`warning: report from an earlier addon, this app ships ${p.built}`);
    lines.push(...d.checks.map((c) => `${c.ok ? "OK" : "KO"} ${c.name}${c.detail ? ` — ${c.detail}` : ""}`));
    lines.push(...d.notes.map((n) => `note: ${n}`));
    lines.push(...d.errors.map((e) => `error ×${e.count}: ${e.message}`));
    return lines.join("\n");
  };
  return (
    <div class="well col">
      <button class="btn link" style={{ justifyContent: "space-between", width: "100%" }} onClick={() => setOpen(!open)}>
        <span style={{ color: "var(--text)" }}>{L("Stato dell'addon", "Addon health")}</span>
        <span style={{ color: fine ? "var(--profit)" : "var(--caution)" }}>
          {L(`${d.passed} su ${d.total} a posto`, `${d.passed} of ${d.total} fine`)}
          {d.errors.length ? L(` · ${d.errors.length} errori`, ` · ${d.errors.length} errors`) : ""} {open ? "▴" : "▾"}
        </span>
      </button>
      {open && (
        <div class="col" style={{ gap: "4px" }}>
          <Note>{L(`Autodiagnosi ${Fmt.age(d.selftest_at)}, addon ${d.addon_build ?? "?"}.`, `Self-test ${Fmt.age(d.selftest_at)}, addon ${d.addon_build ?? "?"}.`)}</Note>
          {p.built && d.addon_build !== p.built && (
            <Note color="var(--caution)">
              {L(
                `Rapporto di un addon precedente (questa app porta il ${p.built}): in gioco /reload, o chiudi e riapri il gioco se l'avviso in alto lo chiede.`,
                `Report from an earlier addon (this app ships ${p.built}): /reload in game, or restart the game if the banner above says so.`,
              )}
            </Note>
          )}
          {d.checks.map((c, i) => (
            <div key={i} class="row caption" style={{ gap: "6px", color: "var(--text)" }}>
              {c.ok ? <CircleCheck size={14} color="var(--profit)" /> : <OctagonX size={14} color="var(--loss)" />}
              {c.name}
              {c.detail ? ` — ${c.detail}` : ""}
            </div>
          ))}
          {d.notes.map((n, i) => (
            <code key={i} class="caption">
              · {n}
            </code>
          ))}
          {d.errors.map((e, i) => (
            <code key={i} class="caption selectable" style={{ color: "var(--loss)" }}>
              {Fmt.age(e.at)} ×{e.count}: {e.message}
            </code>
          ))}
          <div>
            <button class="btn small" onClick={() => void navigator.clipboard.writeText(report()).then(() => store.notice(L("Rapporto dell'addon copiato.", "Addon report copied.")))}>
              <Copy size={13} />
              {L("Copia il rapporto", "Copy the report")}
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
