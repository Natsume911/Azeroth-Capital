// The first window, as the Mac app's OnboardingView: what the app gives in
// one line, the market the prices come from (region, realm type, faction),
// Start; the language in the corner, where the data come from behind a
// link. The demo is free to try: this window comes back when it is left.
// On Windows it also finds the game, so that Start puts the addon in it.

import { useEffect, useState } from "preact/hooks";
import { call } from "../bridge";
import { L, languageChoices, setLang, systemLanguage } from "../i18n";
import * as Fmt from "../format";
import { act, store, useStore, type AppState } from "../store";
import { Dialog, Disclosure, Select } from "../components/ui";
import { regionGuess } from "../start";
import { privacyLines, privacyTitle } from "./ShareResults";

export function Onboarding() {
  const { app } = useStore();
  const settings = app?.settings;
  const known = !!settings?.terms_acknowledged;
  // The system's language until Start (the stored one is only the engine's
  // default then); after, the one chosen. The region likewise.
  const [language, setLanguage] = useState(known ? settings!.language : systemLanguage());
  const [region, setRegion] = useState(known ? settings!.region : regionGuess(Intl.DateTimeFormat().resolvedOptions().timeZone));
  const [ruleset, setRuleset] = useState(settings?.ruleset ?? "normal");
  const [house, setHouse] = useState(settings?.house === "horde" ? "horde" : "alliance");
  // The game is found while this window is open, its save read: the house of
  // the character played takes the place of the one proposed, unless the
  // player has chosen here.
  const [chosen, setChosen] = useState(false);
  const choose = (set: (v: string) => void) => (v: string) => {
    setChosen(true);
    set(v);
  };
  const played = app && !app.demo ? app.played_market : null;
  useEffect(() => {
    if (!played || chosen) return;
    setRegion(played.region);
    setRuleset(played.ruleset);
    setHouse(played.house === "horde" ? "horde" : "alliance");
  }, [played?.region, played?.ruleset, played?.house]);
  const [sources, setSources] = useState(false);
  const [working, setWorking] = useState(false);
  // Said again at every drawing: until Start the app's own state sets the
  // system's language each time it changes.
  setLang(language);
  // The game where it is usually installed, looked for without asking.
  useEffect(() => {
    if (app && !app.wow_folder && !app.folder_away) void call("app.detect_game_folder").catch(() => undefined);
  }, []);

  if (!app || !settings) return null;
  const save = () => call("app.save_settings", { settings: { ...settings, language, region, ruleset, house, terms_acknowledged: true } });
  const run = async (fn: () => Promise<unknown>) => {
    setWorking(true);
    await act(fn);
    setWorking(false);
  };
  const start = async () => {
    await save();
    await call("app.dismiss_onboarding");
    store.open("today");
    // The prices first, on their own: the addon goes in the game meanwhile.
    const prices = call("app.refresh", { force: true });
    const now = await call<AppState>("app.state");
    if (now.wow_folder && now.addon_status !== "current") await call("app.install_addon").catch(() => undefined);
    await prices;
  };
  const demo = async () => {
    await save();
    await call("app.set_demo", { on: true });
  };

  return (
    <Dialog onClose={() => undefined} wide>
      <div class="row" style={{ gap: "14px" }}>
        <img src="./mark.svg" width={56} height={56} alt="" />
        <div class="grow">
          <div class="brand" style={{ fontSize: "1.5rem", letterSpacing: "3px", color: "var(--gold-bright)", fontWeight: 600 }}>
            AZEROTH CAPITAL
          </div>
        </div>
        <Select value={language} title={L("Lingua", "Language")} options={languageChoices()} onChange={setLanguage} />
      </div>
      <div style={{ fontSize: "1.0625rem" }}>
        {L("Ti dice cosa fare oggi per guadagnare oro in WoW Forever, con i prezzi veri della tua casa d'aste.", "It tells you what to do today to make gold in WoW Forever, with the real prices of your auction house.")}
      </div>
      <div class="well col" style={{ gap: "10px" }}>
        <div class="row">
          <span class="grow">{L("Regione", "Region")}</span>
          <Select value={region} title={L("Regione", "Region")} width={200} options={Fmt.regions()} onChange={choose(setRegion)} />
        </div>
        <div class="row">
          <span class="grow">{L("Tipo di reame", "Realm type")}</span>
          <Select value={ruleset} title={L("Tipo di reame", "Realm type")} width={200} options={Fmt.rulesets()} onChange={choose(setRuleset)} />
        </div>
        <div class="row">
          <span class="grow">{L("Fazione", "Faction")}</span>
          <Select
            value={house}
            title={L("Fazione", "Faction")}
            width={200}
            options={[
              { value: "alliance", label: L("Alleanza", "Alliance") },
              { value: "horde", label: L("Orda", "Horde") },
            ]}
            onChange={choose(setHouse)}
          />
        </div>
        <div class="caption">{L("Non sei sicuro? Con l'addon l'app segue il personaggio che giochi e si corregge da sola.", "Not sure? With the addon the app follows the character you play and puts this right by itself.")}</div>
      </div>
      {app.wow_folder && app.addon_status !== "current" && <div class="caption">{L("Il gioco è stato trovato: «Inizia» ci mette anche l'addon.", "The game was found: “Start” also puts the addon in it.")}</div>}
      <div class="row">
        <button class="btn" disabled={working} onClick={() => void run(demo)}>
          {L("Prova la demo", "Try the demo")}
        </button>
        <div class="grow" />
        <button class="btn primary" disabled={working} onClick={() => void run(start)}>
          {L("Inizia", "Start")}
        </button>
      </div>
      <div class="col" style={{ gap: "6px" }}>
        <div class="row caption">
          <span class="grow">
            {privacyTitle()}. {L("Non affiliato a Blizzard.", "Not affiliated with Blizzard.")}
          </span>
          <Disclosure inline title={L("Da dove vengono i dati", "Where the data come from")} open={sources} onToggle={setSources} />
        </div>
        {sources && (
          <div class="col caption selectable" style={{ gap: "6px" }}>
            <div>
              {L(
                "Prezzi e vendite: Umbral Market, TradeSkillMaster e auctionhouse.tk.gg, ogni ora, senza chiavi; oppure l'API di Blizzard con le tue credenziali, i cui dati si cancellano dopo 30 giorni. La fonte dei prezzi è scritta in fondo alla finestra.",
                "Prices and sales: Umbral Market, TradeSkillMaster and auctionhouse.tk.gg, every hour, without keys; or Blizzard's API with your own credentials, whose data is deleted after 30 days. The prices' source is written at the bottom of the window.",
              )}
            </div>
            <div>{L("I tuoi personaggi: li legge l'addon nel gioco, e l'app dai file che il gioco salva.", "Your characters: the addon reads them in the game, and the app from the files the game saves.")}</div>
            {privacyLines().map((t) => (
              <div key={t}>{t}</div>
            ))}
          </div>
        )}
      </div>
    </Dialog>
  );
}
