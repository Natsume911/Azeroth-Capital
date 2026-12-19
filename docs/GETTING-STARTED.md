# Getting started

A complete run on your Mac, from installation to the auction house in game. It takes about 20 minutes. On Windows, see [Windows](#windows) at the end.

## 1. Download the app

1. Open the [latest release](https://github.com/Natsume911/Azeroth-Capital/releases/latest) and download **AzerothCapital-<version>.dmg** (no GitHub account needed).
2. Open the `.dmg` and drag **Azeroth Capital.app** into **Applications**.

Builds newer than the latest release are on GitHub under **Actions** → the latest green run of **CI** on `main` → **Artifacts** → **AzerothCapital-macOS** (a GitHub login is needed; the file is a zip inside a zip). Once installed, the app updates itself from there (see [Updating the app](#updating-the-app)).

> Each release has two disk images: **AzerothCapital-<version>.dmg** for Macs with Apple Silicon (M1 or later) and **AzerothCapital-<version>-intel.dmg** for Macs with an Intel processor. The app's update (and `update-mac.sh`) picks the one for your Mac. To build from source, `scripts/build-macos.sh` builds for the Mac it runs on.

## 2. First launch

The app is not yet signed with an Apple Developer account, so macOS blocks it the first time.

- Open it. When the warning appears, go to **System Settings → Privacy & Security** and press **Open Anyway**.
- Alternatively, from Terminal:
  ```bash
  xattr -dr com.apple.quarantine "/Applications/Azeroth Capital.app"
  ```

If macOS asks for access to the **Keychain**, choose **Always Allow**. With this temporary signature it may ask again after an update.

## 3. Market

1. On the welcome screen, choose language, region, ruleset and faction (your auction house), then accept the note on data sources.
2. Press **Refresh** (⌘R). Prices come from Umbral Market, no keys needed.
3. The app opens on **Today**: what to buy, craft and sell, today's bargains and your stock. It starts **Simple**: the next move, then *What to do today* as plain cards (the advice, its cost, the estimated profit, the selling time, how reliable it is), each with a *Why?*; the rest is under *More for today*. **Advanced**, at the top of Today or in Settings › General, shows every figure. **Market** has every item (select one: its detail opens on the right).

## 4. Addon

The **To start** panel on Today follows these steps and has a button for each one.

1. **Choose…** and select the `_forever_` folder, usually `/Applications/World of Warcraft/_forever_`.
2. Press **Install**.
3. In game, on the character screen, open **AddOns** and enable **Azeroth Capital**. If it says "Out of date", tick **Load out of date AddOns**.
4. Log in with a character, then:
   - open the **bank**, the **mailbox**, a **profession** window and the **auction house**;
   - open a **vendor**, ideally the Merchant's Favor quartermaster;
   - type `/reload`.
5. Type `/ac status`: it should show recorded bags, bank, mail, auctions and recipes.

## 5. Automatic sync

No buttons needed. Every time the game saves (`/reload`, logout or quitting), the app imports the data within about ten seconds and prepares the new lists for the addon. The same happens after every market refresh. In game, a `/reload` loads them (or *Sync* in the terminal, then **Load**). When you update the app, the addon updates itself too.

You will find it under **Settings → World of Warcraft**, with the time of the last imported save. *Import now* and *Export now* are still available.

1. After the `/reload` in step 4, "Synced with the game" appears in the bar at the bottom of the app.
2. Check, in the sidebar's sections (a section's pages are tabs at its top):
   - **Today**: your cycle (buy, craft, sell) and your stock;
   - **Professions**: the plan, your stock and every recipe you know or can learn, sorted by what matters to you (daily or weekly profit, ROI, payback, liquidity, capital, demand near events);
   - **Wealth**: **Overview** (gold, characters, cooldowns, events), **Portfolio** (items and auctions), **Accounting** (auction sales from the mail).

   Looking for something? **Ctrl+K** on Windows, **⌘K** on the Mac (or the search field in the sidebar) finds items, recipes, every page and the settings.

## 6. From the app to the game

The addon works inside the game's own windows: no window of its own opens by itself, and you press the game's own buttons.

1. After the sync, type `/reload`. At login one chat line says the day's plan: *Azeroth Capital: today buy 6 materials, craft 5 Elixir, sell 4 products: about 38g.* Hover the round button on the minimap for the same steps and where each is done.
2. Hover over an item: the tooltip's first line says what to do with it (*Buy up to 20 at ≤ 12s*, *Craft 5 · +60s*, *Sell at 54c*), then its price and sales a day. Hold **Shift** for the rest.
3. Open the auction house.
   - **Buy**: over the game's window, a strip lists what to buy as chips (*Earthroot ×20 ≤ 15s*). Click one: the game searches it and its buy page already holds the quantity left, with your price ceiling under the game's price. **First try: a single small purchase**: lower the quantity to 1 and press the game's **Buy**, then confirm. A bought line leaves the strip.
   - **With Auctionator**: in its *Shopping* tab you will also find the lists **Azeroth Capital · Shopping** and **Azeroth Capital · Bargains**, with quantity and maximum price already set. Buy from wherever you like: the addon records every purchase.
   - **Sell**: what to sell today has a gold corner in your bags. Right-click it: the game's sell window opens with the right price and length already written, and one line under **Post** says why (*Right price · earns 3g 20s*, or a warning: bait, under your cost). Check it, then press **Post**.
   - **Undercut**: on the game's **Auctions** tab your undercut auctions have a red label; cancel with the game's button.
4. Open a profession: the game's recipe list shows each recipe's profit, a gold mark on the plan's recipes and *to level* on the path's next one. Pick a planned recipe: its count is already in the game's box; press **Create**.
5. The mailbox's auction mail is collected and the bank's reagents taken out by themselves.
6. Optional: `/ac` opens the **terminal** (*Today*, *Market*, *Production*, *Sell*); a click on the minimap button opens the **Next step** card, whose *Choose a key* binds a key that does the next step on the game's windows. To have the card and the Auction and Profession panels open by themselves as before, turn on **Azeroth Capital panels** in the options (Esc → Options → AddOns → Azeroth Capital) or type `/ac panels`.

## 7. Optional: Battle.net account

1. Create a client at [develop.battle.net](https://develop.battle.net/access/clients). Under *Redirect URLs*, add `http://127.0.0.1:47615/callback`.
2. In **Settings**, paste the Client ID and Secret and press **Save to Keychain**.
3. Press **Link Battle.net account** and sign in in the browser. Back in the app, you will find all your characters.

## Updating the app

From the second time on, you no longer need to download the zip.

1. Once only, install GitHub CLI and sign in:
   ```bash
   brew install gh
   ```
   ```bash
   gh auth login
   ```
   Without Homebrew: download the package from [cli.github.com](https://cli.github.com).
2. In **Settings → Version and updates**, press **Copy**, paste the command into Terminal and press Return.

The command:

- finds the latest verified build;
- downloads it and checks that it was built by this project's own CI (GitHub keeps a signed statement for every build; an archive without one is refused) and that its signature is intact;
- quits the app, replaces it and opens it again.

Your data stays where it is. If you already have the latest version, it tells you so and touches nothing.

**Keychain.** The first time, the script creates a signing certificate that stays on this Mac only. macOS may ask for your password to let `codesign` use it: choose **Always Allow**. From then on, the Keychain recognises every update as the same app and no longer asks for permission to use the credentials.

## If something goes wrong

When you report a problem, these help:

- In game, `/ac selftest`, then `/reload`. In the app, **Settings → World of Warcraft → Addon health → Copy the report**, and paste it into your report. It lists the game functions available, the errors the addon caught and a few useful readings, for example how the game reports the price of your auctions.
- `/ac debug`, then repeat the action: the error appears in chat. Copy it.
- `/ac status`.
- A screenshot of the screen that looks wrong, in the app or in game.
- The app's error message, if there is one.

Everything the addon records is in the file `WTF/Account/<ACCOUNT>/SavedVariables/AzerothCapital.lua`. It contains only game data, but it describes your characters: share it privately, never in a public issue.

## Windows

1. Download `AzerothCapital-Windows.zip` from the latest release (or, for the newest build, from **Actions** → the latest green run of **CI** → **AzerothCapital-Windows**) and extract it.
2. Double-click **install.cmd**. Windows may warn about an unknown publisher: choose *More info*, then *Run anyway*. Answer the four questions: region (`eu`), ruleset (`normal`, `pvp`, `rp` or `rp-pvp`), faction, language. If the game is not in a usual place, give the path of its `_forever_` folder.
3. The companion starts minimized (and with every Windows login). Start the game, enable **Azeroth Capital** under AddOns, log in with a character, open the bank and the mailbox, then `/reload`.
4. The companion's window shows what it does: "game saved: … imported", "addon data written". After that `/reload` again: tooltips show prices and gear points, Auctionator gets the lists, and the addon reminds coming events at login.

To update, extract the new zip and run **install.cmd** again. To stop the companion, close its window; to remove it, delete the *Azeroth Capital sync* shortcut from your Startup folder and the folder `%LOCALAPPDATA%\AzerothCapital`.
