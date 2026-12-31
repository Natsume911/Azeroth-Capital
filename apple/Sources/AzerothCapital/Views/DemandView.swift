import SwiftUI
import CapitalCore

/// Demand by player level, inferred from what the market buys.
struct DemandView: View {
    @EnvironmentObject var model: AppModel
    @State private var demand: DemandInfo?
    @State private var failed = false
    /// Column-header sorting of the two tables; empty keeps the engine's order.
    @Kept("demand.materials") private var materialsOrder: [KeyPathComparator<DemandItemInfo>] = []
    @Kept("demand.rising") private var risingOrder: [KeyPathComparator<DemandItemInfo>] = []
    @Kept("demand.quests") private var questOrder: [KeyPathComparator<QuestGoodInfo>] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // The answer first: what will sell more; the distribution behind it after.
                if let d = demand, let f = d.levels {
                    metrics(d, f)
                    itemsPanel(
                        title: Lf("Materiali: domanda attesa tra {days} giorni", "Materials: expected demand in {days} days", ["days": "\(Int(f.horizonDays))"]),
                        note: L("Quanto ogni materiale viene consumato dalle creazioni di ciascuna fascia di livello, pesato su come le fasce stanno cambiando.", "How much each material is consumed by the crafts of each level range, weighted by how the ranges are moving."),
                        // What the crafts use, not what passes through the house: not «Sold/day» times the price.
                        flow: L("Usati al giorno, in oro", "Used a day, in gold"),
                        rows: d.materials,
                        known: f.levelVelocity != nil,
                        order: $materialsOrder
                    )
                    if !d.questGoods.isEmpty { questPanel(d.questGoods) }
                    itemsPanel(
                        title: L("Oggetti delle fasce in crescita", "Items of the growing level ranges"),
                        note: L("Equipaggiamento e consumabili richiesti dalle fasce di livello che stanno guadagnando compratori.", "Gear and consumables wanted by the level ranges gaining buyers."),
                        flow: L("Oro al giorno", "Gold a day"),
                        rows: d.risingItems,
                        known: f.levelVelocity != nil,
                        order: $risingOrder
                    )
                    HStack(alignment: .top, spacing: 16) {
                        brackets(f)
                        VStack(spacing: 16) {
                            medianPanel(d)
                            armorPanel(f)
                        }
                        .frame(maxWidth: 360)
                    }
                } else if demand != nil {
                    EmptyState(
                        icon: "person.3.sequence", art: .moon,
                        title: L("Serve qualche aggiornamento del mercato", "A few market refreshes are needed"),
                        message: L("Dopo un giorno compare la distribuzione, dopo una settimana la tendenza.", "After a day the distribution appears, after a week the trend."),
                        help: L(
                            "La previsione nasce dalle vendite reali: a ogni aggiornamento l'app registra quanto vendono gli oggetti di ciascun livello. Dopo un giorno compare la distribuzione, dopo una settimana la tendenza.",
                            "The forecast comes from real sales: at each refresh the app records how much the items of each level sell. After a day the distribution appears, after a week the trend."
                        )
                    )
                } else {
                    ListGap(answered: false, failed: failed, retry: { await load() }) { EmptyView() }
                }
            }
            .padding(Theme.page)
        }
        .task(id: "\(model.revision)|\(model.market.house)") { await load() }
    }

    private func load() async {
        let market = model.market
        let answer = await model.call { try $0.demand(market: market) }
        guard !Task.isCancelled else { return }
        failed = answer == nil
        if let answer { demand = answer }
    }

    private func metrics(_ d: DemandInfo, _ f: LevelForecastInfo) -> some View {
        // Today and in two weeks in one tile; how it is worked out behind "?".
        let today = Fmt.number(f.medianLevel, digits: 0)
        let level: String
        let levelDetail: String
        if let projected = f.projectedMedian {
            level = today + " → " + Fmt.number(projected, digits: 0)
            levelDetail = Lf("oggi → tra {horizon} giorni", "today → in {horizon} days", ["horizon": "\(Int(f.horizonDays))"])
        } else if let velocity = f.levelVelocity {
            level = today
            levelDetail = Lf("{velocity} livelli al giorno", "{velocity} levels a day", ["velocity": "\(Fmt.number(velocity, digits: 2))"])
        } else {
            level = today
            levelDetail = L("tendenza dopo una settimana", "trend after a week")
        }
        return TileGrid {
            MetricTile(title: L("Livello mediano", "Median level"), value: level, detail: levelDetail,
                       tint: .gold, icon: "person.3.sequence", help: Self.method)
            if f.totalFactor.isFinite, abs(f.totalFactor - 1) >= 0.005 {
                MetricTile(
                    title: L("Volume", "Volume"),
                    value: Fmt.percent((f.totalFactor - 1) * 100, digits: 0),
                    detail: L("vendite previste di oggetti con livello", "projected sales of leveled items"),
                    tint: Color.signed(f.totalFactor - 1), icon: "chart.bar"
                )
            }
            MetricTile(
                title: L("Dati", "Data"), value: Fmt.int(d.profiles),
                detail: Lang.isOne(Int(d.profiles))
                    ? L("rilevazione delle vendite finora", "reading of the sales so far")
                    : Lf("rilevazioni delle vendite in {days} giorni", "readings of the sales over {days} days", ["days": Fmt.number(max(1, d.historyDays), digits: 0)]), icon: "clock.arrow.circlepath"
            )
        }
    }

    private func brackets(_ f: LevelForecastInfo) -> some View {
        Panel(title: L("Dove sono i giocatori (per livello)", "Where the players are (by level)")) {
            HStack(spacing: 14) {
                if f.windowDays >= 1 {
                    legend(Lf("{days} giorni fa", "{days} days ago", ["days": "\(Int(f.windowDays))"]), .secondary.opacity(0.5))
                }
                legend(L("oggi", "today"), .gold)
                legend(Lf("tra {days} giorni", "in {days} days", ["days": "\(Int(f.horizonDays))"]), .blue)
            }
            .font(.acCaption)
            let top = max(f.brackets.map { max($0.share, $0.projectedShare, $0.shareBefore ?? 0) }.max() ?? 0, 0.01)
            // Fixed columns: band, bars, share and change side by side.
            ForEach(f.brackets, id: \.label) { b in
                HStack(alignment: .center, spacing: 10) {
                    Text(b.label).font(.acCallout.monospacedDigit()).frame(width: 60, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        if let before = b.shareBefore { bar(before / top, .secondary.opacity(0.5)) }
                        bar(b.share / top, .gold)
                        bar(b.projectedShare / top, .blue)
                    }
                    .frame(maxWidth: 320)
                    Text(Fmt.percent(b.share * 100, signed: false, digits: 0)).font(.acCaption.monospacedDigit()).frame(width: 48, alignment: .trailing)
                    let change = b.share > 0 ? (b.projectedShare / b.share * f.totalFactor - 1) * 100 : 0
                    Text(f.levelVelocity != nil ? Fmt.percent(change, digits: 0) : "—").font(.acCaption.monospacedDigit()).frame(width: 52, alignment: .trailing)
                        .foregroundStyle(abs(change) < 3 ? Color.muted : (change > 0 ? Color.profit : Color.loss))
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func bar(_ fraction: Double, _ color: Color) -> some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: max(2, geo.size.width * CGFloat(min(max(fraction, 0), 1))))
        }
        .frame(height: 6)
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 14, height: 6)
            Text(text).foregroundStyle(Color.muted)
        }
    }

    private func medianPanel(_ d: DemandInfo) -> some View {
        Panel(title: L("Livello mediano nel tempo", "Median level over time")) {
            if d.medianSeries.count >= 2 {
                Sparkline(values: d.medianSeries.map { Int64($0.level * 100) }).frame(height: 54)
                HStack {
                    Text(Fmt.number(d.medianSeries.first?.level ?? 0))
                    Spacer()
                    Text(Fmt.number(d.medianSeries.last?.level ?? 0))
                }
                .font(.acCaption.monospacedDigit()).foregroundStyle(Color.muted)
            } else {
                Text(L("Serve più storico.", "More history is needed.")).font(.acCallout).foregroundStyle(Color.muted)
            }
        }
    }

    private func armorPanel(_ f: LevelForecastInfo) -> some View {
        Panel(title: L("Tipo di armatura richiesto", "Armor type in demand"), help: L(
            "Indica le classi che comprano: stoffa per maghi, sacerdoti e stregoni; cuoio per druidi e ladri (e cacciatori e sciamani prima del 40); maglia per cacciatori e sciamani dal 40; piastre per guerrieri e paladini dal 40.",
            "Hints at the classes buying: cloth for mages, priests and warlocks; leather for druids and rogues (and hunters and shamans before 40); mail for hunters and shamans from 40; plate for warriors and paladins from 40."
        )) {
            ForEach(f.armor, id: \.kind) { a in
                HStack {
                    Text(Fmt.armor(a.kind))
                    Spacer()
                    Text(Fmt.percent(a.share * 100, signed: false, digits: 0)).monospacedDigit()
                    if let before = a.shareBefore {
                        let delta = (a.share - before) * 100
                        Text(Fmt.points(delta)).font(.acCaption.monospacedDigit())
                            .foregroundStyle(abs(delta) < 0.5 ? Color.muted : (delta > 0 ? Color.profit : Color.loss))
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                .font(.acCallout)
            }
        }
    }

    private func itemsPanel(title: String, note: String, flow: String, rows: [DemandItemInfo], known: Bool, order: Binding<[KeyPathComparator<DemandItemInfo>]>) -> some View {
        Panel(title: title, help: note) {
            if rows.isEmpty {
                EmptyLine(text: L("Niente da mostrare con i dati attuali.", "Nothing to show with the current data."))
            } else {
                let shown = order.wrappedValue.isEmpty ? rows : rows.sorted(using: order.wrappedValue)
                // Names as in every other table; a click opens the item in Market.
                Table(shown, selection: Binding<UInt32?>(get: { nil }, set: { id in if let id { model.openItem(id) } }), sortOrder: order) {
                    TableColumn(L("Oggetto", "Item"), value: \.name) { r in ItemName(name: r.name, quality: nil) }
                        .width(min: 160, ideal: 220)
                    TableColumn(L("Fascia", "Range"), value: \.demandRangeSortKey) { r in Text(r.mainBracket).numeric() }.width(60)
                    TableColumn(L("Venduti/giorno", "Sold/day"), value: \.demandSoldSortKey) { r in Text(Fmt.sales(r.soldPerDay)).numeric() }.width(90)
                    TableColumn(L("Prezzo", "Price"), value: \.marketValue) { r in Text(coins: r.marketValue).numeric() }
                    TableColumn(flow, value: \.dailyFlow) { r in Text(coins: r.dailyFlow).numeric() }
                    TableColumn(L("Domanda attesa", "Expected demand"), value: \.outlook) { r in
                        // Before a week of data every change would read 0%, which nobody measured.
                        Text(known ? Fmt.percent(r.outlook * 100, digits: 0) : "—").monospacedDigit()
                            .foregroundStyle(!known || abs(r.outlook) < 0.03 ? Color.muted : (r.outlook > 0 ? Color.profit : Color.loss))
                            .help(known ? "" : L("tendenza dopo una settimana", "trend after a week"))
                    }
                    .width(110)
                }
                .frame(minHeight: CGFloat(min(rows.count, 10)) * 26 + 34)
            }
        }
    }

    /// What quests ask players to bring: who buys it and from which level.
    /// The gold is always the market's own.
    private func questPanel(_ rows: [QuestGoodInfo]) -> some View {
        Panel(title: L("Merce chiesta dalle missioni", "Goods quests ask for"), help: Self.questHelp) {
            let shown = questOrder.isEmpty ? rows : rows.sorted(using: questOrder)
            Table(shown, selection: Binding<UInt32?>(get: { nil }, set: { id in if let id { model.openItem(id) } }), sortOrder: $questOrder) {
                TableColumn(L("Oggetto", "Item"), value: \.name) { r in ItemName(name: r.name, quality: nil) }
                    .width(min: 150, ideal: 200)
                TableColumn(L("Missione", "Quest"), value: \.quest) { r in
                    Text(verbatim: "\(r.units)× \(r.quest)").lineLimit(1)
                        .help(r.quests > 1 ? Lf("La chiedono {n} missioni, questa per prima.", "{n} quests ask for it, this one first.", ["n": "\(r.quests)"]) : r.quest)
                }
                .width(min: 150, ideal: 220)
                TableColumn(L("Dal livello", "From level"), value: \.level) { r in Text(Fmt.int(r.level)).numeric() }.width(80)
                TableColumn(L("Venduti/giorno", "Sold/day"), value: \.questSoldSortKey) { r in Text(Fmt.sales(r.soldPerDay)).numeric() }.width(90)
                TableColumn(L("Prezzo", "Price"), value: \.marketValue) { r in Text(coins: r.marketValue).numeric() }
                TableColumn(L("Se la crei tu", "If you craft it"), value: \.questCraftSortKey) { r in
                    if let gain = r.craftProfit {
                        (Text(verbatim: "+") + Text(coins: gain)).numeric().foregroundStyle(Color.profit)
                    } else {
                        Text(verbatim: "—").numeric().foregroundStyle(Color.muted)
                    }
                }
                TableColumn(L("Domanda attesa", "Expected demand"), value: \.questOutlookSortKey) { r in
                    Text(r.outlook.map { Fmt.percent($0 * 100, digits: 0) } ?? "—").monospacedDigit()
                        .foregroundStyle(abs(r.outlook ?? 0) < 0.03 ? Color.muted : ((r.outlook ?? 0) > 0 ? Color.profit : Color.loss))
                        .help(r.outlook != nil ? "" : L("tendenza dopo una settimana", "trend after a week"))
                }
                .width(110)
            }
            .frame(minHeight: CGFloat(min(rows.count, 10)) * 26 + 34)
        }
    }

    static var questHelp: String {
        L(
            "Le missioni che chiedono merce venduta all'asta dicono chi la compra e da che livello, non quanti giocatori le fanno: il guadagno viene sempre dalle vendite della casa d'aste. Prima ciò che un tuo personaggio sa creare con guadagno, poi ciò che muove più oro.",
            "Quests that ask for auction goods say who buys them and from which level, not how many players do them: the gain always comes from what the auction house sells. First what a character of yours can craft at a profit, then what moves the most gold."
        )
    }

    /// How the demand is worked out, behind the first tile's "?".
    static var method: String {
        L(
            "Come funziona: non esiste un censimento pubblico dei giocatori, ma la casa d'aste mostra dove sono. Ogni oggetto con un livello richiesto vende a personaggi di quel livello: pesando le vendite giornaliere si ottiene la distribuzione dei compratori attivi. Il confronto con una settimana fa dà la direzione, proiettata a due settimane con un limite al raddoppio. È una stima dal mercato reale, non un dato ufficiale; con più storico diventa più affidabile.",
            "How it works: there is no public census of players, but the auction house shows where they are. Every item with a required level sells to characters of that level: weighting daily sales gives the distribution of active buyers. Comparing with a week ago gives the direction, projected two weeks ahead and capped at doubling. It is an estimate from the real market, not official data; more history makes it more reliable."
        )
    }
}
