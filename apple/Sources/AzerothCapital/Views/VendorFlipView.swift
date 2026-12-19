import SwiftUI
import CapitalCore

/// Vendor flipping: auction listings that cost less than what a merchant
/// pays for the same units. The addon finds them during its full scan of
/// the auction house; the engine works them out again from its save and
/// keeps the record (found, taken off the list, bought, sold to a
/// merchant). Read only: every purchase and every sale is the player's
/// click in game.
struct VendorFlipView: View {
    @EnvironmentObject var model: AppModel
    @State private var data: VendorFlipDto?
    /// Column-header sorting of the three tables; empty keeps the engine's
    /// order (the most profitable first, the record newest first).
    @State private var lineOrder: [KeyPathComparator<FlipLineDto>] = []
    @State private var heldOrder: [KeyPathComparator<FlipHeldDto>] = []
    @State private var historyOrder: [KeyPathComparator<FlipHistoryDto>] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let v = data {
                    if !v.hasData {
                        EmptyState(
                            icon: "arrow.left.arrow.right.circle",
                            title: L("Ancora nessuna scansione", "No scan yet"),
                            message: L(
                                "L'addon trova queste occasioni alla casa d'aste, durante la sua scansione completa. Apri la casa d'aste in gioco, poi sincronizza.",
                                "The addon finds these at the auction house, during its full scan. Open the auction house in game, then sync."
                            ),
                            action: (title: L("Importa dal gioco", "Import from the game"), run: { Task { await model.importFromGame() } }),
                            help: L(
                                "Qui compaiono le inserzioni che costano meno di quanto paga un mercante per le stesse unità: le compri all'asta e le vendi a un mercante qualsiasi, senza il taglio della casa d'aste. I prezzi dei mercanti sono quelli del client di gioco, letti dall'addon. La pagina è solo da consultare: ogni acquisto e ogni vendita sono un tuo clic in gioco.",
                                "Listings that cost less than what a merchant pays for the same units show here: you buy them at auction and sell them to any merchant, with no auction cut. Merchant prices are the game client's, read by the addon. The page is for reading only: every purchase and every sale is your click in game."
                            )
                        )
                    } else {
                        notice(v)
                        tiles(v)
                        opportunities(v)
                        if !v.held.isEmpty { held(v) }
                        history(v)
                        if v.scannedAt != nil { diagnostics(v) }
                    }
                } else {
                    ProgressView().padding(40)
                }
            }
            .padding(Theme.page)
        }
        .task(id: model.revision) { await load() }
    }

    // MARK: - Notes on the scan

    /// The house the last scan was made in (`eu/normal/horde`).
    private func scanMarket(_ v: VendorFlipDto) -> MarketId? {
        guard let key = v.market else { return nil }
        return MarketId(path: key)
    }

    /// The scan comes from another market than the one on screen.
    private func elsewhere(_ m: MarketId) -> Bool {
        m.region != model.market.region || m.ruleset != model.market.ruleset || m.house != model.market.house
    }

    /// A scan of another house, or one too old to count on: one line each.
    @ViewBuilder
    private func notice(_ v: VendorFlipDto) -> some View {
        if let m = scanMarket(v), elsewhere(m) {
            Label(L("Scansione fatta su \(Fmt.market(m)), non sul mercato che stai guardando: queste aste si comprano solo lì.",
                    "Scanned on \(Fmt.market(m)), not the market you are viewing: these auctions can only be bought there."),
                  systemImage: "info.circle")
                .font(.acCallout)
        }
        if v.stale, let at = v.scannedAt {
            Label(L("Scansione di \(Fmt.age(at)): nel frattempo le inserzioni possono essere state vendute. Scansiona di nuovo in gioco prima di contarci.",
                    "Scanned \(Fmt.age(at)): the listings may have sold since. Scan again in game before counting on them."),
                  systemImage: "clock.badge.exclamationmark")
                .font(.acCallout).foregroundStyle(Color.caution)
                .help(Fmt.date(at))
        }
    }

    // MARK: - Tiles

    private func tiles(_ v: VendorFlipDto) -> some View {
        let s = v.stats
        let c = v.coverage
        return TileGrid {
            if v.scannedAt != nil {
                MetricTile(
                    title: L("Opportunità", "Opportunities"),
                    value: Fmt.int(v.opportunities.count),
                    detail: capitalDetail(v),
                    icon: "arrow.left.arrow.right.circle",
                    help: L(
                        "Le inserzioni dell'ultima scansione che costano meno di quanto paga un mercante, riunite per oggetto. Per comprarle tutte serve il capitale indicato.",
                        "The listings of the last scan that cost less than what a merchant pays, grouped by item. Buying them all takes the capital shown."
                    )
                )
                MetricTile(
                    title: L("Profitto potenziale", "Potential profit"),
                    copper: v.potentialProfit,
                    signed: true,
                    detail: bestDetail(v),
                    tint: Color.signed(v.potentialProfit),
                    icon: "sparkles",
                    help: L(
                        "Quanto rendono le opportunità se le compri tutte e le vendi a un mercante. Teorico finché un mercante non paga.",
                        "What the opportunities earn if you buy them all and sell them to a merchant. Theoretical until a merchant pays."
                    )
                )
                MetricTile(
                    title: L("Col tuo oro", "With your gold"),
                    copper: v.planProfit,
                    signed: true,
                    detail: planDetail(v),
                    tint: Color.signed(v.planProfit),
                    icon: "banknote",
                    help: planHelp(v)
                )
            }
            MetricTile(
                title: L("Realizzato", "Realised"),
                copper: s.realisedProfit,
                signed: true,
                detail: realisedDetail(s),
                tint: Color.signed(s.realisedProfit),
                icon: "checkmark.seal",
                help: L(
                    "Solo quanto hanno pagato davvero i mercanti, meno quanto ti erano costate all'asta le unità vendute; il ROI è su quel costo. Ogni vendita è anche in Contabilità, come «Vendita mercante». Ultimi 400 giorni.",
                    "Only what merchants actually paid, less what the units sold cost you at auction; the ROI is on that cost. Each sale is also in Accounting, as \"Vendor sale\". Last 400 days."
                )
            )
            MetricTile(
                title: L("Non sfruttato", "Not exploited"),
                copper: s.missedProfit,
                detail: withdrawnDetail(s),
                icon: "hourglass",
                help: L(
                    "Quanto avrebbero reso, in teoria, le opportunità tolte dalla lista: vendute ad altri o scadute, non più sotto il prezzo del mercante, o che nessun mercante compra. Ultimi 400 giorni.",
                    "What the opportunities taken off the list would have earned, in theory: sold to others or expired, no longer under the merchant's price, or bought by no merchant. Last 400 days."
                )
            )
            MetricTile(
                title: L("Tempo per comprare", "Time to buy"),
                value: Self.wait(s.medianSecsToBuy),
                detail: waitDetail(s),
                icon: "stopwatch",
                help: L(
                    "Quanto passa dalla scansione che trova un'opportunità al tuo acquisto: la mediana, sugli acquisti di cui si sa quando era stata trovata. Più è breve, meno occasioni vanno ad altri.",
                    "How long from the scan that finds an opportunity to your purchase: the median, over the purchases whose finding time is known. The shorter it is, the fewer go to others."
                )
            )
            if v.scannedAt != nil {
                MetricTile(
                    title: L("Copertura", "Coverage"),
                    value: Self.percent(c.coverageBps, digits: 1),
                    detail: coverageDetail(c),
                    tint: c.coverageBps < 9_500 ? Color.caution : Color.primary,
                    icon: "scope",
                    help: L(
                        "Gli oggetti dell'ultima scansione di cui l'addon sa quanto li paga un mercante, o che nessun mercante li compra. Un oggetto senza prezzo non può diventare un'opportunità: la copertura cresce a ogni scansione, man mano che il client risponde.",
                        "The items of the last scan whose merchant price the addon knows, or that it knows no merchant buys. An item without a price cannot become an opportunity: coverage grows with every scan, as the client answers."
                    )
                )
            }
        }
    }

    private func capitalDetail(_ v: VendorFlipDto) -> String {
        if v.opportunities.isEmpty { return L("nessuna nell'ultima scansione", "none in the last scan") }
        return L("investi \(Fmt.coins(v.capital)) per tutte", "invest \(Fmt.coins(v.capital)) for all of them")
    }

    private func bestDetail(_ v: VendorFlipDto) -> String {
        guard let name = v.bestName, v.bestProfit > 0 else { return L("teorico", "theoretical") }
        return L("la migliore: \(name) \(Fmt.signedCoins(v.bestProfit))", "the best: \(name) \(Fmt.signedCoins(v.bestProfit))")
    }

    /// What the plan spends and how sure it is the most, with the reserve.
    private func planDetail(_ v: VendorFlipDto) -> String {
        var text: String
        if v.opportunities.isEmpty {
            text = L("niente da comprare", "nothing to buy")
        } else if v.planUnits == 0 {
            text = v.budget > 0 ? L("nessuna entro il tuo oro", "none within your gold") : L("niente oro da spendere", "no gold to spend")
        } else if v.planAll {
            text = L("su \(Fmt.coins(v.planCost)): il tuo oro le paga tutte", "on \(Fmt.coins(v.planCost)): your gold pays for all of them")
        } else if v.planOptimal {
            text = L("su \(Fmt.coins(v.planCost)), il massimo", "on \(Fmt.coins(v.planCost)), the most")
        } else {
            text = L("su \(Fmt.coins(v.planCost)), il migliore trovato", "on \(Fmt.coins(v.planCost)), the best found")
        }
        if v.reservePct > 0 {
            let pct = Fmt.percent(Double(v.reservePct), signed: false, digits: 0)
            text += L(" · riserva \(pct)", " · reserve \(pct)")
        }
        return text
    }

    private func planHelp(_ v: VendorFlipDto) -> String {
        L(
            "Quanto guadagna il piano dell'addon con l'oro del personaggio alla scansione (\(Fmt.coins(v.gold))), tolta la riserva (\(Fmt.coins(v.reserve))): \(Fmt.coins(v.budget)) da spendere. «Il massimo»: nessun'altra scelta delle stesse aste guadagna di più; «il migliore trovato»: la ricerca si è fermata prima di provarle tutte. Teorico finché non vendi a un mercante.",
            "What the addon's plan earns with the character's gold at the scan (\(Fmt.coins(v.gold))), less the reserve (\(Fmt.coins(v.reserve))): \(Fmt.coins(v.budget)) to spend. \"The most\": no other choice of the same auctions earns more; \"the best found\": the search stopped before trying them all. Theoretical until you sell to a merchant."
        )
    }

    private func realisedDetail(_ s: FlipStatsDto) -> String {
        guard s.unitsSold > 0 else { return L("nessuna vendita a un mercante ancora", "no sale to a merchant yet") }
        let roi = Self.percent(s.realisedRoiBps)
        return L("da \(Fmt.coins(s.revenue)) pagati dai mercanti · ROI \(roi)", "from \(Fmt.coins(s.revenue)) paid by merchants · ROI \(roi)")
    }

    private func withdrawnDetail(_ s: FlipStatsDto) -> String {
        if s.withdrawn == 0 { return L("nessuna tolta dalla lista", "none taken off the list") }
        if s.withdrawn == 1 { return L("1 tolta dalla lista", "1 taken off the list") }
        return L("\(Fmt.int(s.withdrawn)) tolte dalla lista", "\(Fmt.int(s.withdrawn)) taken off the list")
    }

    private func waitDetail(_ s: FlipStatsDto) -> String {
        s.medianSecsToBuy == nil ? L("dopo il primo acquisto", "after the first purchase") : L("mediana, dalla scansione all'acquisto", "median, from scan to purchase")
    }

    private func coverageDetail(_ c: FlipCoverageDto) -> String {
        if c.missing > 0 {
            return L("\(Fmt.int(c.missing)) oggetti senza il prezzo del mercante", "\(Fmt.int(c.missing)) items without the merchant's price")
        }
        return L("ogni prezzo del mercante noto", "every merchant price known")
    }

    // MARK: - Opportunities

    private func opportunities(_ v: VendorFlipDto) -> some View {
        let rows = lineOrder.isEmpty ? v.opportunities : v.opportunities.sorted(using: lineOrder)
        return Panel(
            title: L("Opportunità", "Opportunities"),
            help: L(
                "Le inserzioni dell'ultima scansione completa che costano meno di quanto paga un mercante, le più redditizie prima. Una commodity si compra a unità, dalla più economica; un oggetto, un'asta intera. «Piano»: le unità che compra il piano col tuo oro, tolta la riserva. «Prezzo del mercante»: verificato (letto dal client in questa sessione), in memoria (letto con questa versione del gioco: si ricontrolla prima di comprare), controllato ora (cercato di nuovo alla casa d'aste). In gioco sono nella scheda Arbitraggio del terminale (/ac vendor): alla casa d'aste un clic su una riga la ricontrolla, poi Compra.",
                "The listings of the last full scan that cost less than what a merchant pays, the most profitable first. A commodity is bought by the unit, the cheapest first; an item, one whole auction at a time. \"Plan\": the units the plan with your gold buys, less the reserve. \"Merchant price\": verified (read from the client this session), remembered (read under this game version: checked again before buying), checked now (searched again at the auction house). In game they are in the terminal's Vendor flip tab (/ac vendor): at the auction house a click on a row checks it, then Buy."
            ),
            trailing: v.scannedAt.map { AnyView(scanStamp($0, v)) }
        ) {
            Text(L(
                "Il profitto è teorico finché non vendi a un mercante. Ogni acquisto è un tuo clic in gioco, ricontrollato dal vivo alla casa d'aste prima di comprare.",
                "Profit is theoretical until you sell to a merchant. Every purchase is your click in game, checked again live at the auction house before buying."
            ))
            .font(.acCaption).foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true)
            if v.opportunities.isEmpty {
                EmptyLine(text: v.scannedAt == nil
                          ? L("Nessuna scansione salvata: apri la casa d'aste in gioco, poi sincronizza.", "No scan saved: open the auction house in game, then sync.")
                          : L("Nessuna inserzione sotto il prezzo del mercante nell'ultima scansione.", "No listing under the merchant's price in the last scan."))
            } else {
                Table(rows, sortOrder: $lineOrder) {
                    TableColumn(L("Oggetto", "Item"), value: \.name) { f in itemLink(f.itemId, f.name) }
                        .width(min: 160, ideal: 230)
                    TableColumn(L("Compri a (l'uno)", "Buy at (each)"), value: \.buyUnit) { f in
                        Text(coins: f.buyUnit).numeric()
                            .help(L("Il prezzo più basso di un'unità in vendita sotto quello del mercante.", "The cheapest unit price on sale under the merchant's."))
                    }
                    TableColumn(L("Il mercante paga (l'uno)", "Merchant pays (each)"), value: \.vendorUnit) { f in Text(coins: f.vendorUnit).numeric() }
                    TableColumn(L("Quantità", "Qty"), value: \.units) { f in
                        Text(Fmt.int(f.units)).numeric().help(Self.levelsText(f))
                    }
                    .width(70)
                    TableColumn(L("Investi", "Invest"), value: \.cost) { f in Text(coins: f.cost).numeric() }
                    TableColumn(L("Profitto", "Profit"), value: \.profit) { f in MoneyText(copper: f.profit, signed: true).numeric() }
                    TableColumn(L("ROI", "ROI"), value: \.roiBps) { f in Text(Self.percent(f.roiBps)).numeric() }
                        .width(60)
                    TableColumn(L("Piano", "Plan"), value: \.plannedUnits) { f in planCell(f) }
                        .width(70)
                    TableColumn(L("Prezzo del mercante", "Merchant price"), value: \.flipStateSortKey) { f in
                        Chip(text: Self.stateLabel(f.priceState), color: Self.stateColor(f.priceState))
                            .help(Self.stateHelp(f.priceState))
                    }
                    .width(min: 100, ideal: 130)
                }
                .frame(minHeight: CGFloat(min(v.opportunities.count, 10)) * 26 + 34)
            }
        }
    }

    /// «Scansione di 5 min fa · Orda»: when and where the scan was made.
    private func scanStamp(_ at: Int64, _ v: VendorFlipDto) -> some View {
        let house = scanMarket(v).map { " · " + Fmt.house($0.house) } ?? ""
        return Text(L("Scansione di \(Fmt.age(at))", "Scanned \(Fmt.age(at))") + house)
            .font(.acCaption).foregroundStyle(Color.muted)
            .help(Fmt.date(at))
    }

    /// An item's name that opens its page.
    private func itemLink(_ id: UInt32, _ name: String) -> some View {
        Button { model.openItem(id, name: name) } label: {
            Text(name).lineLimit(1).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name + " — " + L("clic per il dettaglio di mercato", "click for the market detail"))
    }

    /// The units the plan buys, with what it spends and earns on hover.
    @ViewBuilder
    private func planCell(_ f: FlipLineDto) -> some View {
        if f.plannedUnits > 0 {
            Text(Fmt.int(f.plannedUnits)).numeric()
                .help(L("Il piano col tuo oro ne compra \(Fmt.int(f.plannedUnits)): investi \(Fmt.coins(f.plannedCost)), guadagni \(Fmt.signedCoins(f.plannedProfit)).",
                        "The plan with your gold buys \(Fmt.int(f.plannedUnits)): invest \(Fmt.coins(f.plannedCost)), earn \(Fmt.signedCoins(f.plannedProfit))."))
        } else {
            Text("—").foregroundStyle(Color.muted).numeric()
                .help(L("Il piano col tuo oro non la compra.", "The plan with your gold does not buy it."))
        }
    }

    /// How it is bought, and its price levels (a commodity) or auctions (an
    /// item): `12 a 3s 40c l'uno`, the first 8.
    private static func levelsText(_ f: FlipLineDto) -> String {
        let head = f.kind == "commodity"
            ? L("Si compra a unità, dalla più economica.", "Bought by the unit, the cheapest first.")
            : L("Ogni asta si compra intera.", "Each auction is bought whole.")
        let lines: [String] = f.levels.prefix(8).map { l in
            L("\(Fmt.int(l.units)) a \(Fmt.coins(l.unit)) l'uno", "\(Fmt.int(l.units)) at \(Fmt.coins(l.unit)) each")
        }
        let more: [String] = f.levels.count > 8 ? [L("…e altri \(f.levels.count - 8)", "…and \(f.levels.count - 8) more")] : []
        return ([head] + lines + more).joined(separator: "\n")
    }

    /// How the merchant's price was read: from the client this session,
    /// from it before under this game version, or searched again just now.
    static func stateLabel(_ state: String) -> String {
        switch state {
        case "live": return L("verificato", "verified")
        case "checked": return L("controllato ora", "checked now")
        default: return L("in memoria", "remembered")
        }
    }

    static func stateColor(_ state: String) -> Color {
        switch state {
        case "checked": return .profit
        case "live": return .gold
        default: return .muted
        }
    }

    static func stateHelp(_ state: String) -> String {
        switch state {
        case "checked": return L("Controllato ora alla casa d'aste.", "Checked just now at the auction house.")
        case "live": return L("Prezzo del mercante letto dal client in questa sessione.", "Merchant price read from the client this session.")
        default: return L("Prezzo del mercante letto dal client con questa versione del gioco: si ricontrolla prima di comprare.", "Merchant price read from the client under this game version: checked again before buying.")
        }
    }

    // MARK: - Held

    private func held(_ v: VendorFlipDto) -> some View {
        let rows = heldOrder.isEmpty ? v.held : v.held.sorted(using: heldOrder)
        return Panel(
            title: L("Da vendere al mercante", "To sell to a merchant"),
            help: L(
                "Unità comprate per rivenderle a un mercante e non ancora vendute, con quanto ti sono costate all'asta. Vendile a un mercante qualsiasi: il profitto diventa realizzato.",
                "Units bought to sell to a merchant and not sold yet, with what they cost you at auction. Sell them to any merchant: the profit becomes realised."
            )
        ) {
            Table(rows, sortOrder: $heldOrder) {
                TableColumn(L("Oggetto", "Item"), value: \.name) { h in itemLink(h.itemId, h.name) }
                    .width(min: 160, ideal: 260)
                TableColumn(L("Quantità", "Qty"), value: \.units) { h in Text(Fmt.int(h.units)).numeric() }
                    .width(80)
                TableColumn(L("Costo", "Cost"), value: \.cost) { h in Text(coins: h.cost).numeric() }
                    .width(min: 90, ideal: 120)
            }
            .frame(minHeight: CGFloat(min(v.held.count, 6)) * 26 + 34)
        }
    }

    // MARK: - Record

    private func history(_ v: VendorFlipDto) -> some View {
        let rows = historyOrder.isEmpty ? v.history : v.history.sorted(using: historyOrder)
        return Panel(
            title: L("Registro", "Record"),
            help: L(
                "Le ultime 200 righe del registro, le più recenti prima: opportunità trovate, tolte dalla lista, comprate e vendute a un mercante. Il profitto è teorico finché un mercante non paga; quello di una vendita è realizzato. Il riepilogo copre gli ultimi 400 giorni.",
                "The last 200 lines of the record, newest first: opportunities found, taken off the list, bought and sold to a merchant. Profit is theoretical until a merchant pays; a sale's is realised. The summary covers the last 400 days."
            )
        ) {
            if v.stats.found > 0 || v.stats.bought > 0 || v.stats.unitsSold > 0 {
                Text(summary(v.stats)).font(.acCaption).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if v.history.isEmpty {
                EmptyLine(text: L("Nessuna riga ancora: il registro si riempie a ogni scansione e a ogni acquisto in gioco.", "No line yet: the record fills with every scan and every purchase in game."))
            } else {
                Table(rows, sortOrder: $historyOrder) {
                    TableColumn(L("Quando", "When"), value: \.at) { h in Text(Fmt.date(h.at)) }
                        .width(150)
                    TableColumn(L("Evento", "Event"), value: \.flipEventSortKey) { h in
                        Chip(text: Self.eventLabel(h.kind), color: Self.eventColor(h.kind))
                    }
                    .width(min: 100, ideal: 140)
                    TableColumn(L("Oggetto", "Item"), value: \.name) { h in itemLink(h.itemId, h.name) }
                        .width(min: 140, ideal: 210)
                    TableColumn(L("Quantità", "Qty"), value: \.units) { h in Text(Fmt.int(h.units)).numeric() }
                        .width(70)
                    TableColumn(L("Costo", "Cost"), value: \.cost) { h in Text(coins: h.cost).numeric() }
                    TableColumn(L("Profitto", "Profit"), value: \.profit) { h in profitCell(h) }
                        .width(min: 120, ideal: 170)
                    TableColumn(L("Perché", "Why"), value: \.flipWhySortKey) { h in
                        Text(Self.whyLabel(h.why)).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1).help(Self.whyLabel(h.why))
                    }
                    .width(min: 90, ideal: 180)
                    TableColumn(L("Tempo per comprare", "Time to buy"), value: \.flipWaitSortKey) { h in
                        Text(Self.wait(h.secsToBuy)).numeric()
                    }
                    .width(90)
                }
                .frame(minHeight: CGFloat(min(v.history.count, 12)) * 26 + 34)
            }
        }
    }

    /// The profit of a line, and whether it is theoretical or realised.
    private func profitCell(_ h: FlipHistoryDto) -> some View {
        HStack(spacing: 4) {
            MoneyText(copper: h.profit, signed: true)
            Text(h.kind == "sold" ? L("realizzato", "realised") : L("teorico", "theoretical"))
                .font(.acCaption).foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .help(profitTip(h))
    }

    private func profitTip(_ h: FlipHistoryDto) -> String {
        switch h.kind {
        case "sold":
            if let revenue = h.revenue {
                return L("Il mercante ha pagato \(Fmt.coins(revenue)); all'asta erano costate \(Fmt.coins(h.cost)).",
                         "The merchant paid \(Fmt.coins(revenue)); at auction they cost \(Fmt.coins(h.cost)).")
            }
            return L("Quanto ha pagato il mercante, meno il costo all'asta.", "What the merchant paid, less the cost at auction.")
        case "withdrawn":
            return L("Quanto avrebbe reso se venduta a un mercante: non sfruttato.", "What it would have earned sold to a merchant: not exploited.")
        default:
            return L("Teorico: quanto rendono le unità se le vendi a un mercante.", "Theoretical: what the units earn if you sell them to a merchant.")
        }
    }

    /// Found and taken off the list; bought, with the theoretical profit;
    /// sold, with the realised one; still to sell.
    private func summary(_ s: FlipStatsDto) -> String {
        var parts = [L("Trovate \(Fmt.int(s.found)), tolte dalla lista \(Fmt.int(s.withdrawn))",
                       "Found \(Fmt.int(s.found)), taken off the list \(Fmt.int(s.withdrawn))")]
        if s.bought > 0 {
            parts.append(L("comprate \(Fmt.int(s.bought)) volte, \(Fmt.int(s.unitsBought)) unità per \(Fmt.coins(s.invested)), profitto teorico \(Fmt.signedCoins(s.expectedProfit))",
                           "bought \(Fmt.int(s.bought)) times, \(Fmt.int(s.unitsBought)) units for \(Fmt.coins(s.invested)), theoretical profit \(Fmt.signedCoins(s.expectedProfit))"))
        }
        if s.unitsSold > 0 {
            parts.append(L("vendute a un mercante \(Fmt.int(s.unitsSold)) unità per \(Fmt.coins(s.revenue)), realizzato \(Fmt.signedCoins(s.realisedProfit))",
                           "sold to a merchant \(Fmt.int(s.unitsSold)) units for \(Fmt.coins(s.revenue)), realised \(Fmt.signedCoins(s.realisedProfit))"))
        }
        if s.unitsHeld > 0 {
            parts.append(L("ancora da vendere \(Fmt.int(s.unitsHeld)) unità", "still to sell \(Fmt.int(s.unitsHeld)) units"))
        }
        return parts.joined(separator: " · ")
    }

    static func eventLabel(_ kind: String) -> String {
        switch kind {
        case "found": return L("Trovata", "Found")
        case "withdrawn": return L("Tolta dalla lista", "Taken off the list")
        case "bought": return L("Comprata", "Bought")
        case "sold": return L("Venduta al mercante", "Sold to a merchant")
        default: return "—"
        }
    }

    /// Why a line was taken off the list: its listings are no longer on
    /// sale, no longer under the merchant's price, or no merchant buys it.
    static func whyLabel(_ why: String?) -> String {
        switch why {
        case "gone": return L("non più in vendita", "no longer on sale")
        case "changed": return L("non più sotto il prezzo del mercante", "no longer under the merchant's price")
        case "none": return L("nessun mercante lo compra", "no merchant buys it")
        default: return "—"
        }
    }

    static func eventColor(_ kind: String) -> Color {
        switch kind {
        case "found": return .gold
        case "bought": return .purposeDeal
        case "sold": return .profit
        default: return .muted
        }
    }

    // MARK: - Diagnostics

    /// The last scan in numbers, one small line: what was read, how much of
    /// it has a merchant's price, and what got in the way.
    private func diagnostics(_ v: VendorFlipDto) -> some View {
        let c = v.coverage
        var parts: [String] = [
            L("\(Fmt.int(c.listings)) inserzioni lette", "\(Fmt.int(c.listings)) listings read"),
            L("\(Fmt.int(c.items)) oggetti", "\(Fmt.int(c.items)) items"),
            L("\(Fmt.int(c.priced)) col prezzo del mercante", "\(Fmt.int(c.priced)) with the merchant's price"),
            L("\(Fmt.int(c.unsellable)) che nessun mercante compra", "\(Fmt.int(c.unsellable)) bought by no merchant"),
            L("\(Fmt.int(c.missing)) senza prezzo", "\(Fmt.int(c.missing)) without a price"),
            L("\(Fmt.int(c.pending)) richieste in sospeso", "\(Fmt.int(c.pending)) requests pending"),
            L("\(Fmt.int(c.errors)) errori", "\(Fmt.int(c.errors)) errors"),
            L("\(Fmt.int(c.changed)) prezzi cambiati da Blizzard", "\(Fmt.int(c.changed)) prices changed by Blizzard"),
            L("trovate \(Fmt.int(c.found)), tolte \(Fmt.int(c.withdrawn))", "found \(Fmt.int(c.found)), withdrawn \(Fmt.int(c.withdrawn))"),
            L("durata \(Self.duration(c.seconds))", "took \(Self.duration(c.seconds))"),
        ]
        if let build = v.build { parts.append(L("versione del gioco \(build)", "game build \(build)")) }
        return Text(L("Ultima scansione: ", "Last scan: ") + parts.joined(separator: " · "))
            .font(.acCaption).foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true)
            .help(L(
                "«Senza prezzo»: oggetti di cui il client non ha ancora dato quanto paga un mercante; «richieste in sospeso»: quelle ancora senza risposta a fine scansione. «Prezzi cambiati da Blizzard»: prezzi dei mercanti diversi da quelli letti prima con la stessa versione del gioco.",
                "\"Without a price\": items whose merchant price the client has not given yet; \"requests pending\": those still unanswered at the end of the scan. \"Prices changed by Blizzard\": merchant prices different from those read before under the same game version."
            ))
    }

    // MARK: - Formats

    /// Basis points as a percentage: 2 500 → `25 %`.
    private static func percent(_ bps: Int64, digits: Int = 0) -> String {
        Fmt.percent(Double(bps) / 100, signed: false, digits: digits)
    }

    /// Seconds as a short duration: `40 s`, `12 min`, `5 h`, `2,2 gg`.
    static func duration(_ secs: Int64) -> String {
        if secs < 60 { return "\(max(0, secs)) s" }
        if secs < 3_600 { return "\(secs / 60) min" }
        return Fmt.days(Double(secs) / 86_400)
    }

    /// A wait from finding to buying; none (not a purchase, or not known): `—`.
    static func wait(_ secs: Int64?) -> String {
        guard let secs else { return "—" }
        return duration(secs)
    }

    private func load() async {
        data = await model.call { try $0.vendorFlipView() }
    }
}

extension FlipLineDto: Identifiable { public var id: String { "\(itemId)|\(variant)" } }
extension FlipHeldDto: Identifiable { public var id: UInt32 { itemId } }
extension FlipHistoryDto: Identifiable { public var id: String { "\(at)|\(kind)|\(itemId)|\(units)|\(cost)|\(profit)" } }
