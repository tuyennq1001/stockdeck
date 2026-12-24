import Foundation

/// Transaction-based daily-linked Time-Weighted Return (TWR) engine.
///
/// Reconstructs daily held quantities from each portfolio's transaction ledger,
/// chains sub-period returns around external cash flows (`BUY` / `SELL` and
/// unpaired transfers), reconciles ending quantities against current holdings,
/// and surfaces every excluded portfolio or symbol transparently.
enum PortfolioTWR {
    struct Point: Equatable, Sendable {
        let date: Date
        let index: Double
    }

    struct PortfolioInput: Sendable {
        let name: String
        let holdings: [Holding]
        let transactions: [PortfolioTransaction]
    }

    struct Inputs: @unchecked Sendable {
        let portfolios: [PortfolioInput]
        let historyBySymbol: [String: [PricePoint]]
        let currentPriceBySymbol: [String: Double]
        let rateBySymbol: [String: Double]
        let periods: [(PortfolioOverview.PerformancePeriod, Date)]
        let today: Date
    }

    struct Result: Equatable, Sendable {
        let returns: [PortfolioOverview.PerformancePeriod: Double?]
        let inceptionDate: Date?
        let excludedPortfolios: [String]
        let mismatchedSymbols: [String]
        let unpricedSymbols: [String]
        let hasTransactions: Bool

        static let empty = Result(
            returns: [:],
            inceptionDate: nil,
            excludedPortfolios: [],
            mismatchedSymbols: [],
            unpricedSymbols: [],
            hasTransactions: false
        )

        var hasAnyExclusion: Bool {
            !excludedPortfolios.isEmpty || !mismatchedSymbols.isEmpty || !unpricedSymbols.isEmpty
        }
    }

    /// Evaluates TWR from a pre-captured Sendable snapshot.
    nonisolated static func evaluate(_ inputs: Inputs, calendar: Calendar = .current) -> Result {
        let todayStart = calendar.startOfDay(for: inputs.today)
        var excludedPortfolios: [String] = []
        var mismatchedSet = Set<String>()
        var unpricedSet = Set<String>()

        struct NormalizedTx {
            let day: Date
            let symbol: String
            let type: TransactionType
            let quantity: Double
            let price: Double
            let scale: Double
            let rate: Double
        }

        var acceptedTxs: [NormalizedTx] = []
        var includedSymbols = Set<String>()
        var anyPortfolioHasTransactions = false

        // Normalize price histories by canonical symbol, sorted ascending.
        var sortedHistory: [String: [(day: Date, close: Double)]] = [:]
        for (rawSym, points) in inputs.historyBySymbol {
            let canon = StockService.canonicalSymbol(for: rawSym)
            var byDay: [Date: Double] = [:]
            for p in points where p.close.isFinite && p.close > 0 {
                byDay[calendar.startOfDay(for: p.date)] = p.close
            }
            let sorted = byDay.keys.sorted().map { (day: $0, close: byDay[$0]!) }
            if !sorted.isEmpty {
                if let existing = sortedHistory[canon], existing.count >= sorted.count {
                    continue
                }
                sortedHistory[canon] = sorted
            }
        }

        var currentPrices: [String: Double] = [:]
        for (rawSym, price) in inputs.currentPriceBySymbol where price.isFinite && price > 0 {
            currentPrices[StockService.canonicalSymbol(for: rawSym)] = price
        }

        var rates: [String: Double] = [:]
        for (rawSym, rate) in inputs.rateBySymbol where rate.isFinite && rate > 0 {
            rates[StockService.canonicalSymbol(for: rawSym)] = rate
        }

        for portfolio in inputs.portfolios {
            if portfolio.transactions.isEmpty {
                if !portfolio.holdings.isEmpty {
                    excludedPortfolios.append(portfolio.name)
                }
                continue
            }
            anyPortfolioHasTransactions = true

            // Pair and cancel same-day internal TRANSFER_IN / TRANSFER_OUT of equal qty.
            let paired = cancelInternalTransfers(portfolio.transactions, calendar: calendar)

            var txNetQty: [String: Double] = [:]
            var hasTxPrice: Set<String> = []
            var portfolioNormalized: [NormalizedTx] = []

            for tx in paired {
                let sym = StockService.canonicalSymbol(for: tx.symbol)
                let qty = abs(tx.quantity)
                guard qty.isFinite, qty > 1e-12 else { continue }
                let day = calendar.startOfDay(for: tx.date)
                guard day <= todayStart else { continue }
                let isFund = tx.isJapaneseFund
                let scale = isFund ? 10000.0 : 1.0
                let price = (tx.price.isFinite && tx.price > 0) ? tx.price : 0
                if price > 0 { hasTxPrice.insert(sym) }
                let rate = rates[sym] ?? 1.0

                switch tx.type {
                case .buy, .transferIn, .spinOff:
                    txNetQty[sym, default: 0] += qty
                case .sell, .transferOut:
                    txNetQty[sym, default: 0] -= qty
                case .dividend, .split, .cashDeposit, .cashWithdrawal:
                    continue
                }

                portfolioNormalized.append(NormalizedTx(
                    day: day, symbol: sym, type: tx.type,
                    quantity: qty, price: price, scale: scale, rate: rate
                ))
            }

            var holdingQty: [String: Double] = [:]
            for h in portfolio.holdings where h.quantity.isFinite {
                let sym = StockService.canonicalSymbol(for: h.symbol)
                holdingQty[sym, default: 0] += h.quantity
            }

            var portfolioExcluded = Set<String>()
            let allSyms = Set(txNetQty.keys).union(holdingQty.keys)
            for sym in allSyms {
                let tq = txNetQty[sym] ?? 0
                let hq = holdingQty[sym] ?? 0
                let tolerance = max(1e-3, abs(hq) * 1e-4)
                if abs(tq - hq) > tolerance {
                    mismatchedSet.insert(sym)
                    portfolioExcluded.insert(sym)
                    continue
                }
                let hasAnyPrice = (sortedHistory[sym]?.isEmpty == false)
                    || currentPrices[sym] != nil
                    || hasTxPrice.contains(sym)
                if !hasAnyPrice {
                    unpricedSet.insert(sym)
                    portfolioExcluded.insert(sym)
                }
            }

            for tx in portfolioNormalized where !portfolioExcluded.contains(tx.symbol) {
                acceptedTxs.append(tx)
                includedSymbols.insert(tx.symbol)
            }
        }

        guard anyPortfolioHasTransactions, !acceptedTxs.isEmpty else {
            return Result(
                returns: [:],
                inceptionDate: nil,
                excludedPortfolios: excludedPortfolios.sorted(),
                mismatchedSymbols: mismatchedSet.sorted(),
                unpricedSymbols: unpricedSet.sorted(),
                hasTransactions: anyPortfolioHasTransactions
            )
        }

        // Group accepted transactions by day.
        var txsByDay: [Date: [NormalizedTx]] = [:]
        for tx in acceptedTxs {
            txsByDay[tx.day, default: []].append(tx)
        }
        guard let inceptionDay = txsByDay.keys.min() else {
            return Result.empty
        }

        // Collect chronological valuation days: tx days + history dates + cutoffs + today.
        var daySet = Set<Date>(txsByDay.keys)
        daySet.insert(todayStart)
        for (_, cutoff) in inputs.periods {
            let cDay = calendar.startOfDay(for: cutoff)
            if cDay >= inceptionDay && cDay <= todayStart {
                daySet.insert(cDay)
            }
        }
        for sym in includedSymbols {
            if let pts = sortedHistory[sym] {
                for p in pts where p.day >= inceptionDay && p.day <= todayStart {
                    daySet.insert(p.day)
                }
            }
        }
        let orderedDays = daySet.sorted()

        // Track forward-filled price per symbol, initialized lazily from first tx price or history.
        var histCursor: [String: Int] = [:]
        var lastPrice: [String: Double] = [:]
        var scaleBySymbol: [String: Double] = [:]
        for tx in acceptedTxs {
            scaleBySymbol[tx.symbol] = tx.scale
        }
        // Track fallback tx price for pre-history days (e.g. JP funds older than 1Y).
        var lastTxPrice: [String: Double] = [:]

        func currentUnitPrice(for sym: String, on day: Date) -> Double? {
            if let pts = sortedHistory[sym] {
                var idx = histCursor[sym] ?? 0
                while idx < pts.count && pts[idx].day <= day {
                    lastPrice[sym] = pts[idx].close
                    idx += 1
                }
                histCursor[sym] = idx
            }
            if day == todayStart, let live = currentPrices[sym] {
                return live
            }
            return lastPrice[sym] ?? lastTxPrice[sym]
        }

        var positions: [String: Double] = [:]
        var prevValue = 0.0
        var index = 1.0
        var curve: [Point] = []
        curve.reserveCapacity(orderedDays.count)

        for day in orderedDays {
            // 1. Advance prices for all currently held symbols & tx symbols on `day`.
            var dayTxs = txsByDay[day] ?? []
            var symbolsToPrice = Set(positions.keys)
            for tx in dayTxs {
                symbolsToPrice.insert(tx.symbol)
                if tx.price > 0 {
                    lastTxPrice[tx.symbol] = tx.price
                }
            }

            // Pre-update history cursors once per day.
            var resolvedPrice: [String: Double] = [:]
            for sym in symbolsToPrice {
                if let p = currentUnitPrice(for: sym, on: day) {
                    resolvedPrice[sym] = p
                }
            }

            // 2. Apply day's transactions and compute external cash flow (in preferred currency).
            var cashFlow = 0.0
            for tx in dayTxs {
                let effectivePrice = tx.price > 0 ? tx.price : (resolvedPrice[tx.symbol] ?? 0)
                let flowAmount = (tx.quantity * effectivePrice / tx.scale) * tx.rate
                switch tx.type {
                case .buy, .transferIn:
                    positions[tx.symbol, default: 0] += tx.quantity
                    cashFlow += flowAmount
                case .spinOff:
                    // Spin-off shares carry no external cash inflow (value jump stays inside return
                    // only if parent already reflected it; treat basis 0 or price-neutral if zero).
                    positions[tx.symbol, default: 0] += tx.quantity
                case .sell, .transferOut:
                    positions[tx.symbol, default: 0] -= tx.quantity
                    if abs(positions[tx.symbol] ?? 0) < 1e-8 {
                        positions.removeValue(forKey: tx.symbol)
                    }
                    cashFlow -= flowAmount
                case .dividend, .split, .cashDeposit, .cashWithdrawal:
                    continue
                }
            }

            // 3. End-of-day portfolio market value.
            var endValue = 0.0
            for (sym, qty) in positions {
                guard let price = resolvedPrice[sym] ?? lastPrice[sym] ?? lastTxPrice[sym] else { continue }
                let scale = scaleBySymbol[sym] ?? 1.0
                let rate = rates[sym] ?? 1.0
                endValue += (price / scale) * qty * rate
            }

            // 4. Chain daily sub-period return around external cash flow.
            if prevValue > 1e-6 {
                let numerator = endValue - cashFlow
                let factor = numerator / prevValue
                if factor.isFinite && factor > 0.01 && factor < 10.0 {
                    index *= factor
                }
            }

            curve.append(Point(date: day, index: index))
            prevValue = max(0, endValue)
        }

        // Compute returns for each requested period.
        var periodReturns: [PortfolioOverview.PerformancePeriod: Double?] = [:]
        guard let endPoint = curve.last, endPoint.index > 1e-9 else {
            return Result(
                returns: periodReturns,
                inceptionDate: inceptionDay,
                excludedPortfolios: excludedPortfolios.sorted(),
                mismatchedSymbols: mismatchedSet.sorted(),
                unpricedSymbols: unpricedSet.sorted(),
                hasTransactions: true
            )
        }

        for (period, cutoff) in inputs.periods {
            let cutoffDay = calendar.startOfDay(for: cutoff)
            let graceCutoff = cutoffDay.addingTimeInterval(7 * 86400)
            guard inceptionDay <= graceCutoff else {
                periodReturns[period] = nil
                continue
            }
            guard let startPoint = curve.last(where: { $0.date <= cutoffDay })
                ?? curve.first(where: { $0.date <= graceCutoff }),
                startPoint.index > 1e-9 else {
                periodReturns[period] = nil
                continue
            }
            let pct = ((endPoint.index / startPoint.index) - 1.0) * 100.0
            periodReturns[period] = pct.isFinite ? pct : nil
        }

        return Result(
            returns: periodReturns,
            inceptionDate: inceptionDay,
            excludedPortfolios: excludedPortfolios.sorted(),
            mismatchedSymbols: mismatchedSet.sorted(),
            unpricedSymbols: unpricedSet.sorted(),
            hasTransactions: true
        )
    }

    /// Removes matched same-day TRANSFER_IN / TRANSFER_OUT pairs of equal
    /// symbol and quantity so account-to-account moves never create fake flows.
    private nonisolated static func cancelInternalTransfers(
        _ transactions: [PortfolioTransaction],
        calendar: Calendar
    ) -> [PortfolioTransaction] {
        var transferIns: [(idx: Int, day: Date, sym: String, qty: Double)] = []
        var transferOuts: [(idx: Int, day: Date, sym: String, qty: Double)] = []
        for (idx, tx) in transactions.enumerated() {
            let day = calendar.startOfDay(for: tx.date)
            let sym = StockService.canonicalSymbol(for: tx.symbol)
            let qty = abs(tx.quantity)
            if tx.type == .transferIn {
                transferIns.append((idx, day, sym, qty))
            } else if tx.type == .transferOut {
                transferOuts.append((idx, day, sym, qty))
            }
        }
        var cancelled = Set<Int>()
        var matchedOuts = Set<Int>()
        for tin in transferIns {
            if let match = transferOuts.first(where: {
                !matchedOuts.contains($0.idx)
                    && $0.day == tin.day
                    && $0.sym == tin.sym
                    && abs($0.qty - tin.qty) < 1e-6
            }) {
                cancelled.insert(tin.idx)
                cancelled.insert(match.idx)
                matchedOuts.insert(match.idx)
            }
        }
        return transactions.enumerated()
            .filter { !cancelled.contains($0.offset) }
            .map(\.element)
    }
}
