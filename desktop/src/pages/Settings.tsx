// Settings, as the Mac app's SettingsView: a strip with four states (prices,
// game, addon, Battle.net) above seven tabs: General, Game and addon,
// Strategy, Data, Battle.net, Notifications, About. Every choice is saved
// when it is made, merged onto the app's current settings; only secrets
// (Battle.net keys, notification addresses) have their own save button.
// Credentials and channel addresses go to Windows' Credential Manager
// through the app layer and never come back here (channels only masked).

import "./Settings.css";
import { useEffect, useState } from "preact/hooks";
import { CircleCheck, Copy, ExternalLink, FolderOpen, Lock, OctagonX } from "lucide-preact";
import { call } from "../bridge";
import { L, lang, languageChoices, Lf } from "../i18n";
import * as Fmt from "../format";
import { act, market, store, useLoad, useStore, type AppState } from "../store";
import { useDashboard } from "../dashboard";
import { ShareGroup, privacyLines, privacyTitle } from "./ShareResults";
import { engine, type AddonDiagnosticsInfo, type AppSettings, type BackupEntryInfo, type BacktestReport, type CalibrationInfo, type CharacterSummary, type Dashboard, type LivesHorizonInfo, type MarketId, type UpdateInfo } from "../generated/engine";
import { Confirm, Disclosure, NumberField, Segmented, Select, SettingRow, SettingsGroup, SliderField, Spinner, StatusChip, Tabs, Toggle, ToneIcon, type Tone, link } from "../components/ui";

type Tab = "generale" | "gioco" | "strategia" | "dati" | "battlenet" | "notifiche" | "info";
const TABS: Tab[] = ["generale", "gioco", "strategia", "dati", "battlenet", "notifiche", "info"];

function tabName(t: Tab): string {
  switch (t) {
    case "generale":
      return L("Generale", "General");
    case "gioco":
      return L("Gioco e addon", "Game & addon");
    case "strategia":
      return L("Strategia", "Strategy");
    case "dati":
      return L("Dati", "Data");
    case "battlenet":
      return "Battle.net";
    case "notifiche":
      return L("Notifiche", "Notifications");
    default:
      return "Info";
  }
}

/** Why a control is disabled, in place of its helper. */
const NEEDS_FOLDER = () =>
  store.app?.folder_away
    ? L("La cartella del gioco non si trova: collega il suo disco, o sceglila di nuovo.", "The game's folder is not there: connect its disk, or choose it again.")
    : L("Scegli prima la cartella del gioco.", "Choose the game folder first.");
const NEEDS_KEYS = () => L("Salva prima le chiavi API.", "Save the API keys first.");
const NOT_IN_DEMO = () => L("Non disponibile nella demo.", "Not available in the demo.");

/** How long data from Blizzard's API is kept. */
const BLIZZARD_30 = () =>
  L("I dati ottenuti dall'API Blizzard vengono cancellati dopo 30 giorni, come richiesto dai termini di Blizzard.", "Data obtained from the Blizzard API is deleted after 30 days, as Blizzard's terms require.");

const save = (patch: Partial<AppSettings>, opts?: { refresh?: boolean }) => void store.saveSettings(patch, opts);

/** The latest time a character's Battle.net profile was read. */
function linkedAt(chars: CharacterSummary[] | undefined): number | null {
  const times = (chars ?? []).map((c) => c.profile_synced_at).filter((t): t is number => t !== null);
  return times.length ? Math.max(...times) : null;
}

export function SettingsPage() {
  const { app, nav } = useStore();
  const settings = store.settings();
  const dashboard = useDashboard();
  const diagnostics = useLoad(() => engine.addonDiagnostics(), [], { quiet: true, account: true });
  const characters = useLoad(() => engine.characters(), [], { quiet: true, account: true });
  if (!app || !settings) return <div class="page" />;
  const tab: Tab = (TABS as string[]).includes(nav.settingsTab) ? (nav.settingsTab as Tab) : "generale";
  const open = (t: Tab) => store.setNav({ settingsTab: t });
  const linked = linkedAt(characters.data);

  let body;
  switch (tab) {
    case "gioco":
      body = <GameTab app={app} diagnostics={diagnostics.data ?? null} />;
      break;
    case "strategia":
      body = <StrategyTab s={settings} />;
      break;
    case "dati":
      body = <DataTab app={app} s={settings} open={open} />;
      break;
    case "battlenet":
      body = <BattleNetTab app={app} linked={linked} />;
      break;
    case "notifiche":
      body = <NotificationsTab s={settings} />;
      break;
    case "info":
      body = <AboutTab app={app} />;
      break;
    default:
      body = <GeneralTab app={app} s={settings} appearance={nav.appearance} textSize={nav.textSize} />;
  }

  return (
    <div class="page set-page">
      <StatusStrip app={app} dashboard={dashboard.data} diagnostics={diagnostics.data ?? null} linked={linked} open={open} />
      <Tabs class="set-tabs" value={tab} tabs={TABS.map((t) => ({ value: t, label: tabName(t) }))} onChange={open} />
      <div class="set-column">{body}</div>
    </div>
  );
}

// ------------------------------------------------------------ status strip

/** The errors of the addon running now: an older version's are listed in the report, not counted. */
const currentErrors = (d: AddonDiagnosticsInfo | null): number => d?.errors.filter((e) => !e.older).length ?? 0;

/** An error the addon recorded, with the version that did when it is not the one running now. */
const errorLine = (e: AddonDiagnosticsInfo["errors"][number]): string => `×${e.count}${e.older ? ` (addon ${e.version ?? "?"})` : ""}: ${e.message}`;

function addonState(app: AppState, d: AddonDiagnosticsInfo | null): { tone: Tone; text: string } {
  switch (app.addon_status) {
    case "current": {
      const failed = d ? d.total - d.passed : 0;
      if (d && failed > 0) return { tone: "warn", text: Lf("{failed} controlli falliti", "{failed} checks failed", { failed }) };
      const errors = currentErrors(d);
      if (errors > 0) return { tone: "warn", text: Lf("{errors} errori", "{errors} errors", { errors }) };
      return { tone: "ok", text: L("Aggiornato", "Up to date") };
    }
    case "outdated":
    case "world_missing":
      return { tone: "warn", text: L("Da aggiornare", "Out of date") };
    case "missing":
      return { tone: "err", text: L("Non installato", "Not installed") };
    default:
      return { tone: "off", text: L("Da controllare", "Not checked") };
  }
}

/** In place of "/reload in game" while the game has to be restarted (the banner's words). */
const restartFirst = () => L("Addon aggiornato con file nuovi: chiudi e riapri WoW.", "Addon updated with new files: quit and restart WoW.");

function sourceShort(slug: string | null): string {
  switch (slug) {
    case "umbral":
      return "Umbral";
    case "blizzard":
      return "Blizzard";
    case "addon_scan":
      return L("Scansione", "Scan");
    default:
      return Fmt.source(slug);
  }
}

function StatusStrip(p: { app: AppState; dashboard: Dashboard | undefined; diagnostics: AddonDiagnosticsInfo | null; linked: number | null; open: (t: Tab) => void }) {
  const { app, dashboard: d } = p;
  let prices: { tone: Tone | null; text: string };
  if (app.demo) prices = { tone: "off", text: "Demo" };
  else if (!d) prices = { tone: null, text: "…" };
  else if (!d.snapshot_at) prices = { tone: "warn", text: L("Mai scaricati", "Never downloaded") };
  else if (Date.now() / 1000 - d.snapshot_at > 3 * 3600) prices = { tone: "warn", text: `${Fmt.source(d.source)} · ${Fmt.age(d.snapshot_at)}` };
  else prices = { tone: "ok", text: `${sourceShort(d.source)} · ${Fmt.age(d.snapshot_at)}` };

  const game: { tone: Tone; text: string } = !app.wow_folder
    ? { tone: "err", text: app.folder_away ? L("Cartella non trovata", "Folder not found") : L("Cartella non scelta", "No folder chosen") }
    : app.last_game_sync === null
      ? { tone: "warn", text: app.game_restart_needed ? L("Riavvia WoW", "Restart WoW") : L("In attesa di /reload", "Waiting for /reload") }
      : { tone: "ok", text: Lf("Letto {age}", "Read {age}", { age: Fmt.age(app.last_game_sync) }) };

  const addon = addonState(app, p.diagnostics);

  const bnet: { tone: Tone | null; text: string } = app.linking_battlenet
    ? { tone: null, text: L("Login in corso…", "Logging in…") }
    : !app.has_credentials
      ? { tone: "off", text: L("Non configurato", "Not set up") }
      : p.linked === null
        ? { tone: "off", text: L("Chiavi salvate", "Keys saved") }
        : { tone: "ok", text: Lf("Collegato · {age}", "Linked · {age}", { age: Fmt.age(p.linked) }) };

  const items: { key: string; tone: Tone | null; text: string; tab: Tab }[] = [
    { key: L("Prezzi", "Prices"), ...prices, tab: "dati" },
    { key: L("Gioco", "Game"), ...game, tab: "gioco" },
    { key: "Addon", ...addon, tab: "gioco" },
    { key: "Battle.net", ...bnet, tab: "battlenet" },
  ];
  return (
    <div class="card set-status">
      {items.map((it) => (
        <button key={it.key} type="button" onClick={() => p.open(it.tab)} title={`${it.key}: ${it.text}`}>
          {it.tone ? <ToneIcon tone={it.tone} /> : <Spinner />}
          <div style={{ minWidth: 0 }}>
            <div class="k">{it.key}</div>
            <div class="v">{it.text}</div>
          </div>
        </button>
      ))}
    </div>
  );
}

// ----------------------------------------------------------------- general

function GeneralTab(p: { app: AppState; s: AppSettings; appearance: string; textSize: string }) {
  const { app, s } = p;
  return (
    <>
      <SettingsGroup title={L("Mercato", "Market")}>
        <SettingRow label={L("Regione", "Region")}>
          <Select value={s.region} width={220} options={Fmt.regions()} onChange={(region) => save({ region }, { refresh: true })} />
        </SettingRow>
        <SettingRow label={L("Tipo di reame", "Realm type")}>
          <Select value={s.ruleset} width={220} options={Fmt.rulesets()} onChange={(ruleset) => save({ ruleset }, { refresh: true })} />
        </SettingRow>
        <SettingRow label={L("Casa d'aste", "Auction house")} helper={L("Si cambia anche dalla barra in alto.", "Also in the top bar.")}>
          <Segmented
            value={s.house}
            options={[
              { value: "alliance", label: L("Alleanza", "Alliance") },
              { value: "horde", label: L("Orda", "Horde") },
              { value: "neutral", label: "Blackwater" },
            ]}
            onChange={(house) => save({ house }, { refresh: true })}
          />
        </SettingRow>
      </SettingsGroup>

      <SettingsGroup title={L("Lingua e aspetto", "Language & appearance")}>
        <SettingRow label={L("Lingua", "Language")}>
          <Select
            value={s.language}
            width={220}
            options={languageChoices()}
            onChange={(language) => save({ language })}
          />
        </SettingRow>
        <SettingRow label={L("Aspetto", "Appearance")}>
          <Segmented
            value={p.appearance}
            options={[
              { value: "light", label: L("Chiaro", "Light") },
              { value: "dark", label: L("Scuro", "Dark") },
              { value: "system", label: L("Sistema", "System") },
            ]}
            onChange={(appearance) => store.setNav({ appearance })}
          />
        </SettingRow>
        <SettingRow label={L("Dimensione del testo", "Text size")} helper={L("Grande ingrandisce tutto il testo dell'app di un ottavo.", "Large makes all the app's text an eighth bigger.")}>
          <Segmented
            value={p.textSize}
            options={[
              { value: "normal", label: L("Normale", "Normal") },
              { value: "large", label: L("Grande", "Large") },
            ]}
            onChange={(textSize) => store.setNav({ textSize })}
          />
        </SettingRow>
        <SettingRow
          label={L("Livello di dettaglio", "Level of detail")}
          help={L(
            "Semplice: Oggi mostra schede in parole semplici (consiglio, costo, profitto stimato, tempo di vendita, affidabilità) e il resto sotto «Altro per oggi»; niente fasce nelle liste. Avanzato: ogni cifra (fascia, resa, vendite al giorno, unità in vendita, probabilità di vendere in 24 ore, prove). Si cambia anche in cima a Oggi.",
            "Simple: Today shows cards in plain words (advice, cost, estimated profit, selling time, reliability) and the rest under «More for today»; no ranges in the lists. Advanced: every figure (range, return, sales a day, units on sale, chance of selling within 24 hours, evidence). Also switched at the top of Today.",
          )}
          helper={s.detail_mode === "advanced" ? L("Ogni cifra, per chi conosce il mercato.", "Every figure, for those who know the market.") : L("Schede chiare per iniziare.", "Plain cards to start with.")}
        >
          <Segmented
            value={s.detail_mode === "advanced" ? "advanced" : "simple"}
            options={[
              { value: "simple", label: L("Semplice", "Simple") },
              { value: "advanced", label: L("Avanzato", "Advanced") },
            ]}
            onChange={(detail_mode) => save({ detail_mode })}
          />
        </SettingRow>
      </SettingsGroup>

      <SettingsGroup title="App">
        {app.autostart !== null && (
          <SettingRow
            label={L("Avvia con Windows", "Start with Windows")}
            help={L(
              "L'app parte ridotta nell'area di notifica e tiene aggiornati prezzi e addon mentre giochi. Chiudendo la finestra resta lì; per uscire usa Esci dal menu dell'icona.",
              "The app starts minimized to the notification area and keeps prices and the addon up to date while you play. Closing the window keeps it there; to quit, use Quit in the icon's menu.",
            )}
            helper={L("Parte ridotta nell'area di notifica.", "Starts minimised in the notification area.")}
          >
            <Toggle checked={!!app.autostart} onChange={(on) => void act(() => call("app.set_autostart", { on }))} />
          </SettingRow>
        )}
        <SettingRow label={L("Modalità demo", "Demo mode")} helper={L("Mercato e personaggi fittizi, nessun download.", "Fictional market and characters, no downloads.")}>
          <Toggle checked={app.demo} onChange={(on) => void act(() => call("app.set_demo", { on }))} />
        </SettingRow>
      </SettingsGroup>
    </>
  );
}

// ---------------------------------------------------------- game and addon

function GameTab(p: { app: AppState; diagnostics: AddonDiagnosticsInfo | null }) {
  const { app } = p;
  const [details, setDetails] = useState(false);
  const folder = app.wow_folder;
  const addon = addonState(app, null);
  // The addon without the world catalogue the app carries beside it is
  // updated like an older one: the update puts the catalogue in.
  const outdated = app.addon_status === "outdated" || app.addon_status === "world_missing";
  const install = app.addon_status === "current" ? { label: L("Reinstalla", "Reinstall"), primary: false } : outdated ? { label: L("Aggiorna", "Update"), primary: true } : { label: L("Installa", "Install"), primary: true };
  const addonHelper = !folder
    ? NEEDS_FOLDER()
    : app.game_restart_needed
    ? L("Addon aggiornato con file nuovi: chiudi e riapri WoW.", "Addon updated with new files: quit and restart WoW.")
    : app.addon_status === "current"
      ? L("Si aggiorna da solo con l'app.", "Updates itself with the app.")
      : app.addon_status === "world_missing"
        ? L("Manca il catalogo del mondo: aggiorna l'addon.", "The world catalogue is missing: update the addon.")
        : app.addon_status === "outdated"
          ? L("Più vecchio di quello dell'app: aggiornalo, poi /reload in gioco.", "Older than the app's: update it, then /reload in game.")
          : L("Poi attivalo in AddOns nella schermata dei personaggi.", "Then enable it under AddOns on the character screen.");

  const d = p.diagnostics;
  const hasReport = !!d && (d.total > 0 || d.errors.length > 0);
  const failed = d ? d.total - d.passed : 0;
  const errors = currentErrors(d);
  const selfTone: Tone = !hasReport ? "off" : failed > 0 || errors > 0 ? "warn" : "ok";
  const selfText = !hasReport
    ? L("In attesa", "Waiting")
    : Lf("{passed} su {total}", "{passed} of {total}", { passed: d!.passed, total: d!.total }) + (errors > 0 ? Lf(" · {errors} errori", " · {errors} errors", { errors }) : "");
  const earlier = hasReport && !!app.addon_build && d!.addon_build !== app.addon_build;
  const versionLine = `${app.app_version} (build ${app.build})${app.commit ? ` · ${app.commit}` : ""}`;

  return (
    <>
      <SettingsGroup title={L("Stato", "Status")}>
        <SettingRow
          label={L("Cartella del gioco", "Game folder")}
          help={L(
            "La cartella _forever_ dentro World of Warcraft. L'app ci installa l'addon, legge i salvataggi dell'addon e le mappe del gioco, senza cambiare nulla del gioco.",
            "The _forever_ folder inside World of Warcraft. The app installs the addon there and reads the addon's saves and the game's maps, without changing anything of the game.",
          )}
          helper={folder ? <span class="set-path">{folder}</span> : app.folder_away ? NEEDS_FOLDER() : undefined}
          helperTitle={folder ?? app.folder_away ?? undefined}
        >
          {!folder && <StatusChip tone="err" text={app.folder_away ? L("Non trovata", "Not found") : L("Non scelta", "Not chosen")} />}
          <button class="btn" onClick={() => void act(() => call("app.detect_game_folder"))} title={L("Cerca il gioco dove si installa di solito", "Look for the game where it is usually installed")}>
            {L("Trova", "Find")}
          </button>
          <button class="btn" onClick={() => void act(() => call("app.choose_game_folder"))}>
            <FolderOpen size={15} />
            {L("Scegli…", "Choose…")}
          </button>
        </SettingRow>
        <SettingRow label="Addon" helper={addonHelper}>
          <StatusChip tone={addon.tone} text={addon.text} />
          <button class={`btn ${install.primary && folder ? "primary" : ""}`} disabled={!folder} onClick={() => void act(() => call("app.install_addon"))}>
            {install.label}
          </button>
        </SettingRow>
        <SettingRow label={L("Ultima lettura", "Last read")} helper={app.last_game_sync !== null ? undefined : app.game_restart_needed ? L("Chiudi e riapri WoW, poi entra con un personaggio.", "Quit and restart WoW, then log in with a character.") : L("In gioco: logout o /reload.", "In game: log out or /reload.")}>
          {app.last_game_sync === null ? <StatusChip tone="off" text={L("Mai", "Never")} /> : <span class="set-value" title={Fmt.date(app.last_game_sync)}>{Fmt.age(app.last_game_sync)}</span>}
        </SettingRow>
        {folder && (
          <SettingRow
            label={L("Autodiagnosi", "Self-test")}
            help={L("L'addon fa l'autodiagnosi a ogni login: il rapporto arriva qui al primo /reload o logout.", "The addon runs its self-test at each login: the report arrives here at the first /reload or logout.")}
            helper={
              !earlier
                ? undefined
                : app.game_restart_needed
                  ? restartFirst()
                  : L("Rapporto di un addon precedente: in gioco /reload.", "Report from an earlier addon: /reload in game.")
            }
            helperTone="caution"
            helperTitle={
              earlier
                ? Lf("Rapporto di un addon precedente (questa app porta il {addon_build}): in gioco /reload, o chiudi e riapri il gioco se l'avviso in alto lo chiede.", "Report from an earlier addon (this app ships {addon_build}): /reload in game, or restart the game if the banner above says so.", { addon_build: String(app.addon_build) })
                : undefined
            }
            below={details && hasReport ? <AddonHealth d={d!} built={app.addon_build} versionLine={versionLine} /> : undefined}
          >
            <StatusChip tone={selfTone} text={selfText} />
            {hasReport && <Disclosure inline title={L("Dettagli", "Details")} open={details} onToggle={setDetails} />}
          </SettingRow>
        )}
      </SettingsGroup>

      <SettingsGroup
        title={L("Sincronizzazione", "Sync")}
        help={L(
          "L'addon registra i tuoi dati in gioco; il client li scrive su disco al logout o con /reload. Con la sincronizzazione automatica l'app li importa appena il gioco li salva e prepara Data/AppData.lua nella cartella dell'addon (prezzi nei tooltip, lista della spesa, vendite, creazioni e percorsi), anche dopo ogni aggiornamento del mercato: in gioco basta /reload. L'addon si aggiorna da solo quando aggiorni l'app. L'app non scrive mai i SavedVariables.",
          "The addon records your data in game; the client writes it to disk at logout or /reload. With automatic sync the app imports it as soon as the game saves it and prepares Data/AppData.lua in the addon folder (tooltip prices, shopping list, posts, crafts and routes), also after every market refresh: in game, /reload is enough. The addon updates itself when you update the app. The app never writes SavedVariables.",
        )}
      >
        <SettingRow label={L("Sincronizzazione automatica", "Automatic sync")} helper={folder ? L("Importa a ogni salvataggio del gioco.", "Imports at every game save.") : NEEDS_FOLDER()}>
          <Toggle checked={app.auto_sync} disabled={!folder} onChange={(on) => void act(() => call("app.set_auto_sync", { on }))} />
        </SettingRow>
        <SettingRow label={L("Importa dal gioco", "Import from the game")} helper={folder ? L("Legge subito l'ultimo salvataggio.", "Reads the latest save now.") : NEEDS_FOLDER()}>
          <button class="btn" disabled={!folder} onClick={() => void act(() => call("app.import_game"))}>
            {L("Importa ora", "Import now")}
          </button>
        </SettingRow>
        <SettingRow
          label={L("Esporta all'addon", "Export to the addon")}
          helper={!folder ? NEEDS_FOLDER() : app.demo ? NOT_IN_DEMO() : app.game_restart_needed ? restartFirst() : L("Prezzi e liste per l'addon: poi /reload in gioco.", "Prices and lists for the addon: then /reload in game.")}
        >
          <button class="btn" disabled={!folder || app.demo} onClick={() => void act(() => call("app.export_addon_data", { character_id: null }))}>
            {L("Esporta ora", "Export now")}
          </button>
        </SettingRow>
      </SettingsGroup>
    </>
  );
}

/** The addon's self-test: when it ran, each check, notes, errors, and the report to copy. */
function AddonHealth(p: { d: AddonDiagnosticsInfo; built: string | null; versionLine: string }) {
  const d = p.d;
  const report = () => {
    const at = d.selftest_at ? Fmt.date(d.selftest_at) : "?";
    const lines = [`Azeroth Capital ${p.versionLine}`, `addon ${d.addon_build ?? "?"} · self-test ${at} · ${d.passed}/${d.total}`];
    if (p.built && d.addon_build !== p.built) lines.push(`warning: report from an earlier addon, this app ships ${p.built}`);
    lines.push(...d.checks.map((c) => `${c.ok ? "OK" : "KO"} ${c.name}${c.detail ? ` — ${c.detail}` : ""}`));
    lines.push(...d.notes.map((n) => `note: ${n}`));
    lines.push(...d.errors.map((e) => `error ${errorLine(e)}`));
    lines.push(...d.perf_lines.map((l) => `perf: ${l}`));
    return lines.join("\n");
  };
  return (
    <div class="well set-checks">
      <div class="caption">{Lf("Autodiagnosi {age}, addon {build}.", "Self-test {age}, addon {build}.", { age: Fmt.age(d.selftest_at), build: d.addon_build ?? "?" })}</div>
      {d.checks.map((c, i) => (
        <div key={i} class="row" style={{ color: "var(--text)" }}>
          {c.ok ? <CircleCheck size={14} class="tone-ok" /> : <OctagonX size={14} class="tone-err" />}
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
        <code key={i} class="caption selectable" style={e.older ? undefined : { color: "var(--loss)" }}>
          {Fmt.age(e.at)} {errorLine(e)}
        </code>
      ))}
      {d.perf_lines.length > 0 && (
        <>
          <div class="caption" style={{ marginTop: "6px" }}>
            {Lf("Prestazioni dell'addon (/ac perf, {age}):", "Addon performance (/ac perf, {age}):", { age: Fmt.age(d.perf_at) })}
          </div>
          {d.perf_lines.map((l, i) => (
            <code key={i} class="caption selectable">
              · {l}
            </code>
          ))}
        </>
      )}
      <div style={{ marginTop: "6px" }}>
        <button class="btn small" onClick={() => void navigator.clipboard.writeText(report()).then(() => store.notice(L("Rapporto dell'addon copiato.", "Addon report copied.")))}>
          <Copy size={13} />
          {L("Copia il rapporto", "Copy the report")}
        </button>
      </div>
    </div>
  );
}

// ---------------------------------------------------------------- strategy

const DEFAULT_WEIGHTS = { score_margin: 0.2, score_daily_return: 0.2, score_liquidity: 0.2, score_confidence: 0.15, score_time: 0.1, score_stability: 0.05, score_room: 0.1 };
type Weight = keyof typeof DEFAULT_WEIGHTS;

function weightName(k: Weight): string {
  switch (k) {
    case "score_margin":
      return L("Margine", "Margin");
    case "score_daily_return":
      return L("Resa al giorno", "Return a day");
    case "score_liquidity":
      return L("Liquidità", "Liquidity");
    case "score_confidence":
      return L("Affidabilità dei dati", "Data confidence");
    case "score_time":
      return L("Tempo di vendita", "Time to sell");
    case "score_stability":
      return L("Stabilità del prezzo", "Price stability");
    default:
      return L("Spazio nel mercato", "Room in the market");
  }
}

function sellHelper(v: string): string {
  switch (v) {
    case "undercut_min":
      return L("Appena sotto l'asta più bassa.", "Just below the lowest auction.");
    case "market_value":
      return L("Il valore di mercato dell'oggetto.", "The item's market value.");
    default:
      return L("Il minore tra sottoquota e valore di mercato.", "The lower of undercut and market value.");
  }
}

/** What the risk profile does now, under its choice. */
function riskHelper(v: string): string {
  return v === "auto"
    ? L("Decide l'app: per ora guarda la media.", "The app decides: for now, the mean.")
    : L(
        "Il piano prudente non ha ancora perso meno nei giorni peggiori sui prezzi salvati: finché non lo fa, il piano guarda la media.",
        "On the saved prices the prudent plan has not lost less on the worst days yet: until it does, the plan weighs the mean.",
      );
}

function StrategyTab(p: { s: AppSettings }) {
  const s = p.s;
  const { nav } = useStore();
  // The minutes the choice gives: measured on the sessions, else stated.
  const today = useLoad(() => engine.todayPlan(market(), nav.craftingCharacter), [nav.craftingCharacter, s.time_choice], { quiet: true });
  const limit = today.data?.time_limit ?? null;
  const limitMeasured = today.data?.time_measured ?? false;
  // The hours the player lists at: measured, not chosen.
  const hours = useLoad(() => engine.listHours(), [], { quiet: true });
  const times = [
    { value: "short", label: L("Ho poco tempo", "Little time") },
    { value: "usual", label: L("Il solito", "The usual") },
    { value: "long", label: L("Tanto tempo", "Plenty of time") },
  ];
  // The minutes the choice gives: "the usual" by default, the choice made otherwise.
  const chosen = times.find((t) => t.value === s.time_choice)?.label ?? times[1].label;
  const timeHelper = today.data
    ? limit === null
      ? undefined
      : limitMeasured
        ? Lf("{choice}: circa {n} minuti, misurati.", "{choice}: about {n} minutes, measured.", { choice: chosen, n: Fmt.int(Math.round(limit)) })
        : Lf("{choice}: circa {n} minuti, una stima finché l'addon non misura le tue sessioni.", "{choice}: about {n} minutes, an estimate until the addon measures your sessions.", { choice: chosen, n: Fmt.int(Math.round(limit)) })
    : undefined;
  const [advanced, setAdvanced] = useState(() => localStorage.getItem("settingsAdvanced") === "true");
  const toggleAdvanced = (open: boolean) => {
    localStorage.setItem("settingsAdvanced", String(open));
    setAdvanced(open);
  };
  const weights = Object.keys(DEFAULT_WEIGHTS) as Weight[];
  /** A weight's actual share: its value over the sum (the defaults when all are zero). */
  const share = (k: Weight, v: number) => {
    const values = weights.map((w) => (w === k ? v : s[w]));
    const sum = values.reduce((a, b) => a + b, 0);
    return sum > 0 ? v / sum : DEFAULT_WEIGHTS[k];
  };
  return (
    <>
      <SettingsGroup title={L("Il piano di oggi", "Today's plan")}>
        <SettingRow label={L("Profilo di rischio", "Risk profile")} helper={<span class="set-wrap">{riskHelper(s.risk_profile)}</span>}>
          <Segmented
            value={s.risk_profile}
            options={[
              { value: "auto", label: L("Decide l'app", "Decided by the app") },
              { value: "prudent", label: L("Prudente", "Prudent") },
              { value: "balanced", label: L("Equilibrato", "Balanced") },
              { value: "bold", label: L("Deciso", "Bold") },
            ]}
            onChange={(risk_profile) => save({ risk_profile })}
          />
        </SettingRow>
        <SettingRow label={L("Quanto tempo hai oggi?", "How much time do you have today?")} helper={timeHelper}>
          <Segmented value={s.time_choice} options={times} onChange={(time_choice) => save({ time_choice })} />
        </SettingRow>
      </SettingsGroup>

      <SettingsGroup title={L("Vendita", "Selling")}>
        <SettingRow label={L("Prezzo di vendita", "Sale price")} helper={sellHelper(s.sell_strategy)}>
          <Select
            value={s.sell_strategy}
            width={220}
            options={[
              { value: "conservative", label: L("Prudente", "Conservative") },
              { value: "undercut_min", label: L("Sottoquota il minimo", "Undercut the minimum") },
              { value: "market_value", label: L("Valore di mercato", "Market value") },
            ]}
            onChange={(sell_strategy) => save({ sell_strategy })}
          />
        </SettingRow>
        <SettingRow label={L("Durata delle aste", "Listing duration")} helper={L("Il deposito cresce con la durata.", "The deposit grows with the duration.")}>
          <Segmented
            value={s.listing_duration}
            options={[
              { value: "short", label: "2 h" },
              { value: "medium", label: "8 h" },
              { value: "long", label: "24 h" },
            ]}
            onChange={(listing_duration) => save({ listing_duration })}
          />
        </SettingRow>
        <SettingRow label={L("Apro la casa d'aste", "I open the auction house")} helper={L("Finché l'addon non ha misurato una settimana di gioco.", "Until the addon has measured a week of play.")}>
          <Segmented
            value={s.sessions_per_day}
            title={s.sessions_per_day === 0 ? L("Non scelto: una volta al giorno", "Not chosen: once a day") : undefined}
            options={[
              { value: 1, label: L("una volta al giorno", "once a day") },
              { value: 2, label: L("due", "twice") },
              { value: 3, label: L("tre o più", "three times or more") },
            ]}
            onChange={(sessions_per_day) => save({ sessions_per_day })}
          />
        </SettingRow>
        {hours.data && <SettingRow label={L("Ore in cui metti in vendita", "Hours you list at")} helper={<span class="set-wrap">{hours.data.text}</span>} />}
        <SettingRow label={L("Quota del volume", "Volume share")} helper={L("Il piano non vende più di questa quota al giorno.", "The plan never sells more than this share a day.")}>
          <SliderField label={L("Quota del volume", "Volume share")} value={s.market_share} min={0.02} max={0.5} format={(v) => Fmt.ratio(v)} onCommit={(market_share) => save({ market_share })} />
        </SettingRow>
      </SettingsGroup>

      <SettingsGroup title={L("Piano di produzione", "Production plan")}>
        <SettingRow label={L("Riserva di oro", "Gold reserve")} helper={L("Oro che il piano non spende mai.", "Gold the plan never spends.")}>
          <SliderField label={L("Riserva di oro", "Gold reserve")} value={s.planner_reserve} min={0} max={0.8} format={(v) => Fmt.ratio(v)} onCommit={(planner_reserve) => save({ planner_reserve })} />
        </SettingRow>
        <SettingRow label={L("Creazioni per ricetta", "Crafts per recipe")} helper={L("Limite per ricetta in un piano.", "Cap per recipe in one plan.")}>
          <NumberField label={L("Creazioni per ricetta", "Crafts per recipe")} value={s.planner_max_crafts} min={1} max={500} step={1} unit="max" onCommit={(planner_max_crafts) => save({ planner_max_crafts })} />
        </SettingRow>
      </SettingsGroup>

      <SettingsGroup title={L("Occasioni", "Bargains")}>
        <SettingRow label={L("Sconto minimo", "Minimum discount")} helper={L("Sotto il prezzo normale, per contare come occasione.", "Below the usual price, to count as a bargain.")}>
          <SliderField label={L("Sconto minimo", "Minimum discount")} value={s.flip_min_discount} min={0.05} max={0.6} format={(v) => Fmt.ratio(v)} onCommit={(flip_min_discount) => save({ flip_min_discount })} />
        </SettingRow>
      </SettingsGroup>

      <section class="set-group">
        <div class="card set-card">
          <Disclosure title={L("Avanzate", "Advanced")} summary={L("Punteggio tra mercati, taglio e depositi della casa d'aste", "Cross-market score, auction fees")} open={advanced} onToggle={toggleAdvanced} />
        </div>
      </section>

      {advanced && (
        <div class="set-advanced">
          <SettingsGroup
            title={L("Punteggio tra mercati", "Cross-market score")}
            help={L(
              "Pesi relativi: il punteggio li riporta a 100 in tutto, quindi conta quanto pesa una voce rispetto alle altre. Il numero a destra è la quota effettiva di ogni voce.",
              "Relative weights: the score scales them to 100 in all, so what counts is how much one weighs against the others. The number on the right is each one's actual share.",
            )}
            trailing={
              <button class="btn link" onClick={() => save({ ...DEFAULT_WEIGHTS })}>
                {L("Ripristina predefiniti", "Restore defaults")}
              </button>
            }
          >
            {weights.map((k) => (
              <SettingRow key={k} label={weightName(k)}>
                <SliderField label={weightName(k)} value={s[k]} min={0} max={1} format={(v) => Fmt.ratio(share(k, v))} onCommit={(v) => save({ [k]: v } as Partial<AppSettings>)} />
              </SettingRow>
            ))}
          </SettingsGroup>
          <SettingsGroup
            title={L("Taglio e depositi della casa d'aste", "Auction fees")}
            help={L(
              "Valori dal client di Forever: 5% sulle case di fazione, 15% a Blackwater; deposito 5/20/60% del prezzo del mercante per 2/8/24 ore. Correggili se Blizzard li cambia.",
              "Values from the Forever client: 5% on faction houses, 15% at Blackwater; deposit 5/20/60% of the vendor price for 2/8/24 hours. Correct them if Blizzard changes them.",
            )}
          >
            <SettingRow label={L("Taglio fazione", "Faction cut")}>
              <NumberField label={L("Taglio fazione", "Faction cut")} value={s.faction_cut_bps / 100} min={0} max={50} step={0.5} decimals={1} unit="%" onCommit={(v) => save({ faction_cut_bps: Math.round(v * 100) })} />
            </SettingRow>
            <SettingRow label={L("Taglio Blackwater", "Blackwater cut")}>
              <NumberField label={L("Taglio Blackwater", "Blackwater cut")} value={s.neutral_cut_bps / 100} min={0} max={50} step={0.5} decimals={1} unit="%" onCommit={(v) => save({ neutral_cut_bps: Math.round(v * 100) })} />
            </SettingRow>
          </SettingsGroup>
        </div>
      )}
    </>
  );
}

// ---------------------------------------------------------- forecast check

/** Days of history the check looks at, and the fewest it needs (14 before the first forecast, one to check it on). */
const CHECK_DAYS = 30;
const CHECK_MIN_DAYS = 15;

/** The last check of the forecasts, per market: kept while the window is open, so a check carries on when the tab changes. */
interface Check {
  market: string;
  running: boolean;
  report: BacktestReport | null;
  error: string | null;
  at: number;
}
let lastCheck: Check | null = null;
const checkListeners = new Set<() => void>();

function marketKey(m: MarketId): string {
  return `${m.region}/${m.ruleset}/${m.house}`;
}

function setCheck(c: Check) {
  lastCheck = c;
  checkListeners.forEach((f) => f());
}

/** Runs the check in the background (it can take seconds on a large history): the window stays free. */
function runCheck(m: MarketId) {
  const key = marketKey(m);
  if (lastCheck?.running && lastCheck.market === key) return;
  const before = lastCheck?.market === key ? lastCheck : null;
  setCheck({ market: key, running: true, report: before?.report ?? null, error: null, at: before?.at ?? 0 });
  engine.backtest(m, false, CHECK_DAYS).then(
    (report) => setCheck({ market: key, running: false, report, error: null, at: Date.now() / 1000 }),
    (e: Error) => setCheck({ market: key, running: false, report: null, error: e.message, at: Date.now() / 1000 }),
  );
}

function useCheck(): Check | null {
  const [, force] = useState(0);
  useEffect(() => {
    const f = () => force((n) => n + 1);
    checkListeners.add(f);
    return () => {
      checkListeners.delete(f);
    };
  }, []);
  return lastCheck;
}

/** `Tra 1 giorno`, `Tra 3 giorni` (or hours, for an hourly check). */
function horizonName(steps: number, stepSecs: number): string {
  if (stepSecs >= 86_400) return steps === 1 ? L("Tra 1 giorno", "In 1 day") : Lf("Tra {steps} giorni", "In {steps} days", { steps });
  return steps === 1 ? L("Tra 1 ora", "In 1 hour") : Lf("Tra {steps} ore", "In {steps} hours", { steps });
}

/** The forecast's error against "the price stays", in words: `12 % più preciso di "il prezzo resta"`. */
function againstStill(ratio: number): string {
  const pct = Math.round(Math.abs(1 - ratio) * 100);
  if (pct === 0) return L("preciso come “il prezzo resta”", "as accurate as “the price stays”");
  const n = Fmt.percent(pct, false, 0);
  return ratio < 1 ? Lf("{n} più preciso di “il prezzo resta”", "{n} more accurate than “the price stays”", { n }) : Lf("{n} meno preciso di “il prezzo resta”", "{n} less accurate than “the price stays”", { n });
}

/** Per horizon: the forecast against "the price stays", the 80 % band's hold, the forecasts counted. */
function CheckTable(p: { r: BacktestReport }) {
  const r = p.r;
  return (
    <table class="set-check">
      <tbody>
        {r.horizons
          .filter((h) => h.cells > 0)
          .map((h) => {
            const v = h.forecast_vs_naive;
            const ci =
              h.forecast_vs_naive_low !== null && h.forecast_vs_naive_high !== null
                ? Lf("Intervallo al 95%, ricampionando gli oggetti: da {low} a {high} di precisione.", "95% interval, resampling the items: {low} to {high} accuracy.", { low: Fmt.percent((1 - h.forecast_vs_naive_high) * 100, true, 0), high: Fmt.percent((1 - h.forecast_vs_naive_low) * 100, true, 0) })
                : undefined;
            return (
              <tr key={h.horizon}>
                <td class="set-check-h">{horizonName(h.horizon, r.step_secs)}</td>
                <td title={ci} style={{ color: v === null ? undefined : v < 1 ? "var(--profit)" : v > 1 ? "var(--loss)" : undefined }}>
                  {v === null ? "—" : againstStill(v)}
                </td>
                <td>{Lf("dentro la banda dell'{pct}: {ratio}", "inside the {pct} band: {ratio}", { pct: Fmt.percent(80, false, 0), ratio: Fmt.ratio(h.coverage80) })}</td>
                <td class="caption num">{Lf("{cells} previsioni", "{cells} forecasts", { cells: Fmt.int(h.cells) })}</td>
              </tr>
            );
          })}
      </tbody>
    </table>
  );
}

// ------------------------------------------------------------------ ranges

/** The last measurement of the ranges asked for, per market: kept while the window is open, as the check above. */
interface Measure {
  market: string;
  running: boolean;
  info: CalibrationInfo | null;
  error: string | null;
}
let lastMeasure: Measure | null = null;
const measureListeners = new Set<() => void>();

function setMeasure(m: Measure) {
  lastMeasure = m;
  measureListeners.forEach((f) => f());
}

/** Measures the ranges again in the background (a minute on a month of prices): the window stays free. */
function runMeasure(m: MarketId) {
  const key = marketKey(m);
  if (lastMeasure?.running && lastMeasure.market === key) return;
  setMeasure({ market: key, running: true, info: null, error: null });
  engine.calibrate(m).then(
    (info) => setMeasure({ market: key, running: false, info, error: null }),
    (e: Error) => setMeasure({ market: key, running: false, info: null, error: e.message }),
  );
}

function useMeasure(): Measure | null {
  const [, force] = useState(0);
  useEffect(() => {
    const f = () => force((n) => n + 1);
    measureListeners.add(f);
    return () => {
      measureListeners.delete(f);
    };
  }, []);
  return lastMeasure;
}

/** A day with its Italian article: `il 10 dic`, `l'8 gen`, `l'11 gen`; `10 Dec` in English. */
function onDay(unix: number): string {
  const text = Fmt.day(unix);
  return Lf(/^(8|11)\b/.test(text) ? `l'${text}` : `il ${text}`, "on {date}", { date: text });
}

/** The ranges as last measured, in one sentence: what each table found and whether it passed. */
function rangesSentence(c: CalibrationInfo): string {
  const pass = (ok: boolean) => (ok ? L("passa", "pass") : L("non passa: nessuna fascia", "fails: no range"));
  const covers = [c.price_cover_1d, c.price_cover_3d].filter((v): v is number => v !== null);
  const price = covers.length
    ? Lf("prezzi {cover} dentro ({price_verdict})", "prices {cover} inside ({price_verdict})", { cover: Fmt.ratio(covers.reduce((a, b) => a + b, 0) / covers.length), price_verdict: pass(c.price_used) })
    : Lf("prezzi non provati ({price_verdict})", "prices not tested ({price_verdict})", { price_verdict: pass(c.price_used) });
  const profit =
    c.picks_cover !== null
      ? Lf("profitto {ratio} di {batches} lotti ({picks_verdict})", "profit {ratio} of {batches} batches ({picks_verdict})", { ratio: Fmt.ratio(c.picks_cover), batches: Fmt.int(c.picks_tested), picks_verdict: pass(c.picks_used) })
      : Lf("profitto non provato ({picks_verdict})", "profit not tested ({picks_verdict})", { picks_verdict: pass(c.picks_used) });
  return Lf("Fasce misurate {on_day}: {price}, {profit}.", "Ranges measured {on_day}: {price}, {profit}.", { on_day: onDay(c.measured_at!), price, profit });
}

/** A price band ahead's test (a week, two weeks) in words: `passa`, `non passa`, `non misurata`. */
function weekStateName(state: string): string {
  switch (state) {
    case "passed":
      return L("passa", "passes");
    case "failed":
      return L("non passa", "does not pass");
    default:
      return L("non misurata", "not measured");
  }
}

/**
 * `Prezzi a una settimana (solo scorte per il reset): 81 % dentro, 79 % a
 * prezzi alti, 340 casi (passa)`: a price band ahead (a week, two weeks)
 * on its own line under the ranges, its coverage overall and on the dear
 * rows, its cases and its own test (amber when it fails). Only the stock
 * for the reset draws from them: they leave the ranges' state as it is.
 */
function AheadLine(p: { label: string; cases: number; cover: number | null; dear: number | null; state: string }) {
  const parts: string[] = [];
  if (p.cover !== null) parts.push(Lf("{ratio} dentro", "{ratio} inside", { ratio: Fmt.ratio(p.cover) }));
  if (p.dear !== null) parts.push(Lf("{ratio} a prezzi alti", "{ratio} at high prices", { ratio: Fmt.ratio(p.dear) }));
  if (p.cases > 0) parts.push(p.cases === 1 ? L("1 caso", "1 case") : Lf("{cases} casi", "{cases} cases", { cases: Fmt.int(p.cases) }));
  const state = weekStateName(p.state);
  return <div style={p.state === "failed" ? { color: "var(--caution)" } : undefined}>{parts.length ? `${p.label}: ${parts.join(", ")} (${state})` : `${p.label}: ${state}`}</div>;
}

/** The price bands a week and two weeks ahead, a line each. */
function AheadLines(p: { c: CalibrationInfo }) {
  const c = p.c;
  return (
    <>
      <AheadLine label={L("Prezzi a una settimana (solo scorte per il reset)", "Prices a week ahead (stock for the reset only)")} cases={c.price_cases_7d} cover={c.price_cover_7d} dear={c.price_dear_7d} state={c.price_state_7d} />
      <AheadLine label={L("Prezzi a due settimane (solo scorte per il reset)", "Prices two weeks ahead (stock for the reset only)")} cases={c.price_cases_14d} cover={c.price_cover_14d} dear={c.price_dear_14d} state={c.price_state_14d} />
    </>
  );
}

/** The ranges' tables of this house: what their tests found, and a measurement on demand. */
function RangesRow() {
  const key = marketKey(market());
  const stored = useLoad(() => engine.calibration(market()), [], { quiet: true });
  const m = useMeasure();
  const mine = m && m.market === key ? m : null;
  const c = mine?.info ?? stored.data ?? null;
  let helper: string | undefined;
  let tone: "caution" | undefined;
  if (mine?.running) helper = L("Misura in corso: può volerci un minuto.", "Measuring: it may take a minute.");
  else if (mine?.error) {
    helper = Lf("Misura non riuscita: {error}", "The measurement failed: {error}", { error: mine.error });
    tone = "caution";
  } else if (c && c.measured_at === null) helper = L("Fasce non ancora misurate: servono due settimane di prezzi salvati.", "Ranges not measured yet: two weeks of saved prices are needed.");
  const measured = c && c.measured_at !== null ? c : null;
  const failed = measured?.price_classes_failed ?? 0;
  return (
    <SettingRow
      label={L("Fasce", "Ranges")}
      helper={helper}
      helperTone={tone}
      below={
        measured ? (
          <div class="set-ranges">
            <div>{rangesSentence(measured)}</div>
            <AheadLines c={measured} />
            {failed > 0 && (
              <div>{failed === 1 ? L("1 classe di prezzo non stimabile", "1 class of price cannot be estimated") : Lf("{failed} classi di prezzo non stimabili", "{failed} classes of price cannot be estimated", { failed })}</div>
            )}
            {measured.plans_tested > 0 && (
              <div class="caption">
                {Lf("Piani interi nella fascia: {plans_inside} su {plans_tested}", "Whole plans inside their range: {plans_inside} of {plans_tested}", { plans_inside: Fmt.int(measured.plans_inside), plans_tested: Fmt.int(measured.plans_tested) })}
              </div>
            )}
          </div>
        ) : undefined
      }
    >
      <button class="btn" disabled={!!mine?.running} onClick={() => runMeasure(market())}>
        {mine?.running && <Spinner />}
        {mine?.running ? L("Misura in corso…", "Measuring…") : L("Misura ora", "Measure now")}
      </button>
    </SettingRow>
  );
}

// ----------------------------------------------------------- auction lives

/** A length's test of the chances from real auctions, in words. */
function livesStateName(s: string): string {
  switch (s) {
    case "on":
      return L("in uso", "in use");
    case "few":
      return L("pochi casi", "few cases");
    case "worse":
      return L("non fa meglio", "not better");
    case "reverted":
      return L("tornata alla misura di tutte le case", "back to the measure of every house");
    case "not_used":
      return L("misurata, non usata", "measured, not used");
    default:
      return s;
  }
}

/** The database file in MB (one decimal under 10). */
function megabytes(bytes: number): string {
  const mb = bytes / 1_048_576;
  return Fmt.number(mb, mb < 10 ? 1 : 0);
}

/** The test per length of auction, behind the row's "?": `2 h  in uso`, then its cases and the two Brier scores. */
function LivesTest(p: { horizons: LivesHorizonInfo[] }) {
  return (
    <div class="set-lives-test">
      {p.horizons.map((h) => (
        <div class="set-lives-h" key={h.hours}>
          <span class="set-lives-hours">{`${h.hours} h`}</span>
          <div>
            <div style={{ color: h.state === "on" ? "var(--profit)" : undefined }}>{livesStateName(h.state)}</div>
            <div class="caption">
              {h.cases === 1 ? L("1 caso", "1 case") : Lf("{cases} casi", "{cases} cases", { cases: Fmt.int(h.cases) })}
              {h.cases > 0 &&
                " · " +
                  Lf("Brier {brier_auctions} contro {brier_reconstruction}", "Brier {brier_auctions} against {brier_reconstruction}", { brier_auctions: Fmt.number(h.brier_auctions, 3), brier_reconstruction: Fmt.number(h.brier_reconstruction, 3) })}
            </div>
          </div>
        </div>
      ))}
    </div>
  );
}

/**
 * The lives of this house's auctions from the hourly Battle.net scans: the
 * engine's lines (state, how your auctions are matched, cancellations among
 * your early ones, the hours of sale, lengths never used), the test per
 * length behind the "?", the size of the database. Measured once a day
 * after a refresh: no button.
 */
function LivesRow() {
  const lives = useLoad(() => engine.auctionLives(market()), [], { quiet: true });
  const v = lives.data;
  if (!v) {
    if (!lives.error) return null;
    return <SettingRow label={L("Vite delle aste", "Auction lives")} helper={lives.error} helperTone="caution" />;
  }
  return (
    <SettingRow
      label={L("Vite delle aste", "Auction lives")}
      help={v.horizons.length > 0 ? <LivesTest horizons={v.horizons} /> : undefined}
      below={
        <div class="set-ranges set-lives">
          {v.sentences
            .filter((s) => s)
            .map((s, i) => (
              <div key={i}>{s}</div>
            ))}
          <div class="caption">
            {Lf("Database: {megabytes} MB, di cui {lives} vite delle aste", "Database: {megabytes} MB, of which {lives} auction lives", { megabytes: megabytes(v.database_bytes), lives: Fmt.int(v.lives) })}
          </div>
        </div>
      }
    />
  );
}

/** How the forecasts did on this house's own saved prices: run on demand, per horizon against "the price stays". */
function ForecastCheck() {
  const c = useCheck();
  const key = marketKey(market());
  const mine = c && c.market === key ? c : null;
  const r = mine?.report ?? null;
  const empty = !!r && (r.forecasts === 0 || r.horizons.every((h) => h.cells === 0));
  let helper: string;
  let tone: "caution" | undefined;
  if (mine?.running) helper = L("Verifica in corso: può volerci qualche secondo.", "Checking: it may take a few seconds.");
  else if (mine?.error) {
    helper = Lf("Verifica non riuscita: {error}", "The check failed: {error}", { error: mine.error });
    tone = "caution";
  } else if (empty) helper = Lf("Servono almeno {check_min_days} giorni di prezzi salvati.", "At least {check_min_days} days of saved prices are needed.", { check_min_days: CHECK_MIN_DAYS });
  else if (r && mine)
    helper = Lf("{items} oggetti, {forecasts} previsioni · {age}", "{items} items, {forecasts} forecasts · {age}", { items: Fmt.int(r.items), forecasts: Fmt.int(r.forecasts), age: Fmt.age(mine.at) });
  else helper = L("Rifà le previsioni dei 30 giorni passati sui prezzi salvati.", "Makes the past 30 days' forecasts again on the saved prices.");
  return (
    <SettingsGroup
      title={L("Affidabilità delle previsioni", "How reliable the forecasts are")}
      help={[
        L(
          "L'app rifà le previsioni degli ultimi 30 giorni di questa casa d'aste, giorno per giorno, con i soli prezzi che aveva allora, e le confronta con i prezzi arrivati dopo.",
          "The app makes the forecasts of this auction house's last 30 days again, day by day, with only the prices it had then, and checks them against the prices that came after.",
        ),
        L(
          "Il metro è la regola più semplice, “il prezzo resta com'è”: più preciso vuole dire un errore più piccolo del suo. La banda dell'80% dovrebbe contenere il prezzo vero circa 8 volte su 10.",
          "The yardstick is the simplest rule, “the price stays as it is”: more accurate means a smaller error than its. The 80% band should hold the real price about 8 times in 10.",
        ),
        L(
          "Le fasce: sui prezzi salvati di questa casa l'app prova quante volte la fascia di un prezzo, e quella del profitto dei lotti scelti dal piano, contiene il risultato vero. Una fascia compare nelle pagine solo se la sua prova passa; altrimenti resta la stima, senza fascia.",
          "The ranges: on this house's saved prices the app tests how often the range of a price, and that of the profit of the batches the plan picked, holds the real result. A range shows on the pages only when its test passes; otherwise the estimate stays, with no range.",
        ),
      ]}
    >
      <SettingRow
        label={L("Verifica sullo storico", "Check on the history")}
        helper={helper}
        helperTone={tone}
        below={r && !empty ? <CheckTable r={r} /> : undefined}
      >
        <button class="btn" disabled={!!mine?.running} onClick={() => runCheck(market())}>
          {mine?.running && <Spinner />}
          {mine?.running ? L("Verifica in corso…", "Checking…") : L("Verifica ora", "Check now")}
        </button>
      </SettingRow>
      <RangesRow />
      <LivesRow />
    </SettingsGroup>
  );
}

// -------------------------------------------------------------------- data

const TK_URL = "https://auctionhouse.tk.gg";

/** The credit of the sales measured per house, with its link. */
function TkCredit() {
  return (
    <>
      {L("Vendite e prezzi orari per casa: ", "Sales and hourly prices per house: ")}
      <a {...link(() => void act(() => call("app.open_url", { url: TK_URL })))}>
        auctionhouse.tk.gg <ExternalLink size={12} />
      </a>
      {L(" (dati derivati dall'API di Blizzard)", " (data derived from Blizzard's API)")}
    </>
  );
}

function sourceHelper(v: string): string {
  switch (v) {
    case "umbral":
      return L("Nessuna chiave: prezzi orari e 90 giorni di storico.", "No key: hourly prices and 90 days of history.");
    case "blizzard":
      return L("Aste ufficiali della tua casa, ogni ora.", "Your house's official auctions, every hour.");
    default:
      return L("Umbral Market, più le vendite reali con Battle.net.", "Umbral Market, plus real sales with Battle.net.");
  }
}

/** The tables kept for the auction lives, named in words beside their names. */
function tableLabel(table: string): string | null {
  switch (table) {
    case "auction_life":
      return L("vite delle aste", "auction lives");
    case "life_curve":
      return L("curve delle aste", "auction curves");
    default:
      return null;
  }
}

function DataTab(p: { app: AppState; s: AppSettings; open: (t: Tab) => void }) {
  const { app, s } = p;
  const stats = useLoad(() => engine.databaseStats(), [], { quiet: true, account: true });
  const [tables, setTables] = useState(false);
  const rows = (stats.data ?? []).reduce((n, t) => n + t.rows, 0);
  const keysNeeded = s.source === "blizzard" && !app.has_credentials;
  return (
    <>
      <SettingsGroup title={L("Prezzi", "Prices")}>
        <SettingRow
          label={L("Fonte dei prezzi", "Price source")}
          help={L(
            "Umbral Market non richiede chiavi: prezzi orari, volumi di vendita stimati (TradeSkillMaster), variazioni e 90 giorni di storico. Con le credenziali Battle.net l'app collega l'account e scansiona ogni ora anche le aste ufficiali della tua casa: confrontando una scansione con la precedente ricava le vendite reali, che dopo 6 ore si affiancano alle stime TSM e dopo 3 giorni le sostituiscono. Scegliendo Blizzard API anche i prezzi arrivano dalle aste ufficiali.",
            "Umbral Market needs no key: hourly prices, estimated sales volumes (TradeSkillMaster), changes and 90 days of history. With Battle.net credentials the app links the account and also scans your house's official auctions every hour: comparing each scan with the previous one it derives real sales, which join the TSM estimates after 6 hours and replace them after 3 days. With Blizzard API the prices come from the official auctions too.",
          )}
          helper={sourceHelper(s.source)}
        >
          {keysNeeded && (
            <>
              <StatusChip tone="warn" text={L("Servono le chiavi", "Keys needed")} />
              <button class="btn link" onClick={() => p.open("battlenet")}>
                Battle.net
              </button>
            </>
          )}
          <Select
            value={s.source}
            width={220}
            options={[
              { value: "auto", label: L("Automatica", "Automatic") },
              { value: "umbral", label: "Umbral Market" },
              { value: "blizzard", label: "Blizzard API" },
            ]}
            onChange={(source) => save({ source }, { refresh: true })}
          />
        </SettingRow>
        <SettingRow
          label={L("Vendite misurate per casa (auctionhouse.tk.gg)", "Sales measured per house (auctionhouse.tk.gg)")}
          help={L(
            "auctionhouse.tk.gg è un progetto amatoriale gratuito che legge ogni ora le aste di ogni casa di WoW Forever dall'API di Blizzard e ne deduce le vendite. Con questa opzione l'app scarica ogni ora la panoramica della tua casa (e delle altre due del ruleset, per il confronto tra case): le vendite di ognuna delle ultime 24 ore diventano le vendite al giorno misurate qui, al posto della stima regionale, e i prezzi orari riempiono le ore che mancano allo storico. Per gli oggetti che contano (prodotti e materiali del piano, scorta per il reset, oggetti degli eventi) scarica una volta 30 giorni di storico orario e le candele giornaliere, pochi oggetti per aggiornamento, uno alla volta. Le vendite sono contate per difetto: un'asta che poteva scadere non conta mai come venduta; sugli oggetti che non si impilano (equipaggiamento) sono solo stime. I dati orari si cancellano dopo 30 giorni, le candele giornaliere seguono lo storico conservato. Nessuna chiave nelle richieste: solo la casa e il numero dell'oggetto. Spegnendola l'app dimentica quello che ha portato.",
            "auctionhouse.tk.gg is a free hobby project that reads every WoW Forever auction house every hour from Blizzard's API and infers its sales. With this on, the app downloads your house's overview every hour (and the other two houses of the ruleset, for the comparison between houses): the units sold in each of the last 24 hours become the sales a day measured here, in place of the regional estimate, and the hourly prices fill the hours missing from the history. For the items that matter (the plan's products and materials, the stock for the reset, the items the events watch) it downloads 30 days of hourly history and the daily candles once, a few items per refresh, one at a time. Sales are counted low: an auction that could have expired never counts as sold; on items that do not stack (gear) they are estimates only. Hourly data is deleted after 30 days; the daily candles follow the history kept. No key in the requests: only the house and the item's number. Turned off, the app forgets what it brought.",
          )}
          helper={<TkCredit />}
        >
          <Toggle checked={s.tk_sales} onChange={(tk_sales) => save({ tk_sales }, { refresh: true })} />
        </SettingRow>
        <SettingRow label={L("Aggiornamento automatico", "Automatic refresh")} helper={app.next_refresh_at && !app.demo ? Lf("Prossimo {next_refresh_at}.", "Next {next_refresh_at}.", { next_refresh_at: Fmt.until(app.next_refresh_at) }) : undefined}>
          <NumberField
            label={L("Aggiornamento automatico", "Automatic refresh")}
            value={s.refresh_interval_minutes}
            min={15}
            max={1440}
            step={15}
            unit="min"
            onCommit={(refresh_interval_minutes) => save({ refresh_interval_minutes })}
          />
        </SettingRow>
        <SettingRow
          label={L("Storico conservato", "History kept")}
          help={
            s.history_days > 30
              ? L(
                  "Oltre 30 giorni: i dati di mercato derivano dall'API Blizzard, i cui termini ne limitano la conservazione a 30 giorni. Lascia 30 se distribuisci l'app.",
                  "Beyond 30 days: market data derives from the Blizzard API, whose terms limit retention to 30 days. Keep 30 if you distribute the app.",
                )
              : undefined
          }
          helper={s.history_days > 30 ? L("Oltre 30 giorni: limite dei termini Blizzard.", "Over 30 days: Blizzard's terms limit.") : undefined}
          helperTone="caution"
        >
          <NumberField label={L("Storico conservato", "History kept")} value={s.history_days} min={7} max={400} step={1} unit={L("giorni", "days")} onCommit={(history_days) => save({ history_days })} />
        </SettingRow>
      </SettingsGroup>

      <ForecastCheck />

      <SettingsGroup
        title={L("Dati locali", "Local data")}
        help={[
          L("Prezzi, personaggi e movimenti stanno in un database su questo PC.", "Prices, characters and ledger entries are in a database on this PC."),
          BLIZZARD_30(),
        ]}
      >
        <SettingRow
          label="Database"
          below={
            tables ? (
              <div class="well set-tables">
                {(stats.data ?? []).map((t) => (
                  <div class="row" key={t.table}>
                    <span class="grow">
                      <code>{t.table}</code>
                      {tableLabel(t.table) && <span class="muted">{` · ${tableLabel(t.table)}`}</span>}
                    </span>
                    <span class="num muted">{Fmt.int(t.rows)}</span>
                  </div>
                ))}
              </div>
            ) : undefined
          }
        >
          <span class="set-value">{stats.data ? Lf("{rows} righe", "{rows} rows", { rows: Fmt.int(rows) }) : "…"}</span>
          <Disclosure inline title={L("Tabelle", "Tables")} open={tables} onToggle={setTables} />
        </SettingRow>
        <SettingRow label={L("Cartella dei dati", "Data folder")}>
          <button class="btn" onClick={() => void act(() => call("app.show_data_folder"))}>
            <FolderOpen size={15} />
            {L("Mostra in Esplora file", "Show in File Explorer")}
          </button>
        </SettingRow>
        <SettingRow label={L("Manutenzione", "Maintenance")} helper={L("Toglie i dati oltre lo storico; fatta anche all'avvio.", "Removes data past the history; also done at launch.")}>
          <button
            class="btn"
            onClick={() =>
              void act(async () => {
                const n = await call<number>("app.maintenance");
                store.notice(Lf("{removed} righe tolte.", "{removed} rows removed.", { removed: Fmt.int(n) }));
                stats.reload();
              })
            }
          >
            {L("Esegui ora", "Run now")}
          </button>
        </SettingRow>
      </SettingsGroup>

      <ShareGroup />

      <BackupsGroup demo={app.demo} />

      <SettingsGroup
        title={L("Diagnostica", "Diagnostics")}
        help={L(
          "Un file di testo da allegare a una segnalazione: versioni, sistema, impostazioni, conteggi del database, ultimi aggiornamenti ed errori, freschezza dei prezzi, autodiagnosi e prestazioni dell'addon. Niente segreti (chiavi Battle.net, token, indirizzi delle notifiche e del modulo di feedback) e niente di personale: i nomi dei personaggi e la cartella dell'account diventano Personaggio 1, Account 1.",
          "A text file to attach to a report: versions, system, settings, database counts, the last refreshes and errors, the prices' freshness, the addon's self-test and performance. No secrets (Battle.net keys, tokens, the addresses of notifications and of the feedback form) and nothing personal: character names and the account folder become Character 1, Account 1.",
        )}
      >
        <SettingRow label={L("Esporta la diagnostica", "Export diagnostics")} helper={L("Scegli dove salvarla; l'app dice dove è andata.", "Choose where to save it; the app says where it went.")}>
          <button
            class="btn"
            onClick={() =>
              void act(async () => {
                const path = await call<string | null>("app.save_diagnostics");
                if (path) store.notice(Lf("Diagnostica salvata in {path}", "Diagnostics saved to {path}", { path }));
              })
            }
          >
            {L("Esporta…", "Export…")}
          </button>
        </SettingRow>
      </SettingsGroup>
    </>
  );
}

/** What a copy of the data is, in words. */
function backupKind(kind: string): string {
  switch (kind) {
    case "daily":
      return L("del giorno", "daily");
    case "migration":
      return L("prima dell'aggiornamento dei dati", "before the data was updated");
    case "restore":
      return L("i dati prima di un ripristino", "the data before a restore");
    default:
      return L("fatta a mano", "made by hand");
  }
}

function megabytesOf(bytes: number): string {
  return `${(bytes / 1_048_576).toLocaleString(undefined, { maximumFractionDigits: 1 })} MB`;
}

/** The copies of the data kept beside it (the last seven): one before every update of the data, one a day, one before a restore. Restore asks first. */
function BackupsGroup(p: { demo: boolean }) {
  const list = useLoad(() => engine.backups(), [], { quiet: true, account: true });
  const [chosen, setChosen] = useState<BackupEntryInfo | null>(null);
  const copies = list.data ?? [];
  return (
    <SettingsGroup
      title={L("Copie dei dati", "Backups")}
      help={L(
        "L'app copia i suoi dati una volta al giorno e prima di ogni aggiornamento dei dati a una nuova versione, nella cartella backups accanto al database; tiene le ultime sette. Se un aggiornamento dei dati non riesce, l'app rimette la copia fatta subito prima e lo dice. Ripristinare una copia sostituisce i dati di adesso, che restano in una copia a parte.",
        "The app copies its data once a day and before every update of the data to a new version, into the backups folder beside the database; it keeps the last seven. If an update of the data fails, the app puts back the copy taken just before and says so. Restoring a copy replaces the data now, which stays in a copy of its own.",
      )}
      trailing={
        <>
          <button class="btn small" disabled={p.demo} title={p.demo ? NOT_IN_DEMO() : undefined} onClick={() => void act(async () => { await engine.backupNow(); list.reload(); store.notice(L("Copia fatta.", "Copy made.")); })}>
            {L("Copia adesso", "Back up now")}
          </button>
          <button class="btn small" onClick={() => void act(() => call("app.show_backups_folder"))}>
            <FolderOpen size={13} />
            {L("Cartella", "Folder")}
          </button>
        </>
      }
    >
      {copies.length === 0 && <SettingRow label={L("Nessuna copia ancora", "No copy yet")} helper={L("La prima si fa oggi, con la manutenzione.", "The first is made today, with the maintenance.")} />}
      {copies.map((b) => (
        <SettingRow key={b.name} label={Fmt.date(b.at)} helper={`${backupKind(b.kind)} · ${megabytesOf(b.bytes)}`}>
          <button class="btn small" disabled={p.demo} title={p.demo ? NOT_IN_DEMO() : undefined} onClick={() => setChosen(b)}>
            {L("Ripristina", "Restore")}
          </button>
        </SettingRow>
      ))}
      {chosen && (
        <Confirm
          title={Lf("Ripristinare la copia del {date}?", "Restore the copy of {date}?", { date: Fmt.date(chosen.at) })}
          body={L(
            "I dati di adesso vengono sostituiti da quelli della copia e l'app riapre il database. I dati di adesso restano in una copia a parte, da ripristinare se cambi idea.",
            "The data now is replaced by the copy's and the app opens the database again. The data now stays in a copy of its own, to restore if you change your mind.",
          )}
          confirm={L("Ripristina", "Restore")}
          onClose={() => setChosen(null)}
          onConfirm={() =>
            void act(async () => {
              await call("app.restore_backup", { name: chosen.name });
              list.reload();
            })
          }
        />
      )}
    </SettingsGroup>
  );
}

// --------------------------------------------------------------- battle.net

function BattleNetTab(p: { app: AppState; linked: number | null }) {
  const { app } = p;
  const [clientId, setClientId] = useState("");
  const [clientSecret, setClientSecret] = useState("");
  const [savedId, setSavedId] = useState<string | null>(null);
  const [confirm, setConfirm] = useState(false);
  const redirect = useLoad(() => engine.battlenetRedirectUri(), [], { quiet: true, account: true });
  useEffect(() => {
    void call<string | null>("app.credentials_id").then(setSavedId).catch(() => undefined);
  }, [app.has_credentials]);

  const keysHelp = L(
    "Le credenziali sono tue e restano solo in Gestione credenziali di Windows: non vengono mai scritte nel database, nei log o inviate altrove che a oauth.battle.net. Nessuna password Battle.net è richiesta.",
    "The credentials are yours and stay only in Windows Credential Manager: never written to the database or logs, never sent anywhere but oauth.battle.net. No Battle.net password is ever asked.",
  );
  const blocked = !app.has_credentials ? NEEDS_KEYS() : app.demo ? NOT_IN_DEMO() : null;
  const linkedChip = p.linked !== null ? <StatusChip tone="ok" text={Lf("Collegato · {age}", "Linked · {age}", { age: Fmt.age(p.linked) })} /> : <StatusChip tone="off" text={L("Non collegato", "Not linked")} />;

  return (
    <>
      {app.has_credentials ? (
        <SettingsGroup title={L("Chiavi API", "API keys")} help={keysHelp}>
          <SettingRow label={L("Credenziali", "Credentials")} helper={savedId ? `Client ID ${savedId.slice(0, 6)}…` : undefined}>
            <StatusChip tone="ok" text={L("Salvate", "Saved")} />
            <button class="btn danger-text" onClick={() => setConfirm(true)}>
              {L("Rimuovi…", "Remove…")}
            </button>
          </SettingRow>
        </SettingsGroup>
      ) : (
        <SettingsGroup
          title={L("Chiavi API", "API keys")}
          help={keysHelp}
          footer={
            <>
              <span class="caption grow">
                <Lock size={13} />
                {L("Solo in Gestione credenziali di Windows.", "Only in Windows Credential Manager.")}
              </span>
              <button
                class="btn primary"
                disabled={!clientId.trim() || !clientSecret.trim()}
                onClick={() =>
                  void act(async () => {
                    await call("app.save_credentials", { client_id: clientId, client_secret: clientSecret });
                    setClientId("");
                    setClientSecret("");
                    store.notice(L("Salvato.", "Saved."));
                  })
                }
              >
                {L("Salva in modo sicuro", "Save securely")}
              </button>
            </>
          }
        >
          <SettingRow label="Client" helper={L("Crealo una volta su develop.battle.net.", "Create it once at develop.battle.net.")}>
            <button class="btn" onClick={() => void act(() => call("app.open_url", { url: "https://develop.battle.net/access/clients" }))}>
              <ExternalLink size={15} />
              {L("Crea un client", "Create a client")}
            </button>
          </SettingRow>
          <SettingRow label="Client ID">
            <input type="text" class="set-field" placeholder="Client ID" autoComplete="off" spellcheck={false} value={clientId} onInput={(e) => setClientId((e.target as HTMLInputElement).value)} />
          </SettingRow>
          <SettingRow label="Client Secret">
            <input type="password" class="set-field" placeholder="Client Secret" autoComplete="off" value={clientSecret} onInput={(e) => setClientSecret((e.target as HTMLInputElement).value)} />
          </SettingRow>
        </SettingsGroup>
      )}

      <SettingsGroup
        title="Account"
        help={[
          L(
            "Collega l'account per vedere subito tutti i tuoi personaggi, con livelli, professioni e ricette conosciute, anche quelli con cui non hai ancora giocato con l'addon. Oro, borse e aste arrivano dall'addon.",
            "Link your account to see all your characters right away, with levels, professions and known recipes, including those you have not played with the addon yet. Gold, bags and auctions come from the addon.",
          ),
          L(
            "Il login avviene sul sito di Blizzard: l'app non vede mai la tua password. Riceve un permesso di sola lettura del profilo WoW, usato una volta per l'elenco dei personaggi e poi scartato; i profili si aggiornano in seguito con le tue credenziali API, ogni sei ore. I dati del profilo scadono dopo 30 giorni senza aggiornamento, come richiedono i termini Blizzard.",
            "You log in on Blizzard's site: the app never sees your password. It receives read-only access to your WoW profile, used once for the character list and then discarded; profiles then refresh with your API credentials every six hours. Profile data expires after 30 days without a refresh, as Blizzard's terms require.",
          ),
        ]}
      >
        <SettingRow
          label={L("Account Battle.net", "Battle.net account")}
          helper={app.linking_battlenet ? L("In attesa del login nel browser…", "Waiting for the login in the browser…") : (blocked ?? L("Tutti i personaggi, con livelli e ricette.", "All characters, with levels and recipes."))}
        >
          {app.linking_battlenet ? (
            <>
              <Spinner />
              <button class="btn" onClick={() => void call("app.cancel_link")}>
                {L("Annulla", "Cancel")}
              </button>
            </>
          ) : (
            <>
              {linkedChip}
              <button class={`btn ${!blocked && p.linked === null ? "primary" : ""}`} disabled={!!blocked} onClick={() => void act(() => call("app.link_battlenet"))}>
                {p.linked === null ? L("Collega", "Link") : L("Ricollega", "Link again")}
              </button>
            </>
          )}
        </SettingRow>
        <SettingRow label={L("Profili", "Profiles")} helper={blocked ?? L("Si aggiornano da soli ogni 6 ore.", "They refresh by themselves every 6 hours.")}>
          <button class="btn" disabled={!!blocked} onClick={() => void act(() => call("app.sync_profiles"))}>
            {L("Aggiorna ora", "Refresh now")}
          </button>
        </SettingRow>
        <SettingRow label={L("URL di reindirizzamento", "Redirect URL")} helper={L("Da aggiungere una volta ai Redirect URLs del client.", "Add it once to the client's Redirect URLs.")}>
          <span class="set-code">{redirect.data ?? "…"}</span>
          <button class="btn icon" title={L("Copia", "Copy")} aria-label={L("Copia", "Copy")} onClick={() => redirect.data && void navigator.clipboard.writeText(redirect.data).then(() => store.notice(L("Copiato.", "Copied.")))}>
            <Copy size={15} />
          </button>
        </SettingRow>
      </SettingsGroup>

      {confirm && (
        <Confirm
          title={L("Rimuovere le chiavi Battle.net?", "Remove the Battle.net keys?")}
          body={L(
            "Prezzi Blizzard, vendite reali e profili smettono di aggiornarsi. Puoi salvarle di nuovo quando vuoi.",
            "Blizzard prices, real sales and profiles stop refreshing. You can save them again at any time.",
          )}
          confirm={L("Rimuovi", "Remove")}
          onClose={() => setConfirm(false)}
          onConfirm={() => void act(() => call("app.delete_credentials"))}
        />
      )}
    </>
  );
}

// ------------------------------------------------------------ notifications

interface SavedChannel {
  kind: string;
  masked: string;
}

function NotificationsTab(p: { s: AppSettings }) {
  const { app } = useStore();
  const [discord, setDiscord] = useState("");
  const [ntfy, setNtfy] = useState("");
  const [saved, setSaved] = useState<SavedChannel[] | null>(null);
  const [confirm, setConfirm] = useState(false);
  const load = () => void call<SavedChannel[]>("app.saved_channels").then(setSaved).catch(() => undefined);
  useEffect(load, [app?.revision]);

  const list = saved ?? [];
  const of = (kind: string) => list.filter((c) => c.kind === kind).map((c) => c.masked);
  const savedLine = (kind: string) => (of(kind).length ? L("Salvato: ", "Saved: ") + of(kind).join(", ") : null);
  const ntfyLink = (
    <a {...link(() => void act(() => call("app.open_url", { url: "https://ntfy.sh" })))}>
      {L("Cos'è ntfy", "What is ntfy")} <ExternalLink size={11} />
    </a>
  );
  const count = list.length;

  return (
    <>
      <SettingsGroup title={L("Su questo computer", "On this computer")}>
        <SettingRow label={L("Notifiche di sistema", "System notifications")} helper={L("Occasioni e soglie dei tuoi oggetti.", "Bargains and your item thresholds.")}>
          <Toggle checked={p.s.notifications} onChange={(notifications) => save({ notifications })} />
        </SettingRow>
      </SettingsGroup>

      <SettingsGroup
        title={L("Telefono e Discord", "Phone and Discord")}
        help={[
          L(
            "Le aste con qualcuno sotto di te, i tempi di ricarica pronti, le occasioni e le soglie dei tuoi oggetti arrivano anche sul telefono o su Discord, una volta sola per avviso. L'app li invia direttamente, senza server intermedi.",
            "Undercut auctions, ready cooldowns, bargains and your item thresholds also reach your phone or Discord, once per alert. The app sends them directly, with no server in between.",
          ),
          L(
            "Gli indirizzi restano in Gestione credenziali di Windows: chi conosce un webhook può scriverci. Per ntfy scegli un argomento lungo e difficile da indovinare, poi iscriviti dall'app ntfy sul telefono.",
            "The addresses stay in Windows Credential Manager: whoever knows a webhook can post to it. For ntfy pick a long, hard-to-guess topic, then subscribe from the ntfy app on your phone.",
          ),
        ]}
        footer={
          <>
            {count > 0 && (
              <button class="btn danger-text" onClick={() => setConfirm(true)}>
                {L("Rimuovi i canali…", "Remove channels…")}
              </button>
            )}
            <span class="caption grow" style={{ justifyContent: "flex-end" }}>
              {L("Un campo vuoto tiene l'indirizzo salvato.", "An empty field keeps the saved address.")}
            </span>
            <button
              class="btn primary"
              disabled={!discord.trim() && !ntfy.trim()}
              onClick={() =>
                void act(async () => {
                  const next = await call<SavedChannel[]>("app.update_channels", { discord: discord.trim() || null, ntfy: ntfy.trim() || null });
                  setSaved(next);
                  setDiscord("");
                  setNtfy("");
                  store.notice(L("Salvato.", "Saved."));
                })
              }
            >
              {L("Salva in modo sicuro", "Save securely")}
            </button>
          </>
        }
      >
        <SettingRow label={L("Canali salvati", "Saved channels")}>
          {count > 0 ? <StatusChip tone="ok" text={count === 1 ? L("1 canale", "1 channel") : Lf("{count} canali", "{count} channels", { count })} /> : <StatusChip tone="off" text={L("Nessuno", "None")} />}
        </SettingRow>
        <SettingRow label="Discord webhook" helper={savedLine("discord") ?? undefined}>
          <input type="password" class="set-field wide" placeholder="https://discord.com/api/webhooks/…" autoComplete="off" value={discord} onInput={(e) => setDiscord((e.target as HTMLInputElement).value)} />
          <button class="btn" disabled={!discord.trim().startsWith("https://")} onClick={() => void act(() => call("app.test_channel", { url: discord }))}>
            {L("Prova", "Test")}
          </button>
        </SettingRow>
        <SettingRow
          label="ntfy"
          helper={
            <>
              {savedLine("ntfy") ?? L("Un argomento lungo e segreto.", "A long, secret topic.")} {ntfyLink}
            </>
          }
          helperTitle={savedLine("ntfy") ?? L("Un argomento lungo e segreto.", "A long, secret topic.")}
        >
          <input type="password" class="set-field wide" placeholder={"https://ntfy.sh/" + L("argomento-segreto", "secret-topic")} autoComplete="off" value={ntfy} onInput={(e) => setNtfy((e.target as HTMLInputElement).value)} />
          <button class="btn" disabled={!ntfy.trim().startsWith("https://")} onClick={() => void act(() => call("app.test_channel", { url: ntfy }))}>
            {L("Prova", "Test")}
          </button>
        </SettingRow>
      </SettingsGroup>

      {confirm && (
        <Confirm
          title={L("Rimuovere i canali di notifica?", "Remove the notification channels?")}
          body={L("Discord e ntfy non riceveranno più avvisi.", "Discord and ntfy will no longer receive alerts.")}
          confirm={L("Rimuovi", "Remove")}
          onClose={() => setConfirm(false)}
          onConfirm={() =>
            void act(async () => {
              await call("app.save_channels", { urls: [] });
              setSaved([]);
            })
          }
        />
      )}
    </>
  );
}

// ------------------------------------------------------------------- about

/** Where to say what works and what does not: the site's feedback page (it
 *  posts to the project's Discord) and the Discord itself. */
const DISCORD_URL = "https://discord.gg/Mbw7CKqhy";

/** The website's feedback page by language: only Italian has its own. */
const FEEDBACK_PAGES: Record<string, string> = { it: "https://azerothcapital.com/it/feedback/" };

/** The feedback page in the app's language, told this version:
 *  ".../feedback/?v=0.29.0&p=windows". */
function feedbackUrl(version: string): string {
  // The website speaks Italian and English: every other language reads the English page.
  const base = FEEDBACK_PAGES[lang()] ?? "https://azerothcapital.com/feedback/";
  return `${base}?v=${encodeURIComponent(version || "")}&p=windows`;
}

function AboutTab(p: { app: AppState }) {
  const { app } = p;
  return (
    <>
      <SettingsGroup title={L("Versione", "Version")}>
        <SettingRow label="Azeroth Capital">
          <span class="set-value selectable">
            {app.app_version} (build {app.build}){app.commit ? ` · ${app.commit}` : ""}
          </span>
        </SettingRow>
        <UpdateRow />
        <RollbackRow app={app} />
      </SettingsGroup>

      <SettingsGroup title={L("Feedback e community", "Feedback and community")}>
        <SettingRow
          label={L("Un problema o un'idea?", "A problem or an idea?")}
          helper={L(
            "La pagina si apre nel browser con la versione dell'app già scritta; il messaggio arriva sul Discord del progetto.",
            "The page opens in your browser with the app's version filled in; the message reaches the project's Discord.",
          )}
        >
          <button class="btn" onClick={() => void act(() => call("app.open_url", { url: feedbackUrl(app.app_version) }))}>
            {L("Invia feedback…", "Send feedback…")}
          </button>
        </SettingRow>
        <SettingRow label="Discord" helper={L("Le novità di ogni versione, aiuto e idee.", "News of each version, help and ideas.")}>
          <a {...link(() => void act(() => call("app.open_url", { url: DISCORD_URL })))}>
            {L("Entra nel Discord", "Join the Discord")} <ExternalLink size={12} />
          </a>
        </SettingRow>
      </SettingsGroup>

      <SettingsGroup title="Privacy">
        <SettingRow label={privacyTitle()} help={[...privacyLines(), BLIZZARD_30()]}>
          <button class="btn link" onClick={() => store.openSettings("dati")}>
            {L("Impostazioni › Dati", "Settings › Data")}
          </button>
        </SettingRow>
      </SettingsGroup>

      <SettingsGroup title={L("Note legali e fonti", "Legal and sources")}>
        <SettingRow
          label={
            <a {...link(() => void act(() => call("app.open_url", { url: "https://umbralmarket.com/forever" })))}>
              Data by Umbral Market <ExternalLink size={12} />
            </a>
          }
          helper={L("Volumi di vendita stimati: TradeSkillMaster (tramite Umbral Market).", "Estimated sales volumes: TradeSkillMaster (through Umbral Market).")}
        />
        <SettingRow
          label={
            <a {...link(() => void act(() => call("app.open_url", { url: TK_URL })))}>
              auctionhouse.tk.gg <ExternalLink size={12} />
            </a>
          }
          helper={L(
            "Vendite e prezzi orari per casa: auctionhouse.tk.gg (dati derivati dall'API di Blizzard). Progetto amatoriale, non affiliato a Blizzard.",
            "Sales and hourly prices per house: auctionhouse.tk.gg (data derived from Blizzard's API). A hobby project, not affiliated with Blizzard.",
          )}
        />
        <WorldSourceRow />
        <SettingRow
          label={L("Nessuna automazione", "No automation")}
          helper={L("Ogni acquisto, vendita o annullamento dell'addon parte da un tuo clic o da un tuo tasto.", "Every purchase, post or cancellation by the addon starts from your click or key press.")}
          helperTitle={L(
            "Nessuna automazione: l'addon prepara acquisti, vendite e annullamenti, ma ognuno parte solo da un tuo clic o da un tuo tasto, un'azione per volta.",
            "No automation: the addon prepares purchases, posts and cancellations, but each one starts only from your click or key press, one action each time.",
          )}
        />
        <div class="set-row-wrap">
          <div class="set-row stack">
            <div class="set-label">Blizzard</div>
            <div class="set-legal">
              {L(
                "Azeroth Capital è un progetto indipendente, non affiliato né approvato da Blizzard Entertainment. World of Warcraft è un marchio di Blizzard Entertainment, Inc.",
                "Azeroth Capital is an independent project, not affiliated with or endorsed by Blizzard Entertainment. World of Warcraft is a trademark of Blizzard Entertainment, Inc.",
              )}
            </div>
          </div>
        </div>
        <SettingRow label={L("Licenze", "Licences")} helper={L("Carattere Cinzel: SIL Open Font License. Icone: Lucide (ISC).", "Cinzel typeface: SIL Open Font License. Icons: Lucide (ISC).")} />
      </SettingsGroup>
    </>
  );
}

const WORLD_URL = "https://github.com/JIVESCORP/eg-link-output-wowf";

/** The world catalogue: its credit (the licence asks for it), how old it is and what it holds. */
function WorldSourceRow() {
  const status = useLoad(() => engine.worldStatus(), [], { quiet: true, account: true });
  const w = status.data;
  const held = w && w.sources > 0
    ? Lf(
        "Build {build}, dati fino al {at}: {merchants} mercanti, {offers} offerte, {sources} fonti di bottino, {creatures} creature, {trainers} istruttori. Scaricato una volta al giorno, solo i file cambiati.",
        "Build {build}, data up to {at}: {merchants} merchants, {offers} offers, {sources} loot sources, {creatures} creatures, {trainers} trainers. Downloaded once a day, only the files that changed.",
        { build: w.build ?? "?", at: w.at ?? "?", merchants: Fmt.int(w.merchants), offers: Fmt.int(w.offers), sources: Fmt.int(w.sources), creatures: Fmt.int(w.creatures), trainers: Fmt.int(w.trainers) },
      )
    : w?.last_error
      ? Lf("Non ancora scaricato: {last_error}", "Not downloaded yet: {last_error}", { last_error: w.last_error })
      : L("Non ancora scaricato: arriva con il prossimo aggiornamento dei prezzi.", "Not downloaded yet: it comes with the next price refresh.");
  return (
    <SettingRow
      label={
        <a {...link(() => void act(() => call("app.open_url", { url: WORLD_URL })))}>
          {L("Dati del mondo: Efficient Games", "World data: Efficient Games")} <ExternalLink size={12} />
        </a>
      }
      helper={`${w?.credit ?? L("Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco", "World data: Efficient Games (CC BY 4.0), selected and merged across game builds")}. ${held}`}
      helperTitle={L(
        "Mercanti e prezzi, istruttori, creature, nodi e pesca con quello che lasciano cadere: il set di dati EG Link di Efficient Games (https://efficient.games), licenza CC BY 4.0, raccolto dai giocatori che usano il loro addon. L'app lo seleziona e lo unisce tra le build del gioco. I contenuti del gioco (i nomi) sono di Blizzard Entertainment. Nessun dato personale.",
        "Merchants and prices, trainers, creatures, nodes and fishing with what they drop: Efficient Games' EG Link data set (https://efficient.games), CC BY 4.0, gathered by the players who use their addon. The app selects it and merges it across the game's builds. Game content (names) belongs to Blizzard Entertainment. No personal data.",
      )}
    />
  );
}

/** Going back to the version this one was updated from, while there is one to go back to. */
function RollbackRow(p: { app: AppState }) {
  const r = p.app.rollback;
  const [asking, setAsking] = useState(false);
  if (!r || p.app.platform !== "windows") return null;
  const impossible = r.data === "impossible";
  const data =
    r.data === "restore"
      ? Lf(
          "I tuoi dati tornano alla copia del {date}, presa prima che questa versione li aggiornasse; quelli di adesso restano in una copia a parte.",
          "Your data goes back to the copy of {date}, taken before this version updated it; the data now stays in a copy of its own.",
          { date: Fmt.date(r.copy_at ?? 0) },
        )
      : impossible
        ? Lf(
            "La versione {previous} non sa leggere i tuoi dati come sono ora e non resta una copia che sappia leggere: non si può tornare indietro.",
            "Version {previous} cannot read your data as it is now and no copy it can read is left: going back is not possible.",
            { previous: r.previous },
          )
        : L("I tuoi dati restano come sono.", "Your data stays as it is.");
  const source = r.kept
    ? L("Il suo programma d'installazione è conservato su questo computer.", "Its installer is kept on this computer.")
    : L("Il suo programma d'installazione viene scaricato da GitHub e verificato con l'elenco della sua versione.", "Its installer is downloaded from GitHub and checked against its release's list.");
  return (
    <SettingRow
      label={L("Versione precedente", "Previous version")}
      helper={data}
      help={L(
        "Se una versione nuova non ti convince o non funziona, puoi tornare a quella di prima finché non arriva l'aggiornamento successivo. Se la versione nuova non finisce di avviarsi due volte di fila, l'app te lo propone da sola all'avvio.",
        "If a new version does not suit you or does not work, you can go back to the one before until the next update. If the new version does not finish starting twice in a row, the app offers it by itself at launch.",
      )}
    >
      <button class="btn" disabled={impossible || p.app.updating || p.app.demo} title={p.app.demo ? NOT_IN_DEMO() : undefined} onClick={() => setAsking(true)}>
        {p.app.updating ? <Spinner /> : null}
        {Lf("Torna alla {previous}", "Go back to {previous}", { previous: r.previous })}
      </button>
      {asking && (
        <Confirm
          title={Lf("Tornare alla versione {previous}?", "Go back to version {previous}?", { previous: r.previous })}
          body={
            <>
              <p>{L("L'app si chiude e avvia l'installazione della versione precedente.", "The app closes and starts the installation of the previous version.")}</p>
              <p>{source}</p>
              <p>{data}</p>
            </>
          }
          confirm={Lf("Torna alla {previous}", "Go back to {previous}", { previous: r.previous })}
          onClose={() => setAsking(false)}
          onConfirm={() => void act(() => call("app.go_back"))}
        />
      )}
    </SettingRow>
  );
}

/** The in-app update: the latest release against this app. */
function UpdateRow() {
  const { app } = useStore();
  const [info, setInfo] = useState<UpdateInfo | null>(app?.update ?? null);
  const [checking, setChecking] = useState(false);
  const check = () => {
    setChecking(true);
    void call<UpdateInfo>("app.check_update")
      .then(setInfo)
      .catch((e: unknown) => store.failWith(e))
      .finally(() => setChecking(false));
  };
  const installable = app?.platform === "windows";
  let control;
  if (checking) {
    control = (
      <button class="btn" disabled>
        <Spinner />
        {L("Cerca aggiornamenti", "Check for updates")}
      </button>
    );
  } else if (!info) {
    control = (
      <button class="btn" onClick={check}>
        {L("Cerca aggiornamenti", "Check for updates")}
      </button>
    );
  } else if (!info.newer) {
    control = (
      <>
        <StatusChip tone="ok" text={L("Ultima versione", "Latest version")} />
        <button class="btn link" onClick={check}>
          {L("Ricontrolla", "Check again")}
        </button>
      </>
    );
  } else {
    control = (
      <>
        <StatusChip tone="gold" text={Lf("Disponibile la {latest}", "Version {latest} available", { latest: info.latest })} />
        <a {...link(() => void act(() => call("app.open_url", { url: info.page })))}>{L("Novità", "What's new")}</a>
        {installable && (
          <button class="btn primary" disabled={app?.updating} onClick={() => void act(() => call("app.install_update"))}>
            {app?.updating ? <Spinner /> : null}
            {L("Aggiorna ora", "Update now")}
          </button>
        )}
      </>
    );
  }
  return (
    <SettingRow
      label={L("Aggiornamenti", "Updates")}
      help={L(
        "L'app controlla da sola una volta al giorno. «Aggiorna ora» scarica il programma d'installazione dell'ultima versione da GitHub, ne verifica l'impronta con l'elenco della versione, chiude l'app e avvia l'installazione. I tuoi dati restano.",
        "The app checks by itself once a day. “Update now” downloads the latest version's installer from GitHub, checks its fingerprint against the release's list, closes the app and starts the installation. Your data stays.",
      )}
      helper={L("Controllo automatico ogni giorno.", "Checked automatically every day.")}
    >
      {control}
    </SettingRow>
  );
}
