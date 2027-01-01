# Getting started

A complete run on your Mac, from installation to the auction house in game. It takes about 20 minutes. On Windows, start from [Windows](#windows), at the end: from section 5 on, everything is the same.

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

1. On the first window, check region, realm type and faction (your auction house) and press **Start**. Not sure of one of them? With the addon the app moves by itself to the auction house of the character you play. *Where the data come from* says what the app reads and from whom; **Try the demo** opens an invented market instead, with nothing to accept.
2. The prices download by themselves, from Umbral Market, no keys needed (**Refresh**, ⌘R, asks for them again).
3. The app opens on **Today**. Until it has read a character it shows the card **Connect the game** and what the prices alone say: the most traded items and the day's big moves. With a character it says what to buy, craft and sell, today's bargains and your stock. It starts **Simple**: the next move, then *What to do today* as plain cards (the advice, its cost, the estimated profit, the selling time, how reliable it is), each with a *Why?*; the rest is under *More for today*. **Advanced**, at the top of Today or in Settings › General, shows every figure. **Market** has every item (select one: its detail opens on the right).

## 4. Addon

The card **Connect the game** on Today has one button and ticks its lines by itself: the prices, the addon in the game, your character.

1. Press **Connect**. If the app does not find the game it asks for the `_forever_` folder, usually `/Applications/World of Warcraft/_forever_`; then it puts the addon in it.
2. In game, on the character screen, open **AddOns** and enable **Azeroth Capital**. If it says "Out of date", tick **Load out of date AddOns**.
3. Log in with a character, then:
   - open the **bank**, the **mailbox**, a **profession** window and the **auction house**;
   - open a **vendor**, ideally the Merchant's Favor quartermaster;
   - type `/reload`.
4. Type `/ac status`: it should show recorded bags, bank, mail, auctions and recipes.

## 5. Automatic sync

No buttons needed. Every time the game saves (`/reload`, logout or quitting), the app imports the data within about ten seconds and prepares the new lists for the addon. The same happens after every market refresh. In game, a `/reload` loads them (or *Sync* in the terminal, then **Load**). When you update the app, the addon updates itself too.

You will find it under **Settings → Game & addon**, with the time of the last imported save. *Import now* and *Export now* are still available.

1. After the `/reload` in section 4, "Synced with the game" appears in the bar at the bottom of the app.
2. Check, in the sidebar's sections (a section's pages are tabs at its top):
   - **Today**: your cycle (buy, craft, sell) and your stock;
   - **Professions**: the plan, your stock and every recipe you know or can learn, sorted by what matters to you (daily or weekly profit, ROI, payback, liquidity, capital, demand near events);
   - **Wealth**: **Overview** (gold, characters, cooldowns, events), **Portfolio** (items and auctions), **Accounting** (auction sales from the mail).

   Looking for something? **Ctrl+K** on Windows, **⌘K** on the Mac (or the search field in the sidebar) finds items, recipes, every page and the settings.

## 6. From the app to the game

The addon works inside the game's own windows: no window of its own opens by itself, and you press the game's own buttons.

1. After the sync, type `/reload`. At login one chat line says the day's plan: *Azeroth Capital: today buy 6 materials, craft 5 Elixir, sell 4 products: about 38g.* Hover the round button on the minimap for the same steps and where each is done.
2. Hover over an item: the tooltip's first line says what to do with it, with its one number on the right (*Buy up to 20, max 12s — +1s 18c*, *Craft 5 — +60s*, *Sell 7 at 60c — 3s 98c*), then at most one line of context. Hold **Shift** for the rest: what you paid, the price and sales a day, where to find it.
3. Open the auction house.
   - **Buy**: over the game's window, a strip lists what to buy as chips (*Earthroot ×20 ≤ 15s*). Click one: the game searches it and its buy page already holds the quantity left, with your price ceiling under the game's price. **First try: a single small purchase**: lower the quantity to 1 and press the game's **Buy**, then confirm. A bought line leaves the strip.
   - **With Auctionator**: in its *Shopping* tab you will also find the lists **Azeroth Capital · Shopping** and **Azeroth Capital · Bargains**, with quantity and maximum price already set. Buy from wherever you like: the addon records every purchase.
   - **Sell**: what to sell today has a green corner in your bags. Right-click it: the game's sell window opens with the right price and length already written, and one line under **Post** says why (*Right price · earns 3g 20s*, or a warning: bait, under your cost). Check it, then press **Post**.
   - **Undercut**: on the game's **Auctions** tab your undercut auctions have a red label; cancel with the game's button.
4. Open a profession: a bar over the window shows your skill on its way to 300 and the next step (click it to pick its recipe); the game's recipe list shows each recipe's profit, *craft 5* on the plan's recipes and *to level* on the path's next one. Pick a planned recipe: its count is already in the game's box; press **Create**. **Take me to 300**, on that bar or on the profession's card in the terminal, keeps the next step on screen until you are there.
5. The mailbox's auction mail is collected and the bank's reagents taken out by themselves.
6. Optional: `/ac` opens the **terminal** (*Today*, *Market*, *Professions*, *Trade*, *Services*, *Commands*); a click on the minimap button opens it on **Today**, with the next step at the top and its button. To do the next step with a key on the game's windows, bind *Next step* in the game's Options › Keybindings › AddOns.

## 7. Optional: Battle.net account

1. Create a client at [develop.battle.net](https://develop.battle.net/access/clients). Under *Redirect URLs*, add `http://127.0.0.1:47615/callback`.
2. In **Settings**, paste the Client ID and Secret and press **Save to Keychain**.
3. Press **Link Battle.net account** and sign in in the browser. Back in the app, you will find all your characters.

## Updating the app

When a new version is out, the app says so: a banner at the top, and **Settings → About** (**Settings → Info** on Windows). Your data stays, whatever the way.

- **Windows.** **Update now**: the app keeps the installer of the version you have (to go back to it), downloads the new installer from GitHub, checks its fingerprint against the release's list, closes, installs it behind a progress bar and opens again. From 0.20 or earlier the installer still opens with its pages: where it says that the app is already installed, choose *Do not uninstall*, or *Start with Windows* is turned off (**Settings → General** turns it on again).
- **Mac.** **Copy the command**, paste it into Terminal and press Return: it downloads the new version from the release, checks it against the release's checksums (with GitHub CLI installed and signed in, also that this project's release workflow built it), quits the app, replaces it and opens it again; nothing to install first. **Download and open** keeps the disk image of the version you have, downloads the new one, checks it the same way and opens it: drag **Azeroth Capital** onto **Applications** and choose **Replace**. Once releases are signed and notarized by Apple, the disk image opens straight away and the app offers **Download and open** first; until then macOS may refuse to open it before it is allowed again under **Privacy & Security**, and the command is the easier way.

  In versions up to 0.20 the command can stop with *unbound variable*. Put `LC_ALL=C` before it:
  ```bash
  LC_ALL=C bash "/Applications/Azeroth Capital.app/Contents/Resources/update-mac.sh"
  ```

**Keychain (Mac).** A release not yet signed by Apple, and every test build, is signed on this Mac by the command, with a certificate it creates the first time and keeps in your login keychain: macOS may ask for your password so `codesign` can use it: choose **Always Allow**. From then on the Keychain recognises every update as the same app. A release signed by Apple keeps Apple's signature (it asks once more for the saved Battle.net keys, then never again).

### Going back to the previous version

Each version remembers the one it was updated from (one only, until the next update).

- **The new version does not start.** When it fails to finish starting twice in a row, the next launch asks first, before opening anything: **Go back to <version>** or **Start anyway**.
- **You prefer the previous version.** **Settings → About** (Windows: **Settings → Info**) → **Previous version** → **Go back to <version>**, after a question.

Going back uses the installer or disk image kept at the update, or downloads that version's from its GitHub release and checks it against that release's list. On Windows the app closes and the older version's installer starts; on the Mac the older disk image opens and the app quits: drag **Azeroth Capital** onto **Applications** and choose **Replace**. (On a Mac app not yet signed by Apple, the app also copies a Terminal command that installs the older version without macOS's warning: paste it into Terminal instead.)

**Your data.** If the new version changed how your data is stored, going back puts back the copy the app took just before that change (it is in **Settings → Data** with the others), and keeps your data as it is now in a copy of its own; the row in Settings says which copy and of what day. If no copy the older version can read is left, going back is refused rather than leaving it unable to open your data. If you do not finish installing the older version and open the new one again, your data is put back as the new one left it.

**When the app does not open at all** (and so cannot ask):

- Windows: run the installer it kept, `%APPDATA%\AzerothCapital\previous\<version>\AzerothCapital-Windows-Setup.exe`, or that version's installer from its [release](https://github.com/Natsume911/Azeroth-Capital/releases).
- Mac: in Terminal,
  ```bash
  bash "/Applications/Azeroth Capital.app/Contents/Resources/update-mac.sh" --previous
  ```
  installs the release before the one you have, checked like an update (`--version 0.15.0` installs a given one). With 0.20 or earlier, put `LC_ALL=C` before it, as above.

An older version (0.15.0 or later) that finds your data was left by a newer one offers, when it opens, to put back the copy taken before the update; the data as it is stays in a copy the newer version can restore.

### Test builds (Mac)

To try the newest build before it becomes a version: **Settings → About → Test builds** gives the command (`update-mac.sh --ci`). It needs GitHub CLI once (`brew install gh`, then `gh auth login`). It downloads the latest green build of `main`, refuses it unless GitHub holds a signed statement that this project's CI built those exact bytes, signs it on this Mac (see *Keychain* above), then quits the app, replaces it and opens it again.

## If something goes wrong

When you report a problem, these help:

- In game, away from the auction house and out of combat, `/ac check`: for some tens of seconds the addon opens its own pages one by one, does its sums again and gathers its errors, then shows one text to copy (*Select all*, then Ctrl+C or Cmd+C). Your characters' names are left out, and those of the players it has met, and it buys, posts and sends nothing.
- Or `/ac selftest`, quicker, then `/reload`. In the app, **Settings → Game & addon → Self-test → Details → Copy the report**, and paste it into your report. It lists the game functions available, the errors the addon caught and a few useful readings, for example how the game reports the price of your auctions.
- `/ac debug`, then repeat the action: the error appears in chat. Copy it.
- `/ac status`.
- A screenshot of the screen that looks wrong, in the app or in game.
- The app's error message, if there is one.

Everything the addon records is in the file `WTF/Account/<ACCOUNT>/SavedVariables/AzerothCapital.lua`. It contains only game data, but it describes your characters: share it privately, never in a public issue.

## Windows

The app is the same as on the Mac: only the download and the first launch differ.

1. Download **AzerothCapital-Windows-Setup.exe** from the [latest release](https://github.com/Natsume911/Azeroth-Capital/releases/latest) and run it (no administrator rights needed). If Windows says it protected your PC, choose *More info*, then *Run anyway*: it happens when the release does not label the installer *(signed)*.
2. On the first window, choose your language at the top, check region, realm type and faction (your auction house) and press **Start**. The prices download by themselves; if the app has already found the game, it puts the addon in it too.
3. On **Today**, the card **Connect the game** ticks its lines by itself. If the addon is not in the game yet, press **Connect**: the app looks for the game on every drive of the PC, and only if it does not find it asks you for its folder (*World of Warcraft*, or the `_forever_` inside it).
4. In game, on the character screen, open **AddOns** and enable **Azeroth Capital** (if the game was open, close it and open it again first). Log in with a character, open the bank, the mailbox and a profession, then type `/reload`. The card gives way to what to do today.

From there [Automatic sync](#5-automatic-sync) and [From the app to the game](#6-from-the-app-to-the-game) are the same. Closing the window leaves the app in the notification area, where it keeps prices and the addon up to date; to quit, right-click its icon, **Quit**. To have it there from when the PC starts, turn on *Keep prices fresh when the PC starts* on the card, or **Start with Windows** in **Settings → General**.

To remove it: Windows' **Settings → Apps → Azeroth Capital → Uninstall**. The uninstaller leaves your data where it is, unless you tick *Delete the application data*.

Without a window, for the command line, there is also the companion (`AzerothCapital-Windows.zip`: extract it and run **install.cmd**); the app does the same work, and stops it when it finds it.
