# Azeroth Capital for Windows: the window

The desktop app's window, a web page drawn by the system's web view
(WebView2 on Windows) inside the Tauri shell in `src-tauri/`. It asks
for everything by name through `src/bridge.ts`:

- the engine's own calls, typed in `src/generated/engine.ts` (generated
  from `crates/capital-ffi` by `scripts/gen-desktop-api.py`: the same calls
  and records the Mac app gets);
- the app's own work (`app.…`: refresh, game folder, addon, credentials),
  made by `crates/capital-desktop` with values it holds itself.

## Develop and test without Windows

```
cargo build -p capital-desktop --features dev-server
npm ci && npx vite build
../target/debug/capital-desktop-dev --dist dist --data /tmp/ac-dev --demo
```

Then open http://127.0.0.1:4173/ (`?page=market&item=900004` opens a page;
a section's id, `?page=wealth`, opens its first tab).
`--demo` starts in the fictional demo market.

## Conventions

- Strings in pairs, `L("Mercato", "Market")`, as in the Mac app.
- Pages in `src/pages/`, one file each, ported from the Mac app's views in
  `apple/Sources/AzerothCapital/Views/` with the same data and actions.
- Where a page sits: `src/nav.ts`, one table from every page id to its
  section (the sidebar's six, Settings apart); the page is the section's
  tab. Links name the page (`store.go("trading")`, `store.openItem(id)`),
  never a section. The search (Ctrl+K) is `src/search.ts` (sections, tabs,
  settings, by name and synonyms) and `src/components/SearchPalette.tsx`;
  the Mac app's `Navigation.swift` and `SearchPalette.swift` are the same.
- Before the first character: `src/start.ts` says where the player stands
  (loading, to connect, ready), what the *Connect the game* card asks next
  and when Today may ask to share results; no page works it out again, and
  none says that something is missing while the engine has not answered.
  An empty page offers `gameAction()` (`src/pages/Connect.tsx`). The Mac
  app's `Support/Start.swift` has the same rules;
  `scripts/desktop-start-check.ts` tests them.
- Shared pieces in `src/components/ui.tsx` (tiles, panels, coins, tables)
  and `src/components/charts.tsx`; formatting in `src/format.ts`.
- Page data with `useLoad(() => engine.x(...), [deps])`: reloaded when the
  app's data or the market change. The last answer stays on screen while the
  next one loads, never under another house's name (`account: true` for data
  that is the same in every house).
- A list without rows is wrapped in `NoRows` (`src/components/NoRows.tsx`):
  its "nothing to do" shows only when the answer is in and there were prices
  to work with; else it says that it is loading, that it failed, or that this
  house has no prices yet, with the button for it.
- Gold typed in a form goes through `MoneyField`; `fixtures/money.tsv` is the
  table of what it reads, the same as the engine's. What a form still lacks
  (`src/forms.ts`) turns its button off and is the button's tooltip.
- An empty page is `EmptyState` with an illustration (`art`), one line of
  why and one action. The illustrations are in `src/assets/illustrations/`,
  drawn by `scripts/gen-illustrations.py`, which also writes the Mac app's
  copy of the same paths (`IllustrationData.swift`): change a drawing
  there, never in the files.

## App calls (`call("app.…", args)`)

| Call | Arguments | Answer |
|---|---|---|
| `state` / `wait_state` | `since`, `timeout_ms` | `AppState` (see `src/store.ts`) |
| `refresh` | `force` | prices, other houses, recipes, history, profiles; then the addon's data (asked while one runs, it runs when that one ends) |
| `reload` | | the pages reload (revision + 1) |
| `clear_error`, `dismiss_restart`, `dismiss_onboarding` | | |
| `choose_game_folder` | | `true` when a `_forever_` folder, or the *World of Warcraft* above it, was chosen (system picker) |
| `detect_game_folder` | | the folder found (the usual ones of every fixed drive, and beside the one in the registry; of two, the one played last) and remembered, or `null` |
| `set_game_folder` | `path` | the same two folders |
| `import_game` | | `ImportResult` |
| `install_addon` | | `AddonInstallResult` |
| `export_addon_data` | `character_id` (or null) | `AddonExportResult` |
| `set_auto_sync` | `on` | |
| `game_map` | `map_id` | `{ image: "data:image/png;base64,…" \| null, note: string \| null }` |
| `set_demo` | `on` | |
| `save_settings` | `settings` (`AppSettings`) | |
| `switch_market` | `market` (`MarketId`) | then a refresh |
| `save_credentials` | `client_id`, `client_secret` | |
| `delete_credentials` | | |
| `credentials_id` | | the saved client id, or `null` (the secret never reaches the window) |
| `link_battlenet` | | `ProfileSync` (opens the browser, waits up to 5 min) |
| `cancel_link`, `sync_profiles`, `refresh_journal` | | |
| `channels` | | how many notification channels are saved |
| `saved_channels` | | `[{ kind, masked }]`: which channels are saved (`discord`, `ntfy`), the address masked |
| `update_channels` | `discord`, `ntfy` (either may be left out) | saves each in place of the saved one of its kind, keeps the other; the saved channels |
| `save_channels` | `urls` | replaces every saved channel (`[]`: all removed) |
| `test_channel` | `url` | |
| `set_autostart` | `on` | |
| `open_url` | `url` (https only) | |
| `save_text` | `name` (`.csv`/`.txt`), `text` | `true` when saved (system save dialog) |
| `maintenance` | | rows removed |
| `show_data_folder` | | opens the data folder in the file manager |
| `check_update` | | `UpdateInfo` (also kept in the state as `update` when newer) |
| `install_update` | | downloads and checks the installer, starts it, closes the app |
