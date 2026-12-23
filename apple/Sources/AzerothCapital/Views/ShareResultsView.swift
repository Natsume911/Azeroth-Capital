import CapitalCore
import SwiftUI

/// Sharing results: the question on Today (a card in the page, never a
/// window over it), its switch in Settings › Data, and the words about what
/// leaves the computer, said the same everywhere. Nothing is sent before a
/// yes; the engine makes the card and sends it. When the question may be put
/// is `Start.asksToShare`. The Windows app's ShareResults.tsx is the same.
enum ShareResults {
    /// What leaves the computer, in one line.
    static var title: String { L("Nulla esce dal tuo computer senza il tuo sì", "Nothing leaves your computer unless you say yes") }

    /// What that means, for a "?" or a note.
    static var lines: [String] {
        [
            L("L'app scarica prezzi, aggiornamenti e dati di gioco: in quelle richieste non c'è niente di tuo.",
              "The app downloads prices, updates and game data: those requests carry nothing of yours."),
            L("Qualcosa di tuo esce solo dove lo accendi tu: l'account Battle.net che colleghi, le notifiche che imposti, i risultati che scegli di condividere.",
              "Something of yours goes out only where you switch it on: the Battle.net account you link, the notifications you set up, the results you choose to share."),
        ]
    }

    /// What a yes sends, in one sentence.
    static var whatIsSent: String {
        L("Una volta al giorno l'app manda com'è andata rispetto a quanto aveva detto (farming, vendite, obiettivo), con la regione, il tipo di casa e il livello a fasce di cinque. Mai nomi, reame o l'oro che possiedi.",
          "Once a day the app sends how things went against what it had said (farming, sales, the goal), with the region, the kind of house and the level in bands of five. Never names, the realm or the gold you own.")
    }

    /// Whether Today puts the question now (`Start.asksToShare`). The
    /// player's results are looked for only when it could be put.
    @MainActor
    static func asks(_ model: AppModel) async -> Bool {
        let status = await model.quietCall { try $0.shareStatus() }
        guard let s = status, s.open, !s.asked, !model.demoMode else { return false }
        return Start.asksToShare(s, demo: model.demoMode, own: await ownResults(model))
    }

    /// The player's results in the app: a sale, a goal or a farming session,
    /// the cheapest answers first.
    @MainActor
    private static func ownResults(_ model: AppModel) async -> Start.OwnResults {
        let now = Int64(Date().timeIntervalSince1970)
        let from = now - 400 * 86_400
        let entries = await model.quietCall { try $0.ledgerEntries(from: from, to: now) } ?? []
        let sales = entries.filter { $0.kind == "sale" }.count
        if sales > 0 { return Start.OwnResults(sales: sales) }
        let goal: GoldGoalInfo? = await model.quietCall { try $0.goal() } ?? nil
        if goal != nil { return Start.OwnResults(goal: true) }
        let market = model.market
        let steps = await model.quietCall { try $0.zeroGoalSteps(market: market, characterId: nil, n: 1) } ?? []
        if !steps.isEmpty { return Start.OwnResults(goal: true) }
        let farm = await model.quietCall { try $0.farmIndex(market: market, characterId: nil) }
        return Start.OwnResults(sessions: Int(farm?.sessionCount ?? 0))
    }
}

/// The question, once: what it is for, what is sent, two equal answers.
/// Today shows it when `ShareResults.asks` says so; never again after one of
/// them.
struct ShareCard: View {
    @EnvironmentObject var model: AppModel
    let onAnswer: () -> Void
    @State private var sent = false

    private var words: String {
        [
            L("I risultati veri dei giocatori servono a controllare e correggere i consigli, per tutti.", "Players' real results are what the advice is checked and corrected with, for everyone."),
            ShareResults.whatIsSent,
            L("Lo spegni quando vuoi, e puoi far cancellare tutto.", "You can switch it off at any time, and have everything deleted."),
        ].joined(separator: " ")
    }

    var body: some View {
        Panel(title: L("Condividi i tuoi risultati?", "Share your results?")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(words).font(.acCallout).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    // Two answers of the same weight: neither is the gold one.
                    answerButton(L("Condividi i miei risultati", "Share my results"), yes: true)
                    answerButton(L("No, grazie", "No, thanks"), yes: false)
                    Button(L("Vedi cosa viene mandato", "See what is sent")) { sent = true }.buttonStyle(GoldLink())
                }
            }
        }
        .sheet(isPresented: $sent) { SentSheet().environmentObject(model) }
    }

    private func answerButton(_ title: String, yes: Bool) -> some View {
        Button {
            Task { await answer(yes) }
        } label: {
            Text(title).frame(width: 200)
        }
        .buttonStyle(.bordered)
    }

    private func answer(_ yes: Bool) async {
        guard await model.call({ try $0.shareAnswer(yes: yes) }) != nil else { return }
        model.status = yes
            ? L("Grazie. Lo spegni quando vuoi in Impostazioni › Dati.", "Thank you. You can switch it off in Settings › Data.")
            : L("Va bene, non lo chiederemo più.", "All right, we will not ask again.")
        onAnswer()
    }
}

/// Exactly what is sent, readable.
struct SentSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var text: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Cosa viene mandato", "What is sent")).font(.acTitle3.weight(.semibold))
            Text(ShareResults.whatIsSent).font(.acCallout).fixedSize(horizontal: false, vertical: true)
            if let text {
                ScrollView {
                    Text(text)
                        .font(.acCaption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 360)
                .background(Color.well, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                ProgressView().controlSize(.small)
            }
            HStack {
                Spacer()
                Button(L("Chiudi", "Close")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .task { text = await model.call { try $0.sharePreview() } ?? "—" }
    }
}

/// Settings › Data: the switch, what is sent, stop and delete.
struct ShareGroup: View {
    @EnvironmentObject var model: AppModel
    @State private var status: ShareStatus?
    @State private var sent = false
    @State private var asking = false

    /// The site takes results, or the player shares already (switching off
    /// always works).
    private var usable: Bool {
        guard let s = status, !model.demoMode else { return false }
        return s.open || s.on
    }

    private var help: String {
        let words: [String] = [ShareResults.title + "."] + ShareResults.lines + [ShareResults.whatIsSent]
        return words.joined(separator: "\n\n")
    }

    private var helper: String {
        if model.demoMode { return L("Non disponibile nella demo.", "Not available in the demo.") }
        guard let s = status, s.open else {
            return status?.on == true
                ? L("Il sito al momento non prende risultati: non viene mandato niente.", "The site is not taking results at the moment: nothing is sent.")
                : L("Non ancora disponibile: non viene mandato niente.", "Not available yet: nothing is sent.")
        }
        if !s.on { return L("Spento: non viene mandato niente.", "Off: nothing is sent.") }
        guard let at = s.lastSent else { return L("Il primo invio parte entro un giorno.", "The first one goes within a day.") }
        return Lf("Ultimo invio: {age}.", "Last sent: {age}.", ["age": Fmt.age(at)])
    }

    var body: some View {
        SettingsGroup(L("I tuoi risultati", "Your results"), help: help) {
            SettingRow(L("Condividi i miei risultati", "Share my results"), helper: helper) {
                Toggle("", isOn: Binding(get: { status?.on ?? false }, set: { on in change { try $0.shareAnswer(yes: on) } }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(!usable)
            }
            .task(id: "\(model.revision)|\(model.demoMode)") { await load() }
            if usable {
                SettingRow(L("Cosa viene mandato", "What is sent"), helper: L("Il testo esatto, prima di dire di sì.", "The exact text, before you say yes.")) {
                    Button(L("Vedi cosa viene mandato", "See what is sent")) { sent = true }
                        .sheet(isPresented: $sent) { SentSheet().environmentObject(model) }
                }
            }
            if let s = status, !model.demoMode, s.on || s.cards > 0 {
                SettingRow(L("Ferma e cancella", "Stop and delete"),
                           helper: L("Spegne la condivisione e chiede al sito di cancellare quello che hai mandato.", "Turns sharing off and asks the site to delete what you sent.")) {
                    Button(L("Ferma e cancella i miei risultati", "Stop and delete my results")) { asking = true }
                        .buttonStyle(DangerTextButtonStyle())
                        .alert(L("Fermare e cancellare i tuoi risultati?", "Stop and delete your results?"), isPresented: $asking) {
                            Button(L("Annulla", "Cancel"), role: .cancel) {}
                            Button(L("Ferma e cancella i miei risultati", "Stop and delete my results"), role: .destructive) { change { try $0.shareDelete() } }
                        } message: {
                            Text(L("Non viene mandato più niente e il sito cancella quello che ha ricevuto da te. I dati sul tuo computer restano.",
                                   "Nothing more is sent and the site deletes what it received from you. The data on your computer stay."))
                        }
                }
            }
        }
    }

    private func load() async {
        status = await model.quietCall { try $0.shareStatus() }
    }

    private func change(_ work: @escaping (AzerothEngine) throws -> Void) {
        Task {
            _ = await model.call(work)
            await load()
        }
    }
}
