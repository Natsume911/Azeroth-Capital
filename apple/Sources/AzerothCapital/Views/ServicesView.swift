import SwiftUI
import CapitalCore

/// Enchanting services: the record of the services sold, and the requests
/// for enchants the addon heard in chat while listening, with each
/// formula's price and the verdict on buying it.
struct ServicesView: View {
    @EnvironmentObject var model: AppModel
    @State private var data: ServicesDto?
    @State private var failed = false
    /// The character shown; empty: every character.
    @Kept("services.character") private var characterId = ""
    /// Column-header sorting of the two tables; empty keeps the engine's order.
    @Kept("services.requests") private var requestOrder: [KeyPathComparator<ServiceDemandDto>] = []
    @Kept("services.record") private var recordOrder: [KeyPathComparator<ServiceLineDto>] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let v = data {
                    if !v.hasData && v.characters.isEmpty {
                        EmptyState(
                            icon: "wand.and.stars", art: .ledger,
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
                    ListGap(answered: false, failed: failed, needsPrices: false, retry: { await load() }) { EmptyView() }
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
                detail: v.clientShare.map { Lf("{client_share} con i materiali del cliente", "{client_share} with the client's materials", ["client_share": "\(Fmt.ratio($0))"]) } ?? L("ultimi 400 giorni", "last 400 days"),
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
                    value: Lf("da {min_tip_services} servizi", "from {min_tip_services} services", ["min_tip_services": "\(v.minTipServices)"]),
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
        Lf("su {tips_counted} servizi con la mancia", "from {tips_counted} services with a tip", ["tips_counted": "\(v.tipsCounted)"])
    }

    private func tipHelp(_ v: ServicesDto) -> String {
        Lf(
            "La mancia è quanto hai ricevuto, con il valore degli oggetti dati come mancia, meno quanto valevano i tuoi materiali. La mediana compare da {min_tip_services} servizi: con meno non dice ancora nulla.",
            "The tip is what you received, with the value of the items given as a tip, less what your own materials were worth. The median shows from {min_tip_services} services: with fewer it says nothing yet.",
            ["min_tip_services": "\(v.minTipServices)"]
        )
    }

    // MARK: - Requests seen

    private func requests(_ v: ServicesDto) -> some View {
        let rows = requestOrder.isEmpty ? v.requests : v.requests.sorted(using: requestOrder)
        let totals = Text(Lf("Generiche: {generic} · non lette: {unread}", "Generic: {generic} · unread: {unread}", ["generic": "\(Fmt.int(v.generic))", "unread": "\(Fmt.int(v.unread))"]))
            .font(.acCaption).foregroundStyle(Color.muted)
            .help(Lf("Negli ultimi 400 giorni: {generic_weeks} generiche, {unread_weeks} non lette", "In the last 400 days: {generic_weeks} generic, {unread_weeks} unread", ["generic_weeks": "\(Fmt.int(v.genericWeeks))", "unread_weeks": "\(Fmt.int(v.unreadWeeks))"]))
        return Panel(
            title: L("Richieste viste", "Requests seen"),
            help: Lf(
                "Le richieste di incantamento lette in chat mentre l'addon ascoltava, senza nomi né testo. Verdetto sulla formula: «chiesto e non lo sai fare» da {asked_min} richieste in 30 giorni; «chiesto poco» con {rarely_max} richieste o meno in almeno {rarely_hours} ore di ascolto; altrimenti «ascolto insufficiente». Le richieste non si moltiplicano mai per una mancia: nessun incasso promesso.",
                "The requests for enchants read in chat while the addon listened, with no names and no text. Verdict on the formula: \"asked for and you can't make it\" from {asked_min} requests in 30 days; \"rarely asked for\" with {rarely_max} requests or fewer in at least {rarely_hours} listening hours; otherwise \"not enough listening\". Requests are never multiplied by a tip: no income is promised.",
                ["asked_min": "\(v.askedMin)", "rarely_max": "\(v.rarelyMax)", "rarely_hours": "\(v.rarelyHours)"]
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
                            .help(r.resolved ? r.name : Lf("{name}: nessun incantamento del catalogo corrisponde da solo", "{name}: no single enchant of the catalogue matches", ["name": "\(r.name)"]))
                    }
                    .width(min: 160, ideal: 240)
                    TableColumn(L("Richieste (30 gg)", "Requests (30 d)"), value: \.requests) { r in
                        Text(Fmt.int(r.requests)).numeric()
                            .help(Lf("{requests_weeks} negli ultimi 400 giorni", "{requests_weeks} in the last 400 days", ["requests_weeks": "\(Fmt.int(r.requestsWeeks))"]))
                    }
                    .width(90)
                    TableColumn(L("Per ora di ascolto", "Per listening hour"), value: \.requestRateSortKey) { r in
                        Text(rateText(r, from: v.minRateRequests)).numeric()
                            .foregroundStyle(r.perHour == nil ? Color.muted : Color.primary)
                            .help(Lf("Un minimo, con l'intervallo al 95 %: da {min_rate_requests} richieste.", "A floor, with its 95% interval: from {min_rate_requests} requests.", ["min_rate_requests": "\(v.minRateRequests)"]))
                    }
                    .width(140)
                    TableColumn(L("Chi lo sa fare", "Who can make it"), value: \.requestWhoSortKey) { r in
                        Text(r.knownBy.isEmpty ? "—" : r.knownBy.joined(separator: ", ")).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
                    }
                    .width(min: 90, ideal: 130)
                    TableColumn(L("Formula", "Formula"), value: \.requestFormulaSortKey) { r in formula(r) }
                        .width(min: 120, ideal: 190)
                    TableColumn(L("Verdetto", "Verdict"), value: \.requestVerdictSortKey) { r in
                        if let verdict = r.verdict {
                            Chip(text: Self.verdictLabel(verdict), color: Self.verdictColor(verdict))
                        } else {
                            Text("—").foregroundStyle(Color.muted)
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
        let text = Lf(
            "Richieste {requests} → risposte inviate {sent}{sent_share} → scambi {opened}{opened_share} → servizi {completed}{completed_share}",
            "Requests {requests} → replies sent {sent}{sent_share} → trades {opened}{opened_share} → services {completed}{completed_share}",
            ["requests": "\(Fmt.int(f.requests))", "sent": "\(Fmt.int(f.sent))", "sent_share": "\(share(f.sentShare))", "opened": "\(Fmt.int(f.opened))", "opened_share": "\(share(f.openedShare))", "completed": "\(Fmt.int(f.completed))", "completed_share": "\(share(f.completedShare))"]
        )
        return Text(text).font(.acCaption)
            .help(Lf(
                "Ultimi 30 giorni. Risposte preparate (scritte nella chat, non per forza inviate): {prepared}. Le quote sulle richieste compaiono da {min_funnel_requests} richieste.",
                "Last 30 days. Replies prepared (written in the chat box, not necessarily sent): {prepared}. The shares of the requests show from {min_funnel_requests} requests.",
                ["prepared": "\(Fmt.int(f.prepared))", "min_funnel_requests": "\(v.minFunnelRequests)"]
            ))
    }

    /// The rate a listening hour: «almeno 1,20 (0,80–1,60)», from 30
    /// requests; else the count is all there is.
    private func rateText(_ r: ServiceDemandDto, from threshold: UInt32) -> String {
        guard let rate = r.perHour else { return Lf("da {min} richieste", "from {min} requests", ["min": "\(threshold)"]) }
        let range = "\(Fmt.number(r.rateLow, digits: 2))–\(Fmt.number(r.rateHigh, digits: 2))"
        return Lf("almeno {rate} ({range})", "at least {rate} ({range})", ["rate": "\(Fmt.number(rate, digits: 2))", "range": "\(range)"])
    }

    /// The formula's price and where; every source on hover.
    @ViewBuilder
    private func formula(_ r: ServiceDemandDto) -> some View {
        if !r.knownBy.isEmpty {
            Text(L("la sai già fare", "you can make it")).font(.acCaption).foregroundStyle(Color.muted)
        } else if let f = r.formula {
            VStack(alignment: .trailing, spacing: 1) {
                if let price = f.price {
                    Text(coins: price).numeric()
                } else {
                    Text(f.source == "favor" ? L("a Favore", "for Favor") : "—").numeric()
                }
                Text(f.place).font(.acCaption).foregroundStyle(Color.muted).lineLimit(1)
            }
            .help(([f.itemName].compactMap { $0 } + f.sources).joined(separator: "\n"))
        } else {
            Text("—").foregroundStyle(Color.muted)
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
        case "rarely": return .muted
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
            if v.services > 0 { Text(summary(v)).font(.acCaption).foregroundStyle(Color.muted) }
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
                Text(Lf("+ oggetti {items}", "+ items {items}", ["items": "\(Fmt.coins(items))"])).font(.acCaption).foregroundStyle(Color.muted)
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
        var received = Lf("Ricevuto {received}", "Received {received}", ["received": "\(Fmt.coins(v.received))"])
        if v.itemsServices == 1 {
            received += Lf(" · mancia in oggetti {items_value} (1 servizio)", " · tip in items {items_value} (1 service)", ["items_value": "\(Fmt.coins(v.itemsValue))"])
        } else if v.itemsServices > 1 {
            received += Lf(" · mancia in oggetti {items_value} ({items_services} servizi)", " · tip in items {items_value} ({items_services} services)", ["items_value": "\(Fmt.coins(v.itemsValue))", "items_services": "\(v.itemsServices)"])
        }
        let value = v.profitAtValue.map {
            Lf("valore dei tuoi materiali {own_value}, utile {profit_at_value} (su {own_value_services} servizi)",
              "value of your materials {own_value}, profit {profit_at_value} (over {own_value_services} services)",
              ["own_value": "\(Fmt.coins(v.ownValue))", "profit_at_value": "\(Fmt.signedCoins($0))", "own_value_services": "\(v.ownValueServices)"])
        } ?? L("valore dei tuoi materiali non noto", "value of your materials not known")
        let cost = v.profitAtCost.map {
            Lf("costo dei tuoi materiali {own_cost}, utile {profit_at_cost} (su {own_cost_services} servizi)",
              "cost of your materials {own_cost}, profit {profit_at_cost} (over {own_cost_services} services)",
              ["own_cost": "\(Fmt.coins(v.ownCost))", "profit_at_cost": "\(Fmt.signedCoins($0))", "own_cost_services": "\(v.ownCostServices)"])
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
        let answer = await model.call { try $0.servicesView(market: market, characterId: id) }
        guard !Task.isCancelled else { return }
        failed = answer == nil
        if let answer { data = answer }
    }
}

extension ServiceDemandDto: Identifiable { public var id: String { key } }
extension ServiceLineDto: Identifiable { public var id: String { "\(character)|\(serviceId)" } }
