import Foundation

enum XIRRRange: String, CaseIterable, Identifiable, Sendable {
    case y1 = "1Y"
    case y3 = "3Y"
    case y5 = "5Y"
    case y10 = "10Y"
    case all = "All"

    var id: String { rawValue }

    func startDate(from now: Date = Date(), calendar: Calendar = .current) -> Date? {
        switch self {
        case .y1: return calendar.date(byAdding: .year, value: -1, to: now)
        case .y3: return calendar.date(byAdding: .year, value: -3, to: now)
        case .y5: return calendar.date(byAdding: .year, value: -5, to: now)
        case .y10: return calendar.date(byAdding: .year, value: -10, to: now)
        case .all: return nil
        }
    }
}

enum InvestmentEffectiveness {
    struct Result: Sendable {
        let portfolioXIRR: Double?   // Annualized %, e.g. 14.2
        let benchmarkXIRR: Double?   // SPX-equivalent annualized %
        let excludedHoldingsCount: Int
        let isYoungerThan30Days: Bool
    }

    struct PositionInput: Sendable {
        let symbol: String
        let purchaseDate: Date
        let costBasisLocal: Double
        let costRate: Double
        let currentPrice: Double
        let scale: Double
        let quantity: Double
        let leverage: Double
        let currentRate: Double
        let usdCostRate: Double
        let spxPriceOnPurchase: Double?
    }

    struct ClosedTradeInput: Sendable {
        let symbol: String
        let buyDate: Date
        let sellDate: Date
        let scale: Double
        let quantity: Double
        let leverage: Double
        let costBasisLocal: Double
        let proceedsLocal: Double
        let buyRate: Double
        let sellRate: Double
        let currentRate: Double
        let usdBuyRate: Double
        let usdSellRate: Double
        let spxPriceOnBuy: Double?
        let spxPriceOnSell: Double?
    }

    struct Inputs: @unchecked Sendable {
        let positions: [PositionInput]
        let closedTrades: [ClosedTradeInput]
        let excludedHoldingsCount: Int
        let excludedClosedTradesCount: Int
        let historyBySymbol: [String: [PricePoint]]
        let spxPoints: [PricePoint]
        let spxCurrentPrice: Double?
        let usdCurrentRate: Double
        let today: Date
    }

    @MainActor
    static func evaluate(holdings: [Holding],
                         closedTrades: [ClosedTrade] = [],
                         range: XIRRRange = .all,
                         stockService: StockService,
                         storageService: StorageService,
                         today: Date = Date()) -> Result {
        evaluate(inputs(holdings: holdings, closedTrades: closedTrades, stockService: stockService, today: today), range: range)
    }

    nonisolated static func mergedSPXPoints(daily: [PricePoint], max: [PricePoint]) -> [PricePoint] {
        let sortedDaily = daily.filter { $0.close.isFinite && $0.close > 0 }.sorted { $0.date < $1.date }
        let sortedMax = max.filter { $0.close.isFinite && $0.close > 0 }.sorted { $0.date < $1.date }
        if let earliestDaily = sortedDaily.first?.date {
            return sortedMax.filter { $0.date < earliestDaily } + sortedDaily
        }
        return sortedMax
    }

    @MainActor
    static func inputs(holdings: [Holding],
                       closedTrades: [ClosedTrade] = [],
                       stockService: StockService,
                       today: Date = Date()) -> Inputs {
        let validHoldings = holdings.filter { $0.purchaseDate != nil && $0.hasKnownCostBasis }
        let excludedHoldingsCount = holdings.count - validHoldings.count
        let spxPoints = Self.mergedSPXPoints(
            daily: stockService.priceHistory["^GSPC"] ?? [],
            max: stockService.priceHistoryMax["^GSPC"] ?? []
        )
        func spxPrice(on date: Date) -> Double? {
            guard !spxPoints.isEmpty else { return nil }
            let graceCutoff = date.addingTimeInterval(7 * 86400)
            if let point = spxPoints.last(where: { $0.date <= date }) ?? spxPoints.first(where: { $0.date <= graceCutoff }),
               abs(point.close) > 1e-9 {
                return point.close
            }
            return nil
        }

        var historyBySymbol: [String: [PricePoint]] = [:]
        func captureHistory(_ rawSymbol: String) {
            let canon = StockService.canonicalSymbol(for: rawSymbol)
            guard historyBySymbol[canon] == nil else { return }
            let pts = stockService.priceHistory[rawSymbol]
                ?? stockService.priceHistory[canon]
                ?? stockService.priceHistoryMax[rawSymbol]
                ?? stockService.priceHistoryMax[canon]
                ?? []
            if !pts.isEmpty {
                historyBySymbol[canon] = pts.filter { $0.close.isFinite && $0.close > 0 }.sorted { $0.date < $1.date }
            }
        }

        let positions = validHoldings.compactMap { h -> PositionInput? in
            guard let pDate = h.purchaseDate else { return nil }
            captureHistory(h.symbol)
            let symbolCurrency = stockService.detectedCurrency(for: h.symbol)
            let costRate = stockService.rate(from: symbolCurrency, for: pDate)
            let liveQuote = stockService.quotes[h.symbol] ?? stockService.quotes[h.symbol.uppercased()] ?? StockQuote(
                symbol: h.symbol,
                name: h.symbol,
                price: h.avgPrice,
                change: 0,
                changePercent: 0,
                currency: symbolCurrency
            )
            let currRate = stockService.rate(from: symbolCurrency)
            let isJpFund = liveQuote.isJapaneseFund || stockService.isJapaneseMutualFund(h.symbol) || h.isJapaneseFund
            let scale = isJpFund ? 10000.0 : 1.0
            return PositionInput(symbol: StockService.canonicalSymbol(for: h.symbol),
                                 purchaseDate: pDate, costBasisLocal: h.costBasisLocal,
                                 costRate: costRate, currentPrice: liveQuote.price, scale: scale,
                                 quantity: h.quantity, leverage: h.effectiveLeverage,
                                 currentRate: currRate, usdCostRate: stockService.rate(from: "USD", for: pDate),
                                 spxPriceOnPurchase: spxPrice(on: pDate))
        }

        var closedInputs: [ClosedTradeInput] = []
        var excludedClosedCount = 0
        for ct in closedTrades {
            guard let buyDate = ct.buyDate, let sellDate = ct.sellDate,
                  buyDate <= sellDate,
                  ct.buyPrice.isFinite, ct.buyPrice > 0,
                  ct.sellPrice.isFinite, ct.sellPrice >= 0,
                  ct.quantity.isFinite, abs(ct.quantity) > 1e-12 else {
                excludedClosedCount += 1
                continue
            }
            captureHistory(ct.symbol)
            let symbolCurrency = stockService.detectedCurrency(for: ct.symbol)
            let scale = (ct.isJapaneseFund || stockService.isJapaneseMutualFund(ct.symbol)) ? 10000.0 : 1.0
            let lev = ct.leverage.flatMap { $0 > 0 ? $0 : nil } ?? 1.0
            let costBasisLocal = (ct.buyPrice / scale) * ct.quantity * lev
            let proceedsLocal = (ct.sellPrice / scale) * ct.quantity * lev
            closedInputs.append(ClosedTradeInput(
                symbol: StockService.canonicalSymbol(for: ct.symbol),
                buyDate: buyDate,
                sellDate: sellDate,
                scale: scale,
                quantity: ct.quantity,
                leverage: lev,
                costBasisLocal: costBasisLocal,
                proceedsLocal: proceedsLocal,
                buyRate: stockService.rate(from: symbolCurrency, for: buyDate),
                sellRate: stockService.rate(from: symbolCurrency, for: sellDate),
                currentRate: stockService.rate(from: symbolCurrency),
                usdBuyRate: stockService.rate(from: "USD", for: buyDate),
                usdSellRate: stockService.rate(from: "USD", for: sellDate),
                spxPriceOnBuy: spxPrice(on: buyDate),
                spxPriceOnSell: spxPrice(on: sellDate)
            ))
        }

        return Inputs(
            positions: positions,
            closedTrades: closedInputs,
            excludedHoldingsCount: excludedHoldingsCount,
            excludedClosedTradesCount: excludedClosedCount,
            historyBySymbol: historyBySymbol,
            spxPoints: spxPoints,
            spxCurrentPrice: spxPoints.last?.close,
            usdCurrentRate: stockService.rate(from: "USD"),
            today: today
        )
    }

    nonisolated static func evaluate(_ inputs: Inputs, range: XIRRRange = .all, calendar: Calendar = .current) -> Result {
        let positions = inputs.positions
        let closedTrades = inputs.closedTrades
        let totalExcluded = inputs.excludedHoldingsCount + inputs.excludedClosedTradesCount
        guard !positions.isEmpty || !closedTrades.isEmpty else {
            return Result(portfolioXIRR: nil, benchmarkXIRR: nil,
                          excludedHoldingsCount: totalExcluded, isYoungerThan30Days: false)
        }
        let allDates = positions.map(\.purchaseDate) + closedTrades.map(\.buyDate)
        let earliestDate = allDates.min() ?? inputs.today
        if inputs.today.timeIntervalSince(earliestDate) / 86400.0 < 30 {
            return Result(portfolioXIRR: nil, benchmarkXIRR: nil,
                          excludedHoldingsCount: totalExcluded, isYoungerThan30Days: true)
        }

        let windowStart = range.startDate(from: inputs.today, calendar: calendar)
        if let windowStart {
            let graceCutoff = windowStart.addingTimeInterval(7 * 86400)
            guard earliestDate <= graceCutoff else {
                return Result(portfolioXIRR: nil, benchmarkXIRR: nil,
                              excludedHoldingsCount: totalExcluded, isYoungerThan30Days: false)
            }
        }

        func priceAt(_ date: Date, symbol: String, fallback: Double) -> Double {
            if let pts = inputs.historyBySymbol[symbol], !pts.isEmpty {
                let grace = date.addingTimeInterval(7 * 86400)
                if let p = pts.last(where: { $0.date <= date }) ?? pts.first(where: { $0.date <= grace }),
                   p.close.isFinite, p.close > 0 {
                    return p.close
                }
            }
            return fallback
        }

        func spxPriceAt(_ date: Date) -> Double? {
            guard !inputs.spxPoints.isEmpty else { return nil }
            let grace = date.addingTimeInterval(7 * 86400)
            if let p = inputs.spxPoints.last(where: { $0.date <= date }) ?? inputs.spxPoints.first(where: { $0.date <= grace }),
               p.close.isFinite, p.close > 0 {
                return p.close
            }
            return nil
        }

        var portfolioFlows: [CashFlow] = []
        var spxFlows: [CashFlow] = []
        var portfolioTerminalValue = 0.0
        var totalSPXUnits = 0.0
        let spxAtWindowStart = windowStart.flatMap { spxPriceAt($0) }

        for position in positions {
            let isPreWindow = windowStart.map { position.purchaseDate < $0 } ?? false
            let flowDate: Date
            let outflowPreferred: Double
            let spxPriceForFlow: Double?
            let usdRateForFlow: Double

            if isPreWindow, let start = windowStart {
                let avgFallback = abs(position.quantity * position.leverage) > 1e-12
                    ? (position.costBasisLocal * position.scale) / (position.quantity * position.leverage)
                    : 0
                let startUnitPrice = priceAt(start, symbol: position.symbol, fallback: avgFallback)
                let startValuePreferred = (startUnitPrice / position.scale) * position.quantity * position.leverage * position.currentRate
                flowDate = start
                outflowPreferred = -startValuePreferred
                spxPriceForFlow = spxAtWindowStart
                usdRateForFlow = inputs.usdCurrentRate
            } else {
                flowDate = position.purchaseDate
                outflowPreferred = -position.costBasisLocal * position.costRate
                spxPriceForFlow = position.spxPriceOnPurchase
                usdRateForFlow = position.usdCostRate
            }

            portfolioFlows.append(CashFlow(date: flowDate, amount: outflowPreferred))
            if position.currentPrice.isFinite {
                portfolioTerminalValue += (position.currentPrice / position.scale)
                    * position.quantity * position.leverage * position.currentRate
            }
            if usdRateForFlow > 1e-9,
               let spxPrice = spxPriceForFlow, spxPrice > 1e-9 {
                let outflowUSD = (-outflowPreferred) / usdRateForFlow
                totalSPXUnits += outflowUSD / spxPrice
                spxFlows.append(CashFlow(date: flowDate, amount: outflowPreferred))
            }
        }

        for trade in closedTrades {
            // Skip trades fully closed before the selected window started.
            if let start = windowStart, trade.sellDate <= start {
                continue
            }
            let isPreWindow = windowStart.map { trade.buyDate < $0 } ?? false
            let flowDate: Date
            let outflowPreferred: Double
            let spxBuy: Double?
            let usdBuyRate: Double

            if isPreWindow, let start = windowStart {
                let buyFallback = abs(trade.quantity * trade.leverage) > 1e-12
                    ? (trade.costBasisLocal * trade.scale) / (trade.quantity * trade.leverage)
                    : 0
                let startUnitPrice = priceAt(start, symbol: trade.symbol, fallback: buyFallback)
                let startValuePreferred = (startUnitPrice / trade.scale) * trade.quantity * trade.leverage * trade.currentRate
                flowDate = start
                outflowPreferred = -startValuePreferred
                spxBuy = spxAtWindowStart
                usdBuyRate = inputs.usdCurrentRate
            } else {
                flowDate = trade.buyDate
                outflowPreferred = -trade.costBasisLocal * trade.buyRate
                spxBuy = trade.spxPriceOnBuy
                usdBuyRate = trade.usdBuyRate
            }

            let inflowPreferred = trade.proceedsLocal * trade.sellRate
            portfolioFlows.append(CashFlow(date: flowDate, amount: outflowPreferred))
            portfolioFlows.append(CashFlow(date: trade.sellDate, amount: inflowPreferred))
            if usdBuyRate > 1e-9, trade.usdSellRate > 1e-9,
               let sBuy = spxBuy, sBuy > 1e-9,
               let sSell = trade.spxPriceOnSell, sSell > 1e-9 {
                let spxUnits = ((-outflowPreferred) / usdBuyRate) / sBuy
                let spxProceeds = spxUnits * sSell * trade.usdSellRate
                spxFlows.append(CashFlow(date: flowDate, amount: outflowPreferred))
                spxFlows.append(CashFlow(date: trade.sellDate, amount: spxProceeds))
            }
        }

        if abs(portfolioTerminalValue) > 1e-9 {
            portfolioFlows.append(CashFlow(date: inputs.today, amount: portfolioTerminalValue))
        }
        if abs(totalSPXUnits) > 1e-9, let spxToday = inputs.spxCurrentPrice, abs(spxToday) > 1e-9 {
            spxFlows.append(CashFlow(date: inputs.today,
                                     amount: totalSPXUnits * spxToday * inputs.usdCurrentRate))
        }
        let pRate = XIRR.rate(portfolioFlows).map { $0 * 100.0 }
        let sRate = (spxFlows.count >= 2) ? XIRR.rate(spxFlows).map { $0 * 100.0 } : nil
        return Result(
            portfolioXIRR: pRate,
            benchmarkXIRR: sRate,
            excludedHoldingsCount: totalExcluded,
            isYoungerThan30Days: false
        )
    }
}
