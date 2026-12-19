# The addon's CurseForge page

The text of the project page on CurseForge, kept here so it changes with the addon. Paste the part between
the lines into CurseForge › the project › Description (Markdown), and the summary into the project's
summary field. Update it with every release that changes what the player sees.

**Summary** (one line):

> Gold-making companion for WoW Forever. Enchanters: never miss a customer again, requests you can make pop up
> with the price and a reply ready. Plus each item's verdict in its tooltip, each recipe's profit and the right
> price written when you sell. Free, no account, every action is your click.

---

# Azeroth Capital

**A gold-making companion for World of Warcraft: Forever that works inside the windows you already know.**
No new interface to learn: it adds what to do, and why, to the game's tooltip, profession window, auction
house and bags.

## New in 0.16

- **Make me gold.** Click the minimap button: *Today* now opens on the single best thing to do right now (what,
  about how much, how long, how sure) with one big button that does its first step: it opens your profession on
  the recipe, searches the item at the auction house, puts it in the sell window, or takes you to the merchant,
  the trainer or the farm spot. Under it, every way to make gold the addon finds, in one list ranked by the gold an
  hour for *your* character: farm spots at your level (at the pace you measured farming them), crafts that pay,
  vendor flips, resales, bargains, trades between the houses, enchanting requests. Each row has its gold an hour
  in big figures, why, and its own button. Filter with *All · Farm · Craft · Trade*. Nothing is ever made up: a spot
  you have not farmed yet says so instead of guessing.
- **Your professions at a glance.** Each profession gets a card with a bar from 1 to 300, the stretch you are on,
  what a skill point costs today, the rank or recipe to learn next and where, and a button that opens the
  profession on the right recipe.
- **The next step on screen (optional).** Turn on a small bar that keeps the best move and its button on screen,
  with the gold you made this session. It hides in combat and in dungeons.
- **Two styles.** *Obsidian* (dark and gold, like the app) or *Classic*, with the game's own frames: one switch in
  Options, or `/ac theme`.
- **The game's windows, clearer.** Every item tooltip reads the same way: one verdict with its one number
  (*Sell 7 at 60c — 3s 98c*, *Craft 5 — +60s*), at most one line of context, the rest under Shift. The
  profession window gets a slim bar to 300 with the next step, a click away. One colour code everywhere: green
  earns, amber is a caution, red loses, gold is your plan.
- **Fewer tabs.** Sell and Vendor flip are now one *Trade* tab; what to craft and buy sits with your professions.

## New in 0.15

- **To start, in four steps.** The first time you log in, a small card shows what the addon found (your
  character, your market, your professions), asks you to open the auction house once, and then shows your first
  opportunity at today's prices with a button for its first step. Already using the addon? It never opens by
  itself for you; `/ac start` shows it.
- **One way to do things: the game's own windows.** The addon's old optional panels (the Next step card, the
  Auction and Profession panels) are retired: buying, selling and crafting happen in the game's auction house and
  profession window, with the addon's lists, prices and counts in them, and the terminal keeps the rest.

## New in 0.14

- **In your language.** The addon now speaks English, Deutsch, Français, Español and Italiano, as your game
  client does, and the enchanting radar reads requests in all five at once (players mix them on the same realm).
- **Invite a customer with one click.** Beside *Reply*, *Invite* asks the player who wants your enchant into your
  group; when they join, a greeting is written in the group chat for you to send with Enter: the enchant, its
  price, where you are and how the trade goes. Only on requests you can make, never by itself.
- **Who undercuts you, and how fast.** Your undercut auctions name the seller, and `/ac rivals` lists who sold
  under you in the last 30 days and how soon after your post they came (*under your post within 40 s*). It keeps
  counting while you use another addon's cancel scan.
- **Light on your game.** `/ac perf` shows what the addon costs: its memory and the time of its heaviest work.
  At login and when the auction house opens, its own reading is spread over several frames.

## Sell your enchants without staring at the chat

Watching a tiny Trade chat for hours, hoping someone needs *+7 agility on boots*? Azeroth Capital watches it
for you.

- **Never miss a customer.** When someone asks in Trade, General, a whisper, /say or /yell for an enchant
  *you* can make (English, German, French, Spanish or Italian, links included), an alert pops up in the middle of your screen with a
  sound: *Crusader: Name is looking for it · you have the mats*. Other enchanters' adverts are left out.
- **One click to answer.** The request shows the enchant, whether you hold the materials, and the price: your
  own fee if you set one, otherwise the materials at today's prices plus a tip. *Reply* writes the whisper and
  you press Enter; *Invite* asks them into your group, and the greeting for the group is written when they
  join. Nothing is sent and nobody is invited by itself.
- **Safe trades.** At the trade window one line reminds you what they asked and which materials they put in,
  and warns you when the gold offered is below what your own materials are worth.
- **Know which formulas pay.** Every service is logged with what you earned. The terminal's new *Services* tab
  (`/ac servizi`) shows this week's requests, including the ones *you can't make yet*. The free desktop app adds
  the requests per hour you listened, the formula's price and where to get it, and a verdict: *asked for and you
  can't make it*.
- **Looking for an enchant?** Pick it: the materials' cost today, the enchanters who offered it in chat in the
  last half hour, and a whisper ready for them.
- **Private by design:** no name or message from chat is ever saved. It reads only your own chat (your
  layer, your city, while you play).

## What you see in game

- **The first time**: a card of four steps opens by itself, and each ticks as it happens: your character and
  its market, your professions, the auction house (open it: the addon reads every price in a few seconds), and
  your first opportunity: the single best thing to do at your market's prices, what it earns, how sure, and a
  button that does its first step. No README, no command, no app needed; `/ac start` brings it back.
- **Tooltips say what to do with an item**, in one line with its one number on the right: *Sell 7 at 60c —
  3s 98c*, *Craft 5 — +60s*, *Disenchant it — ~94s*, *Buy 60, max 1s 10c — +6g*. At most one short line of
  context under it (*Sells within the day · not below 40c*, *For 20 Elixir of Greater Firepower*), then
  *Shift: details* for the rest: what you paid, the options side by side, the price and sales a day, where to
  find it. What your own path to 300 still needs is never offered for sale: *Keep it for your Alchemy path*,
  *Learn it for your Alchemy path*. One colour code in every window: green earns, amber is a caution, red
  loses, gold is your plan's own step.
- **The profession window shows each recipe's profit** on its row, marks the recipes of your plan (*craft 5*)
  and the next one of your path to 300, and writes the plan's quantity in the game's own box: you press Create.
  A slim bar over the window shows your skill on its way to 300 and the next step (*Next: 20 × Minor Healing
  Potion, 62 to 75 · about 1s 24c a point*); a click picks its recipe.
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
- **Your bags** mark in green, while the auction house is open, what to sell today; **your auctions** that were
  undercut get a red label with who undercut you (`/ac rivals`: who, how often, how fast).
- **Errands**: the auction house's mail is collected as the mailbox opens (players' letters are left
  alone); the bank hands over the reagents the plan still needs.
- **At login**, one chat line with today's plan.

Every purchase, post, cancel and craft is **your click on the game's own button**: no sniping, no
automation of protected actions. One window of its own, the terminal (Today, Market, Professions, Trade,
Services, Commands), opens with a click on the minimap button.

## On its own, or with the free desktop app

**On its own** the addon reads the auction house when you open it and keeps a week of prices per house:
tooltips, each recipe's profit, the price check when you sell, bargains and the path to 300 work without anything
else.

**With the free desktop app** (macOS and Windows; [azerothcapital.com](https://azerothcapital.com/download/), optional) the addon receives a plan made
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

## Feedback and Discord

A problem or an idea? Type `/ac feedback` in game: it shows the feedback page's link, with your version
filled in, to copy, and the Discord invite. Or join the
[Azeroth Capital Discord](https://discord.gg/Mbw7CKqhy) for release news, help and ideas, or write on
[azerothcapital.com/feedback](https://azerothcapital.com/feedback/).

## In italiano

**Novità della 0.16: «Fammi fare oro».** Un clic sul pulsante della minimappa: *Oggi* si apre sulla cosa migliore da
fare adesso (cosa, quanto rende circa, quanto tempo, quanto è sicura) con un grande pulsante che fa il primo passo:
apre la professione sulla ricetta, cerca l'oggetto alla casa d'aste, lo mette nella finestra di vendita, o ti porta
dal mercante, dall'istruttore o al posto dove farmare. Sotto, tutti i modi di fare oro che l'addon trova, in una sola
lista ordinata per oro all'ora per il *tuo* personaggio: posti dove farmare al tuo livello (al ritmo che hai misurato
farmando), creazioni che rendono, arbitraggio NPC, rivendite, occasioni, scambi tra le case d'aste, richieste di
incantamento; ogni riga con l'oro all'ora in grande, il perché e il suo pulsante, filtrabile con *Tutto · Farm ·
Creazioni · Compravendita*. Nessuna cifra inventata: un posto dove non hai ancora farmato lo dice. Le tue professioni
hanno una scheda con la barra da 1 a 300, il tratto attuale, quanto costa un punto, cosa imparare dopo e dove, e il
pulsante che apre la professione sulla ricetta giusta. Una piccola barra facoltativa tiene sullo schermo la mossa
migliore e l'oro della sessione (si nasconde in combattimento e nelle istanze). Due stili: *Obsidian*, scuro e oro, o
*Classico*, con le cornici del gioco (Opzioni o `/ac theme`). Meno schede: Vendi e Arbitraggio sono ora
*Compravendita*. Le finestre del gioco più chiare: ogni tooltip dice una cosa sola con il suo numero (*Vendine 7
a 60c — 3s 98c*, *Crea 5 — +60s*), al massimo una riga di contesto, il resto con Maiusc; sopra la finestra della
professione una barra sottile fino a 300 con il prossimo passo, a un clic; un solo codice di colori: verde
guadagna, ambra è un'attenzione, rosso perde, oro il tuo piano.

**Novità della 0.15.** Al primo accesso una piccola scheda, «Per cominciare», mostra cosa ha trovato l'addon (personaggio, mercato, professioni), ti chiede di aprire una volta la casa d'aste e poi ti dà la prima opportunità ai prezzi di oggi, con il pulsante per il primo passo; se usi già l'addon non si apre da sola (`/ac inizia` la mostra). I vecchi pannelli facoltativi (Prossimo passo, Pannello asta, Pannello professione) sono ritirati: compri, vendi e crei nelle finestre del gioco, con le liste, i prezzi e le quantità dell'addon dentro.

**Novità della 0.14.** L'addon parla italiano, inglese, tedesco, francese e spagnolo, come il tuo client, e il
radar degli incantamenti legge le richieste in tutte e cinque le lingue. Accanto a *Rispondi* c'è *Invita*: un clic
invita nel gruppo chi cerca il tuo incantamento e, quando entra, il saluto per il gruppo (incantamento, prezzo,
dove sei) è già scritto: lo mandi tu con Invio. `/ac rivals` ti dice chi vende sotto le tue aste e quanto in
fretta arriva dopo che le hai messe; `/ac perf` quanto costa l'addon al gioco.

**Vendi i tuoi incantamenti senza fissare la chat.** Quando qualcuno chiede in Trade, in un sussurro, in
/say o /yell un incantamento che *tu* sai fare, compare un avviso al centro dello schermo con un suono:
*Crociato: Nome lo cerca · hai i materiali*. La richiesta ti dice se hai i materiali e il prezzo (la tua tariffa,
o i materiali ai prezzi di oggi più la mancia); *Rispondi* scrive il sussurro e tu premi Invio. Nello scambio una
riga ti ricorda cosa ha chiesto e ti avvisa se ti offre meno di quanto valgono i tuoi materiali. Non parte nulla da
solo e nessuno viene invitato senza il tuo clic. Ogni servizio
viene registrato: la nuova scheda *Servizi* del terminale (`/ac servizi`) mostra le richieste della settimana,
anche quelle che non sai ancora fare, e l'app gratuita ti dice quali formule conviene imparare. Cerchi un
incantamento? Lo scegli e vedi quanto costano i materiali e chi lo ha offerto in chat nell'ultima mezz'ora.
Nessun nome di altri giocatori viene salvato.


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
per Mac e Windows prepara il piano del giorno: [azerothcapital.com](https://azerothcapital.com/it/download/).
Un problema o un'idea? `/ac feedback` in gioco, il [Discord](https://discord.gg/Mbw7CKqhy) o
[azerothcapital.com/it/feedback](https://azerothcapital.com/it/feedback/).
Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco.

---

## Screenshots for the page

**The app** (the gallery's second half): `docs/screenshots/` holds them in English, on the demo market:
`services-dark.jpg` (first: the enchanting services), `today-dark.jpg`, `market-dark.jpg`, `path-to-300-dark.jpg`, `where-to-farm-dark.jpg`, `production-dark.jpg`,
`cross-market-dark.jpg` (2000 × 1250). Caption each with what it shows and *demo market, made-up items and
prices*.

**The addon**: take them in game, in this order (they are the page's first impression), at the auction house or the
profession window of a character whose name you do not mind showing, or hide names first (Options ›
Interface › Names: untick your own name) and crop the chat:

1. An item's tooltip with the addon's verdict (a reagent of your plan: *Buy 60, max … — +…* and *For …*).
2. The profession window with the path's bar to 300 on top, the profit on each row and the plan's quantity
   written.
3. The auction house with the shopping list over the search, one item's buy page open.
4. The sell window with the price written and the line under it.
5. Bags open at the auction house, with the green corners.
6. An item's tooltip with Shift held: *Where to find it*.

Never upload art taken from the game's files other than these screenshots of the game's own interface.
