import SwiftUI
import CapitalCore

/// Demand by player level, inferred from what the market buys.
struct DemandView: View {
    @EnvironmentObject var model: AppModel
    @State private var demand: DemandInfo?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let d = demand, let f = d.levels {
                    metrics(d, f)
                    HStack(alignment: .top, spacing: 16) {
                        brackets(f)
                        VStack(spacing: 16) {
                            medianPanel(d)
                            armorPanel(f)
                        }
                        .frame(maxWidth: 360)
                    }
                    itemsPanel(
                        title: L("Materiali: domanda attesa tra \(Int(f.horizonDays)) giorni", "Materials: expected demand in \(Int(f.horizonDays)) days"),
                        note: L("Quanto ogni materiale viene consumato dai craft di ciascuna fascia di livello, pesato su come le fasce stanno cambiando.", "How much each material is consumed by the crafts of each level range, weighted by how the ranges are moving."),
                        rows: d.materials
                    )
                    itemsPanel(
                        title: L("Oggetti delle fasce in crescita", "Items of the growing level ranges"),
                        note: L("Equipaggiamento e consumabili richiesti dalle fasce di livello che stanno guadagnando compratori.", "Gear and consumables wanted by the level ranges gaining buyers."),
                        rows: d.risingItems
                    )
                    method(d)
                } else if demand != nil {
                    EmptyState(
                        icon: "person.3.sequence",
                        title: L("Serve qualche aggiornamento del mercato", "A few market refreshes are needed"),
                        message: L(
                            "La previsione nasce dalle vendite reali: a ogni aggiornamento l'app registra quanto vendono gli oggetti di ciascun livello. Dopo un giorno compare la distribuzione, dopo una settimana la tendenza.",
                            "The forecast comes from real sales: at each refresh the app records how much the items of each level sell. After a day the distribution appears, after a week the trend."
                        )
                    )
                } else {
                    ProgressView().padding(40)
                }
            }
            .padding(Theme.page)
        }
        .task(id: "\(model.revision)|\(model.market.house)") {
            let market = model.market
            demand = await model.call { try $0.demand(market: market) }
        }
    }

    private func metrics(_ d: DemandInfo, _ f: LevelForecastInfo) -> some View {
        TileGrid {
            MetricTile(
                title: L("Livello mediano", "Median level"),
                value: f.medianLevel.map { String(format: "%.1f", $0) } ?? "—",
                detail: f.levelVelocity.map { String(format: L("%+.2f livelli al giorno", "%+.2f levels a day"), $0) } ?? L("tendenza dopo una settimana", "trend after a week"),
                tint: .gold, icon: "person.3.sequence"
            )
            MetricTile(
                title: L("Tra \(Int(f.horizonDays)) giorni", "In \(Int(f.horizonDays)) days"),
                value: f.projectedMedian.map { String(format: "%.1f", $0) } ?? "—",
                detail: L("livello mediano previsto", "projected median level"), icon: "arrow.up.forward"
            )
            MetricTile(
                title: L("Volume", "Volume"),
                value: String(format: "%+.0f%%", (f.totalFactor - 1) * 100),
                detail: L("vendite previste di oggetti con livello", "projected sales of leveled items"),
                tint: Color.signed(Int64((f.totalFactor - 1) * 1000)), icon: "chart.bar"
            )
            MetricTile(
                title: L("Dati", "Data"), value: "\(d.profiles)",
                detail: String(format: L("profili su %.0f giorni", "profiles over %.0f days"), d.historyDays), icon: "clock.arrow.circlepath"
            )
        }
    }

    private func brackets(_ f: LevelForecastInfo) -> some View {
        Panel(title: L("Dove sono i giocatori (per livello)", "Where the players are (by level)")) {
            HStack(spacing: 14) {
                legend(L("\(Int(f.windowDays)) giorni fa", "\(Int(f.windowDays)) days ago"), .secondary.opacity(0.5))
                legend(L("oggi", "today"), .gold)
                legend(L("tra \(Int(f.horizonDays)) giorni", "in \(Int(f.horizonDays)) days"), .blue)
            }
            .font(.caption)
            let top = max(f.brackets.map { max($0.share, $0.projectedShare, $0.shareBefore ?? 0) }.max() ?? 0, 0.01)
            ForEach(f.brackets, id: \.label) { b in
                HStack(alignment: .center, spacing: 10) {
                    Text(b.label).font(.callout.monospacedDigit()).frame(width: 52, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        if let before = b.shareBefore { bar(before / top, .secondary.opacity(0.5)) }
                        bar(b.share / top, .gold)
                        bar(b.projectedShare / top, .blue)
                    }
                    Text(String(format: "%.0f%%", b.share * 100)).font(.caption.monospacedDigit()).frame(width: 40, alignment: .trailing)
                    let change = b.share > 0 ? (b.projectedShare / b.share * f.totalFactor - 1) * 100 : 0
                    Text(String(format: "%+.0f%%", change)).font(.caption.monospacedDigit()).frame(width: 46, alignment: .trailing)
                        .foregroundStyle(abs(change) < 3 ? Color.secondary : (change > 0 ? Color.profit : Color.loss))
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
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func medianPanel(_ d: DemandInfo) -> some View {
        Panel(title: L("Livello mediano nel tempo", "Median level over time")) {
            if d.medianSeries.count >= 2 {
                Sparkline(values: d.medianSeries.map { Int64($0.level * 100) }).frame(height: 54)
                HStack {
                    Text(String(format: "%.1f", d.medianSeries.first?.level ?? 0))
                    Spacer()
                    Text(String(format: "%.1f", d.medianSeries.last?.level ?? 0))
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text(L("Serve più storico.", "More history is needed.")).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func armorPanel(_ f: LevelForecastInfo) -> some View {
        Panel(title: L("Tipo di armatura richiesto", "Armor type in demand")) {
            ForEach(f.armor, id: \.kind) { a in
                HStack {
                    Text(Fmt.armor(a.kind))
                    Spacer()
                    Text(String(format: "%.0f%%", a.share * 100)).monospacedDigit()
                    if let before = a.shareBefore {
                        let delta = (a.share - before) * 100
                        Text(String(format: "%+.1f", delta)).font(.caption.monospacedDigit())
                            .foregroundStyle(abs(delta) < 0.5 ? Color.secondary : (delta > 0 ? Color.profit : Color.loss))
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                .font(.callout)
            }
            Text(L(
                "Indica le classi che comprano: stoffa per maghi, sacerdoti e stregoni; cuoio per druidi e ladri (e cacciatori e sciamani prima del 40); maglia per cacciatori e sciamani dal 40; piastre per guerrieri e paladini dal 40.",
                "Hints at the classes buying: cloth for mages, priests and warlocks; leather for druids and rogues (and hunters and shamans before 40); mail for hunters and shamans from 40; plate for warriors and paladins from 40."
            ))
            .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func itemsPanel(title: String, note: String, rows: [DemandItemInfo]) -> some View {
        Panel(title: title) {
            if rows.isEmpty {
                Text(L("Niente da mostrare con i dati attuali.", "Nothing to show with the current data.")).font(.callout).foregroundStyle(.secondary)
            } else {
                Table(rows) {
                    TableColumn(L("Oggetto", "Item")) { r in
                        Button(r.name) {
                            model.openItem(r.itemId)
                        }
                        .buttonStyle(GoldLink())
                    }
                    .width(min: 160, ideal: 220)
                    TableColumn(L("Fascia", "Range")) { r in Text(r.mainBracket).numeric() }.width(60)
                    TableColumn(L("Venduti/giorno", "Sold/day")) { r in Text(Fmt.number(r.soldPerDay)).numeric() }.width(90)
                    TableColumn(L("Prezzo", "Price")) { r in Text(coins: r.marketValue).numeric() }
                    TableColumn(L("Oro al giorno", "Gold a day")) { r in Text(Fmt.gold(r.dailyFlow)).numeric() }
                    TableColumn(L("Domanda attesa", "Expected demand")) { r in
                        Text(String(format: "%+.0f%%", r.outlook * 100)).monospacedDigit()
                            .foregroundStyle(abs(r.outlook) < 0.03 ? Color.secondary : (r.outlook > 0 ? Color.profit : Color.loss))
                    }
                    .width(110)
                }
                .frame(minHeight: CGFloat(min(rows.count, 10)) * 26 + 34)
            }
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func method(_ d: DemandInfo) -> some View {
        Text(L(
            "Come funziona: non esiste un censimento pubblico dei giocatori, ma la casa d'aste mostra dove sono. Ogni oggetto con un livello richiesto vende a personaggi di quel livello: pesando le vendite giornaliere si ottiene la distribuzione dei compratori attivi. Il confronto con una settimana fa dà la direzione, proiettata a due settimane con un limite al raddoppio. È una stima dal mercato reale, non un dato ufficiale; con più storico diventa più affidabile.",
            "How it works: there is no public census of players, but the auction house shows where they are. Every item with a required level sells to characters of that level: weighting daily sales gives the distribution of active buyers. Comparing with a week ago gives the direction, projected two weeks ahead and capped at doubling. It is an estimate from the real market, not official data; more history makes it more reliable."
        ))
        .font(.caption).foregroundStyle(.secondary)
    }
}
