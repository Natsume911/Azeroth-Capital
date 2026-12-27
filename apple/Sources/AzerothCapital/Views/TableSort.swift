import Foundation
import CapitalCore

// Sort keys for the column headers of the tables (the market's are beside
// its view). Each key is the value its column shows; where a column shows
// nothing, the key sorts below every value, or above them where less is
// better (days to sell, days to pay back). The text a view builds for a
// column is built again here, so that no key reaches into a view.

// MARK: - Accounting

extension LedgerLine {
    /// The kind in words, as the Type column says it.
    var ledgerKindSortKey: String {
        switch kind {
        case "sale": return L("Vendita", "Sale")
        case "purchase": return L("Acquisto", "Purchase")
        case "deposit_lost": return L("Deposito perso", "Deposit lost")
        case "vendor_purchase": return L("Acquisto mercante", "Vendor purchase")
        case "vendor_sale": return L("Vendita mercante", "Vendor sale")
        case "crafted": return L("Creato", "Crafted")
        case "service": return L("Servizio", "Service")
        default: return L("Altro", "Other")
        }
    }
}

// MARK: - Crafting

extension Craft {
    /// The cost, which the table shows only when every reagent is priced.
    var recipeCostSortKey: Double { complete ? Double(cost) : -Double.greatestFiniteMagnitude }

    /// What one craft's output fetches where it fetches the most: at
    /// auction, from a merchant, or disenchanted (the Net revenue column).
    var recipeRevenueSortKey: Int64 {
        if outlet == "disenchant", let de = disenchantNet { return de }
        if outlet == "merchant" { return merchantNet ?? revenueNet }
        return outlet == "none" ? 0 : revenueNet
    }

    var recipeDailySortKey: Double { dailyPotential.map { Double($0) } ?? -Double.greatestFiniteMagnitude }

    /// The warning chips the Notes column shows (estimated prices has none).
    var recipeWarningsSortKey: Int { warnings.filter { $0 != "estimated_prices" }.count }
}

extension StockAdviceInfo {
    /// The advice as its chip says it: `Usa`, `Vendi`, `Al mercante`, `Tienila`.
    var adviceActionSortKey: String { Fmt.stockAction(action) }

    /// The Takings column: what a sale at auction brings after the cut (its
    /// median), else what a sale would bring.
    var adviceTakingsSortKey: Double {
        if action == "sell" { return Double(Fmt.median(outcome, fallback: sellNet ?? value)) }
        return sellNet.map { Double($0) } ?? -Double.greatestFiniteMagnitude
    }
}

extension RecipeOfferInfo {
    /// The gold price; a recipe bought only with Favor has none.
    var offerPriceSortKey: Double { source == "favor" ? -Double.greatestFiniteMagnitude : Double(price) }

    var offerProfitSortKey: Double { profit.map { Double($0) } ?? -Double.greatestFiniteMagnitude }

    var offerSoldSortKey: Double { soldPerDay ?? -Double.greatestFiniteMagnitude }

    /// The days to pay back, the soonest first.
    var offerPaybackSortKey: Double { daysToPayBack ?? .greatestFiniteMagnitude }

    /// Who can use it, as the Who column says it.
    var offerWhoSortKey: String {
        if !learners.isEmpty { return learners.joined(separator: ", ") }
        if !later.isEmpty { return L("più avanti: ", "later: ") + later.joined(separator: ", ") }
        return knownBy.joined(separator: ", ")
    }

    /// The verdict in words, as its chip says it.
    var offerVerdictSortKey: String {
        switch verdict {
        case "good": return L("Conviene", "Worth it")
        case "slow": return L("Lenta", "Slow")
        case "bad": return L("Non conviene", "Not worth it")
        case "known": return L("Già nota", "Known")
        default: return L("Da capire", "Unclear")
        }
    }
}

// MARK: - Demand

extension DemandItemInfo {
    /// The level range by its first level (`1–9` before `10–19`).
    var demandRangeSortKey: Int { Int(String(mainBracket.prefix(while: { $0.isNumber }))) ?? -1 }

    var demandSoldSortKey: Double { soldPerDay ?? -Double.greatestFiniteMagnitude }
}

extension QuestGoodInfo {
    var questSoldSortKey: Double { soldPerDay ?? -Double.greatestFiniteMagnitude }
    var questCraftSortKey: Int64 { craftProfit ?? Int64.min }
    var questOutlookSortKey: Double { outlook ?? -Double.greatestFiniteMagnitude }
}

// MARK: - Services

extension ServiceDemandDto {
    /// The requests a listening hour; under 30 requests there is none.
    var requestRateSortKey: Double { perHour ?? -Double.greatestFiniteMagnitude }

    /// Who can make it, as the column says it.
    var requestWhoSortKey: String { knownBy.isEmpty ? "—" : knownBy.joined(separator: ", ") }

    /// The formula's gold price; one known by a character (nothing to buy)
    /// or with no price sorts below every price.
    var requestFormulaSortKey: Double {
        guard knownBy.isEmpty, let price = formula?.price else { return -Double.greatestFiniteMagnitude }
        return Double(price)
    }

    /// The verdict in words, as its chip says it.
    var requestVerdictSortKey: String {
        switch verdict {
        case "asked_unknown": return L("Chiesto e non lo sai fare", "Asked for and you can't make it")
        case "rarely": return L("Chiesto poco", "Rarely asked for")
        case "not_enough": return L("Ascolto insufficiente", "Not enough listening")
        default: return "—"
        }
    }
}

extension ServiceLineDto {
    /// The tip; one not known sorts below every tip.
    var serviceTipSortKey: Double { tip.map { Double($0) } ?? -Double.greatestFiniteMagnitude }

    /// The own materials' value then, their cost, and the profit at cost;
    /// one not known sorts below every amount.
    var serviceValueSortKey: Double { ownValue.map { Double($0) } ?? -Double.greatestFiniteMagnitude }

    var serviceCostSortKey: Double { ownCost.map { Double($0) } ?? -Double.greatestFiniteMagnitude }

    var serviceProfitAtCostSortKey: Double { profitAtCost.map { Double($0) } ?? -Double.greatestFiniteMagnitude }

    /// Whose materials, as the column says it.
    var serviceMatsSortKey: String {
        switch mats {
        case "client": return L("del cliente", "client's")
        case "own": return L("tuoi", "yours")
        case "mixed": return L("misti", "mixed")
        default: return "—"
        }
    }
}

// MARK: - Vendor flipping

extension FlipLineDto {
    /// How the merchant's price was read, as its chip says it.
    var flipStateSortKey: String {
        switch priceState {
        case "live": return L("verificato", "verified")
        case "checked": return L("controllato ora", "checked now")
        default: return L("in memoria", "remembered")
        }
    }
}

extension FlipHistoryDto {
    /// The event in words, as its chip says it.
    var flipEventSortKey: String {
        switch kind {
        case "found": return L("Trovata", "Found")
        case "withdrawn": return L("Tolta dalla lista", "Taken off the list")
        case "bought": return L("Comprata", "Bought")
        case "sold": return L("Venduta al mercante", "Sold to a merchant")
        default: return "—"
        }
    }

    /// Why it was taken off the list, as the column says it.
    var flipWhySortKey: String {
        switch why {
        case "gone": return L("non più in vendita", "no longer on sale")
        case "changed": return L("non più sotto il prezzo del mercante", "no longer under the merchant's price")
        case "none": return L("nessun mercante lo compra", "no merchant buys it")
        default: return "—"
        }
    }

    /// From finding to buying, the soonest first; a line that is no
    /// purchase sorts after every wait.
    var flipWaitSortKey: Double { secsToBuy.map { Double($0) } ?? .greatestFiniteMagnitude }
}

// MARK: - Cross-market

extension CrossTrade {
    /// The route as the table shows it: `Alleanza → Blackwater`, `Orda ↺`.
    var tradeRouteSortKey: String {
        buy == sell ? "\(crossHouseName(buy)) ↺" : "\(crossHouseName(buy)) → \(crossHouseName(sell))"
    }

    /// The net profit the row shows: the median with a range, else the mean.
    var tradeProfitSortKey: Int64 { Fmt.median(outcome, fallback: netProfit) }
}

extension CrossStock {
    /// Where to sell it, as the Sell at column says it.
    var stockSellAtSortKey: String {
        if vendorBetter { return L("Mercante", "Merchant") }
        return bestName.isEmpty ? "—" : bestName
    }

    /// The net where it sells best, a merchant's when it pays more.
    var stockNetSortKey: Int64 { vendorBetter ? (vendor ?? bestNet) : bestNet }

    var stockHomeSortKey: Double { homeNet.map { Double($0) } ?? -Double.greatestFiniteMagnitude }
}

/// A house's name, as the cross-market page says it.
private func crossHouseName(_ h: String) -> String {
    h == "alliance" ? L("Alleanza", "Alliance") : (h == "horde" ? L("Orda", "Horde") : (h == "neutral" ? "Blackwater" : "—"))
}

// MARK: - Portfolio

extension Position {
    /// Where it is held: `Borse, Banca`.
    var positionWhereSortKey: String { locations.map { Fmt.location($0) }.joined(separator: ", ") }

    /// The days to sell it all, the soonest first.
    var positionDaysSortKey: Double { daysToLiquidate ?? .greatestFiniteMagnitude }
}

extension OwnAuctionInfo {
    /// The state as its chip says it.
    var auctionStateSortKey: String { priced ? Fmt.queueState(state) : L("senza prezzi", "no prices") }

    var auctionMinSortKey: Double { marketMin.map { Double($0) } ?? -Double.greatestFiniteMagnitude }

    /// The units ahead in the queue, the fewest first.
    var auctionAheadSortKey: Double { unitsAhead.map { Double($0) } ?? .greatestFiniteMagnitude }

    /// The days until the auction's turn comes, the soonest first.
    var auctionReachSortKey: Double { daysToReach ?? .greatestFiniteMagnitude }

    var auctionChanceSortKey: Double { sellProbability ?? -Double.greatestFiniteMagnitude }

    var auctionRepostSortKey: Double { suggestedPrice.map { Double($0) } ?? -Double.greatestFiniteMagnitude }

    var auctionExpiresSortKey: Double { hoursLeft ?? -Double.greatestFiniteMagnitude }
}

// MARK: - Bargains

extension Flip {
    /// The profit the row shows: the median with a range, else the mean.
    var flipProfitSortKey: Int64 { Fmt.median(outcome, fallback: totalProfit) }
}

extension MerchantResaleInfo {
    /// What the merchant had; one with no limit has the most.
    var resaleStockSortKey: Double { available.map { Double($0) } ?? .greatestFiniteMagnitude }
}

extension DisenchantDealInfo {
    /// What its disenchants give, as the column says it: `Soul Dust ×7.9`.
    var dealResultsSortKey: String {
        results.map { "\($0.name) ×\(Fmt.number($0.units))" }.joined(separator: ", ")
    }
}

extension FavorValueInfo {
    var favorSoldSortKey: Double { soldPerDay ?? -Double.greatestFiniteMagnitude }
}
