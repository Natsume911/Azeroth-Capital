import SwiftUI
import CapitalCore

struct TradingView: View {
    @EnvironmentObject var model: AppModel
    @State private var data: CapitalCore.TradingView?
    @State private var failed = false
    @Kept("trading.budget") private var budget: Int64? = nil
    /// Asked for and not in yet.
    @State private var working = false
    /// The tab the player chose; until then, the first one with rows.
    @Kept("trading.tab") private var chosen: String? = nil
    /// Column-header sorting of each tab's table; empty keeps the engine's order.
    @Kept("trading.flips") private var flipOrder: [KeyPathComparator<Flip>] = []
    @Kept("trading.spots") private var spotOrder: [KeyPathComparator<SpotInfo>] = []
    @Kept("trading.resale") private var resaleOrder: [KeyPathComparator<MerchantResaleInfo>] = []
    @Kept("trading.disenchant") private var disenchantOrder: [KeyPathComparator<DisenchantDealInfo>] = []
    @Kept("trading.vendor") private var vendorOrder: [KeyPathComparator<VendorFlipInfo>] = []
    @Kept("trading.favor") private var favorOrder: [KeyPathComparator<FavorValueInfo>] = []

    /// The tab shown: the one chosen, else the first with rows in the tabs'
    /// order (the sure profit first): the page never opens on an empty
    /// list when another has some.
    private var tab: String {
        if let chosen { return chosen }
        guard let d = data else { return "vendor" }
        if !d.vendorFlips.isEmpty { return "vendor" }
        if !d.flips.isEmpty { return "flips" }
        if !d.spots.isEmpty { return "spots" }
        if !d.merchantResales.isEmpty { return "resale" }
        if !d.disenchantDeals.isEmpty { return "disenchant" }
        if !d.favorValues.isEmpty { return "favor" }
        return "vendor"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SplitBar(spacing: 10) {
                // The sure profit first (a vendor always pays), then resale.
                HStack(spacing: 10) {
                    TabBar(tabs: Self.tabs, selection: Binding(get: { tab }, set: { chosen = $0 }))
                    HelpTip(Self.footnote(tab))
                }
                WrapRow(spacing: 10, lineSpacing: 6, centered: true) {
                    HStack(spacing: 10) {
                        Text(L("Budget", "Budget"))
                        BudgetField(title: L("tutto l'oro", "all gold"), budget: $budget)
                        if working, data != nil { ProgressView().controlSize(.small) }
                    }
                    // Trades between houses have their own page.
                    Button(L("Scambi tra le case → Tra mercati", "Trades between houses → Cross-market")) { model.go(to: .markets) }
                        .buttonStyle(GoldLink())
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            Divider()
            if let d = data, !d.historyBacked {
                Label(L("Storico locale ancora scarso: il riferimento è la mediana attuale, meno affidabile.", "Little local history yet: the reference is the current median, less reliable."),
                      systemImage: "exclamationmark.triangle")
                    .font(.acCaption).foregroundStyle(Color.caution).lineLimit(1)
                    .help(L("Storico locale ancora scarso: il riferimento è la mediana attuale, meno affidabile. Lascia l'app aggiornare per qualche giorno.",
                            "Little local history yet: the reference is the current median, less reliable. Let the app refresh for a few days."))
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            // How the bargains of this rule turned out, in both levels of detail.
            if tab == "flips", let proof = data?.proof {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal").foregroundStyle(Color.profit)
                    Text(proof).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if let page = URL(string: "https://azerothcapital.com/markets/bargain-scorecard/") {
                        Link(L("Come li contiamo", "How we count them"), destination: page)
                    }
                }
                .font(.acCaption)
                .padding(.horizontal, 12).padding(.vertical, 6)
            }
            // Bargains go: how many are still there at the age of these prices.
            if let still = data?.still, Self.fades(tab, data) {
                Label(still + " " + L("In gioco «Cerca gli affari», alla casa d'aste, li controlla in un clic.", "In game «Find bargains», at the auction house, checks them in one click."), systemImage: "clock")
                    .font(.acCaption).foregroundStyle(Color.muted).lineLimit(2)
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            // Where the usual prices come from, as the pages show their
            // evidence: one small line (not at the simple level of detail).
            if let origin = data?.historyOrigin, !model.simpleMode {
                Label(origin, systemImage: "clock.arrow.circlepath")
                    .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                    .help(origin)
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            if tab == "disenchant", let d = data, !d.disenchantDeals.isEmpty, d.enchanting == nil {
                Label(L("Nessun tuo personaggio di questa casa d'aste ha Incantamento: ogni riga dice il livello che serve per disincantarla.",
                        "None of your characters at this auction house has Enchanting: each row says the skill it takes to disenchant it."),
                      systemImage: "exclamationmark.triangle")
                    .font(.acCaption).foregroundStyle(Color.caution).lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            switch tab {
            case "flips": flips
            case "spots": spots
            case "resale": resale
            case "disenchant": disenchant
            case "favor": favor
            default: vendor
            }
        }
        .task(id: "\(model.revision)|\(model.market.house)|\(budget.map { "\($0)" } ?? "")") { await load() }
    }

    /// Whether the tab lists auctions somebody else may have bought by now.
    private static func fades(_ tab: String, _ data: CapitalCore.TradingView?) -> Bool {
        guard let d = data else { return false }
        switch tab {
        case "flips": return !d.flips.isEmpty
        case "vendor": return !d.vendorFlips.isEmpty
        case "disenchant": return !d.disenchantDeals.isEmpty
        default: return false
        }
    }

    private static var tabs: [PageTab] {
        [
            PageTab(id: "vendor", title: L("Al mercante", "To a vendor"), help: explain("vendor")),
            PageTab(id: "flips", title: L("All'asta", "At auction"), help: explain("flips")),
            PageTab(id: "spots", title: L("Affari ricorrenti", "Recurring bargains"), help: explain("spots")),
            PageTab(id: "resale", title: L("Dal mercante all'asta", "Merchant to auction"), help: explain("resale")),
            PageTab(id: "disenchant", title: L("Da disincantare", "To disenchant"), help: explain("disenchant")),
            PageTab(id: "favor", title: L("Favore", "Favor"), help: explain("favor")),
        ]
    }

    /// How the tab shown is meant to be used in game, behind the "?".
    static func footnote(_ tab: String) -> String {
        switch tab {
        case "flips":
            return L("In gioco ogni acquisto è un tuo clic, entro il prezzo massimo: alla casa d'aste le occasioni sono nella riga «Da comprare» sopra la ricerca del gioco; un clic le cerca e la quantità è già scritta. Con Auctionator sono anche nella lista Azeroth Capital · Occasioni.",
                     "In game every purchase is your click, within the price ceiling: at the auction house bargains are in the «To buy» row over the game's search; a click searches one and the quantity is already written. With Auctionator they are also in the Azeroth Capital · Bargains list.")
        case "spots":
            return L("Un affare dura poco: dopo un'ora uno su tre non c'è più, dopo cinque la metà. In gioco, alla casa d'aste, il pulsante «Cerca gli affari» sopra la ricerca chiede con un clic il prezzo di tutti questi oggetti e ti lascia davanti solo quelli convenienti in quel momento.",
                     "A bargain does not last: one in three is gone after an hour, half after five. In game, at the auction house, the «Find bargains» button over the search asks the price of all these items with one click and leaves you only the ones that are bargains at that moment.")
        case "resale":
            return L("Non sono nella riga «Da comprare» della casa d'aste: si comprano dal mercante, poi le metti all'asta come il resto. La quantità è la tua quota delle vendite di un giorno, mai più di quante ne aveva il mercante quando l'hai visto. I mercanti e i loro prezzi arrivano dall'addon: ogni mercante che apri in gioco viene letto, e si vede solo quello della tua fazione.",
                     "They are not in the auction house's «To buy» row: you buy them from the merchant, then post them like the rest. The quantity is your share of a day's sales, never more than the merchant had when you saw it. Merchants and their prices come from the addon: every merchant you open in game is read, and only your faction's is shown.")
        case "disenchant":
            return L("Il valore è una media: ogni disincanto dà una quantità a caso secondo le regole del gioco. Polveri, essenze e frammenti ai prezzi di oggi al netto del taglio (o a quanto li paga un mercante, se di più). La quantità è quella che le loro vendite al giorno assorbono per te. In gioco sono nella riga «Da comprare» della casa d'aste solo per un personaggio con abbastanza Incantamento.",
                     "The value is an average: each disenchant gives a random amount by the game's rules. Dust, essences and shards at today's prices after the cut (or what a merchant pays for them, if more). The quantity is what their daily sales take from you. In game they are in the auction house's «To buy» row only for a character with enough Enchanting.")
        case "favor":
            return L("Solo ricompense vendibili all'asta; il valore è al netto del taglio. Le ricompense vincolate (ricette, certificazioni) valgono per il loro uso, non in oro.",
                     "Only rewards that can be sold at auction; values are net of the cut. Bound rewards (recipes, certifications) are worth their use, not gold.")
        default:
            return L("Sono anche in gioco, con il prezzo massimo già impostato: alla casa d'aste nella riga «Da comprare» sopra la ricerca del gioco (un clic le cerca, la quantità è già scritta), e con Auctionator nella lista Azeroth Capital · Occasioni. Poi le vendi a un mercante qualsiasi.",
                     "They are in the game too, with the price ceiling already set: at the auction house in the «To buy» row over the game's search (a click searches one, the quantity is already written), and with Auctionator in the Azeroth Capital · Bargains list. Then you sell them to any merchant.")
        }
    }

    /// What each tab is for, in one sentence.
    static func explain(_ tab: String) -> String {
        switch tab {
        case "vendor":
            return L("Aste più economiche di quanto paga un mercante: comprale e vendile a un mercante qualsiasi. Guadagno sicuro, senza il taglio della casa d'aste.",
                     "Auctions cheaper than what a vendor pays: buy them and sell them to any vendor. A sure profit, with no cut.")
        case "flips":
            return L("Oggetti che si vendono spesso, oggi molto sotto il loro prezzo normale: comprali e rimettili all'asta al prezzo indicato (taglio della casa d'aste e deposito già contati).",
                     "Items that sell often, today well below their usual price: buy them and post them again at the price shown (cut and deposit already counted).")
        case "spots":
            return L("Oggetti su cui in questa casa d'aste gli affari tornano più spesso: in quanti degli ultimi sette giorni sono scesi sotto il prezzo massimo, e quel prezzo ai valori di adesso.",
                     "Items bargains come back on most at this auction house: on how many of the last seven days they fell under the price ceiling, and that ceiling at today's values.")
        case "resale":
            return L("Merci che un mercante vende a meno di quanto rendono all'asta: comprale dal mercante e mettile all'asta al prezzo indicato (taglio della casa d'aste e depositi già contati).",
                     "Goods a merchant sells for less than they net at auction: buy them from the merchant and post them at the price shown (cut and deposits already counted).")
        case "disenchant":
            return L("Pezzi all'asta che costano meno di quanto dà disincantarli, in media: comprali entro il prezzo massimo, disincantali e vendi polveri, essenze e frammenti.",
                     "Gear on sale for less than disenchanting it gives, on average: buy it within the price ceiling, disenchant it and sell the dust, essences and shards.")
        case "favor":
            return L("Quanto oro vale un punto di Merchant's Favor per ogni ricompensa che puoi rivendere.",
                     "How much gold a Merchant's Favor point is worth through each reward you can sell.")
        default:
            return L("Comprare in una casa d'aste e vendere in un'altra: Alleanza, Orda e Blackwater a confronto per il tuo personaggio.",
                     "Buying at one auction house and selling at another: Alliance, Horde and Blackwater compared for your character.")
        }
    }

    private var flips: some View {
        Group {
            if let rows = data?.flips, !rows.isEmpty {
                let scale = RangeScale(rows.map { $0.outcome })
                let shown = flipOrder.isEmpty ? rows : rows.sorted(using: flipOrder)
                Table(shown, sortOrder: $flipOrder) {
                    TableColumn(L("Oggetto", "Item"), value: \.name) { f in
                        // (How many like it paid, when it counts on the days
                        // ahead; else much more on sale than usual. In
                        // words, on hover.)
                        HStack(spacing: 6) {
                            itemLink(f.itemId, f.name)
                            if let warning = f.warning {
                                if let paid = f.paidInTen {
                                    Chip(text: Lf("{n} su 10", "{n} in 10", ["n": "\(paid)"]), color: .muted).help(warning)
                                } else {
                                    Chip(text: L("più rischio", "more risk"), color: .caution).help(warning)
                                }
                            }
                        }
                    }.width(min: 160, ideal: 220)
                    TableColumn(L("Prezzo l'uno", "Price each"), value: \.buyUnit) { f in Text(coins: f.buyUnit).numeric() }
                    TableColumn(L("Quantità", "Qty"), value: \.quantity) { f in
                        Text(f.quantityEstimated ? "≥ \(Fmt.int(f.quantity))" : Fmt.int(f.quantity)).numeric()
                            .help(f.quantityEstimated
                                  ? Lf("Dal riepilogo dei prezzi è certa solo l'asta al prezzo minimo: in gioco il prezzo massimo ne compra fino a {max_quantity}.", "The price summary vouches only for the listing at the lowest price: in game the price ceiling buys up to {max_quantity}.", ["max_quantity": "\(f.maxQuantity)"])
                                  : L("Unità contate sulle inserzioni sotto il prezzo massimo.", "Units counted on the listings under the price ceiling."))
                    }.width(60)
                    TableColumn(L("Prezzo normale", "Usual price"), value: \.referencePrice) { f in Text(coins: f.referencePrice).numeric() }
                    TableColumn(L("Sconto", "Discount"), value: \.discount) { f in
                        Text(Fmt.ratio(f.discount)).numeric()
                            .help(L("Quanto costa meno del prezzo a cui conta di rivenderlo, che può non essere il prezzo normale.", "How much less it costs than the price it counts on reselling at, which may not be the usual one."))
                    }.width(70)
                    TableColumn(L("Rivendi a (l'uno)", "Resell at (each)"), value: \.sellUnit) { f in Text(coins: f.sellUnit).numeric() }
                    // The profit's median and its range bar, how often it
                    // loses as a chip from 2 in 10; or the mean with why
                    // there is no range. The band in full coins is the
                    // tooltip.
                    TableColumn(L("Profitto", "Profit"), value: \.flipProfitSortKey) { f in
                        OutcomeText(outcome: f.outcome, fallback: f.totalProfit, loss: true, scale: scale, bar: !model.simpleMode).numeric()
                    }
                    .width(min: 110, ideal: 180)
                    TableColumn(L("Resa", "Return"), value: \.roi) { f in Text(Fmt.ratio(f.roi)).numeric() }.width(60)
                    TableColumn(L("Venduti/gg", "Sold/day"), value: \.soldPerDay) { f in Text(Fmt.sales(f.soldPerDay)).numeric() }.width(70)
                }
            } else {
                ListGap(answered: data != nil, failed: failed, retry: { await load() }) {
                    EmptyState(icon: "tag", art: .moon, title: L("Nessuna occasione all'asta adesso", "No bargain at auction right now"),
                               message: L("Oggi nulla che si vende spesso è abbastanza sotto il suo prezzo normale. Le occasioni cambiano a ogni aggiornamento dei prezzi: riguarda più tardi.",
                                          "Nothing that sells often is far enough below its usual price today. Bargains change with every price update: look again later."))
                }
            }
        }
    }

    /// An item's name that opens its page.
    private func itemLink(_ id: UInt32, _ name: String) -> some View {
        Button { model.openItem(id, name: name) } label: {
            Text(name).lineLimit(1).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name + " — " + L("clic per il dettaglio di mercato", "click for the market detail"))
    }

    /// The items bargains come back on.
    private var spots: some View {
        Group {
            if let rows = data?.spots, !rows.isEmpty {
                let shown = spotOrder.isEmpty ? rows : rows.sorted(using: spotOrder)
                Table(shown, sortOrder: $spotOrder) {
                    TableColumn(L("Oggetto", "Item"), value: \.name) { s in itemLink(s.itemId, s.name) }.width(min: 160, ideal: 220)
                    TableColumn(L("Giorni con un affare", "Days with a bargain"), value: \.days) { s in
                        Text(Lf("{days} di 7", "{days} of 7", ["days": "\(s.days)"])).numeric()
                            .help(L("In quanti degli ultimi sette giorni il suo prezzo più basso è sceso abbastanza da essere un affare.", "On how many of the last seven days its lowest price fell far enough to be a bargain."))
                    }
                    TableColumn(L("Prezzo massimo", "Price ceiling"), value: \.maxBuy) { s in
                        Text(coins: s.maxBuy).numeric()
                            .help(L("Entro questo prezzo rivenderlo rende almeno un quinto in più di quanto spendi, tolti taglio e depositi.", "Up to this price reselling it earns at least a fifth more than you spend, after the cut and deposits."))
                    }
                    TableColumn(L("Adesso da", "Now from"), value: \.lowest) { s in
                        Text(coins: s.lowest).monospacedDigit().foregroundStyle(s.standing ? Color.profit : Color.primary)
                            .help(L("Il prezzo più basso all'ultimo aggiornamento: in verde quando era già un affare.", "The lowest price at the last update: in green when it already was a bargain."))
                    }
                    TableColumn(L("Rivendi a (l'uno)", "Resell at (each)"), value: \.sellUnit) { s in Text(coins: s.sellUnit).numeric() }
                    TableColumn(L("Quantità", "Qty"), value: \.quantity) { s in Text(Fmt.int(s.quantity)).numeric() }.width(60)
                    TableColumn(L("Venduti/gg", "Sold/day"), value: \.soldPerDay) { s in Text(Fmt.sales(s.soldPerDay)).numeric() }.width(70)
                }
            } else {
                ListGap(answered: data != nil, failed: failed, retry: { await load() }) {
                    EmptyState(icon: "clock.arrow.circlepath", art: .moon, title: L("Nessuna lista per questa casa d'aste ancora", "No list for this auction house yet"),
                               message: L("La lista arriva una volta al giorno con l'aggiornamento dei prezzi, e serve sapere le vendite al giorno: riguarda dopo il prossimo.",
                                          "The list comes once a day with the price update, and it takes the daily sales: look again after the next one."))
                }
            }
        }
    }

    private var resale: some View {
        Group {
            if let rows = data?.merchantResales, !rows.isEmpty {
                let shown = resaleOrder.isEmpty ? rows : rows.sorted(using: resaleOrder)
                Table(shown, sortOrder: $resaleOrder) {
                    TableColumn(L("Oggetto", "Item"), value: \.name) { r in itemLink(r.itemId, r.name) }.width(min: 150, ideal: 210)
                    TableColumn(L("Mercante", "Merchant"), value: \.merchant) { r in
                        Text(r.merchant + " · " + (r.origin == "catalogue" ? L("dal catalogo", "from the catalogue") + (r.place.isEmpty ? "" : " (\(r.place))") : L("visto da te", "seen by you")))
                            .foregroundStyle(Color.muted).lineLimit(1)
                            .help(L("«Visto da te»: un mercante aperto dai tuoi personaggi, al prezzo che hai visto. «Dal catalogo»: un mercante del catalogo del mondo (Efficient Games, CC BY 4.0), con dove si trova; il tuo prezzo vale sul suo appena lo apri.",
                                    "«Seen by you»: a merchant your characters opened, at the price you saw. «From the catalogue»: a merchant of the world catalogue (Efficient Games, CC BY 4.0), with where it stands; your price wins over its own once you open it."))
                    }.width(min: 120, ideal: 220)
                    TableColumn(L("Compri a (l'uno)", "Buy at (each)"), value: \.buyUnit) { r in
                        Text(coins: r.buyUnit).numeric()
                            .help(L("Il prezzo del mercante per un'unità (una confezione divisa per le unità che dà, arrotondato in su).", "The merchant's price for one unit (a purchase over the units it gives, rounded up)."))
                    }
                    TableColumn(L("Rivendi a (l'uno)", "Resell at (each)"), value: \.sellUnit) { r in Text(coins: r.sellUnit).numeric() }
                    TableColumn(L("Netto l'uno", "Net each"), value: \.netUnit) { r in
                        Text(coins: r.netUnit).numeric()
                            .help(L("Quanto ti resta all'asta per un'unità, tolti il taglio della casa d'aste e i depositi che probabilmente perderai.", "What a unit leaves you at auction after the cut and the deposits you will probably lose."))
                    }
                    TableColumn(L("Disponibili", "In stock"), value: \.resaleStockSortKey) { r in
                        if let left = r.available {
                            Text(Fmt.int(left)).numeric()
                                .help(L("Quante ne aveva il mercante quando l'hai visto: ne rimette altre col tempo.", "How many the merchant had when you saw it: it restocks over time."))
                        } else {
                            Text("—").foregroundStyle(Color.muted).help(L("Il mercante non ha un limite.", "The merchant has no limit."))
                        }
                    }.width(80)
                    TableColumn(L("Quantità", "Qty"), value: \.quantity) { r in Text(Fmt.int(r.quantity)).numeric().help(r.evidence) }.width(60)
                    TableColumn(L("Profitto", "Profit"), value: \.profit) { r in MoneyText(copper: r.profit, signed: true) }
                }
            } else if (data?.merchantsSeen ?? 0) == 0 {
                ListGap(answered: data != nil, failed: failed, retry: { await load() }) {
                    EmptyState(icon: "storefront", art: .satchel, title: L("Nessun mercante da rivendere finora", "No merchant to resell from yet"),
                               message: L("Apri un mercante in gioco (l'addon ne legge la merce) o aspetta il catalogo del mondo, che arriva con l'aggiornamento dei prezzi: nessuno dei suoi mercanti vende ora qualcosa che all'asta renda di più.",
                                          "Open a merchant in game (the addon reads what it sells) or wait for the world catalogue, which comes with the price refresh: none of its merchants sells anything that nets more at auction now."))
                }
            } else {
                ListGap(answered: data != nil, failed: failed, retry: { await load() }) {
                    EmptyState(icon: "storefront", art: .satchel, title: L("Niente da rivendere dai mercanti adesso", "Nothing from a merchant to resell right now"),
                               message: L("Né i mercanti visti né quelli del catalogo del mondo vendono qualcosa che all'asta renda di più, tolti taglio e depositi, tra le merci di cui si conoscono le vendite al giorno. Riguarda dopo il prossimo aggiornamento dei prezzi.",
                                          "Neither the merchants seen nor those of the world catalogue sell anything that nets more at auction after the cut and deposits, among the goods whose daily sales are known. Look again after the next price update."))
                }
            }
        }
    }

    /// "Small Glowing Shard ×3.0, Soul Dust ×7.9": what the deal's items give on average.
    private static func resultsText(_ d: DisenchantDealInfo) -> String {
        d.results.map { "\($0.name) ×\(Fmt.number($0.units))" }.joined(separator: ", ")
    }

    private var disenchant: some View {
        Group {
            if let rows = data?.disenchantDeals, !rows.isEmpty {
                let skill = data?.enchanting
                let shown = disenchantOrder.isEmpty ? rows : rows.sorted(using: disenchantOrder)
                Table(shown, sortOrder: $disenchantOrder) {
                    TableColumn(L("Oggetto", "Item"), value: \.name) { d in itemLink(d.itemId, d.name) }.width(min: 150, ideal: 210)
                    TableColumn(L("Prezzo massimo", "Price ceiling"), value: \.maxUnit) { d in Text(coins: d.maxUnit).numeric().help(Fmt.glossary("prezzo_massimo")) }
                    TableColumn(L("Rende in media (l'uno)", "Gives on average (each)"), value: \.expected) { d in
                        Text(coins: d.expected).numeric()
                            .help(L("Quanto dà disincantarne uno, in media, al netto del taglio: il singolo disincanto può dare di più o di meno.",
                                    "What disenchanting one gives on average, after the cut: a single disenchant may give more or less."))
                    }
                    TableColumn(L("Incantamento", "Enchanting"), value: \.skill) { d in
                        if let s = skill, s >= d.skill {
                            Text(Fmt.int(d.skill)).numeric()
                                .help(Lf("Serve Incantamento {skill}: un tuo personaggio ce l'ha.", "Needs Enchanting {skill}: one of your characters has it.", ["skill": "\(d.skill)"]))
                        } else {
                            Text(Lf("serve {skill}", "needs {skill}", ["skill": "\(d.skill)"])).foregroundStyle(Color.caution)
                                .help(L("Nessun tuo personaggio di questa casa d'aste arriva a questo livello di Incantamento.", "None of your characters at this auction house reaches this Enchanting skill."))
                        }
                    }.width(90)
                    TableColumn(L("Danno in tutto", "In all they give"), value: \.dealResultsSortKey) { d in
                        Text(Self.resultsText(d)).foregroundStyle(Color.muted).lineLimit(1).help(Self.resultsText(d))
                    }.width(min: 120, ideal: 200)
                    TableColumn(L("Quantità", "Qty"), value: \.quantity) { d in Text(Fmt.int(d.quantity)).numeric().help(d.evidence) }.width(60)
                    TableColumn(L("Profitto in media", "Profit on average"), value: \.profit) { d in MoneyText(copper: d.profit, signed: true) }
                }
            } else {
                ListGap(answered: data != nil, failed: failed, retry: { await load() }) {
                    EmptyState(icon: "sparkles", art: .moon, title: L("Niente da disincantare adesso", "Nothing to disenchant right now"),
                               message: L("Nessun pezzo all'asta costa abbastanza meno di quanto dà disincantarlo, in media. Servono prezzi di polveri, essenze e frammenti di meno di due giorni, e le loro vendite al giorno.",
                                          "No piece on sale costs far enough below what disenchanting it gives, on average. It takes prices of the dust, essences and shards under two days old, and their daily sales."))
                }
            }
        }
    }

    private var vendor: some View {
        Group {
            if let rows = data?.vendorFlips, !rows.isEmpty {
                let shown = vendorOrder.isEmpty ? rows : rows.sorted(using: vendorOrder)
                Table(shown, sortOrder: $vendorOrder) {
                    TableColumn(L("Oggetto", "Item"), value: \.name) { f in itemLink(f.itemId, f.name) }.width(min: 160, ideal: 240)
                    TableColumn(L("Il mercante paga", "Vendor pays"), value: \.vendorSell) { f in Text(coins: f.vendorSell).numeric() }
                    TableColumn(L("Prezzo massimo", "Price ceiling"), value: \.maxUnit) { f in Text(coins: f.maxUnit).numeric().help(Fmt.glossary("prezzo_massimo")) }
                    TableColumn(L("Quantità", "Qty"), value: \.quantity) { f in Text(Fmt.int(f.quantity)).numeric() }.width(70)
                    TableColumn(L("Spendi", "You spend"), value: \.cost) { f in Text(coins: f.cost).numeric() }
                    TableColumn(L("Profitto", "Profit"), value: \.profit) { f in MoneyText(copper: f.profit, signed: true) }
                }
            } else {
                ListGap(answered: data != nil, failed: failed, retry: { await load() }) {
                    EmptyState(icon: "cart", art: .scale, title: L("Nessuna asta sotto il prezzo del mercante adesso", "No auction below a merchant's price right now"),
                               message: L("Capita di rado: compare quando qualcuno mette all'asta un oggetto a meno di quanto lo paga un mercante. Guarda la scheda All'asta, o riguarda dopo il prossimo aggiornamento dei prezzi.",
                                          "It is rare: it shows when someone lists an item for less than a merchant pays. Look at the At auction tab, or again after the next price update."),
                               help: L("Qui compaiono gli oggetti all'asta a meno di quanto li paga un mercante: comprali e vendili subito, senza il taglio della casa d'aste. I prezzi del mercante arrivano dall'addon (oggetti visti nelle borse) e dall'API Blizzard.",
                                       "Items listed for less than a vendor pays appear here: buy them and sell them straight away, with no auction cut. Vendor prices come from the addon (items seen in your bags) and the Blizzard API."))
                }
            }
        }
    }

    private var favor: some View {
        Group {
            if let rows = data?.favorValues, !rows.isEmpty {
                let shown = favorOrder.isEmpty ? rows : rows.sorted(using: favorOrder)
                Table(shown, sortOrder: $favorOrder) {
                    TableColumn(L("Ricompensa", "Reward"), value: \.name) { v in Text(v.stack > 1 ? "\(v.name) ×\(v.stack)" : v.name).lineLimit(1) }.width(min: 160, ideal: 240)
                    TableColumn(L("Favore", "Favor"), value: \.favor) { v in Text(Fmt.int(v.favor)).numeric() }.width(70)
                    TableColumn(L("Si vende per (netto)", "Sells for (net)"), value: \.saleValue) { v in Text(coins: v.saleValue).numeric() }
                    TableColumn(L("Oro per Favore", "Gold per Favor"), value: \.goldPerFavor) { v in Text(coins: v.goldPerFavor).monospacedDigit().foregroundStyle(Color.gold) }
                    TableColumn(L("Venduti/gg", "Sold/day"), value: \.favorSoldSortKey) { v in Text(Fmt.sales(v.soldPerDay)).numeric() }.width(70)
                    TableColumn(L("Da", "From"), value: \.merchant) { v in Text(v.merchant).foregroundStyle(Color.muted).lineLimit(1) }
                }
            } else {
                ListGap(answered: data != nil, failed: failed, retry: { await load() }) {
                    EmptyState(icon: "seal", art: .lens, title: L("Valore del Favore sconosciuto", "Favor value unknown"),
                               message: L("Apri in gioco il quartiermastro, con l'addon attivo.", "Open the quartermaster in game, with the addon enabled."),
                               help: L("Apri in gioco il quartiermastro dell'Azeroth Commerce Authority o della Durotar Supply and Logistics con l'addon attivo: l'app legge le ricompense e calcola quanto oro vale ogni punto di Merchant's Favor.",
                                       "Open the Azeroth Commerce Authority or Durotar Supply and Logistics quartermaster in game with the addon enabled: the app reads the rewards and works out how much gold each Merchant's Favor point is worth."))
                }
            }
        }
    }

    private func load() async {
        let market = model.market
        let budget = self.budget
        working = true
        let answer = await model.call { try $0.trading(market: market, budget: budget) }
        guard !Task.isCancelled else { return }
        working = false
        failed = answer == nil
        // (After a failure the last answer stays.)
        if let answer { data = answer }
    }
}

extension MerchantResaleInfo: Identifiable { public var id: String { "\(itemId):\(npcId)" } }
extension SpotInfo: Identifiable { public var id: UInt32 { itemId } }
extension DisenchantDealInfo: Identifiable { public var id: UInt32 { itemId } }
