import SwiftUI
import CapitalCore

struct AccountingView: View {
    @EnvironmentObject var model: AppModel
    @Kept("accounting.days") private var days = 30
    @State private var report: ProfitAndLoss?
    @State private var entries: [LedgerLine] = []
    @State private var crafts: [CraftResultInfo] = []
    /// The record of the last 30 days (whatever the period).
    @State private var record: TrackRecordInfo?
    /// The player's auctions the hourly scans saw go in the last 7 days.
    @State private var away: [AwayAuctionInfo] = []
    /// The first answer is in.
    @State private var loaded = false
    /// The entries could not be read: not "no entries".
    @State private var failed = false
    @State private var showAdd = false
    /// The ledger entry whose deletion is being confirmed.
    @State private var deleting: LedgerLine?
    /// Column-header sorting of the ledger; empty keeps the engine's order.
    @Kept("accounting.ledger") private var ledgerOrder: [KeyPathComparator<LedgerLine>] = []

    private var none: Bool { loaded && entries.isEmpty }

    private var ledgerRows: [LedgerLine] {
        ledgerOrder.isEmpty ? entries : entries.sorted(using: ledgerOrder)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Picker(L("Periodo", "Period"), selection: $days) {
                    Text(L("7 giorni", "7 days")).tag(7)
                    Text(L("30 giorni", "30 days")).tag(30)
                    Text(L("90 giorni", "90 days")).tag(90)
                    Text(L("1 anno", "1 year")).tag(365)
                }
                .frame(width: 220)
                HelpTip(L("Le vendite e gli acquisti all'asta arrivano dalle fatture nella posta in gioco (apri la cassetta postale con l'addon attivo). Il profitto per oggetto usa il costo FIFO degli acquisti registrati; un oggetto creato costa i reagenti che ha consumato (l'addon conta le creazioni dalla versione 0.6). Ciò che hai raccolto da te non ha costo.",
                          "Auction sales and purchases come from the invoices in your in-game mailbox (open the mailbox with the addon enabled). Per-item profit uses the FIFO cost of recorded purchases; a crafted item costs the reagents it used up (the addon counts crafts from version 0.6). What you gathered yourself has no cost."))
                Spacer()
                Button {
                    Task {
                        let to = Int64(Date().timeIntervalSince1970)
                        let from = to - Int64(days) * 86_400
                        if let csv = await model.call({ try $0.ledgerCsv(from: from, to: to) }),
                           GameFolder.saveText(csv, suggestedName: L("contabilita.csv", "ledger.csv")) {
                            model.status = L("Contabilità esportata.", "Ledger exported.")
                        }
                    }
                } label: { Label(L("Esporta CSV", "Export CSV"), systemImage: "square.and.arrow.up") }
                Button { showAdd = true } label: { Label(L("Registra movimento", "Add entry"), systemImage: "plus") }
            }
            .padding(10)
            // The figures, the record and the crafts scroll with the ledger
            // under them: the record can be long, the ledger keeps its height.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Nothing in the period: five zeros and an empty table say less than one sentence.
                    if let r = report, loaded, !none {
                        TileGrid {
                            MetricTile(title: L("Entrate", "Income"), copper: r.income, tint: .profit)
                            MetricTile(title: L("Uscite", "Expenses"), copper: r.expenses, tint: .loss)
                            MetricTile(title: L("Flusso netto", "Net flow"), copper: r.netCashFlow, signed: true, tint: Color.signed(r.netCashFlow))
                            MetricTile(title: L("Tagli d'asta pagati", "Auction cuts paid"), copper: r.feesPaid)
                            MetricTile(title: L("Profitto realizzato", "Realised profit"), copper: r.realizedProfit, signed: true,
                                       detail: r.unitsWithoutCost > 0 ? nil : L("acquisti e creazioni al loro costo", "purchases and crafts at their cost"),
                                       tint: Color.signed(r.realizedProfit),
                                       help: L("Metodo FIFO: ogni pezzo venduto costa quanto i primi acquisti registrati non ancora venduti; un oggetto creato costa i reagenti che ha consumato. I pezzi venduti senza costo noto contano a costo zero.",
                                               "FIFO method: each unit sold costs what the earliest recorded purchases not yet sold cost; a crafted item costs the reagents it used up. Units sold with no known cost count at zero cost."),
                                       badge: r.unitsWithoutCost > 0 ? Lf("{units_without_cost} pz senza costo", "{units_without_cost} units without cost", ["units_without_cost": "\(Fmt.int(r.unitsWithoutCost))"]) : nil)
                        }
                        .padding(.horizontal, 10)
                    }
                    // Without a character there is no result of the player's own to weigh.
                    if let record, model.shownStage != .connect {
                        TrackRecordPanel(record: record, away: away).padding(.horizontal, 10).padding(.top, 10)
                    }
                    if !crafts.isEmpty {
                        CraftResultsPanel(rows: crafts).padding(.horizontal, 10).padding(.top, 10)
                    }
                    if !loaded {
                        ListGap(answered: false, failed: failed, needsPrices: false, retry: { await load() }) { EmptyView() }
                            .frame(height: 260)
                    } else if none {
                        EmptyState(icon: "book.closed", title: L("Nessun movimento in questo periodo", "No entries in this period"),
                                   message: L("Vendite e acquisti arrivano dalle fatture nella posta: in gioco apri la cassetta postale con l'addon attivo, poi /reload.",
                                              "Sales and purchases come from the invoices in your mail: in game open the mailbox with the addon enabled, then /reload."),
                                   action: model.gameAction)
                            .frame(height: 260)
                            .padding(10)
                    } else {
                        ledger
                            .frame(height: 440)
                            .padding(10)
                    }
                }
            }
        }
        .alert(L("Eliminare questo movimento?", "Delete this entry?"),
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { e in
            Button(L("Annulla", "Cancel"), role: .cancel) {}
            Button(L("Elimina", "Delete"), role: .destructive) { Task { await delete(e) } }
        } message: { e in
            Text(verbatim: "\(kind(e.kind)) · \(e.itemName) · \(Fmt.signedCoins(e.amount))")
        }
        .sheet(isPresented: $showAdd) { AddEntrySheet { await load() }.environmentObject(model) }
        .task(id: "\(model.revision)|\(days)") { await load() }
    }

    /// The ledger. No other player's name is kept, so there is no column
    /// for who bought or sold.
    private var ledger: some View {
        Table(ledgerRows, sortOrder: $ledgerOrder) {
            TableColumn(L("Data", "Date"), value: \.at) { e in Text(Fmt.date(e.at)) }.width(150)
            TableColumn(L("Tipo", "Type"), value: \.ledgerKindSortKey) { e in Text(kind(e.kind)) }.width(110)
            TableColumn(L("Oggetto", "Item"), value: \.itemName) { e in Text(e.itemName) }
            TableColumn(L("Qtà", "Qty"), value: \.quantity) { e in Text(Fmt.int(e.quantity)).numeric() }.width(50)
            TableColumn(L("Importo", "Amount"), value: \.amount) { e in MoneyText(copper: e.amount, signed: true) }
            TableColumn(L("Taglio", "Cut"), value: \.fee) { e in Text(coins: e.fee > 0 ? e.fee : nil).numeric() }
            TableColumn("", value: \.at) { e in RowDeleteButton { deleting = e } }.width(30)
        }
    }

    private func delete(_ e: LedgerLine) async {
        let id = e.id
        _ = await model.call { try $0.deleteLedgerEntry(id: id) }
        await load()
    }

    private func kind(_ k: String) -> String {
        switch k {
        case "sale": return L("Vendita", "Sale")
        case "purchase": return L("Acquisto", "Purchase")
        case "deposit_lost": return L("Deposito perso", "Deposit lost")
        case "vendor_purchase": return L("Acquisto mercante", "Vendor purchase")
        case "vendor_sale": return L("Vendita mercante", "Vendor sale")
        case "crafted": return L("Creato", "Crafted")
        case "service": return L("Servizio", "Service")
        default: return L("Altro", "Other")
        }
    }

    private func load() async {
        let to = Int64(Date().timeIntervalSince1970)
        let from = to - Int64(days) * 86_400
        report = await model.call { try $0.profitAndLoss(from: from, to: to) }
        let lines = await model.call { try $0.ledgerEntries(from: from, to: to) }
        crafts = await model.quietCall { try $0.craftResults(from: from, to: to) } ?? []
        guard !Task.isCancelled else { return }
        failed = lines == nil
        // The rows of another period are no answer to this one.
        entries = lines ?? []
        loaded = lines != nil
        record = await model.quietCall { try $0.trackRecord() }
        away = await model.quietCall { try $0.awayAuctions() } ?? []
    }
}

/// The record of the last 30 days, in four blocks: what the app said
/// against what happened, in the engine's sentences (which already say
/// only what the count allows: under 10 the count, 10 to 29 the counts,
/// from 30 sentences beside what is normal) with the tuning on the
/// player's results under them; the auctions by length; the app's plan
/// against a naive one on paper; the batches still open. A fifth, when
/// there are some: the player's auctions the hourly scans saw go in the
/// last 7 days, while he was away. The numbers behind the sentences are
/// behind the "?".
struct TrackRecordPanel: View {
    let record: TrackRecordInfo
    /// The auctions closed while the player was away, newest first.
    var away: [AwayAuctionInfo] = []

    /// Closed lots from which the score of the chances of selling is given
    /// (behind "?").
    private static let brierFrom: UInt32 = 50

    var body: some View {
        Panel(title: L("Il registro", "The record"), helpLabel: L("I numeri dietro", "The numbers behind"), helpContent: AnyView(numbers),
              trailing: AnyView(Text(L("ultimi 30 giorni", "last 30 days")).font(.acCaption).foregroundStyle(Color.muted))) {
            VStack(alignment: .leading, spacing: 14) {
                said
                let lengths = record.byDuration.filter { $0.posted > 0 }
                if record.level != "few" && !lengths.isEmpty {
                    block(L("Per durata", "By length")) {
                        ForEach(lengths, id: \.hours) { d in
                            Text(Self.lengthLine(d)).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if let paper = record.paper, !paper.text.isEmpty {
                    block(L("Sulla carta", "On paper"), help: Self.paperHelp(paper)) {
                        Text(paper.text).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                        Text(L("Un confronto su prezzi chiesti, non una misura di quanto l'app ti ha fatto guadagnare.",
                               "A comparison on asked prices, not a measure of what the app earned you."))
                            .font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let open = record.openText, !open.isEmpty {
                    block(L("Ancora aperti", "Still open")) {
                        Text(open).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !away.isEmpty {
                    block(L("Mentre eri via", "While you were away")) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(away.enumerated()), id: \.offset) { _, a in
                                awayRow(a)
                            }
                        }
                    }
                }
            }
        }
    }

    /// One auction the scans saw go: the item, quantity × unit price, the
    /// engine's line (which says "probably" and how it was matched; its
    /// times are UTC) and whether the addon's own record confirmed it.
    private func awayRow(_ a: AwayAuctionInfo) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ItemIcon(icon: nil, size: 20)
                    ItemName(name: a.name, quality: nil)
                }
                .font(.acCallout.weight(.medium))
                Self.quantityPrice(a).font(.acCallout).monospacedDigit()
                Spacer(minLength: 0)
                Chip(text: Self.awayStateName(a.state), color: Self.awayStateColor(a.state))
            }
            Text(a.text).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// `20 × 12g 50s`: the quantity and the unit price.
    static func quantityPrice(_ a: AwayAuctionInfo) -> Text {
        Text(verbatim: "\(Fmt.int(a.quantity)) × ") + Text(coins: a.unitPrice)
    }

    /// An auction closed while away: provisional until the addon's record
    /// confirms or corrects it.
    static func awayStateName(_ state: String) -> String {
        switch state {
        case "confirmed": return L("confermata", "confirmed")
        case "corrected": return L("corretta", "corrected")
        default: return L("provvisoria", "provisional")
        }
    }

    static func awayStateColor(_ state: String) -> Color {
        switch state {
        case "confirmed": return .profit
        case "corrected": return .caution
        default: return .muted
        }
    }

    /// The record's sentences as the engine gives them, the alarm of ranges
    /// too narrow in amber; then the tuning on the player's results, small.
    private var said: some View {
        VStack(alignment: .leading, spacing: 10) {
            let sentences = record.sentences.filter { !$0.isEmpty }
            if record.closed == 0, record.batches == 0 {
                Text(L("I primi risultati arrivano dopo le prime aste chiuse.", "The first results come after your first auctions end."))
                    .font(.acCaption).foregroundStyle(Color.muted)
            } else if !sentences.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(sentences.enumerated()), id: \.offset) { _, sentence in
                        Text(sentence).font(.acCallout)
                            .foregroundStyle(Self.isAlarm(sentence) ? Color.caution : Color.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            let tuning = record.tuning.filter { !$0.text.isEmpty }
            if !tuning.isEmpty, record.closed > 0 {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Taratura sui tuoi risultati", "Tuning on your results"))
                        .font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
                    ForEach(Array(tuning.enumerated()), id: \.offset) { _, line in
                        Text(line.text).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// A block of the record under its small title, with its own "?".
    private func block<Content: View>(_ title: String, help: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title).font(.acSystem(size: 10.5, weight: .semibold)).tracking(1).textCase(.uppercase).foregroundStyle(Color.muted)
                if let help { HelpTip(help) }
            }
            content()
        }
    }

    /// The sentence that says our ranges are, or were, too narrow.
    static func isAlarm(_ sentence: String) -> Bool {
        ["Le nostre fasce sono strette", "Le nostre fasce erano strette", "Our ranges are too narrow", "Our ranges were too narrow"]
            .contains { sentence.hasPrefix($0) }
    }

    /// A count and its word, singular or plural: `1 venduta`, `7 vendute`.
    private static func counted(_ n: UInt32, _ one: String, _ many: String) -> String {
        "\(Fmt.int(n)) " + (Lang.isOne(Int(n)) ? one : many)
    }

    /// `Le tue aste da 8 ore: 41 vendute, 22 scadute, 1g 20s di depositi
    /// persi.` Sold in part, cancelled and on sale only when there are some.
    static func lengthLine(_ d: DurationRecordInfo) -> String {
        var parts = [counted(d.sold, L("venduta", "sold"), Lc("many", "vendute", "sold"))]
        if d.partly > 0 { parts.append(counted(d.partly, L("venduta in parte", "sold in part"), Lc("many", "vendute in parte", "sold in part"))) }
        parts.append(counted(d.expired, L("scaduta", "expired"), Lc("many", "scadute", "expired")))
        if d.cancelled > 0 { parts.append(counted(d.cancelled, L("annullata", "cancelled"), Lc("many", "annullate", "cancelled"))) }
        if d.open > 0 { parts.append(counted(d.open, L("in vendita", "on sale"), L("in vendita", "on sale"))) }
        parts.append(d.depositsLost > 0
            ? Lf("{deposits_lost} di depositi persi", "{deposits_lost} of deposits lost", ["deposits_lost": "\(Fmt.coins(d.depositsLost))"])
            : L("nessun deposito perso", "no deposit lost"))
        return Lf("Le tue aste da {hours} ore: ", "Your {hours}-hour auctions: ", ["hours": "\(d.hours)"]) + parts.joined(separator: ", ") + "."
    }

    // ------------------------------------------------------------- behind

    /// Behind the panel's "?": where the record comes from and how it
    /// speaks, then its numbers: the batches against their ranges, profit
    /// against expected, the chances of selling with their table.
    private var numbers: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("L'addon registra ogni asta che metti e come finisce: dalla lista delle tue aste, dalla posta e dai messaggi del gioco. Un lotto sono le creazioni consigliate dall'app che hai messo all'asta, seguito finché non si chiude. Gli ultimi 30 giorni, tutti i personaggi.",
                   "The addon records every auction you post and how it ends: from your auctions list, the mail and the game's messages. A batch is a craft the app advised that you put up for auction, followed until it closes. The last 30 days, every character."))
                .fixedSize(horizontal: false, vertical: true)
            Text(L("Con meno di 10 risultati l'app dice solo quanti sono; da 10 i conti; da 30 mette ciò che ti ha detto accanto a ciò che è successo, con quanto è normale: se le nostre parole fossero giuste 8 volte su 10, il conto cadrebbe lì 9 volte su 10.",
                   "With fewer than 10 results the app only says how many; from 10, the counts; from 30 it sets what it told you beside what happened, with what is normal: if our words were right 8 times in 10, the count would fall there 9 times in 10."))
                .fixedSize(horizontal: false, vertical: true)
            if record.batches > 0 {
                Text(batchesLine).fixedSize(horizontal: false, vertical: true)
            }
            if let profit = profitLine {
                Text(profit).fixedSize(horizontal: false, vertical: true)
            }
            if let brier = record.sellBrier, brier.isFinite, record.sellCases >= Self.brierFrom {
                Text(brierLine(brier)).fixedSize(horizontal: false, vertical: true)
                if !record.sellTable.isEmpty { sellTable }
            }
        }
    }

    /// `Lotti chiusi: 30: 24 dentro la fascia, 4 sotto, 2 sopra; tra 20 e
    /// 27 dentro è normale.`
    private var batchesLine: String {
        let n = Fmt.int(record.batches), inside = Fmt.int(record.batchesInside)
        let below = Fmt.int(record.batchesBelow), above = Fmt.int(record.batchesAbove)
        let low = Fmt.int(record.batchesNormalLow), high = Fmt.int(record.batchesNormalHigh)
        var line = Lf("Lotti chiusi: {n}: {inside} dentro la fascia, {below} sotto, {above} sopra; tra {low} e {high} dentro è normale.",
                     "Closed batches: {n}: {inside} inside the range, {below} below, {above} above; {low} to {high} inside is normal.",
                     ["n": "\(n)", "inside": "\(inside)", "below": "\(below)", "above": "\(above)", "low": "\(low)", "high": "\(high)"])
        if let alarm = record.alarmAt {
            line += " " + Lf("Fasce troppo strette con {alarm} dentro o meno.", "Ranges too narrow at {alarm} inside or fewer.", ["alarm": "\(Fmt.int(alarm))"])
        }
        return line
    }

    /// Profit realised over expected with its 90 % interval.
    private var profitLine: String? {
        guard let ratio = record.profitRatio, ratio.isFinite, record.profitCases > 0 else { return nil }
        let cases = Fmt.int(record.profitCases)
        if let low = record.profitLow, let high = record.profitHigh, low.isFinite, high.isFinite {
            return Lf("Profitto realizzato su quello atteso: {ratio} (tra {low} e {high} 9 volte su 10), su {cases} lotti.",
                     "Profit realised over expected: {ratio} ({low} to {high} 9 times in 10), over {cases} batches.",
                     ["ratio": "\(Fmt.ratio(ratio))", "low": "\(Fmt.ratio(low))", "high": "\(Fmt.ratio(high))", "cases": "\(cases)"])
        }
        return Lf("Profitto realizzato su quello atteso: {ratio}, su {cases} lotti.", "Profit realised over expected: {ratio}, over {cases} batches.", ["ratio": "\(Fmt.ratio(ratio))", "cases": "\(cases)"])
    }

    /// The Brier score of the chances of selling and its parts.
    private func brierLine(_ brier: Double) -> String {
        var line = Lf("Errore delle probabilità di vendita (punteggio di Brier): {sell_brier} su {sell_cases} lotti; 0 è perfetto, 0,25 è tirare a sorte.",
                     "Error of the chances of selling (Brier score): {sell_brier} over {sell_cases} batches; 0 is perfect, 0.25 is a coin toss.",
                     ["sell_brier": "\(Fmt.number(brier, digits: 2))", "sell_cases": "\(Fmt.int(record.sellCases))"])
        if let rel = record.sellReliability, let res = record.sellResolution, let unc = record.sellUncertainty {
            line += " " + Lf("Affidabilità {rel} (più bassa è meglio), risoluzione {res} (più alta è meglio), incertezza {unc}.",
                            "Reliability {rel} (lower is better), resolution {res} (higher is better), uncertainty {unc}.",
                            ["rel": "\(Fmt.number(rel, digits: 3))", "res": "\(Fmt.number(res, digits: 3))", "unc": "\(Fmt.number(unc, digits: 3))"])
        }
        return line
    }

    /// The chances said in five classes against how often they came true.
    private var sellTable: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 3) {
            GridRow {
                Text(L("Detto", "Said"))
                Text(L("Avverato", "Came true")).gridColumnAlignment(.trailing)
                Text(L("Casi", "Cases")).gridColumnAlignment(.trailing)
            }
            .font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
            ForEach(Array(record.sellTable.enumerated()), id: \.offset) { _, row in
                GridRow {
                    // (No lot in this class: nothing said, nothing seen.)
                    Text(row.cases > 0 ? Fmt.ratio(row.said) : "—").monospacedDigit()
                    Text(row.cases > 0 ? Fmt.ratio(row.came) : "—").monospacedDigit()
                    Text(Fmt.int(row.cases)).monospacedDigit()
                }
            }
        }
    }

    /// Behind "Sulla carta": how the comparison is made, and each of its
    /// readings with the days the app's plan made more.
    static func paperHelp(_ p: PaperRecordInfo) -> String {
        var parts = [
            L("Sui prezzi salvati del tuo mercato, il piano dell'app contro un piano ingenuo fissato in anticipo (ogni ricetta che rende al prezzo di oggi, dalla più ricca, senza quota delle vendite né liquidità), con lo stesso oro negli stessi giorni, contati il giorno dopo. Nessuna vendita vera: solo prezzi.",
              "On your market's saved prices, the app's plan against a naive plan fixed in advance (every recipe that pays at today's price, richest first, with no share of the sales and no liquidity), with the same gold on the same days, counted the day after. No real sale: only prices."),
        ]
        let lines = p.lines.filter { $0.days > 0 }.map { l in
            Lf("{reading}: il piano dell'app rende di più in {app_better} giorni su {days}.",
              "{reading}: the app's plan makes more on {app_better} days of {days}.",
              ["reading": "\(readingName(l.reading))", "app_better": "\(Fmt.int(l.appBetter))", "days": "\(Fmt.int(l.days))"])
        }
        if !lines.isEmpty { parts.append(lines.joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    /// A reading of the comparison on paper by its key.
    static func readingName(_ reading: String) -> String {
        switch reading {
        case "market": return L("Al valore di mercato del giorno dopo, ogni unità venduta", "At the next day's market value, every unit sold")
        case "asked": return L("Al prezzo chiesto, ogni unità venduta", "At the asked price, every unit sold")
        case "asked_within_sales": return L("Al prezzo chiesto, non più di un giorno di vendite", "At the asked price, no more than a day's sales")
        default: return reading
        }
    }
}

struct AddEntrySheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let onSave: () async -> Void
    @State private var kind = "sale"
    @State private var item = ""
    @State private var quantity = 1
    @State private var amount: Int64?
    @State private var amountUnreadable = false
    @State private var note = ""
    @State private var saving = false
    /// The items whose name holds what is typed, what they were asked for,
    /// and the one picked among them.
    @State private var found: [ItemPick] = []
    @State private var answered: String?
    @State private var picked: ItemPick?
    /// When it happened; nil: now.
    @State private var when: Date?

    var body: some View {
        Form {
            Picker(L("Tipo", "Type"), selection: $kind) {
                Text(L("Vendita", "Sale")).tag("sale")
                Text(L("Acquisto", "Purchase")).tag("purchase")
                Text(L("Acquisto mercante", "Vendor purchase")).tag("vendor_purchase")
                Text(L("Vendita mercante", "Vendor sale")).tag("vendor_sale")
                Text(L("Altro", "Other")).tag("manual")
            }
            TextField(L("Oggetto", "Item"), text: $item)
                .task(id: itemName) { await find() }
                .onChange(of: item) { if item.count > 120 { item = String(item.prefix(120)) } }
            if !offered.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(offered, id: \.itemId) { i in
                        Button {
                            picked = i
                            item = i.name
                        } label: {
                            HStack(spacing: 6) {
                                ItemIcon(icon: i.icon, quality: i.quality, size: 18)
                                ItemName(name: i.name, quality: i.quality)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            // (Another kind of entry is often no item at all.)
            if kind != "manual", let apart {
                Text(apart).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
            }
            Stepper(Lf("Quantità: {quantity}", "Quantity: {quantity}", ["quantity": "\(quantity)"]), value: $quantity, in: 1...10_000)
            MoneyField(title: L("Importo (es. 12g 50s)", "Amount (e.g. 12g 50s)"), copper: $amount, unreadable: $amountUnreadable)
            DatePicker(L("Quando", "When"), selection: Binding(get: { when ?? Date() }, set: { when = $0 }), in: ...Date(), displayedComponents: [.date, .hourAndMinute])
            TextField(L("Nota", "Note"), text: $note)
                .onChange(of: note) { if note.count > 500 { note = String(note.prefix(500)) } }
            HStack {
                Spacer()
                Button(L("Annulla", "Cancel")) { dismiss() }
                Button(L("Salva", "Save")) { Task { await save() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave || saving)
            }
        }
        .padding(Theme.page)
        .frame(width: 420)
    }

    private var itemName: String { item.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The item the entry is for.
    private var known: EntryItem {
        EntryItem.of(typed: item, picked: picked.map { (id: $0.itemId, name: $0.name) },
                     found: answered == itemName ? found.map { (id: $0.itemId, exact: $0.exact) } : nil)
    }

    /// The list under the name, until one is picked.
    private var offered: [ItemPick] {
        picked?.name == itemName ? [] : found
    }

    /// Why its units will not meet the item's others.
    private var apart: String? {
        switch known {
        case .unknown, .known: return nil
        case .several: return L("Più oggetti si chiamano così: scegli quello giusto dalla lista.", "More than one item has this name: pick the right one from the list.")
        case .nobody: return L("Nessun oggetto si chiama così: il movimento resta separato dagli altri acquisti e vendite dell'oggetto.", "No item has this name: the entry stays apart from the item's other purchases and sales.")
        }
    }

    /// The items for the name typed, a moment after the last key.
    private func find() async {
        let name = itemName
        guard picked?.name != name else { return }
        picked = nil
        guard name.count >= 2 else {
            found = []
            return
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        guard !Task.isCancelled else { return }
        let rows = await model.quietCall { try $0.findItems(query: name, limit: 8) }
        guard !Task.isCancelled else { return }
        found = rows ?? []
        answered = rows == nil ? nil : name
    }

    private var canSave: Bool {
        guard let a = amount, !amountUnreadable else { return false }
        return a > 0 && !itemName.isEmpty
    }

    private func save() async {
        guard let a = amount, canSave, !saving else { return }
        saving = true
        defer { saving = false }
        let signed = ["purchase", "vendor_purchase"].contains(kind) ? -a : a
        let k = kind, name = itemName, q = UInt64(quantity)
        let n: String? = note.isEmpty ? nil : note
        let at: Int64? = when.map { Int64($0.timeIntervalSince1970) }
        var id: UInt32?
        if case .known(let i) = known { id = i }
        let itemId = id
        // Not written: the sheet stays, with what was typed.
        guard await model.call({ try $0.addLedgerEntry(characterId: "manual", kind: k, itemName: name, itemId: itemId, quantity: q, amount: signed, at: at, note: n) }) != nil else { return }
        await onSave()
        dismiss()
    }
}

/// The delete button of a ledger row: it appears while the pointer is over
/// it, and asks before deleting (UX rule R11).
private struct RowDeleteButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "trash").foregroundStyle(Color.loss)
        }
        .buttonStyle(.borderless)
        .opacity(hovering ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(L("Elimina questo movimento…", "Delete this entry…"))
        .accessibilityLabel(L("Elimina questo movimento", "Delete this entry"))
    }
}

/// Each recipe crafted in the period: what the app expected when you made
/// it, beside what its units brought once sold.
struct CraftResultsPanel: View {
    let rows: [CraftResultInfo]

    /// What a unit brought against what was expected: the figure, and an
    /// arrow with its words (above or below what was expected), never the
    /// colour alone.
    @ViewBuilder
    static func realised(_ realised: Int64?, expected: Int64?) -> some View {
        if let real = realised, let exp = expected, real != exp {
            let above = real > exp
            let words = above ? L("sopra il previsto", "above expected") : L("sotto il previsto", "below expected")
            (Text(verbatim: above ? "▲ " : "▼ ") + Text(coins: real))
                .monospacedDigit()
                .foregroundStyle(Color.signed(real - exp))
                .help(words)
                .accessibilityLabel(Fmt.coins(real) + ", " + words)
        } else {
            Text(coins: realised).monospacedDigit()
        }
    }

    var body: some View {
        Panel(title: L("Creazioni: previsto e realizzato", "Crafts: expected and realised"), help: L(
            "Previsto: ciò che l'app si aspettava quando hai creato, ai prezzi di quel momento. Realizzato: quanto hanno reso i pezzi venduti, al netto del taglio, meno i reagenti comprati per loro (FIFO). I pezzi non ancora venduti restano fuori finché non si vendono.",
            "Expected: what the app expected when you crafted, at that moment's prices. Realised: what the units sold brought, net of the cut, less the reagents bought for them (FIFO). Units not sold yet stay out until they sell."
        )) {
            VStack(alignment: .leading, spacing: 6) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        Text(L("Ricetta", "Recipe"))
                        Text(L("Venduti", "Sold")).gridColumnAlignment(.trailing)
                        Text(L("Previsto al pezzo", "Expected a unit")).gridColumnAlignment(.trailing)
                        Text(L("Realizzato al pezzo", "Realised a unit")).gridColumnAlignment(.trailing)
                        Text(L("Profitto previsto", "Expected profit")).gridColumnAlignment(.trailing)
                        Text(L("Profitto realizzato", "Realised profit")).gridColumnAlignment(.trailing)
                    }
                    .font(.acCaption.weight(.semibold)).foregroundStyle(Color.muted)
                    ForEach(rows.prefix(12), id: \.spellId) { r in
                        GridRow {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.recipe).lineLimit(1)
                                Text(r.productName).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                            }
                            Text("\(r.unitsSold) / \(r.unitsMade)").monospacedDigit()
                            Text(coins: r.expectedNetPerUnit).monospacedDigit()
                            Self.realised(r.realizedNetPerUnit, expected: r.expectedNetPerUnit)
                            Text(r.expectedProfitOfSold.map { Fmt.signedCoins($0) } ?? "—").monospacedDigit()
                            MoneyText(copper: r.realized, signed: true)
                        }
                    }
                }
            }
        }
    }
}
