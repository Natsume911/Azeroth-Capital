import SwiftUI
import CapitalCore

/// Enchanting services: the record of the services sold, and the requests
/// for enchants the addon heard in chat while listening, with each
/// formula's price and the verdict on buying it.
struct ServicesView: View {
    @EnvironmentObject var model: AppModel
    @State private var data: ServicesDto?
    /// The character shown; empty: every character.
    @State private var characterId = ""
    /// Column-header sorting of the two tables; empty keeps the engine's order.
    @State private var requestOrder: [KeyPathComparator<ServiceDemandDto>] = []
    @State private var recordOrder: [KeyPathComparator<ServiceLineDto>] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let v = data {
                    if !v.hasData && v.characters.isEmpty {
                        EmptyState(
                            icon: "wand.and.stars",
                            title: L("Ancora nessun servizio né richiesta", "No service or request yet"),
                            message: L(
                                "L'addon conta le richieste di incantamento mentre sei in città, senza nomi, e registra da solo ogni servizio che fai allo scambio. Il registro si riempie man mano che vendi: poi sincronizza col gioco.",
                                "The addon counts the requests for enchants while you are in a city, without names, and logs by itself every service you make at the trade window. The record fills as you sell: then sync with the game."
                            )
                        )
                    } else {
                        if v.characters.count > 1 { picker(v) }
                        tiles(v)
                        requests(v)
                        record(v)
                    }
                } else {
                    ProgressView().padding(40)
                }
            }
            .padding(Theme.page)
        }
        .task(id: "\(model.revision)|\(model.market.house)|\(characterId)") { await load() }
    }

    private func picker(_ v: ServicesDto) -> some View {
        Picker("", selection: $characterId) {
            Text(L("Tutti i personaggi", "Every character")).tag("")
            ForEach(v.characters, id: \.id) { c in Text(c.name).tag(c.id) }
        }
        .labelsHidden()
        .frame(width: 220)
    }

    private func tiles(_ v: ServicesDto) -> some View {
        TileGrid {
            MetricTile(
                title: L("Servizi fatti", "Services done"),
                value: Fmt.int(v.services),
                detail: v.clientShare.map { L("\(Fmt.ratio($0)) con i materiali del cliente", "\(Fmt.ratio($0)) with the client's materials") } ?? L("ultimi 400 giorni", "last 400 days"),
                icon: "wand.and.stars",
                help: L(
                    "I servizi che l'addon ha registrato allo scambio negli ultimi 400 giorni: il tuo registro, mai il nome dell'altro giocatore.",
                    "The services the addon logged at the trade window in the last 400 days: your own record, never the other player's name."
                )
            )
            MetricTile(title: L("Ricevuto", "Received"), copper: v.received, detail: L("ultimi 400 giorni", "last 400 days"), icon: "dollarsign.circle")
            if let tip = v.medianTip {
                MetricTile(title: L("Mancia mediana", "Median tip"), copper: tip, detail: tipDetail(v), icon: "banknote", help: tipHelp(v))
            } else {
                MetricTile(
                    title: L("Mancia mediana", "Median tip"),
                    value: L("da \(v.minTipServices) servizi", "from \(v.minTipServices) services"),
                    detail: tipDetail(v),
                    icon: "banknote",
                    help: tipHelp(v)
                )
            }
            MetricTile(
                title: L("Ore di ascolto", "Listening hours"),
                value: Fmt.number(v.listenHours),
                detail: L("ultimi 30 giorni", "last 30 days"),
                icon: "ear",
                help: L(
                    "Il tempo in cui l'addon ha ascoltato la chat in città: il denominatore di ogni frequenza. Le richieste viste sono un minimo, alle ore in cui giochi, mai la domanda del reame.",
                    "The time the addon listened to the chat in a city: the denominator of every rate. The requests seen are a floor, at the hours you play, never the realm's demand."
                )
            )
        }
    }

    private func tipDetail(_ v: ServicesDto) -> String {
        L("su \(v.tipsCounted) servizi con la mancia", "from \(v.tipsCounted) services with a tip")
    }

    private func tipHelp(_ v: ServicesDto) -> String {
        L(
            "La mancia è quanto hai ricevuto, con il valore degli oggetti dati come mancia, meno quanto valevano i tuoi materiali. La mediana compare da \(v.minTipServices) servizi: con meno non dice ancora nulla.",
            "The tip is what you received, with the value of the items given as a tip, less what your own materials were worth. The median shows from \(v.minTipServices) services: with fewer it says nothing yet."
        )
    }

    // MARK: - Requests seen

    private func requests(_ v: ServicesDto) -> some View {
        let rows = requestOrder.isEmpty ? v.requests : v.requests.sorted(using: requestOrder)
        let totals = Text(L("Generiche: \(Fmt.int(v.generic)) · non lette: \(Fmt.int(v.unread))", "Generic: \(Fmt.int(v.generic)) · unread: \(Fmt.int(v.unread))"))
            .font(.caption).foregroundStyle(.secondary)
            .help(L("Negli ultimi 400 giorni: \(Fmt.int(v.genericWeeks)) generiche, \(Fmt.int(v.unreadWeeks)) non lette", "In the last 400 days: \(Fmt.int(v.genericWeeks)) generic, \(Fmt.int(v.unreadWeeks)) unread"))
        return Panel(
            title: L("Richieste viste", "Requests seen"),
            help: L(
                "Le richieste di incantamento lette in chat mentre l'addon ascoltava, senza nomi né testo. Verdetto sulla formula: «chiesto e non lo sai fare» da \(v.askedMin) richieste in 30 giorni; «chiesto poco» con \(v.rarelyMax) richieste o meno in almeno \(v.rarelyHours) ore di ascolto; altrimenti «ascolto insufficiente». Le richieste non si moltiplicano mai per una mancia: nessun incasso promesso.",
                "The requests for enchants read in chat while the addon listened, with no names and no text. Verdict on the formula: \"asked for and you can't make it\" from \(v.askedMin) requests in 30 days; \"rarely asked for\" with \(v.rarelyMax) requests or fewer in at least \(v.rarelyHours) listening hours; otherwise \"not enough listening\". Requests are never multiplied by a tip: no income is promised."
            ),
            trailing: AnyView(totals)
        ) {
            if v.funnel.requests > 0 || v.funnel.prepared > 0 || v.funnel.sent > 0 { funnel(v) }
            if v.requests.isEmpty {
                EmptyLine(text: L("Nessuna richiesta di un incantamento ancora: l'addon le conta mentre sei in città.", "No request for an enchant yet: the addon counts them while you are in a city."))
            } else {
                Table(rows, sortOrder: $requestOrder) {
                    TableColumn(L("Incantamento", "Enchant"), value: \.name) { r in
                        Text(r.name).lineLimit(1)
                            .help(r.resolved ? r.name : L("\(r.name): nessun incantamento del catalogo corrisponde da solo", "\(r.name): no single enchant of the catalogue matches"))
                    }
                    .width(min: 160, ideal: 240)
                    TableColumn(L("Richieste (30 gg)", "Requests (30 d)"), value: \.requests) { r in
                        Text(Fmt.int(r.requests)).numeric()
                            .help(L("\(Fmt.int(r.requestsWeeks)) negli ultimi 400 giorni", "\(Fmt.int(r.requestsWeeks)) in the last 400 days"))
                    }
                    .width(90)
                    TableColumn(L("Per ora di ascolto", "Per listening hour"), value: \.requestRateSortKey) { r in
                        Text(rateText(r, from: v.minRateRequests)).numeric()
                            .foregroundStyle(r.perHour == nil ? Color.secondary : Color.primary)
                            .help(L("Un minimo, con l'intervallo al 95 %: da \(v.minRateRequests) richieste.", "A floor, with its 95% interval: from \(v.minRateRequests) requests."))
                    }
                    .width(140)
                    TableColumn(L("Chi lo sa fare", "Who can make it"), value: \.requestWhoSortKey) { r in
                        Text(r.knownBy.isEmpty ? "—" : r.knownBy.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .width(min: 90, ideal: 130)
                    TableColumn(L("Formula", "Formula"), value: \.requestFormulaSortKey) { r in formula(r) }
                        .width(min: 120, ideal: 190)
                    TableColumn(L("Verdetto", "Verdict"), value: \.requestVerdictSortKey) { r in
                        if let verdict = r.verdict {
                            Chip(text: Self.verdictLabel(verdict), color: Self.verdictColor(verdict))
                        } else {
                            Text("—").foregroundStyle(.secondary)
                        }
                    }
                    .width(min: 120, ideal: 190)
                }
                .frame(minHeight: CGFloat(min(v.requests.count, 10)) * 34 + 34)
            }
        }
    }

    /// «Richieste 85 → risposte inviate 30 (35 %) → scambi 12 → servizi
    /// 10»: the last 30 days, the shares from 10 requests; the replies
    /// prepared (not necessarily sent) on hover.
    private func funnel(_ v: ServicesDto) -> some View {
        let f = v.funnel
        let share = { (x: Double?) -> String in x.map { " (\(Fmt.ratio($0)))" } ?? "" }
        let text = L(
            "Richieste \(Fmt.int(f.requests)) → risposte inviate \(Fmt.int(f.sent))\(share(f.sentShare)) → scambi \(Fmt.int(f.opened))\(share(f.openedShare)) → servizi \(Fmt.int(f.completed))\(share(f.completedShare))",
            "Requests \(Fmt.int(f.requests)) → replies sent \(Fmt.int(f.sent))\(share(f.sentShare)) → trades \(Fmt.int(f.opened))\(share(f.openedShare)) → services \(Fmt.int(f.completed))\(share(f.completedShare))"
        )
        return Text(text).font(.caption)
            .help(L(
                "Ultimi 30 giorni. Risposte preparate (scritte nella chat, non per forza inviate): \(Fmt.int(f.prepared)). Le quote sulle richieste compaiono da \(v.minFunnelRequests) richieste.",
                "Last 30 days. Replies prepared (written in the chat box, not necessarily sent): \(Fmt.int(f.prepared)). The shares of the requests show from \(v.minFunnelRequests) requests."
            ))
    }

    /// The rate a listening hour: «almeno 1,20 (0,80–1,60)», from 30
    /// requests; else the count is all there is.
    private func rateText(_ r: ServiceDemandDto, from threshold: UInt32) -> String {
        guard let rate = r.perHour else { return L("da \(threshold) richieste", "from \(threshold) requests") }
        let range = "\(Fmt.number(r.rateLow, digits: 2))–\(Fmt.number(r.rateHigh, digits: 2))"
        return L("almeno \(Fmt.number(rate, digits: 2)) (\(range))", "at least \(Fmt.number(rate, digits: 2)) (\(range))")
    }

    /// The formula's price and where; every source on hover.
    @ViewBuilder
    private func formula(_ r: ServiceDemandDto) -> some View {
        if !r.knownBy.isEmpty {
            Text(L("la sai già fare", "you can make it")).font(.caption).foregroundStyle(.secondary)
        } else if let f = r.formula {
            VStack(alignment: .trailing, spacing: 1) {
                if let price = f.price {
                    Text(coins: price).numeric()
                } else {
                    Text(f.source == "favor" ? L("a Favore", "for Favor") : "—").numeric()
                }
                Text(f.place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .help(([f.itemName].compactMap { $0 } + f.sources).joined(separator: "\n"))
        } else {
            Text("—").foregroundStyle(.secondary)
        }
    }

    static func verdictLabel(_ v: String) -> String {
        switch v {
        case "asked_unknown": return L("Chiesto e non lo sai fare", "Asked for and you can't make it")
        case "rarely": return L("Chiesto poco", "Rarely asked for")
        default: return L("Ascolto insufficiente", "Not enough listening")
        }
    }

    static func verdictColor(_ v: String) -> Color {
        switch v {
        case "asked_unknown": return .profit
        case "rarely": return .secondary
        default: return .caution
        }
    }

    // MARK: - Your services

    private func record(_ v: ServicesDto) -> some View {
        let rows = recordOrder.isEmpty ? v.recent : v.recent.sorted(using: recordOrder)
        return Panel(
            title: L("I tuoi servizi", "Your services"),
            help: L(
                "Gli ultimi 20 servizi registrati allo scambio, i più recenti prima. Un servizio riunisce gli scambi con lo stesso giocatore: i materiali nei 20 minuti prima, il pagamento (denaro o un oggetto) nei 10 dopo. Ognuno è anche in Contabilità, come «Servizio», con il denaro ricevuto. Un servizio corretto o tolto in gioco (clic destro nella scheda Servizi del terminale) lo è anche qui alla sincronizzazione. Il riepilogo copre i 400 giorni: l'utile al valore e quello al costo contano solo i servizi dove quel valore o quel costo si sa.",
                "The last 20 services logged at the trade window, newest first. A service gathers the trades with the same player: the materials in the 20 minutes before, the payment (money or an item) in the 10 after. Each is also in Accounting, as \"Service\", with the money received. A service corrected or removed in game (right click in the terminal's Services tab) is so here too at the next sync. The summary covers 400 days: the profit at value and the profit at cost count only the services where that value or cost is known."
            )
        ) {
            if v.services > 0 { Text(summary(v)).font(.caption).foregroundStyle(.secondary) }
            if v.recent.isEmpty {
                EmptyLine(text: L("Nessun servizio ancora: il registro si riempie man mano che vendi.", "No service yet: the record fills as you sell."))
            } else {
                Table(rows, sortOrder: $recordOrder) {
                    TableColumn(L("Data", "Date"), value: \.at) { s in Text(Fmt.date(s.at)) }.width(150)
                    TableColumn(L("Incantamento", "Enchant"), value: \.enchant) { s in
                        Text(s.enchant).lineLimit(1).help(v.characters.count > 1 ? "\(s.enchant) · \(s.character)" : s.enchant)
                    }
                    TableColumn(L("Ricevuto", "Received"), value: \.money) { s in received(s) }.width(min: 90, ideal: 150)
                    TableColumn(L("Valore tuoi materiali", "Value of your materials"), value: \.serviceValueSortKey) { s in
                        Text(coins: s.ownValue).numeric()
                            .help(L("Quanto valevano sul mercato, in quel momento, i materiali tuoi usati (0 con quelli del cliente).", "What your own materials used were worth on the market at the time (0 with the client's)."))
                    }
                    .width(110)
                    TableColumn(L("Costo tuoi materiali", "Cost of your materials"), value: \.serviceCostSortKey) { s in
                        Text(coins: s.ownCost).numeric()
                            .help(L("Quanto li avevi pagati, dagli acquisti registrati dall'addon, quando si sa.", "What you paid for them, from the purchases the addon recorded, when known."))
                    }
                    .width(110)
                    TableColumn(L("Mancia", "Tip"), value: \.serviceTipSortKey) { s in
                        Group {
                            if let tip = s.tip { MoneyText(copper: tip, signed: tip < 0).numeric() } else { Text("—").numeric() }
                        }
                        .help(L("Ricevuto, con il valore degli oggetti dati come mancia, meno il valore dei tuoi materiali in quel momento.", "Received, with the value of the items given as a tip, less what your own materials were worth at the time."))
                    }
                    .width(90)
                    TableColumn(L("Utile al costo", "Profit at cost"), value: \.serviceProfitAtCostSortKey) { s in
                        if let profit = s.profitAtCost { MoneyText(copper: profit, signed: true).numeric() } else { Text("—").numeric() }
                    }
                    .width(100)
                    TableColumn(L("Materiali", "Materials"), value: \.serviceMatsSortKey) { s in
                        if s.fixed {
                            Text("\(Self.matsLabel(s.mats)) *")
                                .help(L("Corretto da te in gioco: i materiali erano del cliente.", "Corrected by you in game: the materials were the client's."))
                        } else {
                            Text(Self.matsLabel(s.mats))
                        }
                    }
                    .width(90)
                }
                .frame(minHeight: CGFloat(min(v.recent.count, 10)) * 26 + 34)
            }
        }
    }

    /// The money received, and «+ oggetti 1g 20s» when items were given as
    /// a tip.
    @ViewBuilder
    private func received(_ s: ServiceLineDto) -> some View {
        if let items = s.itemsValue {
            HStack(spacing: 4) {
                Text(coins: s.money).numeric()
                Text(L("+ oggetti \(Fmt.coins(items))", "+ items \(Fmt.coins(items))")).font(.caption).foregroundStyle(.secondary)
            }
            .help(L("Il denaro, più il valore degli oggetti dati come mancia.", "The money, plus the value of the items given as a tip."))
        } else {
            Text(coins: s.money).numeric()
        }
    }

    /// Received, the items given as a tip, the own materials' value and
    /// cost, and the profit at each (with the items' value), over the
    /// services where each is known.
    private func summary(_ v: ServicesDto) -> String {
        var received = L("Ricevuto \(Fmt.coins(v.received))", "Received \(Fmt.coins(v.received))")
        if v.itemsServices == 1 {
            received += L(" · mancia in oggetti \(Fmt.coins(v.itemsValue)) (1 servizio)", " · tip in items \(Fmt.coins(v.itemsValue)) (1 service)")
        } else if v.itemsServices > 1 {
            received += L(" · mancia in oggetti \(Fmt.coins(v.itemsValue)) (\(v.itemsServices) servizi)", " · tip in items \(Fmt.coins(v.itemsValue)) (\(v.itemsServices) services)")
        }
        let value = v.profitAtValue.map {
            L("valore dei tuoi materiali \(Fmt.coins(v.ownValue)), utile \(Fmt.signedCoins($0)) (su \(v.ownValueServices) servizi)",
              "value of your materials \(Fmt.coins(v.ownValue)), profit \(Fmt.signedCoins($0)) (over \(v.ownValueServices) services)")
        } ?? L("valore dei tuoi materiali non noto", "value of your materials not known")
        let cost = v.profitAtCost.map {
            L("costo dei tuoi materiali \(Fmt.coins(v.ownCost)), utile \(Fmt.signedCoins($0)) (su \(v.ownCostServices) servizi)",
              "cost of your materials \(Fmt.coins(v.ownCost)), profit \(Fmt.signedCoins($0)) (over \(v.ownCostServices) services)")
        } ?? L("costo dei tuoi materiali non noto", "cost of your materials not known")
        return [received, value, cost].joined(separator: " · ")
    }

    static func matsLabel(_ m: String) -> String {
        switch m {
        case "client": return L("del cliente", "client's")
        case "own": return L("tuoi", "yours")
        case "mixed": return L("misti", "mixed")
        default: return "—"
        }
    }

    private func load() async {
        let market = model.market
        let id: String? = characterId.isEmpty ? nil : characterId
        data = await model.call { try $0.servicesView(market: market, characterId: id) }
    }
}

extension ServiceDemandDto: Identifiable { public var id: String { key } }
extension ServiceLineDto: Identifiable { public var id: String { "\(character)|\(serviceId)" } }
