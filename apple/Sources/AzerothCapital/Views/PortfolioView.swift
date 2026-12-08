import SwiftUI
import CapitalCore

struct PortfolioView: View {
    @EnvironmentObject var model: AppModel
    @State private var portfolio: Portfolio?
    @State private var characters: [CharacterSummary] = []
    @State private var auctions: [OwnAuctionInfo] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let p = portfolio {
                    TileGrid {
                        MetricTile(title: L("Patrimonio", "Net worth"), value: Fmt.gold(p.gold + p.goodsMarketValue), tint: .gold, icon: "banknote")
                        MetricTile(title: L("Liquidazione", "Liquidation"), value: Fmt.gold(p.gold + p.goodsLiquidationValue),
                                   detail: L("vendendo in 7 giorni senza crollare il prezzo", "selling over 7 days without crashing the price"), icon: "drop")
                        MetricTile(title: L("Oro", "Gold"), value: Fmt.gold(p.gold), icon: "dollarsign.circle")
                        MetricTile(title: L("Merci", "Goods"), value: Fmt.gold(p.goodsMarketValue), detail: L("\(p.unvaluedUnits) unità non valutate", "\(p.unvaluedUnits) units unvalued"), icon: "shippingbox")
                    }
                    if !p.byLocation.isEmpty {
                        Panel(title: L("Per posizione", "By location")) {
                            HStack(spacing: 24) {
                                ForEach(p.byLocation.sorted(by: { $0.value > $1.value }), id: \.key) { entry in
                                    VStack(alignment: .leading) {
                                        Text(Fmt.location(entry.key)).font(.caption).foregroundStyle(.secondary)
                                        Text(Fmt.gold(entry.value)).monospacedDigit()
                                    }
                                }
                            }
                        }
                    }
                    if !p.staleSections.isEmpty {
                        Label(L("Dati non recenti: ", "Out-of-date data: ") + p.staleSections.joined(separator: ", "), systemImage: "clock.badge.exclamationmark")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Panel(title: L("Posizioni", "Positions")) {
                        Table(p.positions) {
                            TableColumn(L("Oggetto", "Item")) { pos in Text(pos.name) }.width(min: 180, ideal: 240)
                            TableColumn(L("Quantità", "Qty")) { pos in Text("\(pos.quantity)").numeric() }.width(70)
                            TableColumn(L("Dove", "Where")) { pos in Text(pos.locations.map(Fmt.location).joined(separator: ", ")).foregroundStyle(.secondary) }
                            TableColumn(L("Unitario", "Unit")) { pos in Text(coins: pos.unitMarket).numeric() }
                            TableColumn(L("Valore", "Value")) { pos in Text(coins: pos.marketValue).numeric() }
                            TableColumn(L("Liquidazione", "Liquidation")) { pos in Text(coins: pos.liquidationValue).numeric() }
                            TableColumn(L("Giorni per vendere", "Days to sell")) { pos in Text(Fmt.number(pos.daysToLiquidate)).numeric() }
                        }
                        .frame(minHeight: 320)
                    }
                }
                Panel(title: L("Le tue aste", "Your auctions")) {
                    if auctions.isEmpty {
                        Text(L("Nessuna asta registrata: apri la casa d'aste in gioco con l'addon attivo, poi /reload e importa.", "No auctions recorded: open the auction house in game with the addon enabled, then /reload and import."))
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        // Auctions in a house whose prices are not downloaded:
                        // say which, with the switch.
                        if let other = auctions.first(where: { !$0.priced }), let m = MarketId(path: other.market) {
                            HStack {
                                Label(L("Alcune aste sono su \(Fmt.market(m)), di cui l'app non ha i prezzi: stato, coda e prezzo consigliato arrivano quando li scarichi.",
                                        "Some auctions are on \(Fmt.market(m)), whose prices the app does not have: state, queue and suggested price arrive once you download them."),
                                      systemImage: "info.circle")
                                    .font(.callout)
                                Spacer()
                                Button(L("Passa a \(Fmt.market(m))", "Switch to \(Fmt.market(m))")) { Task { await model.switchMarket(to: m) } }
                            }
                        }
                        Table(auctions) {
                            TableColumn(L("Oggetto", "Item")) { a in
                                Button { model.openItem(a.itemId) } label: {
                                    HStack(spacing: 6) {
                                        ItemIcon(icon: a.icon, size: 20)
                                        VStack(alignment: .leading, spacing: 0) {
                                            Text(a.name).lineLimit(1)
                                            Text(a.character).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(a.name + " — " + L("clic per il dettaglio di mercato", "click for the market detail"))
                            }.width(min: 170, ideal: 230)
                            TableColumn(L("Stato", "State")) { a in
                                if a.priced {
                                    Chip(text: Fmt.queueState(a.state), color: Color.queue(a.state))
                                } else {
                                    Chip(text: L("senza prezzi", "no prices"), color: .gray)
                                        .help(L("Prezzi di questa casa d'aste non scaricati.", "This auction house's prices are not downloaded."))
                                }
                            }.width(100)
                            TableColumn(L("Prezzo", "Price")) { a in Text("\(a.quantity)× \(Fmt.money(a.unitPrice))").numeric() }
                            TableColumn(L("Minimo mercato", "Market min")) { a in Text(coins: a.marketMin).numeric() }
                            TableColumn(L("Davanti a te", "Ahead of you")) { a in Text(a.unitsAhead.map { "\($0)" } ?? "—").numeric() }.width(80)
                            TableColumn(L("Arrivo stimato", "Reached in")) { a in Text(Fmt.days(a.daysToReach)).numeric() }.width(90)
                            TableColumn(L("Prob. vendita", "Sell chance")) { a in
                                Text(a.sellProbability.map { Fmt.ratio($0) } ?? "—").monospacedDigit()
                                    .foregroundStyle((a.sellProbability ?? 1) < 0.5 ? Color.loss : Color.primary)
                            }.width(90)
                            TableColumn(L("Ripubblica a", "Repost at")) { a in Text(coins: a.suggestedPrice).numeric() }
                            TableColumn(L("Scade", "Expires")) { a in Text(a.hoursLeft.map { String(format: "%.0f h", $0) } ?? "—").foregroundStyle(.secondary) }.width(60)
                        }
                        .frame(minHeight: 160)
                        Text(L(
                            "Chi compra prende prima le unità più economiche: \"davanti a te\" sono quelle che venderanno prima della tua. La probabilità di vendita entro la scadenza usa il ritmo di vendita giornaliero (modello di Poisson). Le aste si aggiornano quando apri la casa d'aste in gioco.",
                            "Buyers take the cheapest units first: \"ahead of you\" are the units that sell before yours. The chance of selling before expiry uses the daily sales pace (Poisson model). Auctions update when you open the auction house in game."
                        ))
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Panel(title: L("Personaggi", "Characters")) {
                    ForEach(characters) { c in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(c.name).font(.callout.weight(.medium))
                                    if c.linked { Chip(text: "Battle.net", color: .blue) }
                                    if c.knownRecipes > 0 { Chip(text: L("\(c.knownRecipes) ricette", "\(c.knownRecipes) recipes"), color: .secondary) }
                                }
                                Text(verbatim: "\(L("Livello", "Level")) \(c.level) · \(c.market ?? "—") · \(c.professions.joined(separator: ", "))")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                if c.profileOnly {
                                    Text(L("Solo dal profilo Battle.net: entra in gioco con l'addon per oro, borse e aste.", "From the Battle.net profile only: log in with the addon for gold, bags and auctions."))
                                        .font(.caption2).foregroundStyle(.orange)
                                } else {
                                    Text("\(L("aggiornato", "updated")) \(Fmt.age(c.updatedAt))").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if !c.profileOnly { Text(Fmt.gold(c.money)).monospacedDigit() }
                            Button(role: .destructive) {
                                Task {
                                    _ = await model.call { try $0.deleteCharacter(id: c.id) }
                                    await model.reload()
                                }
                            } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                            .help(L("Rimuovi dall'app (non dal gioco)", "Remove from the app (not from the game)"))
                        }
                    }
                    if characters.isEmpty {
                        Text(L("Collega l'account Battle.net o importa i personaggi da Impostazioni.", "Link your Battle.net account or import characters in Settings.")).foregroundStyle(.secondary)
                    }
                }
                Text(L("Il valore di liquidazione considera il taglio d'asta e quanto il mercato riesce ad assorbire in una settimana. Oggetti vincolati e varianti senza prezzo non sono conteggiati.",
                       "Liquidation value accounts for the auction cut and how much the market can absorb in a week. Bound items and unpriced variants are not counted."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(Theme.page)
        }
        .task(id: model.revision) {
            portfolio = await model.call { try $0.portfolio() }
            characters = await model.call { try $0.characters() } ?? []
            auctions = await model.call { try $0.ownAuctions() } ?? []
        }
    }
}
