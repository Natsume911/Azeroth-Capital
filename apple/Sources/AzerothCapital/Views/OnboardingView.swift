import AppKit
import SwiftUI
import CapitalCore

/// The first window: what the app gives in one line, the market the prices
/// come from (region, realm type, faction), Start; the language in the
/// corner, where the data come from behind a link. The demo is free to try:
/// this window comes back when it is left. The Windows app's Onboarding.tsx
/// is the same.
struct OnboardingView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    // A language the pickers offer (never the pseudo-locale a test forces).
    @State private var language = Lang.forced == nil ? Lang.current : Lang.system
    @State private var region = Start.regionGuess(TimeZone.current.identifier)
    @State private var ruleset = "normal"
    @State private var house = "alliance"
    @State private var sources = false
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                BrandMark().frame(width: 56, height: 56)
                Text("AZEROTH CAPITAL").font(Theme.brand(26)).tracking(3).foregroundStyle(Color.goldBright)
                Spacer()
                // Automatic, Italiano, English and each language with a
                // catalogue in the app's resources.
                Picker(L("Lingua", "Language"), selection: $language) {
                    ForEach(Lang.choices, id: \.self) { c in Text(Lang.name(c)).tag(c) }
                }
                .labelsHidden()
                .fixedSize()
                .help(L("Lingua", "Language"))
                .onChange(of: language) { v in Lang.current = Lang.forced ?? Lang.resolve(v) }
            }
            Text(L("Ti dice cosa fare oggi per guadagnare oro in WoW Forever, con i prezzi veri della tua casa d'aste.", "It tells you what to do today to make gold in WoW Forever, with the real prices of your auction house."))
                .font(.acTitle3)
                .fixedSize(horizontal: false, vertical: true)
            Form {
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
            .frame(height: 150)
            HStack {
                Button(L("Prova la demo", "Try the demo")) {
                    Task {
                        working = true
                        await apply()
                        await model.setDemo(true)
                        working = false
                        // The choices made stay for when the demo is left.
                        guard model.demoMode else { return }
                        model.onboardingWaits = true
                        dismiss()
                    }
                }
                Spacer()
                Button(L("Inizia", "Start")) {
                    Task {
                        await apply()
                        model.page = .today
                        dismiss()
                        await model.refresh(force: true)
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .disabled(working)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(ShareResults.title + ". " + L("Non affiliato a Blizzard.", "Not affiliated with Blizzard."))
                        .foregroundStyle(Color.muted)
                    Spacer(minLength: 8)
                    Disclosure(L("Da dove vengono i dati", "Where the data come from"), isOpen: $sources, link: true)
                }
                if sources {
                    ForEach(sourceLines, id: \.self) { line in
                        Text(line).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    .textSelection(.enabled)
                }
            }
            .font(.acCaption)
        }
        .padding(24)
        .frame(width: 620)
        .interactiveDismissDisabled()
        .onAppear(perform: takeSettings)
    }

    /// Where prices, sales and characters come from, and what leaves the
    /// computer.
    private var sourceLines: [String] {
        [
            L("Prezzi e vendite: Umbral Market, TradeSkillMaster e auctionhouse.tk.gg, ogni ora, senza chiavi; oppure l'API di Blizzard con le tue credenziali, i cui dati si cancellano dopo 30 giorni. La fonte dei prezzi è scritta in fondo alla finestra.",
              "Prices and sales: Umbral Market, TradeSkillMaster and auctionhouse.tk.gg, every hour, without keys; or Blizzard's API with your own credentials, whose data is deleted after 30 days. The prices' source is written at the bottom of the window."),
            L("I tuoi personaggi: li legge l'addon nel gioco, e l'app dai file che il gioco salva.", "Your characters: the addon reads them in the game, and the app from the files the game saves."),
        ] + ShareResults.lines
    }

    /// The choices already made (the demo tried first), in place of the
    /// proposed ones.
    private func takeSettings() {
        guard let s = model.settings, s.termsAcknowledged else { return }
        language = s.language
        region = s.region
        ruleset = s.ruleset
        house = s.house == "horde" ? "horde" : "alliance"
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
                // Without a character there is no net worth to show, not one
                // of zero.
                if Start.hasCharacter(d) {
                    HStack {
                        MetricTile(title: L("Patrimonio", "Net worth"), copper: d.gold + d.goodsMarketValue, tint: .gold)
                        MetricTile(title: L("Flusso 7 gg", "7-day flow"), copper: d.netFlow7d, signed: true, tint: Color.signed(d.netFlow7d))
                    }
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
