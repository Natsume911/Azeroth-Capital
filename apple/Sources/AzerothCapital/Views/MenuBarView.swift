import AppKit
import SwiftUI
import CapitalCore

/// The menu bar's panel, the page to read while playing: the next move with
/// its gold and where in the game, whether the addon has something new to
/// load, the net worth, the first alerts, the prices' age and when they are
/// asked for next. A click on the move opens Today. The plan is the one
/// Today worked out last; only when there is none for these data is it
/// asked for here.
struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var plan: TodayPlanInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Azeroth Capital").font(.acHeadline)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
            }
            Text(Fmt.market(model.market)).font(.acCaption.monospaced()).foregroundStyle(Color.muted)
            nextMove
            addonLine
            if let d = model.dashboard {
                // Without a character there is no net worth to show, not one
                // of zero.
                if Start.hasCharacter(d) {
                    HStack {
                        MetricTile(title: L("Patrimonio", "Net worth"), copper: d.gold + d.goodsMarketValue, tint: .gold)
                        MetricTile(title: L("Flusso 7 gg", "7-day flow"), copper: d.netFlow7d, signed: true, tint: Color.signed(d.netFlow7d))
                    }
                }
                ForEach(d.alerts.prefix(3)) { a in
                    Label(a.title, systemImage: "bell").font(.acCaption).lineLimit(1).help(a.title)
                }
                if d.snapshotAt != nil {
                    TimelineView(.periodic(from: Date(), by: 30)) { _ in
                        Text(pricesLine(d)).font(.acCaption2).foregroundStyle(Color.muted)
                    }
                }
            }
            // What a refresh from here came to (its errors too: no dialog).
            if !model.status.isEmpty {
                Text(model.status).font(.acCaption2).foregroundStyle(Color.muted).lineLimit(2).help(model.status)
            }
            Divider()
            HStack {
                Button(L("Aggiorna", "Refresh")) {
                    Task { await EngineClient.$background.withValue(true) { await model.refresh(force: true) } }
                }
                .disabled(model.busy)
                Button(L("Apri", "Open")) { openMain() }
                Spacer()
                Button(L("Esci", "Quit")) { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 340)
        .task(id: model.answersKey) { await loadPlan() }
        .onChange(of: model.marketKey) { plan = nil }
    }

    // ----------------------------------------------------------- next move

    /// Today's plan for these data when Today has it, else the last known.
    private var shownPlan: TodayPlanInfo? {
        model.keptAnswers["plan|" + model.answersKey] as? TodayPlanInfo ?? plan
    }

    @ViewBuilder
    private var nextMove: some View {
        if model.shownStage == .connect {
            move(L("Collega il gioco", "Connect the game"))
        } else if let need = Start.setupNeed(model.startFacts) {
            move(TodayView.needTitle(need))
        } else if let t = shownPlan {
            if let l = TodayView.nextLine(t) {
                move(t.nextText ?? TodayView.moveWhat(l), gold: TodayView.lineValue(l), place: TodayView.moveWhere(l))
            } else if !t.lines.isEmpty {
                move(L("Oggi nessuna mossa senza dubbi", "No move without doubts today"))
            }
        }
    }

    private func move(_ what: String, gold: Int64? = nil, place: String? = nil) -> some View {
        Button {
            model.go(to: .today)
            openMain()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L("Prossima mossa", "Next move")).font(.acCaption.weight(.semibold)).foregroundStyle(Color.gold)
                    Spacer()
                    if let gold {
                        Text(Fmt.aboutAmount(gold, signed: true)).font(.acCallout.weight(.semibold).monospacedDigit()).foregroundStyle(Color.signed(gold))
                    }
                }
                Text(what).font(.acCallout.weight(.medium)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                if let place {
                    Text(place).font(.acCaption).foregroundStyle(Color.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.gold.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("Apri Oggi", "Open Today"))
    }

    /// What the game has to load: a restart (then /reload is not enough), or
    /// the data written for the addon.
    @ViewBuilder
    private var addonLine: some View {
        if model.demoMode {
            EmptyView()
        } else if model.gameRestartNeeded, Start.hasCharacter(model.dashboard) {
            Label(L("Addon aggiornato con file nuovi: chiudi e riapri WoW.", "Addon updated with new files: quit and restart WoW."), systemImage: "arrow.clockwise.circle.fill")
                .font(.acCaption)
        } else if model.addonReadyAt != nil {
            Label(L("Dati per l'addon pronti: /reload in gioco.", "Data for the addon ready: /reload in game."), systemImage: "paperplane.fill")
                .font(.acCaption)
        }
    }

    private func pricesLine(_ d: Dashboard) -> String {
        let age = L("Prezzi ", "Prices ") + Fmt.age(d.snapshotAt)
        guard let next = model.nextRefreshAt else { return age }
        let at = Int64(max(next, Date()).timeIntervalSince1970)
        return age + " · " + Lf("Prossimo aggiornamento: {next_allowed_at}", "Next update: {next_allowed_at}", ["next_allowed_at": Fmt.until(at)])
    }

    private func loadPlan() async {
        let key = "plan|" + model.answersKey
        if let kept = model.keptAnswers[key] as? TodayPlanInfo {
            plan = kept
            return
        }
        guard Start.pricesStep(model.startFacts) == .arrived, Start.hasCharacter(model.dashboard) else { return }
        let market = model.market
        let character = model.craftingCharacter
        let answer = await model.quietCall { try $0.todayPlan(market: market, characterId: character) }
        guard !Task.isCancelled, let answer else { return }
        plan = answer
        model.keepAnswer(key, answer)
    }

    /// The app's window, in front: the one there is (behind the game, or in
    /// the Dock), a new one only when it was closed.
    private func openMain() {
        let open = NSApp.windows.first { w in
            w.canBecomeMain && !(w is NSPanel) && w.sheetParent == nil && (w.isVisible || w.isMiniaturized || NSApp.isHidden)
        }
        if let open {
            if open.isMiniaturized { open.deminiaturize(nil) }
            open.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}
