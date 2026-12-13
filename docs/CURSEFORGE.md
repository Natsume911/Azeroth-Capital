# The addon's CurseForge page

The text of the project page on CurseForge, kept here so it changes with the addon. Paste the part between
the lines into CurseForge › the project › Description (Markdown), and the summary into the project's
summary field. Update it with every release that changes what the player sees.

**Summary** (one line):

> Gold-making companion for WoW Forever, inside the game's own windows: what to do with an item in its
> tooltip, each recipe's profit in the profession window, the shopping list over the auction house's
> search and the right price already written when you sell. Free, no account, every purchase is your click.

---

# Azeroth Capital

**A gold-making companion for World of Warcraft: Forever that works inside the windows you already know.**
No new interface to learn: it adds what to do, and why, to the game's tooltip, profession window, auction
house and bags.

## What you see in game

- **The first time**: open the auction house. The addon reads every price in a few seconds and says in chat
  when it is done; then hover an item (its tooltip says what to do with it) and open your profession
  (each recipe shows what it earns).
- **Tooltips say what to do with an item**, in one line: *Craft 5 · +60s*, *Sell at 54c (sells within the
  day)*, *Buy 60 · for 20 Elixir of … (also needs 20 Crystal Vial from a merchant and 60 Fire Oil)*,
  *You have 57 · for …: still missing …*. For what you bought, a second line: *Paid 14s each · today they
  net 13s*. What your own path to 300 still needs is never offered for sale: *Keep it: your Alchemy path
  uses it (42)*, *Learn it: your Alchemy path uses it from 90*. Hold Shift for the details.
- **The profession window shows each recipe's profit** on its row, marks the recipes of your plan and the
  next one of your path to 300, and writes the plan's quantity in the game's own box: you press Create.
- **The auction house shows your shopping list** over its search, as small buttons: one click runs the
  game's own search and writes the quantity. It never offers half a recipe: the reagents of a craft are
  offered only together, only when the gold you have now pays for all of them and all are on sale within
  their most to pay; otherwise it says why. Each line says what it is for: *to earn*, *to level*, *bargain*,
  *disenchant*, *between houses*, *for the reset*.
- **At a merchant**, the goods that sell at the auction house for more than they cost get a label on
  their button (*+42s at auction*) and one line in their tooltip (*Resell it at auction: +42s net each,
  about 8 sell a day, 3 left*), after the house's cut and the deposits. You buy them with your own click.
- **Where to find it**: hold Shift on an item's tooltip for the cheapest merchant of your side (*Merchant:
  Corina Steele (Elwynn Forest) · 5s 36c · limited*) and the best place it drops, with its chance when
  enough kills were seen, else the counts (*Drops from: … · 48%*, *… · seen dropping 2 times in 5*).
- **What a kill is worth**: in the open world a creature's tooltip says *Worth about 12s a kill (from 140
  kills)* at your auction house's prices (only where enough of its loot was seen), and `/ac farm` lists the
  five best spots for your level in your zone and the nearby ones, each with *Take me there* (TomTom or the
  game's map pin). No gold an hour is guessed: while you farm, the addon measures your own pace by itself
  (nothing to start or stop; a session ends after 10 minutes without a kill, loot or gathering) and closes it
  with one chat line: *Session in Elwynn Forest: 38 min, 51 kills, loot ~4g 20s at today's prices (~6g 38s an
  hour)*. From then on `/ac farm` shows your pace beside each spot. Merchants you
  have not visited yet join the merchant-to-auction tips, marked *from the catalogue*. The world catalogue
  is a second folder in the same download, loaded only when one of these needs it.
- **For an enchanter**, gear on sale below what disenchanting it gives on average joins the bargains:
  *Buy 3 items to disenchant at the auction house*, then *Disenchant 3 items*. What you bought for that
  is never offered for sale.
- **Selling: the right price is already written** in the game's sell window, with the advised length and
  one line on why (*fair price, nets 3g 20s*; *careful: under your cost*; a warning when the lowest
  listing is a bait).
- **Your bags** mark, while the auction house is open, what to sell today; **your auctions** that were
  undercut get a red label.
- **Errands**: the auction house's mail is collected as the mailbox opens (players' letters are left
  alone); the bank hands over the reagents the plan still needs.
- **At login**, one chat line with today's plan.

Every purchase, post, cancel and craft is **your click on the game's own button**: no sniping, no
automation of protected actions. The addon's own panels (a terminal with Today, Market, Production and
Sell; a *Next step* card) are still there for who wants them: right-click the minimap button.

## On its own, or with the free desktop app

**On its own** the addon reads the auction house when you open it and keeps a week of prices per house:
tooltips, each recipe's profit, the seller's guard, bargains and the path to 300 work without anything
else.

**With the free desktop app** (macOS and Windows; github.com/Natsume911/Azeroth-Capital, optional) the addon receives a plan made
for your character: the crafts, bargains and sales of the day within your gold and time, with what each
should bring as a measured range; the stock to prepare for the weekly raid reset; sales a day measured on
your own auction house; your accounts and the record of how past advice turned out.

## Privacy and data

No account, no ads, nothing shared with other players: your data stays on your computer. Prices: Umbral
Market. Sales and hourly prices per house: auctionhouse.tk.gg (data derived from Blizzard's API).
World data: Efficient Games (CC BY 4.0), selected and merged across game builds: data from
[Efficient Games](https://efficient.games), licensed under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) (the EG Link output data set; the addon selects it
and merges it across the game's builds). Game content belongs to Blizzard Entertainment.
Azeroth Capital is an independent project, not affiliated with or endorsed by Blizzard Entertainment.

## In italiano

Azeroth Capital ti aiuta a fare oro dentro le finestre del gioco: nel tooltip cosa fare con un oggetto,
nella finestra della professione il profitto di ogni ricetta e la quantità del piano, alla casa d'aste la
lista della spesa (sempre ricette complete, nei limiti dell'oro che hai) e il prezzo giusto già scritto
quando vendi. La prima volta apri la casa d'aste: legge tutti i prezzi in pochi secondi; poi il tooltip di
ogni oggetto ti dice cosa farne. Quello che serve per salire di professione non te lo fa vendere. Dal
mercante, la merce che all'asta rende di più ha un'etichetta (*+42s all'asta*); per chi ha Incantamento,
l'equipaggiamento in vendita sotto quanto rende disincantato entra tra le occasioni. Con Maiusc sul
tooltip, *Dove trovarlo*: il mercante più economico della tua fazione e dove cade, con la probabilità o
quante volte è stato visto cadere; sul tooltip di una creatura *Vale circa 12s a uccisione (su 140
uccisioni)* ai prezzi della tua casa d'aste, e `/ac farm` ti dice dove farmare al tuo livello, con
*Portami lì*; mentre farmi l'addon misura da solo il tuo ritmo e a fine sessione ti scrive in chat l'oro
all'ora. Ogni
acquisto, vendita e creazione è un tuo clic. Gratuito, senza account; l'app desktop gratuita (facoltativa)
per Mac e Windows prepara il piano del giorno: github.com/Natsume911/Azeroth-Capital.
Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco.

---

## Screenshots for the page

**The app** (the gallery's second half): `docs/screenshots/` holds them in English, on the demo market:
`today-dark.jpg`, `market-dark.jpg`, `path-to-300-dark.jpg`, `where-to-farm-dark.jpg`, `production-dark.jpg`,
`cross-market-dark.jpg` (2000 × 1250). Caption each with what it shows and *demo market, made-up items and
prices*.

**The addon**: take them in game, in this order (they are the page's first impression), at the auction house or the
profession window of a character whose name you do not mind showing, or hide names first (Options ›
Interface › Names: untick your own name) and crop the chat:

1. An item's tooltip with the addon's first line (a reagent of your plan: *Buy … · for …*).
2. The profession window with the profit on each row and the plan's quantity written.
3. The auction house with the shopping list over the search, one item's buy page open.
4. The sell window with the price written and the line under it.
5. Bags open at the auction house, with the gold corners.
6. An item's tooltip with Shift held: *Where to find it*.

Never upload art taken from the game's files other than these screenshots of the game's own interface.
