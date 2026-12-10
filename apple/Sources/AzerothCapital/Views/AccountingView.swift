import SwiftUI
import CapitalCore

struct AccountingView: View {
    @EnvironmentObject var model: AppModel
    @State private var days = 30
    @State private var report: ProfitAndLoss?
    @State private var entries: [LedgerLine] = []
    @State private var crafts: [CraftResultInfo] = []
    @State private var showAdd = false
    /// The ledger entry whose deletion is being confirmed.
    @State private var deleting: LedgerLine?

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
            if let r = report {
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
                               badge: r.unitsWithoutCost > 0 ? L("\(Fmt.int(r.unitsWithoutCost)) pz senza costo", "\(Fmt.int(r.unitsWithoutCost)) units without cost") : nil)
                }
                .padding(.horizontal, 10)
            }
            if !crafts.isEmpty {
                CraftResultsPanel(rows: crafts).padding(.horizontal, 10).padding(.top, 10)
            }
            ledger
                .padding(10)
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

    /// The ledger. The counterparty column shows only when some entry names
    /// one (the game's invoices often do not).
    @ViewBuilder
    private var ledger: some View {
        if entries.contains(where: { $0.counterparty != nil }) {
            Table(entries) {
                TableColumn(L("Data", "Date")) { e in Text(Fmt.date(e.at)) }.width(150)
                TableColumn(L("Tipo", "Type")) { e in Text(kind(e.kind)) }.width(110)
                TableColumn(L("Oggetto", "Item")) { e in Text(e.itemName) }
                TableColumn(L("Qtà", "Qty")) { e in Text(Fmt.int(e.quantity)).numeric() }.width(50)
                TableColumn(L("Importo", "Amount")) { e in MoneyText(copper: e.amount, signed: true) }
                TableColumn(L("Taglio", "Cut")) { e in Text(coins: e.fee > 0 ? e.fee : nil).numeric() }
                TableColumn(L("Controparte", "Counterparty")) { e in
                    // The invoice does not always name the buyer (commodities
                    // sold to several players, for one).
                    Text(e.counterparty ?? "—").foregroundStyle(.secondary)
                        .help(e.counterparty == nil ? L("La fattura del gioco non riporta sempre l'acquirente, per esempio quando una merce va a più compratori.", "The game's invoice does not always name the buyer, for instance when a commodity goes to several buyers.") : "")
                }
                TableColumn("") { e in RowDeleteButton { deleting = e } }.width(30)
            }
        } else {
            Table(entries) {
                TableColumn(L("Data", "Date")) { e in Text(Fmt.date(e.at)) }.width(150)
                TableColumn(L("Tipo", "Type")) { e in Text(kind(e.kind)) }.width(110)
                TableColumn(L("Oggetto", "Item")) { e in Text(e.itemName) }
                TableColumn(L("Qtà", "Qty")) { e in Text(Fmt.int(e.quantity)).numeric() }.width(50)
                TableColumn(L("Importo", "Amount")) { e in MoneyText(copper: e.amount, signed: true) }
                TableColumn(L("Taglio", "Cut")) { e in Text(coins: e.fee > 0 ? e.fee : nil).numeric() }
                TableColumn("") { e in RowDeleteButton { deleting = e } }.width(30)
            }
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
                            Text(r.expectedProfitOfSold.map { Fmt.signedCoins($0) } ?? "—").monospacedDigit()
                            MoneyText(copper: r.realized, signed: true)
                        }
                    }
                }
            }
        }
    }
}
