# Translating Azeroth Capital

Azeroth Capital speaks Italian and English everywhere: the addon, the Mac app,
the Windows app and the engine's sentences. Any other language comes from a
**catalogue**: a JSON file a translator writes, with no change to the code.

## How keys work

Every text is written in the code as a pair, Italian then English:

| Where | Pair | With values |
| --- | --- | --- |
| addon (Lua) | `ns.T("Mercato", "Market")` | `string.format(ns.T("%d pezzi", "%d units"), n)` |
| Mac app (Swift) | `L("Mercato", "Market")` | `Lf("Circa {n} minuti", "About {n} minutes", ["n": "\(n)"])` |
| Windows app (TS) | `L("Mercato", "Market")` | `Lf("Circa {n} minuti", "About {n} minutes", { n })` |
| engine (Rust) | `tr(&settings, "Mercato", "Market")` | `trf(&settings, "Circa {n} minuti", "About {n} minutes", &[("n", &n)])` |

**The English text is the key.** Italian stays in the code; another language
looks the English text up in its catalogue:

```
i18n/<surface>/<lang>.json      { "<English text>": "<translation>" }
```

The same rule holds on every surface: `it` → the Italian text, `en` → the
English text, any other language → the catalogue's translation, or the
English text when the catalogue lacks it. A missing translation is never an
error.

| Surface | Code read | Catalogue | How it ships |
| --- | --- | --- | --- |
| `addon` | `addon/AzerothCapital/*.lua` | `i18n/addon/<lang>.json` | compiled to `addon/AzerothCapital/Locales/<lang>.lua`, listed in the TOC |
| `app` | `apple/Sources/**/*.swift`, `desktop/src/**/*.ts(x)` | `i18n/app/<lang>.json` (one for both apps) | Mac: copied into `Contents/Resources/i18n` by `scripts/build-macos.sh`; Windows: bundled by Vite |
| `engine` | `crates/*/src/**/*.rs` | `i18n/engine/<lang>.json` | built into the engine (`include_str!`) |
| `site` | none yet | none | see [The website](#the-website) |

`i18n/<surface>/keys.json` is written by `scripts/i18n.py`: every key in use,
its Italian text and the files that use it. Read it to know what to
translate. Do not edit it.

### Languages

The codes a catalogue can have, and what picks them automatically:

| Code | Language | Game client (`GetLocale`) |
| --- | --- | --- |
| `de` | Deutsch | `deDE` |
| `fr` | Français | `frFR` |
| `es` | Español | `esES`, `esMX` |
| `pt` | Português (Brasil) | `ptBR` |
| `ru` | Русский | `ruRU` |
| `ko` | 한국어 | `koKR` |
| `zh-TW` | 繁體中文 | `zhTW` |
| `zh-CN` | 简体中文 | `zhCN` |

`it` and `en` are written in the code and never have a catalogue; `xx` is
the pseudo-locale.

**Who chooses.** In game: `/ac lang <code>` (or the options' *Language* row),
else the app's language (sent in `AzerothCapitalAppData.lang`), else the
game client's. In the apps: the language setting (`auto` follows the
system's preferred language), and the welcome screen shows the system's.
The pickers offer *Automatic*, *Italiano*, *English* and each language that
ships a catalogue, never another.

**The addon keeps one table.** A catalogue's file is kept in memory only
when its language is the game client's or the app's: any other returns at
once as it loads. After login only the table of the language spoken stays.
A full catalogue (every key of today's addon, about 1,860, translated) is
about 170 KB on disk and about 200 KB of Lua memory while kept; one that is
not kept costs nothing. So `/ac lang de` works on a German client or when
the app speaks German, and otherwise says so.

## Adding a language

1. Start the catalogues: `python3 -I scripts/i18n.py --sync de`. This writes
   `i18n/addon/de.json`, `i18n/app/de.json` and `i18n/engine/de.json` with
   every key, each translation empty. An empty translation stays English.
2. Translate. Keep the placeholders (below) and the glossary's terms.
3. `python3 -I scripts/i18n.py`: compiles the addon's
   `Locales/de.lua`, adds it to the TOC, adds the engine's catalogue to its
   build (`crates/capital-engine/src/i18n_catalogues.rs`) and prints the
   coverage.
4. `python3 -I scripts/i18n.py --check` (run by `scripts/test-all.sh`) must
   pass. Commit the JSON files and what the script wrote.

The language then shows in every picker and is chosen automatically on a
German client or system. Nothing else changes in the code.

A catalogue can ship partly translated: what it lacks is English.

## Checking coverage

```
python3 -I scripts/i18n.py --check
```

prints, for each surface, its keys, the call sites that are not keys yet and
each language's coverage (`de 1204/1863 translated`). It fails when:

- `keys.json`, a compiled `Locales/<lang>.lua`, the TOC or the engine's list
  of catalogues is out of date (run `python3 -I scripts/i18n.py`);
- a catalogue holds a key no code uses any more (**stale**: the English text
  changed; move the translation to the new key);
- a translation's placeholders differ from its key's (below).

`--list` names every call site that is not a key yet, with its line:

- **interpolated**: the text is built with values (`"\(n) minuti"`,
  `` `${n} minuti` ``, `&format!(…)`). It needs `Lf`/`trf` to become a key.
- **dynamic**: the text comes from a variable (`ns.T(tab.label[1],
  tab.label[2])`, `L(n.0, n.1)`). In the addon, pairs kept in tables (`{
  "Oggi", "Today" }`) are keys of their own, so those still translate.
- **language branches**: code that picks a text by comparing the language
  (`if lang == "it"`); a branch speaks English to every other language.

## Placeholders

- **Lua formats** (addon): `%s`, `%d`, `%.1f`, `%5.1f`… The translation must
  have the same ones, in the same order (Lua 5.1's `string.format` has no
  positions). A literal percent sign is `%%`. The game's codes stay as
  they are: colours `|cffRRGGBB…|r`, textures `|T…|t`, links `|H…|h`.
- **Named placeholders** (apps, engine): `{n}`, `{place}`, `{gold}`. The
  translation must have the same names, each as many times; their order is
  free (`{gold} {each}` may become `{each}: {gold}`). The name says what
  goes there; `keys.json` lists the files to look at.
- Coin letters are keys of their own: `coin.gold`, `coin.silver`,
  `coin.copper` (English: `g`, `s`, `c`). Set them in every surface's
  catalogue. In game the client's own symbols (`GOLD_AMOUNT_SYMBOL`…) win
  when the client speaks the language.
- Numbers and dates are written by each surface for the language (`1.234,5`
  in German, `1 234,5` in French): never type them into a translation.

### For developers

A new text with values uses the helper, not interpolation, so that it is a
key:

```swift
Lf("Importati {n} punti.", "Imported {n} points.", ["n": "\(n)"])
```
```ts
Lf(`Importati {n} punti.`, `Imported {n} points.`, { n })
```
```rust
trf(settings, "{n} avvisi da Azeroth Capital", "{n} alerts from Azeroth Capital", &[("n", &count)])
```

Format a value before handing it over (`Fmt.coins(x)`, `group(lang, n)`):
the helpers write it as it is. In Lua the format string is already the key:
`string.format(ns.T("%d pezzi a %s", "%d units at %s"), n, price)`.

Use the same placeholder names in the two apps for the same sentence: they
share one catalogue.

## The pseudo-locale

`xx` shows every text that goes through a catalogue as its English text,
accented and about 30% longer, in brackets: `Today` → `[Tôðàý ~~]`. A text
that stays plain did not go through a catalogue; a text cut short does not
leave room for a longer language. It is never in a picker. Every surface
computes it the same way (`i18n/pseudo.tsv` holds the cases each surface's
tests check; `python3 -I scripts/i18n.py --pseudo "Some text"` prints one).

- **Addon**: `/ac debug pseudo` (again to turn it off; not saved).
- **Mac app**: `AZEROTH_CAPITAL_LANG=xx "dist/Azeroth Capital.app/Contents/MacOS/AzerothCapital"`,
  or `open --env AZEROTH_CAPITAL_LANG=xx "dist/Azeroth Capital.app"`.
- **Windows app**: the window reads the variable when it is built or served,
  the engine when the app starts:
  `AZEROTH_CAPITAL_LANG=xx npm run tauri dev` in `desktop/`, or for the
  browser window `AZEROTH_CAPITAL_LANG=xx npm run dev` beside
  `AZEROTH_CAPITAL_LANG=xx cargo run -p capital-desktop --features dev-server --bin capital-desktop-dev`.
- **Engine and CLI**: `AZEROTH_CAPITAL_LANG=xx cargo run -p capital-cli -- …`.

The same variable set to a catalogue's code (`AZEROTH_CAPITAL_LANG=de`)
shows that language whatever the settings say.

## The website

The website (`site/`) is not a catalogue surface yet: its texts are whole
documents per language, by id (`site/content.py`'s `T["en"]` and `T["it"]`,
the guides under `site/content/guides/<lang>/`), and pages are built per
language under `/` and `/it/` (`site/build.py`'s `LANGS`). A new language
there is a new column of `T`, a folder of guides and an entry in `LANGS`
and `DIRS`, with its pages checked by `site/check.py`. `i18n/site/keys.json`
stays empty until the site's texts move to keys.

## Glossary

Terms to keep the same everywhere, in every surface. Translators: write the
term your language's game client uses (the client's own word wins).

| English | Italiano | Deutsch | Français | Español | Português | Русский | 한국어 | 繁體中文 | 简体中文 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| auction house | casa d'aste | | | | | | | | |
| Merchant's Favor | Favore del Mercante | | | | | | | | |
| sealed crate (A Sealed Crate) | | | | | | | | | |
| merchant (vendor) | mercante | | | | | | | | |
| trainer | istruttore | | | | | | | | |
| deposit · the auction house's cut | deposito · taglio | | | | | | | | |
| undercut (an auction of yours) | sotto le tue aste | | | | | | | | |
| reagent | reagente | | | | | | | | |
| craft | creazione | | | | | | | | |
| disenchant | disincantare | | | | | | | | |
| enchanting service | servizio di incantamento | | | | | | | | |
| Today (page) | Oggi | | | | | | | | |
| next move | prossimo passo | | | | | | | | |
| sales a day | vendite al giorno | | | | | | | | |
| usual price | prezzo solito | | | | | | | | |
| bargain | occasione | | | | | | | | |
| vendor flip | arbitraggio | | | | | | | | |
| gold (g) · silver (s) · copper (c) | oro (g) · argento (s) · rame (c) | | | | | | | | |
| Blackwater (neutral house) | Blackwater | | | | | | | | |

## Addon glossary

The words the addon's German, French and Spanish catalogues
(`i18n/addon/de.json`, `fr.json`, `es.json`) use, so that a new text says
the same thing the same way. Where the game client already names a thing,
its word is used; at run time the addon prefers the client's own value
when the client speaks the language: profession names
(`C_TradeSkillUI.GetTradeSkillDisplayName`, else the game's names in
`Leveling.lua`), coin symbols (`GOLD_AMOUNT_SYMBOL`…), item and recipe
names (always the client's). The tone is the Italian's: plain and informal
(*du*, *tu*, *tú*).

| English | Italiano | Deutsch | Français | Español |
| --- | --- | --- | --- | --- |
| auction house | casa d'aste | Auktionshaus | hôtel des ventes (HV) | casa de subastas |
| auction (a listing) | asta | Auktion | enchère | subasta |
| post (an auction) | mettere all'asta | einstellen | mettre en vente | subastar |
| buyout | acquisto immediato | Sofortkauf | achat immédiat | compra inmediata |
| deposit | deposito | Anzahlung | dépôt | depósito |
| the auction house's cut | taglio | Gebühr | taxe | comisión |
| undercut | qualcuno sotto di te | unterbieten | casser le prix, sous-coter | rebajar |
| merchant (vendor) | mercante | Händler | marchand | vendedor |
| trainer | istruttore | Lehrer | maître | instructor |
| reagent / materials | reagente / materiali | Reagenz / Materialien, Mats | composant / composants, compos | componente / materiales |
| craft | creazione | Herstellung, herstellen | fabrication, fabriquer | fabricación, fabricar |
| disenchant | disincantare | entzaubern | désenchanter | desencantar |
| enchanting service | servizio di incantamento | Verzauberungsdienst | service d'enchantement | servicio de encantamiento |
| enchanter | incantatore | Verzauberer | enchanteur | encantador |
| tip | mancia | Trinkgeld | pourboire | propina |
| fee (the player's own) | tariffa | Gebühr | tarif | tarifa |
| whisper | sussurro | Flüstern, anflüstern | chuchotement, chuchoter | susurro, susurrar |
| Trade channel | Commercio | Handel(schannel) | Commerce | Comercio |
| bags · bank · mail | borse · banca · posta | Taschen · Bank · Post | sacs · banque · courrier | bolsas · banco · correo |
| skill (a profession's) | abilità | Fertigkeit | compétence | habilidad |
| Apprentice · Journeyman · Expert · Artisan | Apprendista · Lavorante · Esperto · Artigiano | Lehrling · Geselle · Experte · Fachmann | Apprenti · Compagnon · Expert · Artisan | Aprendiz · Oficial · Experto · Artesano |
| cooldown | tempo di ricarica | Abklingzeit | temps de recharge | tiempo de reutilización |
| tooltip | tooltip | Tooltip | infobulle | descripción |
| Today (page) | Oggi | Heute | Aujourd'hui | Hoy |
| next step | prossimo passo | nächster Schritt | prochaine étape | siguiente paso |
| sales a day | vendite al giorno | Verkäufe pro Tag | ventes par jour | ventas al día |
| usual price | prezzo solito | üblicher Preis | prix habituel | precio habitual |
| bargain | occasione | Schnäppchen | bonne affaire | ganga |
| vendor flip | arbitraggio | Händler-Arbitrage | arbitrage marchand | arbitraje de vendedor |
| reserve (gold kept aside) | riserva | Reserve | réserve | reserva |
| floor (lowest price to post) | minimo | Mindestpreis | plancher | mínimo |
| scan | scansione | Scan | scan | escaneo |
| farming session | sessione di farming | Farmsitzung | session de farm | sesión de farmeo |
| gathering node | nodo di raccolta | Sammelpunkt | point de récolte | nodo de recolección |
| raid night | serata di raid | Raidabend | soirée de raid | noche de banda |
| Merchant's Favor | Favore del Mercante | Gunst des Händlers | Faveur du marchand | Favor del mercader |
| gold · silver · copper (symbols) | g · s · c | g · s · k | po · pa · pc | o · p · c |
| Blackwater (neutral house) | Blackwater | Blackwater | Blackwater | Blackwater |

Professions, as the game names them: Alchemy (Alchemie, Alchimie,
Alquimia), Blacksmithing (Schmiedekunst, Forge, Herrería), Cooking
(Kochkunst, Cuisine, Cocina), Enchanting (Verzauberkunst, Enchantement,
Encantamiento), Engineering (Ingenieurskunst, Ingénierie, Ingeniería),
First Aid (Erste Hilfe, Secourisme, Primeros auxilios), Leatherworking
(Lederverarbeitung, Travail du cuir, Peletería), Tailoring (Schneiderei,
Couture, Sastrería), Mining (Bergbau, Minage, Minería), Fishing (Angeln,
Pêche, Pesca), Herbalism (Kräuterkunde, Herboristerie, Herboristería),
Skinning (Kürschnerei, Dépeçage, Desuello).

Stats, as the game names them: Agility (Beweglichkeit, Agilité,
Agilidad), Strength (Stärke, Force, Fuerza), Stamina (Ausdauer,
Endurance, Aguante), Intellect (Intelligenz, Intelligence, Intelecto),
Spirit (Willenskraft, Esprit, Espíritu), Spell Power (Zaubermacht,
Puissance des sorts, Poder con hechizos), Healing Power (Heilkraft,
Puissance des soins, Poder de sanación).

The words the requests in chat are read with (other players' messages,
any language at once) are not translations: they are the lists in
`Services.lua`, with the short forms players write.
