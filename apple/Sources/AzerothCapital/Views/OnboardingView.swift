import AppKit
import SwiftUI
import CapitalCore

/// First launch: language, market, data source and the terms of the data
/// providers, which the user must acknowledge before any download.
struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    // A language the pickers offer (never the pseudo-locale a test forces).
    @State private var language = Lang.forced == nil ? Lang.current : Lang.system
    @State private var region = "eu"
    @State private var ruleset = "normal"
    @State private var house = "alliance"
    @State private var accepted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                BrandMark().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("AZEROTH CAPITAL").font(Theme.brand(28)).tracking(3).foregroundStyle(Color.goldBright)
                    Text(L("Il terminale finanziario per l'economia di WoW Forever", "The financial terminal for the WoW Forever economy")).foregroundStyle(Color.muted)
                }
            }
            Form {
                // Automatic, Italiano, English and each language with a
                // catalogue in the app's resources.
                Picker(L("Lingua", "Language"), selection: $language) {
                    ForEach(Lang.choices, id: \.self) { c in Text(Lang.name(c)).tag(c) }
                }
                .onChange(of: language) { v in Lang.current = Lang.forced ?? Lang.resolve(v) }
                // The same lists as Settings.
                Picker(L("Regione", "Region"), selection: $region) {
                    ForEach(Fmt.regions, id: \.self) { r in Text(Fmt.region(r)).tag(r) }
                }
                Picker(L("Tipo di reame", "Realm type"), selection: $ruleset) {
                    ForEach(["normal", "pvp", "rp", "rp-pvp"], id: \.self) { r in Text(Fmt.ruleset(r)).tag(r) }
                }
                Picker(L("Fazione", "Faction"), selection: $house) {
                    Text(L("Alleanza", "Alliance")).tag("alliance"); Text(L("Orda", "Horde")).tag("horde")
                }
            }
            .formStyle(.grouped)
            .frame(height: 200)
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Come funziona", "How it works")).font(.acHeadline)
                Text(L(
                    "• I prezzi arrivano ogni ora da Umbral Market (nessuna chiave) o dall'API Blizzard con le tue credenziali.\n• L'addon registra oro, borse, banca, ricette e vendite; l'app li legge dopo /reload.\n• Tutto resta sul tuo Mac. Nessuna telemetria, nessuna automazione in gioco.",
                    "• Prices arrive hourly from Umbral Market (no key) or from the Blizzard API with your own credentials.\n• The addon records gold, bags, bank, recipes and sales; the app reads them after /reload.\n• Everything stays on your Mac. No telemetry, no in-game automation."
                ))
                .font(.acCallout)
                // Consent is a checkbox, not an on/off switch.
                Toggle(isOn: $accepted) {
                    Text(L(
                        "Ho capito: mostrerò l'attribuzione delle fonti dati, i dati Blizzard sono conservati al massimo 30 giorni e l'app non è affiliata a Blizzard.",
                        "I understand: data sources are attributed, Blizzard data is kept at most 30 days, and the app is not affiliated with Blizzard."
                    ))
                    .font(.acCaption)
                }
                .toggleStyle(.checkbox)
            }
            HStack {
                Button(L("Esplora la demo", "Explore the demo")) {
                    Task {
                        await apply()
                        await model.setDemo(true)
                        dismiss()
                    }
                }
                .disabled(!accepted)
                Spacer()
                Button(L("Inizia", "Start")) {
                    Task {
                        await apply()
                        dismiss()
                        await model.refresh(force: true)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!accepted)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 620)
        .interactiveDismissDisabled(!accepted)
    }

    private func apply() async {
        guard var s = model.settings else { return }
        s.language = language
        s.region = region
        s.ruleset = ruleset
        s.house = house
        s.termsAcknowledged = true
        await model.save(s)
    }
}

struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Azeroth Capital").font(.acHeadline)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
            }
            Text(Fmt.market(model.market)).font(.acCaption.monospaced()).foregroundStyle(Color.muted)
            if let d = model.dashboard {
                HStack {
                    MetricTile(title: L("Patrimonio", "Net worth"), copper: d.gold + d.goodsMarketValue, tint: .gold)
                    MetricTile(title: L("Flusso 7 gg", "7-day flow"), copper: d.netFlow7d, signed: true, tint: Color.signed(d.netFlow7d))
                }
                if let c = d.topCrafts.first {
                    Label("\(c.name): \(Fmt.signedCoins(c.profit))", systemImage: "flask").font(.acCaption).lineLimit(1)
                }
                if let f = d.topFlips.first {
                    Label("\(f.name): \(Fmt.compactCoins(Fmt.median(f.outcome, fallback: f.totalProfit), signed: true))", systemImage: "tag").font(.acCaption).lineLimit(1)
                        .help(Fmt.outcomeTip(f.outcome, fallback: f.totalProfit).joined(separator: "\n"))
                }
                ForEach(d.alerts.prefix(3)) { a in
                    Label(a.title, systemImage: "bell").font(.acCaption).lineLimit(1).help(a.title)
                }
                Text(L("Prezzi ", "Prices ") + Fmt.age(d.snapshotAt)).font(.acCaption2).foregroundStyle(Color.muted)
            }
            Divider()
            HStack {
                Button(L("Aggiorna", "Refresh")) { Task { await model.refresh(force: true) } }
                Button(L("Apri", "Open")) {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button(L("Esci", "Quit")) { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 340)
        .environmentObject(model)
    }
}
