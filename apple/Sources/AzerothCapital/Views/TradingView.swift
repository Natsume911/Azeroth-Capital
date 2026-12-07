import SwiftUI
import CapitalCore

struct TradingView: View {
    @EnvironmentObject var model: AppModel
    @State private var data: CapitalCore.TradingView?
    @State private var budget: Int64?
    @State private var tab = "vendor"

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                // The sure profit first (a vendor always pays), then resale.
                Picker("", selection: $tab) {
                    Text(L("Al mercante", "To a vendor")).tag("vendor")
                    Text(L("All'asta", "At auction")).tag("flips")
                    Text("Favor").tag("favor")
                    Text(L("Tra fazioni", "Across factions")).tag("arbitrage")
                }
                .pickerStyle(.segmented)
                .fixedSize()
                Spacer()
                MoneyField(title: L("Budget", "Budget"), copper: $budget)
                Button(L("Calcola", "Compute")) { Task { await load() } }
            }
            .padding(10)
            // A bounded line count: a text free to grow would make the
            // window taller than the screen.
            Text(Self.explain(tab)).font(.callout).foregroundStyle(.secondary)
                .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.bottom, 8)
            if let d = data, !d.historyBacked {
                Label(L("Storico locale ancora scarso: il riferimento è la mediana attuale, meno affidabile. Lascia l'app aggiornare per qualche giorno.",
                        "Little local history yet: the reference is the current median, less reliable. Let the app refresh for a few days."),
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange).padding(.horizontal, 12).padding(.bottom, 6)
            }
            switch tab {
            case "flips": flips
            case "vendor": vendor
            case "favor": favor
            default: arbitrage
            }
        }
        .task(id: "\(model.revision)|\(model.market.house)") { await load() }
    }

    /// What each tab is for, in one sentence.
    static func explain(_ tab: String) -> String {
        switch tab {
        case "vendor":
            return L("Aste più economiche di quanto paga un mercante: comprale e vendile a un mercante qualsiasi. Guadagno sicuro, senza commissioni.",
                     "Auctions cheaper than what a vendor pays: buy them and sell them to any vendor. A sure profit, with no cut.")
        case "flips":
            return L("Oggetti che si vendono spesso, oggi molto sotto il loro prezzo normale: comprali e rimettili all'asta al prezzo indicato (commissione e deposito già contati).",
                     "Items that sell often, today well below their usual price: buy them and post them again at the price shown (cut and deposit already counted).")
        case "favor":
            return L("Quanto oro vale un punto di Merchant's Favor per ogni ricompensa che puoi rivendere.",
                     "How much gold a Merchant's Favor point is worth through each reward you can sell.")
        default:
            return L("Lo stesso oggetto costa meno nella casa d'aste dell'altra fazione: serve un personaggio per parte e un passaggio dalla casa Blackwater.",
                     "The same item costs less at the other faction's auction house: it takes a character on each side and a hand-off through Blackwater.")
        }
    }

    private var flips: some View {
        Group {
            if let rows = data?.flips, !rows.isEmpty {
                Table(rows) {
                    TableColumn(L("Oggetto", "Item")) { f in Text(f.name).lineLimit(1) }.width(min: 160, ideal: 220)
                    TableColumn(L("Compra a", "Buy at")) { f in Text(coins: f.buyUnit).numeric() }
                    TableColumn(L("Quantità", "Qty")) { f in Text("\(f.quantity)\(f.quantityEstimated ? "~" : "")").numeric() }.width(60)
                    TableColumn(L("Prezzo normale", "Usual price")) { f in Text(coins: f.referencePrice).numeric() }
                    TableColumn(L("Sconto", "Discount")) { f in Text(Fmt.ratio(f.discount)).numeric() }.width(70)
                    TableColumn(L("Rivendi a", "Resell at")) { f in Text(coins: f.sellUnit).numeric() }
                    TableColumn(L("Profitto", "Profit")) { f in MoneyText(copper: f.totalProfit, signed: true) }
                    TableColumn(L("Resa", "Return")) { f in Text(Fmt.ratio(f.roi)).numeric() }.width(60)
                    TableColumn(L("Venduti/g", "Sold/day")) { f in Text(Fmt.number(f.soldPerDay)).numeric() }.width(70)
                }
            } else {
                EmptyState(icon: "tag", title: L("Nessuna occasione", "No bargains"),
                           message: L("Nessun oggetto che si vende spesso è oggi abbastanza sotto il suo prezzo normale.", "No item that sells often is far enough below its usual price today."))
            }
        }
        .overlay(alignment: .bottom) { disclaimer }
    }

    private var arbitrage: some View {
        Group {
            if let rows = data?.arbitrage, !rows.isEmpty {
                Table(rows) {
                    TableColumn(L("Oggetto", "Item")) { a in Text(a.name).lineLimit(1) }.width(min: 160, ideal: 220)
                    TableColumn(L("Percorso", "Route")) { a in Text("\(house(a.buyHouse)) → \(house(a.sellHouse))") }
                    TableColumn(L("Compra", "Buy")) { a in Text(coins: a.buyUnit).numeric() }
                    TableColumn(L("Trasferimento", "Transfer")) { a in Text(coins: a.transferUnit).numeric() }
                    TableColumn(L("Vendi (netto)", "Sell (net)")) { a in Text(coins: a.sellUnitNet).numeric() }
                    TableColumn(L("Profitto/unità", "Profit/unit")) { a in MoneyText(copper: a.profitUnit, signed: true) }
                    TableColumn(L("Margine", "Margin")) { a in Text(Fmt.ratio(a.margin)).numeric() }.width(70)
                    TableColumn(L("Venduti/g dest.", "Sold/day dest.")) { a in Text(Fmt.number(a.soldPerDayAtDestination)).numeric() }
                }
            } else {
                EmptyState(icon: "arrow.left.arrow.right", title: L("Nessuna differenza utile tra le fazioni", "No useful gap between the factions"),
                           message: L("Servono i prezzi di entrambe le case di fazione: aggiorna Alleanza e Orda.", "Prices of both faction houses are needed: refresh Alliance and Horde."))
            }
        }
        .overlay(alignment: .bottom) {
            Text(L("Il trasferimento passa dalla casa d'aste Blackwater (taglio 15%) tra due tuoi personaggi: rischio che un terzo compri l'oggetto in transito.",
                   "The transfer goes through the Blackwater auction house (15% cut) between two of your characters: a third party may buy the item in transit."))
                .font(.caption2).foregroundStyle(.secondary).padding(8).frame(maxWidth: .infinity).background(.bar)
        }
    }

    private var vendor: some View {
        Group {
            if let rows = data?.vendorFlips, !rows.isEmpty {
                Table(rows) {
                    TableColumn(L("Oggetto", "Item")) { f in Text(f.name).lineLimit(1) }.width(min: 160, ideal: 240)
                    TableColumn(L("Il mercante paga", "Vendor pays")) { f in Text(coins: f.vendorSell).numeric() }
                    TableColumn(L("Compra fino a", "Buy up to")) { f in Text(coins: f.maxUnit).numeric() }
                    TableColumn(L("Quantità", "Qty")) { f in Text("\(f.quantity)").numeric() }.width(70)
                    TableColumn(L("Costo", "Cost")) { f in Text(coins: f.cost).numeric() }
                    TableColumn(L("Profitto", "Profit")) { f in MoneyText(copper: f.profit, signed: true) }
                }
            } else {
                EmptyState(icon: "cart", title: L("Niente sotto il prezzo del mercante", "Nothing below vendor price"),
                           message: L("Qui compaiono gli oggetti all'asta a meno di quanto li paga un mercante: comprali e vendili subito, senza taglio d'asta. I prezzi del mercante arrivano dall'addon (oggetti visti nelle borse) e dall'API Blizzard.",
                                      "Items listed for less than a vendor pays appear here: buy them and sell them straight away, with no auction cut. Vendor prices come from the addon (items seen in your bags) and the Blizzard API."))
            }
        }
        .overlay(alignment: .bottom) {
            Text(L("Sono anche in gioco, con il prezzo massimo già impostato: nella lista Azeroth Capital · Occasioni di Auctionator, o nella scheda Compra del nostro pannello d'asta.",
                   "They are in the game too, with the price ceiling already set: in Auctionator's Azeroth Capital · Bargains list, or in the Buy tab of our auction panel."))
                .font(.caption2).foregroundStyle(.secondary).padding(8).frame(maxWidth: .infinity).background(.bar)
        }
    }

    private var favor: some View {
        Group {
            if let rows = data?.favorValues, !rows.isEmpty {
                Table(rows) {
                    TableColumn(L("Ricompensa", "Reward")) { v in Text(v.stack > 1 ? "\(v.name) ×\(v.stack)" : v.name).lineLimit(1) }.width(min: 160, ideal: 240)
                    TableColumn("Favor") { v in Text("\(v.favor)").numeric() }.width(70)
                    TableColumn(L("Si vende per (netto)", "Sells for (net)")) { v in Text(coins: v.saleValue).numeric() }
                    TableColumn(L("Oro per Favor", "Gold per Favor")) { v in Text(coins: v.goldPerFavor).monospacedDigit().foregroundStyle(Color.gold) }
                    TableColumn(L("Venduti/g", "Sold/day")) { v in Text(Fmt.number(v.soldPerDay)).numeric() }.width(70)
                    TableColumn(L("Da", "From")) { v in Text(v.merchant).foregroundStyle(.secondary).lineLimit(1) }
                }
            } else {
                EmptyState(icon: "seal", title: L("Valore del Favor sconosciuto", "Favor value unknown"),
                           message: L("Apri in gioco il quartiermastro dell'Azeroth Commerce Authority o della Durotar Supply and Logistics con l'addon attivo: l'app legge le ricompense e calcola quanto oro vale ogni punto di Merchant's Favor.",
                                      "Open the Azeroth Commerce Authority or Durotar Supply and Logistics quartermaster in game with the addon enabled: the app reads the rewards and works out how much gold each Merchant's Favor point is worth."))
            }
        }
        .overlay(alignment: .bottom) {
            Text(L("Solo ricompense vendibili all'asta; il valore è al netto del taglio. Le ricompense vincolate (ricette, certificazioni) valgono per il loro uso, non in oro.",
                   "Only rewards that can be sold at auction; values are net of the cut. Bound rewards (recipes, certifications) are worth their use, not gold."))
                .font(.caption2).foregroundStyle(.secondary).padding(8).frame(maxWidth: .infinity).background(.bar)
        }
    }

    private var disclaimer: some View {
        Text(L("In gioco ogni acquisto è un tuo clic, entro il prezzo massimo: le occasioni sono già in Auctionator (lista Azeroth Capital · Occasioni) e nella scheda Compra del pannello d'asta.",
               "In game every purchase is your click, within the price ceiling: bargains are already in Auctionator (Azeroth Capital · Bargains list) and in the Buy tab of the auction panel."))
            .font(.caption2).foregroundStyle(.secondary).padding(8).frame(maxWidth: .infinity).background(.bar)
    }

    private func house(_ h: String) -> String {
        h == "alliance" ? L("Alleanza", "Alliance") : (h == "horde" ? L("Orda", "Horde") : "Blackwater")
    }

    private func load() async {
        let market = model.market
        let budget = self.budget
        data = await model.call { try $0.trading(market: market, budget: budget) }
    }
}
