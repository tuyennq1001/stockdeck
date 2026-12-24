import Foundation

/// A reconstructed point on the estimated portfolio value curve.
struct ValuePoint: Identifiable, Equatable, Sendable {
    let date: Date
    let value: Double
    var id: Date { date }
}

/// Estimates a past portfolio-value curve from each holding's real daily price
/// history times the *current* position — so the Overview chart shows a trend on
/// day one, before real daily snapshots accumulate.
///
/// This is explicitly an estimate (labelled as such in the UI): it assumes the
/// current holdings were held over the whole window and uses the current FX rate.
/// Real snapshots, once present, take precedence.
enum PortfolioBackfill {
    private struct CacheKey: Hashable {
        let holdingsKey: String
        let historyFingerprint: Int
        let ratesKey: String
    }
    private static var cache: [CacheKey: [ValuePoint]] = [:]
    private static let lock = NSLock()

    static func series(holdings: [Holding],
                       historyBySymbol: [String: [PricePoint]],
                       rateBySymbol: [String: Double]) -> [ValuePoint] {
        guard !holdings.isEmpty else { return [] }

        let hKey = holdings.map {
            "\($0.symbol):\($0.quantity):\($0.avgPrice):\($0.effectiveLeverage):\($0.isJapaneseFund)"
        }.sorted().joined(separator: "|")
        let rKey = rateBySymbol.map { "\($0.key):\($0.value)" }.sorted().joined(separator: "|")
        var historyHasher = Hasher()
        for symbol in Set(holdings.map(\.symbol)).sorted() {
            historyHasher.combine(symbol)
            for point in historyBySymbol[symbol] ?? [] {
                historyHasher.combine(point.date)
                historyHasher.combine(point.close)
            }
        }
        let key = CacheKey(holdingsKey: hKey, historyFingerprint: historyHasher.finalize(), ratesKey: rKey)

        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        // Collect all unique timestamps across holdings that have price history
        var allDatesSet = Set<Date>()
        for h in holdings {
            if let points = historyBySymbol[h.symbol] {
                for p in points {
                    allDatesSet.insert(p.date)
                }
            }
        }
        let sortedDates = allDatesSet.sorted()
        guard !sortedDates.isEmpty else {
            lock.lock()
            cache[key] = []
            lock.unlock()
            return []
        }

        // Build sorted (date, price) array per symbol
        var symbolHistory: [String: [(date: Date, price: Double)]] = [:]
        for h in holdings {
            if let points = historyBySymbol[h.symbol], !points.isEmpty {
                // A malformed imported quote must never reach Swift Charts as
                // NaN/Inf. Binance positions can legitimately have no cost
                // basis, so their persisted avgPrice may be non-finite.
                symbolHistory[h.symbol] = points
                    .filter { $0.close.isFinite }
                    .map { ($0.date, $0.close) }
                    .sorted(by: { $0.date < $1.date })
            }
        }

        // Exclude holdings with no price history from the reconstructed curve so
        // missing history (e.g. an unsupported token) never injects $0 or stale
        // avgPrice steps into historical dates.
        let pricedHoldings = holdings.filter { !(symbolHistory[$0.symbol]?.isEmpty ?? true) }
        guard !pricedHoldings.isEmpty else {
            lock.lock()
            cache[key] = []
            lock.unlock()
            return []
        }

        // Initialize fallback price per unit from each holding's earliest real
        // history point so holdings that start mid-window are back-filled smoothly.
        var lastPrice: [String: Double] = [:]
        var historyIndex: [String: Int] = [:]
        for h in pricedHoldings {
            let scale = (h.isJapaneseFund || StockService.codeToFundNameMap[h.symbol] != nil) ? 10000.0 : 1.0
            if let firstP = symbolHistory[h.symbol]?.first {
                lastPrice[h.symbol] = firstP.price / scale
            }
            historyIndex[h.symbol] = 0
        }

        var result: [ValuePoint] = []
        result.reserveCapacity(sortedDates.count)

        for date in sortedDates {
            for h in pricedHoldings {
                guard let points = symbolHistory[h.symbol] else { continue }
                var idx = historyIndex[h.symbol] ?? 0
                let scale = (h.isJapaneseFund || StockService.codeToFundNameMap[h.symbol] != nil) ? 10000.0 : 1.0
                while idx < points.count && points[idx].date <= date {
                    lastPrice[h.symbol] = points[idx].price / scale
                    idx += 1
                }
                historyIndex[h.symbol] = idx
            }

            var total = 0.0
            for h in pricedHoldings {
                guard let pricePerUnit = lastPrice[h.symbol] else { continue }
                let rate = rateBySymbol[h.symbol].flatMap { $0.isFinite ? $0 : nil } ?? 1.0
                let quantity = h.quantity.isFinite ? h.quantity : 0
                let leverage = h.effectiveLeverage.isFinite ? h.effectiveLeverage : 1
                let contribution = pricePerUnit * quantity * leverage * rate
                if contribution.isFinite { total += contribution }
            }
            if total.isFinite { result.append(ValuePoint(date: date, value: total)) }
        }

        let finalSeries = result.count > 200 ? {
            let step = Double(result.count - 1) / 199.0
            var sampled: [ValuePoint] = []
            sampled.reserveCapacity(200)
            for i in 0..<200 {
                let index = Int((Double(i) * step).rounded())
                if index < result.count {
                    sampled.append(result[index])
                }
            }
            return sampled
        }() : result

        lock.lock()
        if cache.count > 20 { cache.removeAll(keepingCapacity: true) }
        cache[key] = finalSeries
        lock.unlock()

        return finalSeries
    }
}

/// Change of a drawn value curve over its own span — the delta between its first
/// and last points. Drives the hero pill so it reflects the *selected* period
/// (24H/7D/1M/…) instead of always showing the day-over-day change.
enum PortfolioPeriodChange {
    /// Absolute change (last − first) over the series, or nil if under 2 points.
    static func value(_ points: [ValuePoint]) -> Double? {
        guard let first = points.first?.value, let last = points.last?.value,
              points.count >= 2 else { return nil }
        return last - first
    }

    /// Percentage change vs the first point, or nil if the span is degenerate
    /// (fewer than 2 points, or a starting value too close to zero to divide by).
    static func percent(_ points: [ValuePoint]) -> Double? {
        guard let first = points.first?.value, let last = points.last?.value,
              points.count >= 2, abs(first) >= 0.01 else { return nil }
        return (last - first) / abs(first) * 100
    }

    /// Compound Annual Growth Rate (CAGR) % over the series span.
    /// Returns nil if series has fewer than 2 points, first value <= 0, last value <= 0,
    /// or if span is less than 350 days (~1 year).
    static func cagr(_ points: [ValuePoint]) -> Double? {
        guard let firstPoint = points.first, let lastPoint = points.last,
              points.count >= 2, firstPoint.value > 0, lastPoint.value > 0 else { return nil }

        let days = Calendar.current.dateComponents([.day], from: firstPoint.date, to: lastPoint.date).day ?? 0
        guard days >= 350 else { return nil }

        let years = Double(days) / 365.25
        guard years >= 0.95 else { return nil }

        let ratio = lastPoint.value / firstPoint.value
        guard ratio >= 0.001 && ratio <= 1000.0 else { return nil }

        let cagrVal = (pow(ratio, 1.0 / years) - 1.0) * 100.0
        return cagrVal.isFinite ? cagrVal : nil
    }
}
