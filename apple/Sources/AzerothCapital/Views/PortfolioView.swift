import SwiftUI
import CapitalCore

struct PortfolioView: View {
    @EnvironmentObject var model: AppModel
    @State private var portfolio: Portfolio?
    @State private var characters: [CharacterSummary]?
    @State private var auctions: [OwnAuctionInfo]?
    @State private var failed = false
    /// The character whose removal is being confirmed.
    @State private var removing: CharacterSummary?
    /// Column-header sorting of the two tables; empty keeps the engine's order.
    @Kept("portfolio.positions") private var positionOrder: [KeyPathComparator<Position>] = []
    @Kept("portfolio.auctions") private var auctionOrder: [KeyPathComparator<OwnAuctionInfo>] = []

    private var auctionRows: [OwnAuctionInfo] {
        auctionOrder.isEmpty ? auctions ?? [] : (auctions ?? []).sorted(using: auctionOrder)
    }

    /// Before the first character there is nothing owned to show: the card
    /// that connects the game, not tiles of zero.
    var body: some View {
        if model.shownStage == .connect {
            ScrollView { ConnectCard().padding(Theme.page) }
        } else {
            holdings
        }
    }

    /// The characters with a part not read for days, each once (the engine
    /// names every part: `Liraen: bags`).
    private static func staleNames(_ sections: [String]) -> String {
        var names: [String] = []
        for s in sections {
            let name = String(s[..<(s.lastIndex(of: ":") ?? s.endIndex)])
            if !names.contains(name) { names.append(name) }
        }
        return names.joined(separator: ", ")
    }

    private var holdings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let p = portfolio {
                    TileGrid {
                        MetricTile(title: L("Patrimonio", "Net worth"), copper: p.gold + p.goodsMarketValue,
                                   detail: L("oro in tasca ", "gold on hand ") + Fmt.coins(p.gold), tint: .gold, icon: "banknote")
                        MetricTile(title: L("Se vendi tutto in 7 giorni", "If you sell it all in 7 days"), copper: p.gold + p.goodsLiquidationValue,
                                   detail: L("oro in tasca più gli incassi, dopo il taglio, senza far crollare il prezzo", "gold on hand plus the takings, after the cut, without crashing the price"), icon: "drop",
                                   help: L("L'oro in tasca più quanto incassi vendendo tutto in 7 giorni: conta il taglio della casa d'aste e quanto il mercato riesce ad assorbire in una settimana. Oggetti vincolati e varianti senza prezzo non sono conteggiati.",
                                           "Your gold on hand plus what you would take by selling everything in 7 days: it counts the auction house cut and how much the market can absorb in a week. Bound items and unpriced variants are not counted."))
                        MetricTile(title: L("Oro", "Gold"), copper: p.gold, icon: "dollarsign.circle")
                        // Where the goods are, as the tile's detail line.
                        MetricTile(title: L("Merci", "Goods"), copper: p.goodsMarketValue, detail: goodsDetail(p), icon: "shippingbox")
                    }
                    if !p.staleSections.isEmpty {
                        Label(Lf("Dati non recenti di {names}: entra in gioco con il personaggio e scrivi /reload.", "Out-of-date data of {names}: log in with the character and type /reload.", ["names": Self.staleNames(p.staleSections)]),
                              systemImage: "clock.badge.exclamationmark")
                            .font(.acCaption).foregroundStyle(.orange)
                            .help(p.staleSections.joined(separator: "\n"))
                    }
                    Panel(title: L("Posizioni", "Positions")) {
                        let positions = positionOrder.isEmpty ? p.positions : p.positions.sorted(using: positionOrder)
                        Table(positions, sortOrder: $positionOrder) {
                            TableColumn(L("Oggetto", "Item"), value: \.name) { pos in Text(pos.name) }.width(min: 180, ideal: 240)
                            TableColumn(L("Quantità", "Qty"), value: \.quantity) { pos in Text(Fmt.int(pos.quantity)).numeric() }.width(70)
                            TableColumn(L("Dove", "Where"), value: \.positionWhereSortKey) { pos in Text(pos.locations.map(Fmt.location).joined(separator: ", ")).foregroundStyle(Color.muted) }
                            TableColumn(L("Unitario", "Unit"), value: \.unitMarket) { pos in Text(coins: pos.unitMarket).numeric() }
                            TableColumn(L("Valore di mercato", "Market value"), value: \.marketValue) { pos in Text(coins: pos.marketValue).numeric() }
                            TableColumn(L("Se vendi tutto in 7 giorni", "If you sell it all in 7 days"), value: \.liquidationValue) { pos in Text(coins: pos.liquidationValue).numeric() }
                            TableColumn(L("Giorni per vendere", "Days to sell"), value: \.positionDaysSortKey) { pos in Text((pos.daysToLiquidate ?? 1) < 1 ? L("meno di 1", "under 1") : Fmt.number(pos.daysToLiquidate)).numeric() }
                        }
                        .frame(minHeight: 320)
                    }
                }
                Panel(title: L("Le tue aste", "Your auctions"), help: L(
                    "Chi compra prende prima le unità più economiche: \"davanti a te\" sono quelle che venderanno prima della tua. La probabilità di vendita entro la scadenza viene dalle vendite del giorno e dalle ore in cui un'asta così resta la più economica. Le aste si aggiornano quando apri la casa d'aste in gioco.",
                    "Buyers take the cheapest units first: \"ahead of you\" are the units that sell before yours. The chance of selling before expiry comes from the day's sales and the hours such an auction stays the cheapest. Auctions update when you open the auction house in game."
                )) {
                    if auctionRows.isEmpty {
                        ListGap(answered: auctions != nil, failed: failed, needsPrices: false, line: true, retry: { await load() }) {
                            EmptyLine(text: L("Nessuna asta registrata: apri la casa d'aste in gioco con l'addon attivo, poi /reload.", "No auctions recorded: open the auction house in game with the addon enabled, then /reload."),
                                      action: model.gameAction)
                        }
                    } else {
                        // Auctions in a house whose prices are not downloaded:
                        // say which, with the switch.
                        if let other = auctionRows.first(where: { !$0.priced }), let m = MarketId(path: other.market) {
                            HStack {
                                Label(Lf("Alcune aste sono su {market}, di cui l'app non ha i prezzi: stato, coda e prezzo consigliato arrivano quando li scarichi.", "Some auctions are on {market}, whose prices the app does not have: state, queue and suggested price arrive once you download them.", ["market": "\(Fmt.market(m))"]),
                                      systemImage: "info.circle")
                                    .font(.acCallout)
                                Spacer()
                                Button(Lf("Passa a {market}", "Switch to {market}", ["market": "\(Fmt.market(m))"])) { Task { await model.switchMarket(to: m) } }
                            }
                        }
                        Table(auctionRows, sortOrder: $auctionOrder) {
                            TableColumn(L("Oggetto", "Item"), value: \.name) { a in
                                Button { model.openItem(a.itemId, name: a.name) } label: {
                                    HStack(spacing: 6) {
                                        ItemIcon(icon: a.icon, size: 20)
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text(a.name).lineLimit(1)
                                            Text(a.character).font(.acCaption2).foregroundStyle(Color.muted).lineLimit(1)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(a.name + " — " + L("clic per il dettaglio di mercato", "click for the market detail"))
                            }.width(min: 170, ideal: 230)
                            TableColumn(L("Stato", "State"), value: \.auctionStateSortKey) { a in
                                if a.priced {
                                    Chip(text: Fmt.queueState(a.state), color: Color.queue(a.state))
                                        .help(a.state == "tied" ? L("A pari prezzo vende prima l'asta messa per ultima: chi si è aggiunto dopo di te passa davanti.", "At the same price the last auction listed sells first: whoever joined after you goes before you.") : "")
                                } else {
                                    Chip(text: L("senza prezzi", "no prices"), color: .gray)
                                        .help(L("Prezzi di questa casa d'aste non scaricati.", "This auction house's prices are not downloaded."))
                                }
                            }.width(100)
                            TableColumn(L("Prezzo", "Price"), value: \.unitPrice) { a in Text("\(Fmt.int(a.quantity))× \(Fmt.coins(a.unitPrice))").numeric() }
                            TableColumn(L("Minimo mercato", "Market min"), value: \.auctionMinSortKey) { a in Text(coins: a.marketMin).numeric() }
                            TableColumn(L("Davanti a te", "Ahead of you"), value: \.auctionAheadSortKey) { a in
                                Text(a.unitsAhead.map { Fmt.int($0) } ?? "—").numeric()
                                    .help(L("Unità più economiche della tua: chi compra le prende prima.", "Cheaper units than yours: buyers take them first."))
                            }.width(80)
                            TableColumn(L("Arrivo stimato", "Reached in"), value: \.auctionReachSortKey) { a in
                                Text(Fmt.days(a.daysToReach)).numeric()
                                    .help(L("Quando, al ritmo di vendita di oggi, toccherà alla tua asta.", "When, at today's sales pace, your auction's turn comes."))
                            }.width(90)
                            TableColumn(L("Prob. vendita", "Sell chance"), value: \.auctionChanceSortKey) { a in
                                Text(a.sellProbability.map { Fmt.ratio($0) } ?? "—").monospacedDigit()
                                    .foregroundStyle((a.sellProbability ?? 1) < 0.5 ? Color.loss : Color.primary)
                                    .help(L("Probabilità di vendere prima della scadenza (dalle vendite del giorno e dalle ore in cui un'asta così resta la più economica).", "Chance of selling before expiry (from the day's sales and the hours such an auction stays the cheapest)."))
                            }.width(90)
                            TableColumn(L("Ripubblica a", "Repost at"), value: \.auctionRepostSortKey) { a in
                                if let why = a.wait {
                                    Text(L("Aspetta", "Wait")).foregroundStyle(Color.muted).help(why)
                                } else {
                                    Text(coins: a.suggestedPrice).numeric()
                                }
                            }
                            TableColumn(L("Scade", "Expires"), value: \.auctionExpiresSortKey) { a in Text(a.hoursLeft.map { Fmt.number($0, digits: 0) + " h" } ?? "—").foregroundStyle(Color.muted) }.width(60)
                        }
                        .frame(minHeight: 160)
                    }
                }
                Panel(title: L("Personaggi", "Characters")) {
                    ForEach(characters ?? []) { c in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(c.name).font(.acCallout.weight(.medium))
                                    if c.linked { Chip(text: "Battle.net", color: .blue) }
                                    if c.knownRecipes > 0 { Chip(text: Lf("{known_recipes} ricette", "{known_recipes} recipes", ["known_recipes": "\(c.knownRecipes)"]), color: .muted) }
                                }
                                Text(verbatim: "\(L("Livello", "Level")) \(c.level) · \(c.market.flatMap { MarketId(path: $0) }.map { Fmt.market($0) } ?? (c.market ?? "—")) · \(c.professions.joined(separator: ", "))")
                                    .font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                                if c.profileOnly {
                                    Text(L("Solo dal profilo Battle.net: entra in gioco con l'addon per oro, borse e aste.", "From the Battle.net profile only: log in with the addon for gold, bags and auctions."))
                                        .font(.acCaption2).foregroundStyle(.orange)
                                } else {
                                    Text("\(L("aggiornato", "updated")) \(Fmt.age(c.updatedAt))").font(.acCaption2).foregroundStyle(Color.muted)
                                }
                            }
                            Spacer()
                            if !c.profileOnly { Text(coins: c.money).monospacedDigit() }
                            // Removing is in the row's menu and asks first (UX rule R11).
                            Menu {
                                Button(L("Rimuovi dall'app…", "Remove from the app…"), role: .destructive) { removing = c }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .help(L("Altro", "More"))
                        }
                    }
                    if (characters ?? []).isEmpty {
                        ListGap(answered: characters != nil, failed: failed, needsPrices: false, line: true, retry: { await load() }) {
                            EmptyLine(text: L("Collega l'account Battle.net o importa i personaggi da Impostazioni.", "Link your Battle.net account or import characters in Settings."),
                                      action: (title: L("Impostazioni", "Settings"), run: { model.openSettings(SettingsTab.game) }))
                        }
                    }
                }
            }
            .padding(Theme.page)
        }
        .alert(Lf("Rimuovere {name} dall'app?", "Remove {name} from the app?", ["name": removing?.name ?? ""]),
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { c in
            Button(L("Annulla", "Cancel"), role: .cancel) {}
            Button(L("Rimuovi", "Remove"), role: .destructive) { Task { await remove(c) } }
        } message: { _ in
            Text(L("Il personaggio resta nel gioco; i suoi dati tornano al prossimo /reload.", "The character stays in the game; its data comes back at the next /reload."))
        }
        .task(id: model.revision) { await load() }
    }

    private func load() async {
        let worth = await model.call { try $0.portfolio() }
        let people = await model.call { try $0.characters() }
        let posted = await model.call { try $0.ownAuctions() }
        guard !Task.isCancelled else { return }
        failed = worth == nil || people == nil || posted == nil
        // After a failure what the page shows stays.
        portfolio = worth ?? portfolio
        characters = people ?? characters
        auctions = posted ?? auctions
    }

    /// Bank, auctions, bags…: where the goods are, by value.
    private func goodsDetail(_ p: Portfolio) -> String? {
        var parts = p.byLocation.sorted(by: { $0.value > $1.value }).map { "\(Fmt.location($0.key)) \(Fmt.coins($0.value))" }
        if p.unvaluedUnits > 0 {
            let n = ["n": "\(p.unvaluedUnits)"]
            parts.append(Lang.isOne(Int(p.unvaluedUnits)) ? Lf("{n} unità senza prezzo", "{n} unit without a price", n) : Lf("{n} unità senza prezzo", "{n} units without a price", n))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func remove(_ c: CharacterSummary) async {
        let id = c.id
        _ = await model.call { try $0.deleteCharacter(id: id) }
        await model.reload()
    }
}
