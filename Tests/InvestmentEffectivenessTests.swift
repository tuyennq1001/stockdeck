import XCTest
@testable import StockDeck

@MainActor
final class InvestmentEffectivenessTests: XCTestCase {
    private var stockService: StockService!
    private var storageService: StorageService!

    override func setUp() {
        super.setUp()
        stockService = StockService.shared
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        storageService = StorageService(fileURL: tempDir.appendingPathComponent("test_stockdeck.json"))
    }

    func testExcludesNilPurchaseDateHoldings() {
        let today = Date(timeIntervalSince1970: 1_700_000_000)
        let buyDate = today.addingTimeInterval(-365 * 86400)
        
        let holding1 = Holding(symbol: "AAPL", quantity: 10, avgPrice: 150, purchaseDate: buyDate)
        let holding2 = Holding(symbol: "MSFT", quantity: 5, avgPrice: 300, purchaseDate: nil) // excluded
        
        let result = InvestmentEffectiveness.evaluate(
            holdings: [holding1, holding2],
            stockService: stockService,
            storageService: storageService,
            today: today
        )
        
        XCTAssertEqual(result.excludedHoldingsCount, 1)
        XCTAssertFalse(result.isYoungerThan30Days)
    }

    func testJapaneseFundScalingInCashFlows() {
        let today = Date(timeIntervalSince1970: 1_700_000_000)
        let buyDate = today.addingTimeInterval(-365 * 86400)
        
        // Japanese mutual fund symbol where prices are quoted per 10,000 units
        // 100,000 units at avgPrice 10,000 JPY
        // costBasisLocal should be (10000 / 10000.0) * 100000 = 100,000 JPY
        let jpFundHolding = Holding(symbol: "03311187", quantity: 100_000, avgPrice: 10_000, purchaseDate: buyDate)
        XCTAssertTrue(jpFundHolding.isJapaneseFund)
        XCTAssertEqual(jpFundHolding.costBasisLocal, 100_000.0, accuracy: 1e-6)
        
        let result = InvestmentEffectiveness.evaluate(
            holdings: [jpFundHolding],
            stockService: stockService,
            storageService: storageService,
            today: today
        )
        
        XCTAssertEqual(result.excludedHoldingsCount, 0)
        XCTAssertFalse(result.isYoungerThan30Days)
    }

    func testShortPositionCashFlows() {
        let today = Date(timeIntervalSince1970: 1_700_000_000)
        let buyDate = today.addingTimeInterval(-365 * 86400)
        
        // Short 10 shares of TSLA at $200 (quantity = -10)
        // costBasisLocal = (200 / 1) * (-10) = -2000
        // Outflow at buyDate = -costBasisLocal = +2000 (proceeds received)
        let shortHolding = Holding(symbol: "TSLA", quantity: -10, avgPrice: 200, purchaseDate: buyDate)
        XCTAssertTrue(shortHolding.isShort)
        XCTAssertEqual(shortHolding.costBasisLocal, -2000.0, accuracy: 1e-6)
        
        let result = InvestmentEffectiveness.evaluate(
            holdings: [shortHolding],
            stockService: stockService,
            storageService: storageService,
            today: today
        )
        
        XCTAssertEqual(result.excludedHoldingsCount, 0)
        XCTAssertFalse(result.isYoungerThan30Days)
    }

    func testYoungerThan30DaysGuard() {
        let today = Date(timeIntervalSince1970: 1_700_000_000)
        let recentBuyDate = today.addingTimeInterval(-5 * 86400) // 5 days ago
        
        let recentHolding = Holding(symbol: "NVDA", quantity: 5, avgPrice: 400, purchaseDate: recentBuyDate)
        
        let result = InvestmentEffectiveness.evaluate(
            holdings: [recentHolding],
            stockService: stockService,
            storageService: storageService,
            today: today
        )
        
        XCTAssertTrue(result.isYoungerThan30Days)
        XCTAssertNil(result.portfolioXIRR)
        XCTAssertNil(result.benchmarkXIRR)
    }

    func testIncludesClosedTradesInXIRR() {
        let today = Date(timeIntervalSince1970: 1_750_000_000)
        let buyDate = today.addingTimeInterval(-365.25 * 86400)
        let sellDate = today

        // Closed trade: buy $1,000, sell $1,200 exactly 1 year later -> +20.0% annualized XIRR
        let closed = ClosedTrade(
            symbol: "AAPL",
            quantity: 10,
            buyPrice: 100,
            sellPrice: 120,
            buyDate: buyDate,
            sellDate: sellDate
        )
        let missingDate = ClosedTrade(
            symbol: "MSFT",
            quantity: 1,
            buyPrice: 100,
            sellPrice: 110,
            buyDate: nil,
            sellDate: sellDate
        )

        let result = InvestmentEffectiveness.evaluate(
            holdings: [],
            closedTrades: [closed, missingDate],
            stockService: stockService,
            storageService: storageService,
            today: today
        )

        XCTAssertEqual(result.excludedHoldingsCount, 1)
        XCTAssertFalse(result.isYoungerThan30Days)
        XCTAssertEqual(result.portfolioXIRR ?? 0, 20.0, accuracy: 0.2)
    }

    func testPeriodXIRRUsesOpeningValueAndIgnoresOlderClosedTrades() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let fourYearsAgo = cal.date(byAdding: .year, value: -4, to: today)!
        let threeYearsAgo = cal.date(byAdding: .year, value: -3, to: today)!
        let twoYearsAgo = cal.date(byAdding: .year, value: -2, to: today)!

        // Old closed trade completely before the 3Y window -> ignored in 3Y XIRR
        let oldClosed = ClosedTrade(
            symbol: "OLD_LOSS",
            quantity: 10,
            buyPrice: 200,
            sellPrice: 100,
            buyDate: fourYearsAgo,
            sellDate: cal.date(byAdding: .month, value: -38, to: today)!
        )
        // Open holding bought 4Y ago @ 100, was 100 at 3Y ago, rises to 133.1 today (~+10%/yr over 3Y)
        let openHolding = Holding(symbol: "TEST_XIRR_3Y", quantity: 10, avgPrice: 100, purchaseDate: fourYearsAgo)
        let inputs = InvestmentEffectiveness.Inputs(
            positions: [
                .init(
                    symbol: "TEST_XIRR_3Y",
                    purchaseDate: fourYearsAgo,
                    costBasisLocal: 1000,
                    costRate: 1,
                    currentPrice: 133.1,
                    scale: 1,
                    quantity: 10,
                    leverage: 1,
                    currentRate: 1,
                    usdCostRate: 1,
                    spxPriceOnPurchase: nil
                )
            ],
            closedTrades: [
                .init(
                    symbol: "OLD_LOSS",
                    buyDate: oldClosed.buyDate!,
                    sellDate: oldClosed.sellDate!,
                    scale: 1,
                    quantity: 10,
                    leverage: 1,
                    costBasisLocal: 2000,
                    proceedsLocal: 1000,
                    buyRate: 1,
                    sellRate: 1,
                    currentRate: 1,
                    usdBuyRate: 1,
                    usdSellRate: 1,
                    spxPriceOnBuy: nil,
                    spxPriceOnSell: nil
                )
            ],
            excludedHoldingsCount: 0,
            excludedClosedTradesCount: 0,
            historyBySymbol: [
                "TEST_XIRR_3Y": [
                    PricePoint(date: threeYearsAgo, close: 100),
                    PricePoint(date: twoYearsAgo, close: 110),
                    PricePoint(date: today, close: 133.1),
                ]
            ],
            spxPoints: [],
            spxCurrentPrice: nil,
            usdCurrentRate: 1,
            today: today
        )

        let res3Y = InvestmentEffectiveness.evaluate(inputs, range: .y3, calendar: cal)
        XCTAssertEqual(res3Y.portfolioXIRR ?? 0, 10.0, accuracy: 0.2)

        // 10Y predates earliest 4Y history -> must return nil
        let res10Y = InvestmentEffectiveness.evaluate(inputs, range: .y10, calendar: cal)
        XCTAssertNil(res10Y.portfolioXIRR)
    }

    func testDetectedCurrencyExchangeSuffixFallback() {
        XCTAssertEqual(StockService.detectedCurrency(for: "2846.HK"), "HKD")
        XCTAssertEqual(StockService.detectedCurrency(for: "2846.hk"), "HKD")
        XCTAssertEqual(StockService.detectedCurrency(for: "VOD.L"), "GBP")
        XCTAssertEqual(StockService.detectedCurrency(for: "RY.TO"), "CAD")
        XCTAssertEqual(StockService.detectedCurrency(for: "CVE.V"), "CAD")
        XCTAssertEqual(StockService.detectedCurrency(for: "CBA.AX"), "AUD")
        XCTAssertEqual(StockService.detectedCurrency(for: "D05.SI"), "SGD")
        XCTAssertEqual(StockService.detectedCurrency(for: "005930.KS"), "KRW")
        XCTAssertEqual(StockService.detectedCurrency(for: "035720.KQ"), "KRW")
        XCTAssertEqual(StockService.detectedCurrency(for: "NESN.SW"), "CHF")
        XCTAssertEqual(StockService.detectedCurrency(for: "SAP.DE"), "EUR")
        XCTAssertEqual(StockService.detectedCurrency(for: "MC.PA"), "EUR")
        XCTAssertEqual(StockService.detectedCurrency(for: "ASML.AS"), "EUR")
        XCTAssertEqual(StockService.detectedCurrency(for: "ENI.MI"), "EUR")
        XCTAssertEqual(StockService.detectedCurrency(for: "SAN.MC"), "EUR")

        // Live quote currency takes precedence over suffix fallback
        let cnyQuote = StockQuote(symbol: "82846.HK", name: "ETF", price: 50, change: 0, changePercent: 0, currency: "CNY")
        XCTAssertEqual(StockService.detectedCurrency(for: "82846.HK", quotes: ["82846.HK": cnyQuote]), "CNY")
        XCTAssertEqual(StockService.detectedCurrency(for: "AAPL"), "USD")
    }

    func testPrefersDailySPXOverMonthlyMaxSPX() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let oldDate = cal.date(from: DateComponents(year: 2015, month: 6, day: 1))!
        let monthStart = cal.date(from: DateComponents(year: 2024, month: 6, day: 1))!
        let midMonth = cal.date(from: DateComponents(year: 2024, month: 6, day: 15))!
        let today = cal.date(from: DateComponents(year: 2025, month: 6, day: 15))!

        let merged = InvestmentEffectiveness.mergedSPXPoints(
            daily: [
                PricePoint(date: monthStart, close: 5000),
                PricePoint(date: midMonth, close: 5500),
                PricePoint(date: today, close: 6050),
            ],
            max: [
                PricePoint(date: oldDate, close: 2100),
                PricePoint(date: monthStart, close: 5000),
                PricePoint(date: today, close: 5800),
            ]
        )

        XCTAssertEqual(merged.count, 4)
        XCTAssertEqual(merged.first?.close, 2100)
        XCTAssertEqual(merged[2].close, 5500)
        XCTAssertEqual(merged.last?.close, 6050)

        let prevDaily = stockService.priceHistory["^GSPC"]
        let prevMax = stockService.priceHistoryMax["^GSPC"]
        defer {
            stockService.priceHistory["^GSPC"] = prevDaily
            stockService.priceHistoryMax["^GSPC"] = prevMax
        }
        stockService.priceHistory["^GSPC"] = [
            PricePoint(date: monthStart, close: 5000),
            PricePoint(date: midMonth, close: 5500),
            PricePoint(date: today, close: 6050),
        ]
        stockService.priceHistoryMax["^GSPC"] = [
            PricePoint(date: oldDate, close: 2100),
            PricePoint(date: monthStart, close: 5000),
            PricePoint(date: today, close: 5800),
        ]

        let holding = Holding(symbol: "AAPL", quantity: 10, avgPrice: 100, purchaseDate: midMonth)
        let built = InvestmentEffectiveness.inputs(
            holdings: [holding],
            closedTrades: [],
            stockService: stockService,
            today: today
        )
        XCTAssertEqual(built.positions.first?.spxPriceOnPurchase, 5500)
        XCTAssertEqual(built.spxCurrentPrice, 6050)
    }
}
