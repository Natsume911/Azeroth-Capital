import CapitalCore
import SwiftUI

/// Before the first character: one card that connects the game, with one
/// button and where each step stands, and what the prices alone already say
/// (the most traded items, today's big moves). Shown by Today and by the
/// Overview in place of the figures that need a character. The rules (when,
/// which button) are in Support/Start.swift. The Windows app's Connect.tsx
/// is the same.
struct ConnectCard: View {
    @EnvironmentObject var model: AppModel
    @State private var working = false

    var body: some View {
        let facts = model.startFacts
        let step = Start.connectStep(facts)
        let prices = Start.pricesStep(facts)
        Panel(title: L("Collega il gioco", "Connect the game")) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 24) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("Cosa fare oggi, con il tuo personaggio", "What to do today, with your character"))
                            .font(.acTitle2.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(L("L'addon legge oro, borse, banca, ricette e aste dei tuoi personaggi: da lì l'app sa cosa ti conviene comprare, creare e vendere. In gioco ogni acquisto e ogni asta resta un tuo clic.",
                               "The addon reads your characters' gold, bags, bank, recipes and auctions: from them the app knows what pays for you to buy, craft and sell. In game every purchase and every auction stays your own click."))
                            .font(.acCallout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    if step == .connect {
                        mainButton(L("Collega", "Connect")) { await model.connectGame() }
                    } else if step == .read {
                        mainButton(L("Leggi il gioco", "Read the game")) { await model.importFromGame() }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    pricesRow(prices)
                    ConnectRow(standing: step == .connect ? .now : .done,
                               title: step == .connect ? L("L'addon nel gioco", "The addon in the game") : L("L'addon è nel gioco", "The addon is in the game"),
                               detail: step == .connect ? addonDetail : nil)
                    ConnectRow(standing: step == .connect ? .later : .now,
                               busy: step == .wait,
                               title: L("Il tuo personaggio", "Your character"),
                               detail: step == .connect ? nil : characterDetail(step),
                               help: step == .connect ? nil : Self.trouble)
                }
            }
        }
    }

    private func mainButton(_ title: String, _ run: @escaping () async -> Void) -> some View {
        Button {
            Task {
                working = true
                await run()
                working = false
            }
        } label: {
            HStack(spacing: 8) {
                if working { ProgressView().controlSize(.small) }
                Text(title).fontWeight(.semibold)
            }
            .padding(.horizontal, 10)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .disabled(working)
        .fixedSize()
    }

    @ViewBuilder
    private func pricesRow(_ prices: Start.PricesStep) -> some View {
        switch prices {
        case .arrived:
            let n = Fmt.int(Int(model.dashboard?.quoteCount ?? 0))
            ConnectRow(standing: .done,
                       title: Lf("{n} prezzi della tua casa d'aste, {age}", "{n} prices of your auction house, {age}", ["n": n, "age": Fmt.age(model.dashboard?.snapshotAt)]))
        case .coming:
            ConnectRow(standing: .now, busy: true,
                       title: L("I prezzi stanno arrivando", "The prices are on their way"),
                       detail: L("La prima volta ci vuole qualche secondo.", "The first time it takes a few seconds."))
        case .missing:
            // Counted down while the page is open.
            TimelineView(.periodic(from: Date(), by: 30)) { _ in missingPrices }
        }
    }

    /// The download failed: when the app asks again by itself. Right after a
    /// failure the price service is given five minutes, and a button would
    /// do nothing.
    private var missingPrices: some View {
        let next = model.nextRefreshAt
        let wait = next.map { $0.timeIntervalSinceNow } ?? 0
        return HStack(spacing: 8) {
            ConnectRow(standing: .now, title: L("Prezzi non scaricati", "Prices not downloaded"),
                       detail: next.map { Lf("L'app riprova da sola {when}", "The app tries again by itself {when}", ["when": Fmt.until(Int64($0.timeIntervalSince1970))]) })
            if next == nil || wait > RefreshClock.firstRetry {
                Button(L("Riprova", "Try again")) { Task { await model.refresh(force: true) } }
                    .controlSize(.small)
            }
        }
    }

    private var addonDetail: String {
        if model.folderAway {
            return L("La cartella del gioco non c'è più: collega il suo disco, o «Collega» te la chiede di nuovo.", "The game's folder is gone: connect its disk, or “Connect” asks you for it again.")
        }
        return model.wowFolder != nil
            ? L("La cartella del gioco è scelta: «Collega» ci mette l'addon.", "The game's folder is chosen: “Connect” puts the addon in it.")
            : L("«Collega» ti chiede la cartella World of Warcraft e ci mette l'addon.", "“Connect” asks you for the World of Warcraft folder and puts the addon in it.")
    }

    private func characterDetail(_ step: Start.ConnectStep) -> String {
        L("Apri WoW (se è già aperto, chiudilo e riaprilo), entra con un personaggio e scrivi /reload.", "Open WoW (if it is already open, close it and open it again), log in with a character and type /reload.")
            + " "
            + (step == .wait ? L("Questa pagina si aggiorna da sola.", "This page updates by itself.") : L("Poi premi «Leggi il gioco».", "Then press “Read the game”."))
    }

    private static var trouble: String {
        [
            L("Nella schermata dei personaggi, AddOns: Azeroth Capital dev'essere attivo.", "On the character screen, AddOns: Azeroth Capital must be on."),
            L("Il gioco salva su disco solo con /reload o quando esci: l'app legge lì.", "The game saves to disk only at /reload or when you log out: that is what the app reads."),
            L("Apri anche banca, posta e professioni, poi /reload: il piano conta tutto quello che hai.", "Open the bank, the mailbox and your professions too, then /reload: the plan counts everything you have."),
        ].joined(separator: "\n\n")
    }
}

/// Where a step of the card stands.
private enum StepStanding {
    case done, now, later
}

/// One step of the card: done, under way (turning) or still to come, with
/// what it means now.
private struct ConnectRow: View {
    let standing: StepStanding
    var busy = false
    let title: String
    var detail: String? = nil
    var help: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            mark.frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .fontWeight(standing == .now ? .medium : .regular)
                    .foregroundStyle(standing == .later ? Color.muted : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    HStack(alignment: .center, spacing: 2) {
                        Text(detail).font(.acCaption).foregroundStyle(Color.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        if let help { HelpTip(help, label: L("Se non succede niente", "If nothing happens")) }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var mark: some View {
        if standing == .done {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.profit)
        } else if busy {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: "circle").foregroundStyle(Color.muted)
        }
    }
}

/// What the prices alone say: the items the most gold changes hands for in a
/// day, and the big moves among the first 200 of them; each opens on Market.
struct PricesAlone: View {
    @EnvironmentObject var model: AppModel
    /// The items among which the day's big moves are looked for: those the
    /// most gold changes hands for. Nil: not in yet.
    @State private var rows: [MarketRow]?
    static let movesAmong: UInt32 = 200

    /// Which moves are listed and which are not (`Start.bigMoves`).
    static var movesHelp: String {
        L("I prezzi cambiati di più in 24 ore, fra i 200 oggetti per cui passa più oro su questa casa d'aste. Con meno di 20 aste in vendita, o oltre +200% e −90%, il prezzo lo fa una sola inserzione: quelli non ci sono.",
          "The prices that changed the most in 24 hours, among the 200 items the most gold changes hands for on this auction house. With fewer than 20 auctions on sale, or beyond +200% and −90%, a single listing makes the price: those are left out.")
    }

    private var ready: Bool { (model.dashboard?.quoteCount ?? 0) > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if ready {
                if let rows {
                    if !rows.isEmpty { panels(rows) }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: "\(model.revision)|\(model.market.house)|\(ready)") { await load() }
    }

    private func load() async {
        guard ready else { return }
        let market = model.market
        let limit = Self.movesAmong
        let table = await model.quietCall { try $0.marketTable(market: market, query: "", sort: "turnover", limit: limit, category: "", liquidOnly: true) }
        rows = table?.rows ?? rows ?? []
    }

    private func panels(_ rows: [MarketRow]) -> some View {
        let moves = Start.bigMoves(rows, 3)
        // Side by side when each has room for a name, else one under the other.
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: Theme.gap, alignment: .top)], alignment: .leading, spacing: Theme.gap) {
            Panel(title: L("I più scambiati", "The most traded"),
                  help: L("Gli oggetti per cui passa più oro in un giorno su questa casa d'aste: prezzo per unità vendute al giorno.",
                          "The items the most gold changes hands for in a day on this auction house: price times units sold a day."),
                  trailing: AnyView(Button(L("Apri Mercato", "Open Market")) { model.go(to: .market) }.buttonStyle(GoldLink()))) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows.prefix(6), id: \.itemId) { r in
                        priceRow(r) { Text(Fmt.salesLine(r.soldPerDay)).font(.acCaption).foregroundStyle(Color.muted) }
                    }
                }
            }
            if !moves.isEmpty {
                Panel(title: L("I grandi movimenti di oggi", "Today's big moves"),
                      help: Self.movesHelp) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(moves, id: \.itemId) { r in
                            priceRow(r) { Text(Fmt.percent(r.change24h, digits: 0)).monospacedDigit().foregroundStyle(Color.signed(r.change24h)) }
                        }
                    }
                }
            }
        }
    }

    private func priceRow<Side: View>(_ r: MarketRow, @ViewBuilder side: () -> Side) -> some View {
        Button { model.openItem(r.itemId, name: r.name) } label: {
            HStack(spacing: 8) {
                ItemIcon(icon: r.icon, quality: r.quality, size: 20)
                Text(r.name).lineLimit(1)
                Spacer(minLength: 6)
                Text(coins: r.marketValue).monospacedDigit().lineLimit(1).fixedSize()
                side().lineLimit(1).fixedSize().frame(minWidth: 54, alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(r.name)
    }
}
