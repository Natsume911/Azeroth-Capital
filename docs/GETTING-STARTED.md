# Getting started

A complete run on your Mac, from installation to the auction panel in game. It takes about 20 minutes. On Windows, see [Windows](#windows) at the end.

## 1. Download the app

1. Open the [latest release](https://github.com/Natsume911/Azeroth-Capital/releases/latest) and download **AzerothCapital-<version>.dmg** (no GitHub account needed).
2. Open the `.dmg` and drag **Azeroth Capital.app** into **Applications**.

Builds newer than the latest release are on GitHub under **Actions** → the latest green run of **CI** on `main` → **Artifacts** → **AzerothCapital-macOS** (a GitHub login is needed; the file is a zip inside a zip). Once installed, the app updates itself from there (see [Updating the app](#updating-the-app)).

> This build is for **Macs with Apple Silicon** (M1 or later). On a Mac with an Intel processor, build the app from source: `scripts/build-macos.sh --universal` produces an app for both Apple Silicon and Intel.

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
3. The app opens on **Today**: what to buy, craft and sell, today's bargains and your stock. **Market** has every item (select one: its detail opens on the right).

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

No buttons needed. Every time the game saves (`/reload`, logout or quitting), the app imports the data within about ten seconds and prepares the new lists for the addon. The same happens after every market refresh. In game, the **Load** button on the Next step card (or a `/reload`) loads them. When you update the app, the addon updates itself too.

You will find it under **Settings → World of Warcraft**, with the time of the last imported save. *Import now* and *Export now* are still available.

1. After the `/reload` in step 4, "Synced with the game" appears in the bar at the bottom of the app.
2. Check:
   - **Today**: your cycle (buy, craft, sell) and your stock;
   - **Production**: the plan, your stock and every recipe you know;
   - under **More**: **Overview** (gold, characters, cooldowns, events), **Portfolio** (items and auctions), **Accounting** (auction sales from the mail).

## 6. From the app to the game

1. After the sync, press **Load** on the Next step card in game (or type `/reload`).
2. Type `/ac`: the **terminal** opens, with *Today*, *Market* (search any item), *Production* and *Sell*: what the app worked out, in the game.
3. The **Next step** card (top right) says what to do now (buy, craft, sell) and its big button does it; when you are elsewhere it says **Take me there**. Press **Choose a key** on the card, then the key you want: each press then does the next action where you are. The mailbox's auction mail is collected and the bank's reagents taken out by themselves.
4. Hover over an item: the tooltip shows the prices.
5. Open the auction house.
   - **With Auctionator**: in its *Shopping* tab you will find the lists **Azeroth Capital · Shopping** and **Azeroth Capital · Bargains**, with quantity and maximum price already set. Buy from there as usual: the addon records the purchases. Our Auction panel opens beside it for selling and undercut auctions; an option in the addon's settings leaves the plan's buying to Auctionator.
   - **Without Auctionator**: the **Azeroth Capital panel** appears on the right, with the **Buy**, **Sell** and **Undercut** tabs.
   - **First try: a single small purchase.** *Search*, check the maximum price, buy one unit, then confirm.
   - **Sell**: press *Search* and check the suggested price before posting.
   - **Undercut**: *Check all* searches your auctions. Cancelling takes one click per auction (*Cancel auction*).
6. Open a profession: if the plan includes crafts, the **craft queue** (**Azeroth Capital — to craft**) appears next to it.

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
