import XCTest
@testable import StockDeck

final class PortfolioTWRTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }()

    private func d(_ year: Int, _ month: Int, _ day: Int) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testSubPeriodLinkingIgnoresDepositTiming() {
        // Day 1: Buy 1 A @ 100
        // Day 10: A = 120 (+20%), Buy 1 more A @ 120 (deposit should NOT distort TWR)
        // Day 20: A = 150 (+25% on sub-period) -> total TWR = 1.2 * 1.25 - 1 = +50%
        let txs = [
            Transaction(date: d(2026, 11, 1), symbol: "A", type: .buy, quantity: 1, price: 100),
            Transaction(date: d(2026, 11, 10), symbol: "A", type: .buy, quantity: 1, price: 120),
        ]
        let holdings = [Holding(symbol: "A", quantity: 2, avgPrice: 110, purchaseDate: d(2026, 11, 1))]
        let hist = [
            "A": [
                PricePoint(date: d(2026, 11, 1), close: 100),
                PricePoint(date: d(2026, 11, 10), close: 120),
                PricePoint(date: d(2026, 12, 1), close: 150),
            ]
        ]
        let res = PortfolioTWR.evaluate(
            PortfolioTWR.Inputs(
                portfolios: [.init(name: "Main", holdings: holdings, transactions: txs)],
                historyBySymbol: hist,
                currentPriceBySymbol: ["A": 150],
                rateBySymbol: ["A": 1],
                periods: [(.m1, d(2026, 11, 1)), (.y1, d(2025, 12, 1))],
                today: d(2026, 12, 1)
            ),
            calendar: cal
        )
        XCTAssertEqual((res.returns[.m1] ?? nil) ?? 0, 50.0, accuracy: 1e-4)
        // 1Y predates tx inception -> must be nil (—)
        XCTAssertNil(res.returns[.y1] ?? nil)
        XCTAssertTrue(res.mismatchedSymbols.isEmpty)
        XCTAssertTrue(res.excludedPortfolios.isEmpty)
    }

    func testChainsClosedSymbolIntoNewSymbol() {
        // Buy A @ 100, rises to 120 (+20%), sell all A @ 120, buy B @ 50, rises to 55 (+10%)
        // Linked TWR = 1.2 * 1.1 - 1 = +32%
        let txs = [
            Transaction(date: d(2026, 10, 1), symbol: "A", type: .buy, quantity: 10, price: 100),
            Transaction(date: d(2026, 10, 15), symbol: "A", type: .sell, quantity: 10, price: 120),
            Transaction(date: d(2026, 10, 20), symbol: "B", type: .buy, quantity: 20, price: 50),
        ]
        let holdings = [Holding(symbol: "B", quantity: 20, avgPrice: 50, purchaseDate: d(2026, 10, 20))]
        let hist = [
            "A": [PricePoint(date: d(2026, 10, 1), close: 100), PricePoint(date: d(2026, 10, 15), close: 120)],
            "B": [PricePoint(date: d(2026, 10, 20), close: 50), PricePoint(date: d(2026, 11, 1), close: 55)],
        ]
        let res = PortfolioTWR.evaluate(
            PortfolioTWR.Inputs(
                portfolios: [.init(name: "Rotate", holdings: holdings, transactions: txs)],
                historyBySymbol: hist,
                currentPriceBySymbol: ["B": 55],
                rateBySymbol: ["A": 1, "B": 1],
                periods: [(.m1, d(2026, 10, 1))],
                today: d(2026, 11, 1)
            ),
            calendar: cal
        )
        XCTAssertEqual((res.returns[.m1] ?? nil) ?? 0, 32.0, accuracy: 1e-4)
    }

    func testExcludesMismatchedSymbolAndNoTxPortfolio() {
        let goodTx = [Transaction(date: d(2026, 10, 1), symbol: "A", type: .buy, quantity: 10, price: 100)]
        let badTx = [Transaction(date: d(2026, 10, 1), symbol: "BAD", type: .sell, quantity: 5, price: 50)]
        let holdings = [Holding(symbol: "A", quantity: 10, avgPrice: 100, purchaseDate: d(2026, 10, 1))]
        let res = PortfolioTWR.evaluate(
            PortfolioTWR.Inputs(
                portfolios: [
                    .init(name: "Main", holdings: holdings, transactions: goodTx + badTx),
                    .init(name: "Binance", holdings: [Holding(symbol: "BTC-USD", quantity: 1, avgPrice: 50000)], transactions: []),
                ],
                historyBySymbol: ["A": [PricePoint(date: d(2026, 10, 1), close: 100), PricePoint(date: d(2026, 11, 1), close: 110)]],
                currentPriceBySymbol: ["A": 110],
                rateBySymbol: ["A": 1],
                periods: [(.m1, d(2026, 10, 1))],
                today: d(2026, 11, 1)
            ),
            calendar: cal
        )
        XCTAssertEqual((res.returns[.m1] ?? nil) ?? 0, 10.0, accuracy: 1e-4)
        XCTAssertEqual(res.excludedPortfolios, ["Binance"])
        XCTAssertEqual(res.mismatchedSymbols, ["BAD"])
    }

    func testCancelsSameDayInternalTransferPair() {
        let txs = [
            Transaction(date: d(2026, 10, 1), symbol: "SPGI", type: .buy, quantity: 16, price: 380),
            Transaction(date: d(2026, 10, 15), symbol: "SPGI", type: .transferOut, quantity: 16, price: 0),
            Transaction(date: d(2026, 10, 15), symbol: "SPGI", type: .transferIn, quantity: 16, price: 380),
        ]
        let holdings = [Holding(symbol: "SPGI", quantity: 16, avgPrice: 380, purchaseDate: d(2026, 10, 1))]
        let hist = ["SPGI": [PricePoint(date: d(2026, 10, 1), close: 380), PricePoint(date: d(2026, 11, 1), close: 418)]]
        let res = PortfolioTWR.evaluate(
            PortfolioTWR.Inputs(
                portfolios: [.init(name: "Tuyển", holdings: holdings, transactions: txs)],
                historyBySymbol: hist,
                currentPriceBySymbol: ["SPGI": 418],
                rateBySymbol: ["SPGI": 1],
                periods: [(.m1, d(2026, 10, 1))],
                today: d(2026, 11, 1)
            ),
            calendar: cal
        )
        XCTAssertEqual((res.returns[.m1] ?? nil) ?? 0, 10.0, accuracy: 1e-4)
        XCTAssertTrue(res.mismatchedSymbols.isEmpty)
    }
}
