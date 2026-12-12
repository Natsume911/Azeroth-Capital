import SwiftUI
import CapitalCore

struct TradingView: View {
    @EnvironmentObject var model: AppModel
    @State private var data: CapitalCore.TradingView?
    @State private var budget: Int64?
    /// The tab the player chose; until then, the first one with rows.
    @State private var chosen: String?

    /// The tab shown: the one chosen, else the first with rows in the tabs'
    /// order (the sure profit first): the page never opens on an empty
    /// list when another has some.
    private var tab: String {
        if let chosen { return chosen }
        guard let d = data else { return "vendor" }
        if !d.vendorFlips.isEmpty { return "vendor" }
        if !d.flips.isEmpty { return "flips" }
        if !d.favorValues.isEmpty { return "favor" }
        return "vendor"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                // The sure profit first (a vendor always pays), then resale.
                TabBar(tabs: Self.tabs, selection: Binding(get: { tab }, set: { chosen = $0 }))
                HelpTip(Self.footnote(tab))
                Spacer()
                Text(L("Budget", "Budget"))
                MoneyField(title: L("tutto l'oro", "all gold"), copper: $budget, onCommit: { Task { await load() } })
                Button(L("Calcola", "Compute")) { Task { await load() } }
                    .buttonStyle(.borderedProminent)
                // Trades between houses have their own page.
                Button(L("Scambi tra le case → Tra mercati", "Trades between houses → Cross-market")) { model.go(to: .markets) }
                    .buttonStyle(GoldLink())
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            Divider()
            if let d = data, !d.historyBacked {
                Label(L("Storico locale ancora scarso: il riferimento è la mediana attuale, meno affidabile.", "Little local history yet: the reference is the current median, less reliable."),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Color.caution).lineLimit(1)
                    .help(L("Storico locale ancora scarso: il riferimento è la mediana attuale, meno affidabile. Lascia l'app aggiornare per qualche giorno.",
                            "Little local history yet: the reference is the current median, less reliable. Let the app refresh for a few days."))
                    .padding(.horizontal, 12).padding(.vertical, 6)
            }
            switch tab {
            case "flips": flips
            case "favor": favor
            default: vendor
            }
        }
        .task(id: "\(model.revision)|\(model.market.house)") { await load() }
    }

    private static var tabs: [PageTab] {
        [
            PageTab(id: "vendor", title: L("Al mercante", "To a vendor"), help: explain("vendor")),
            PageTab(id: "flips", title: L("All'asta", "At auction"), help: explain("flips")),
            PageTab(id: "favor", title: L("Favore", "Favor"), help: explain("favor")),
        ]
    }

    /// How the tab shown is meant to be used in game, behind the "?".
    static func footnote(_ tab: String) -> String {
        switch tab {
        case "flips":
            return L("In gioco ogni acquisto è un tuo clic, entro il prezzo massimo: alla casa d'aste le occasioni sono nella riga «Da comprare» sopra la ricerca del gioco; un clic le cerca e la quantità è già scritta. Con Auctionator sono anche nella lista Azeroth Capital · Occasioni.",
                     "In game every purchase is your click, within the price ceiling: at the auction house bargains are in the «To buy» row over the game's search; a click searches one and the quantity is already written. With Auctionator they are also in the Azeroth Capital · Bargains list.")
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
                Table(rows) {
                    TableColumn(L("Oggetto", "Item")) { f in Text(f.name).lineLimit(1) }.width(min: 160, ideal: 220)
                    TableColumn(L("Prezzo l'uno", "Price each")) { f in Text(coins: f.buyUnit).numeric() }
                    TableColumn(L("Quantità", "Qty")) { f in
                        Text(f.quantityEstimated ? "≥ \(Fmt.int(f.quantity))" : Fmt.int(f.quantity)).numeric()
                            .help(f.quantityEstimated
                                  ? L("Dal riepilogo dei prezzi è certa solo l'asta al prezzo minimo: in gioco il prezzo massimo ne compra fino a \(f.maxQuantity).",
                                      "The price summary vouches only for the listing at the lowest price: in game the price ceiling buys up to \(f.maxQuantity).")
                                  : L("Unità contate sulle inserzioni sotto il prezzo massimo.", "Units counted on the listings under the price ceiling."))
                    }.width(60)
                    TableColumn(L("Prezzo normale", "Usual price")) { f in Text(coins: f.referencePrice).numeric() }
                    TableColumn(L("Sconto", "Discount")) { f in Text(Fmt.ratio(f.discount)).numeric() }.width(70)
                    TableColumn(L("Rivendi a (l'uno)", "Resell at (each)")) { f in Text(coins: f.sellUnit).numeric() }
                    // The profit's median and its range bar, how often it
                    // loses as a chip from 2 in 10; or the mean with why
                    // there is no range. The band in full coins is the
                    // tooltip.
                    TableColumn(L("Profitto", "Profit")) { f in
                        OutcomeText(outcome: f.outcome, fallback: f.totalProfit, loss: true, scale: scale).numeric()
                    }
                    .width(min: 110, ideal: 180)
                    TableColumn(L("Resa", "Return")) { f in Text(Fmt.ratio(f.roi)).numeric() }.width(60)
                    TableColumn(L("Venduti/gg", "Sold/day")) { f in Text(Fmt.number(f.soldPerDay)).numeric() }.width(70)
                }
            } else {
                EmptyState(icon: "tag", title: L("Nessuna occasione all'asta adesso", "No bargain at auction right now"),
                           message: L("Oggi nulla che si vende spesso è abbastanza sotto il suo prezzo normale. Le occasioni cambiano a ogni aggiornamento dei prezzi: riguarda più tardi.",
                                      "Nothing that sells often is far enough below its usual price today. Bargains change with every price update: look again later."))
            }
        }
    }

    private var vendor: some View {
        Group {
            if let rows = data?.vendorFlips, !rows.isEmpty {
                Table(rows) {
                    TableColumn(L("Oggetto", "Item")) { f in Text(f.name).lineLimit(1) }.width(min: 160, ideal: 240)
                    TableColumn(L("Il mercante paga", "Vendor pays")) { f in Text(coins: f.vendorSell).numeric() }
                    TableColumn(L("Prezzo massimo", "Price ceiling")) { f in Text(coins: f.maxUnit).numeric().help(Fmt.glossary("prezzo_massimo")) }
                    TableColumn(L("Quantità", "Qty")) { f in Text(Fmt.int(f.quantity)).numeric() }.width(70)
                    TableColumn(L("Spendi", "You spend")) { f in Text(coins: f.cost).numeric() }
                    TableColumn(L("Profitto", "Profit")) { f in MoneyText(copper: f.profit, signed: true) }
                }
            } else {
                EmptyState(icon: "cart", title: L("Nessuna asta sotto il prezzo del mercante adesso", "No auction below a merchant's price right now"),
                           message: L("Capita di rado: compare quando qualcuno mette all'asta un oggetto a meno di quanto lo paga un mercante. Guarda la scheda All'asta, o riguarda dopo il prossimo aggiornamento dei prezzi.",
                                      "It is rare: it shows when someone lists an item for less than a merchant pays. Look at the At auction tab, or again after the next price update."),
                           help: L("Qui compaiono gli oggetti all'asta a meno di quanto li paga un mercante: comprali e vendili subito, senza il taglio della casa d'aste. I prezzi del mercante arrivano dall'addon (oggetti visti nelle borse) e dall'API Blizzard.",
                                   "Items listed for less than a vendor pays appear here: buy them and sell them straight away, with no auction cut. Vendor prices come from the addon (items seen in your bags) and the Blizzard API."))
            }
        }
    }

    private var favor: some View {
        Group {
            if let rows = data?.favorValues, !rows.isEmpty {
                Table(rows) {
                    TableColumn(L("Ricompensa", "Reward")) { v in Text(v.stack > 1 ? "\(v.name) ×\(v.stack)" : v.name).lineLimit(1) }.width(min: 160, ideal: 240)
                    TableColumn(L("Favore", "Favor")) { v in Text(Fmt.int(v.favor)).numeric() }.width(70)
                    TableColumn(L("Si vende per (netto)", "Sells for (net)")) { v in Text(coins: v.saleValue).numeric() }
                    TableColumn(L("Oro per Favore", "Gold per Favor")) { v in Text(coins: v.goldPerFavor).monospacedDigit().foregroundStyle(Color.gold) }
                    TableColumn(L("Venduti/gg", "Sold/day")) { v in Text(Fmt.number(v.soldPerDay)).numeric() }.width(70)
                    TableColumn(L("Da", "From")) { v in Text(v.merchant).foregroundStyle(.secondary).lineLimit(1) }
                }
            } else {
                EmptyState(icon: "seal", title: L("Valore del Favore sconosciuto", "Favor value unknown"),
                           message: L("Apri in gioco il quartiermastro, con l'addon attivo.", "Open the quartermaster in game, with the addon enabled."),
                           help: L("Apri in gioco il quartiermastro dell'Azeroth Commerce Authority o della Durotar Supply and Logistics con l'addon attivo: l'app legge le ricompense e calcola quanto oro vale ogni punto di Merchant's Favor.",
                                   "Open the Azeroth Commerce Authority or Durotar Supply and Logistics quartermaster in game with the addon enabled: the app reads the rewards and works out how much gold each Merchant's Favor point is worth."))
            }
        }
    }

    private func load() async {
        let market = model.market
        let budget = self.budget
        data = await model.call { try $0.trading(market: market, budget: budget) }
    }
}
