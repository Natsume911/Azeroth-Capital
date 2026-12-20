import SwiftUI
import CapitalCore

// A goal that is a choice, not a typed number: a profession of a character
// at 300. The engine derives the gold it asks from the path to 300 at
// today's prices (the next stretch, up to the next rank) and funds it in
// stages: what can be sold first, the earning phase with its chance and
// date, then the purchase, the crafts, the rank and its requirement. Shown
// in Today's goal panel (TodayView.swift); the Windows app's GoalPlan.tsx
// shows the same.

extension AppModel {
    /// Sets the goal to a profession of a character at 300 by `deadline`
    /// (the end of the chosen day). The gold goal goes first, the same way
    /// as `setGoal` (one goal at a time). False when the engine refused it.
    @discardableResult
    func setProfessionGoal(_ choice: GoalChoiceInfo, deadline: Int64) async -> Bool {
        guard await setGoal(nil, deadline: nil), let client else { return false }
        do {
            try await client.run { try $0.setProfessionGoal(characterId: choice.characterId, profession: choice.profession, deadline: deadline) }
        } catch {
            report(error, doing: "settings")
            return false
        }
        revision += 1
        return true
    }
}

extension GoalChoiceInfo {
    /// Its key in the picker.
    var key: String { characterId + "|" + profession }

    /// `Liraen · Incantamento 213 → 300 · prossimo tratto 16g`.
    var pickerLabel: String {
        guard let next = nextGold else { return label }
        return label + " · " + L("prossimo tratto", "next stretch") + " " + Fmt.coins(next)
    }
}

/// The body of a profession goal: the derived gold, the capital rule's
/// sentence, the phases in order, the notes.
struct GoalPlanBody: View {
    @EnvironmentObject var model: AppModel
    let plan: GoalPlanInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(plan.headline).font(.acTitle3.weight(.semibold)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if !plan.sentence.isEmpty {
                Text(plan.sentence).font(.acCallout).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(plan.phases.enumerated()), id: \.offset) { i, ph in
                phase(ph, n: i + 1)
            }
            if !plan.notes.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(plan.notes.enumerated()), id: \.offset) { _, note in
                        Text(note).font(.acCaption).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Button(L("Apri il percorso", "Open the path")) { model.openPath(characterId: plan.characterId, profession: plan.profession) }
                .buttonStyle(GoldLink())
                .font(.acCallout)
        }
    }

    /// One phase: its number, title, gold (a purchase), whether it can be
    /// done now, the earning phase's chance, and its detail.
    private func phase(_ ph: GoalPhaseInfo, n: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n).").font(.acCaption.monospacedDigit()).foregroundStyle(Color.muted).frame(minWidth: 18, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(ph.title).font(.acCallout.weight(.medium)).textSelection(.enabled)
                    if ph.gold > 0 && ph.kind != "earn" && ph.kind != "sell" {
                        MoneyText(copper: ph.gold).font(.acCallout)
                    }
                    if ph.now {
                        Chip(text: L("si fa ora", "doable now"), color: .profit)
                    }
                    if ph.kind == "earn", let earn = plan.earn, earn.odds == "odds", !earn.headline.isEmpty {
                        Chip(text: earn.headline, color: GoalPanel.headlineColor(ph.word))
                    }
                }
                if !ph.detail.isEmpty {
                    Text(ph.detail).font(.acCaption).foregroundStyle(Color.muted).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// What the goal panel's "?" says of a profession goal.
    static var help: String {
        L("L'obiettivo in oro di una professione non si scrive: viene dal percorso a 300 ai prezzi di oggi. Il prossimo tratto (fino al prossimo rango) chiede l'oro da tenere da parte per i materiali, le ricette e il rango; con l'oro meno la riserva, se non basta, la fase di guadagno dice quanto guadagnare, con la probabilità e la data dalle tue giornate. Nessun passo che si fa ora costa più di quanto puoi spendere.",
          "A profession's gold target is not typed: it comes from the path to 300 at today's prices. The next stretch (up to the next rank) asks the gold to keep aside for its materials, recipes and rank; with the gold less the reserve, when that is not enough, the earning phase says how much to earn, with the chance and the date from your own days. No step doable now costs more than what you can spend.")
    }
}
