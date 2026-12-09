import SwiftUI
import CapitalCore

struct AccountingView: View {
    @EnvironmentObject var model: AppModel
    @State private var days = 30
    @State private var report: ProfitAndLoss?
    @State private var entries: [LedgerLine] = []
    @State private var crafts: [CraftResultInfo] = []
    @State private var showAdd = false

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
            if let r = report {
                TileGrid {
                    MetricTile(title: L("Entrate", "Income"), value: Fmt.gold(r.income), tint: .profit)
                    MetricTile(title: L("Uscite", "Expenses"), value: Fmt.gold(r.expenses), tint: .loss)
                    MetricTile(title: L("Flusso netto", "Net flow"), value: Fmt.gold(r.netCashFlow), tint: Color.signed(r.netCashFlow))
                    MetricTile(title: L("Tagli d'asta pagati", "Auction cuts paid"), value: Fmt.gold(r.feesPaid))
                    MetricTile(title: L("Profitto realizzato (FIFO)", "Realised profit (FIFO)"), value: Fmt.gold(r.realizedProfit),
                               detail: r.unitsWithoutCost > 0
                                   ? L("\(r.unitsWithoutCost) pezzi venduti senza costo noto", "\(r.unitsWithoutCost) units sold with no known cost")
                                   : L("acquisti e creazioni al loro costo", "purchases and crafts at their cost"),
                               tint: Color.signed(r.realizedProfit))
                }
                .padding(.horizontal, 10)
            }
            if !crafts.isEmpty {
                CraftResultsPanel(rows: crafts).padding(.horizontal, 10).padding(.top, 10)
            }
            Table(entries) {
                TableColumn(L("Data", "Date")) { e in Text(Fmt.date(e.at)) }.width(150)
                TableColumn(L("Tipo", "Type")) { e in Text(kind(e.kind)) }.width(110)
                TableColumn(L("Oggetto", "Item")) { e in Text(e.itemName) }
                TableColumn(L("Qtà", "Qty")) { e in Text("\(e.quantity)").numeric() }.width(50)
                TableColumn(L("Importo", "Amount")) { e in MoneyText(copper: e.amount, signed: true) }
                TableColumn(L("Taglio", "Cut")) { e in Text(e.fee > 0 ? Fmt.money(e.fee) : "").numeric() }
                TableColumn(L("Controparte", "Counterparty")) { e in
                    // The invoice does not always name the buyer (commodities
                    // sold to several players, for one).
                    Text(e.counterparty ?? L("non indicato", "not given")).foregroundStyle(e.counterparty == nil ? Color.secondary.opacity(0.6) : Color.secondary)
                        .help(e.counterparty == nil ? L("La fattura del gioco non riporta sempre l'acquirente, per esempio quando una merce va a più compratori.", "The game's invoice does not always name the buyer, for instance when a commodity goes to several buyers.") : "")
                }
                TableColumn("") { e in
                    Button { Task { _ = await model.call { try $0.deleteLedgerEntry(id: e.id) }; await load() } } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                }
                .width(30)
            }
            .padding(10)
            Text(L("Le vendite e gli acquisti all'asta arrivano dalle fatture nella posta in gioco (apri la cassetta postale con l'addon attivo). Il profitto per oggetto usa il costo FIFO degli acquisti registrati; un oggetto creato costa i reagenti che ha consumato (l'addon conta le creazioni dalla versione 0.6). Ciò che hai raccolto da te non ha costo.",
                   "Auction sales and purchases come from the invoices in your in-game mailbox (open the mailbox with the addon enabled). Per-item profit uses the FIFO cost of recorded purchases; a crafted item costs the reagents it used up (the addon counts crafts from version 0.6). What you gathered yourself has no cost."))
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.bottom, 10)
        }
        .sheet(isPresented: $showAdd) { AddEntrySheet { await load() }.environmentObject(model) }
        .task(id: "\(model.revision)|\(days)") { await load() }
    }

    private func kind(_ k: String) -> String {
        switch k {
        case "sale": return L("Vendita", "Sale")
        case "purchase": return L("Acquisto", "Purchase")
        case "deposit_lost": return L("Deposito perso", "Deposit lost")
        case "vendor_purchase": return L("Acquisto mercante", "Vendor purchase")
        case "vendor_sale": return L("Vendita mercante", "Vendor sale")
        case "crafted": return L("Creato", "Crafted")
        default: return L("Altro", "Other")
        }
    }

    private func load() async {
        let to = Int64(Date().timeIntervalSince1970)
        let from = to - Int64(days) * 86_400
        report = await model.call { try $0.profitAndLoss(from: from, to: to) }
        entries = await model.call { try $0.ledgerEntries(from: from, to: to) } ?? []
        crafts = await model.quietCall { try $0.craftResults(from: from, to: to) } ?? []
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
    @State private var note = ""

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
            Stepper(L("Quantità: \(quantity)", "Quantity: \(quantity)"), value: $quantity, in: 1...10_000)
            MoneyField(title: L("Importo (es. 12g 50s)", "Amount (e.g. 12g 50s)"), copper: $amount)
            TextField(L("Nota", "Note"), text: $note)
            HStack {
                Spacer()
                Button(L("Annulla", "Cancel")) { dismiss() }
                Button(L("Salva", "Save")) {
                    Task {
                        guard let a = amount, a > 0, !item.isEmpty else { return }
                        let signed = ["purchase", "vendor_purchase"].contains(kind) ? -a : a
                        let k = kind, name = item, q = UInt64(quantity), n = note.isEmpty ? nil : note
                        _ = await model.call { try $0.addLedgerEntry(characterId: "manual", kind: k, itemName: name, itemId: nil, quantity: q, amount: signed, note: n) }
                        await onSave()
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Theme.page)
        .frame(width: 420)
    }
}

/// Each recipe crafted in the period: what the app expected when you made
/// it, beside what its units brought once sold.
struct CraftResultsPanel: View {
    let rows: [CraftResultInfo]

    var body: some View {
        Panel(title: L("Creazioni: previsto e realizzato", "Crafts: expected and realised")) {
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
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(rows.prefix(12), id: \.spellId) { r in
                        GridRow {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.recipe).lineLimit(1)
                                Text(r.productName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Text("\(r.unitsSold) / \(r.unitsMade)").monospacedDigit()
                            Text(coins: r.expectedNetPerUnit).monospacedDigit()
                            Text(coins: r.realizedNetPerUnit).monospacedDigit()
                                .foregroundStyle(r.realizedNetPerUnit.flatMap { real in r.expectedNetPerUnit.map { Color.signed(real - $0) } } ?? Color.primary)
                            Text(r.expectedProfitOfSold.map { ($0 > 0 ? "+" : "") + Fmt.money($0) } ?? "—").monospacedDigit()
                            MoneyText(copper: r.realized, signed: true)
                        }
                    }
                }
                Text(L(
                    "Previsto: ciò che l'app si aspettava quando hai creato, ai prezzi di quel momento. Realizzato: quanto hanno reso i pezzi venduti, al netto del taglio, meno i reagenti comprati per loro (FIFO). I pezzi non ancora venduti restano fuori finché non si vendono.",
                    "Expected: what the app expected when you crafted, at that moment's prices. Realised: what the units sold brought, net of the cut, less the reagents bought for them (FIFO). Units not sold yet stay out until they sell."
                ))
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
