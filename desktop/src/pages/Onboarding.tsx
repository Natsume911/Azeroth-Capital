// First launch, as the Mac app's OnboardingView: language, market, how it
// works and the data providers' terms, acknowledged before any download.
// On Windows it also finds the game and offers to install the addon.

import { useEffect, useState } from "preact/hooks";
import { call } from "../bridge";
import { L, setLang } from "../i18n";
import { act, store, useStore } from "../store";
import { Dialog, Select, Toggle } from "../components/ui";

export function Onboarding() {
  const { app } = useStore();
  const [language, setLanguage] = useState(app?.settings?.language ?? (navigator.language.startsWith("it") ? "it" : "en"));
  const [region, setRegion] = useState(app?.settings?.region ?? "eu");
  const [ruleset, setRuleset] = useState(app?.settings?.ruleset ?? "normal");
  const [house, setHouse] = useState(app?.settings?.house === "horde" ? "horde" : "alliance");
  const [accepted, setAccepted] = useState(false);
  const [, rerender] = useState(0);

  useEffect(() => {
    setLang(language);
    rerender((n) => n + 1);
  }, [language]);
  // The game where it is usually installed, found before asking.
  useEffect(() => {
    if (app && !app.wow_folder) void call("app.detect_game_folder").catch(() => undefined);
  }, []);

  if (!app?.settings) return null;
  const apply = async () => {
    await call("app.save_settings", { settings: { ...app.settings, language, region, ruleset, house, terms_acknowledged: true } });
    await call("app.dismiss_onboarding");
  };

  return (
    <Dialog onClose={() => undefined} wide>
      <div class="row" style={{ gap: "14px" }}>
        <img src="./mark.svg" width={64} height={64} alt="" />
        <div>
          <div class="brand" style={{ fontSize: "28px", letterSpacing: "3px", color: "var(--gold-bright)", fontWeight: 600 }}>
            AZEROTH CAPITAL
          </div>
          <div class="muted">{L("Il terminale finanziario per l'economia di WoW Forever", "The financial terminal for the WoW Forever economy")}</div>
        </div>
      </div>
      <div class="well col" style={{ gap: "10px" }}>
        <div class="row">
          <span class="grow">{L("Lingua", "Language")}</span>
          <Select
            value={language}
            width={200}
            options={[
              { value: "it", label: "Italiano" },
              { value: "en", label: "English" },
            ]}
            onChange={setLanguage}
          />
        </div>
        <div class="row">
          <span class="grow">{L("Regione", "Region")}</span>
          <Select value={region} width={200} options={["eu", "us", "kr", "tw"].map((r) => ({ value: r, label: r.toUpperCase() }))} onChange={setRegion} />
        </div>
        <div class="row">
          <span class="grow">Ruleset</span>
          <Select
            value={ruleset}
            width={200}
            options={[
              { value: "normal", label: "Normal" },
              { value: "pvp", label: "PvP" },
              { value: "rp", label: "RP" },
              { value: "rp-pvp", label: "RP-PvP" },
            ]}
            onChange={setRuleset}
          />
        </div>
        <div class="row">
          <span class="grow">{L("Fazione", "Faction")}</span>
          <Select
            value={house}
            width={200}
            options={[
              { value: "alliance", label: L("Alleanza", "Alliance") },
              { value: "horde", label: L("Orda", "Horde") },
            ]}
            onChange={setHouse}
          />
        </div>
        <div class="row">
          <span class="grow">
            {L("Cartella del gioco", "Game folder")}
            <div class="caption selectable">{app.wow_folder ?? L("non trovata: sceglila ora o più tardi nelle Impostazioni", "not found: choose it now or later in Settings")}</div>
          </span>
          <button class="btn" onClick={() => void act(() => call("app.choose_game_folder"))}>
            {L("Scegli…", "Choose…")}
          </button>
        </div>
      </div>
      <div class="col">
        <div class="strong">{L("Come funziona", "How it works")}</div>
        <div style={{ whiteSpace: "pre-line" }}>
          {L(
            "• I prezzi arrivano ogni ora da Umbral Market (nessuna chiave) o dall'API Blizzard con le tue credenziali.\n• L'addon registra oro, borse, banca, ricette e vendite; l'app li legge dopo /reload e gli rimanda prezzi e liste.\n• Tutto resta sul tuo PC. Nessuna telemetria, nessuna automazione in gioco.",
            "• Prices arrive hourly from Umbral Market (no key) or from the Blizzard API with your own credentials.\n• The addon records gold, bags, bank, recipes and sales; the app reads them after /reload and sends prices and lists back.\n• Everything stays on your PC. No telemetry, no in-game automation.",
          )}
        </div>
        <Toggle
          checked={accepted}
          onChange={setAccepted}
          label={
            <span class="caption" style={{ color: "var(--text)" }}>
              {L(
                "Ho capito: mostrerò l'attribuzione delle fonti dati, i dati Blizzard sono conservati al massimo 30 giorni e l'app non è affiliata a Blizzard.",
                "I understand: data sources are attributed, Blizzard data is kept at most 30 days, and the app is not affiliated with Blizzard.",
              )}
            </span>
          }
        />
      </div>
      <div class="row">
        <button
          class="btn"
          disabled={!accepted}
          onClick={() =>
            void act(async () => {
              await apply();
              await call("app.set_demo", { on: true });
            })
          }
        >
          {L("Esplora la demo", "Explore the demo")}
        </button>
        <div class="grow" />
        <button
          class="btn primary"
          disabled={!accepted}
          onClick={() =>
            void act(async () => {
              await apply();
              if (app.wow_folder && app.addon_status !== "current") await call("app.install_addon").catch(() => undefined);
              store.open("today");
              await call("app.refresh", { force: true });
            })
          }
        >
          {L("Inizia", "Start")}
        </button>
      </div>
    </Dialog>
  );
}
