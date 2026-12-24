import XCTest
@testable import StockDeck

final class MovePositionTests: XCTestCase {

    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }()

    private func d(_ year: Int, _ month: Int, _ day: Int) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @MainActor
    private func createTestStorage() -> StorageService {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let fileURL = tempDir.appendingPathComponent("test_move_position.json")
        return StorageService(fileURL: fileURL)
    }

    @MainActor
    func testMoveMultipleLotsPreservesMetadataAndRecordsSingleTransferPair() {
        let storage = createTestStorage()
        let src = storage.createPortfolio(name: "Core US")
        let dst = storage.createPortfolio(name: "Long Term")

        let lot1 = Holding(
            symbol: "AAPL",
            quantity: 10,
            avgPrice: 150,
            purchaseDate: d(2025, 1, 15),
            leverage: 1.5,
            account: "Margin"
        )
        let lot2 = Holding(
            symbol: "aapl",
            quantity: 5,
            avgPrice: 180,
            purchaseDate: d(2025, 6, 1),
            leverage: nil,
            account: "Margin"
        )
        let other = Holding(symbol: "MSFT", quantity: 3, avgPrice: 400, purchaseDate: d(2025, 2, 1))

        if let sIdx = storage.portfolios.firstIndex(where: { $0.id == src.id }) {
            storage.portfolios[sIdx].holdings = [lot1, lot2, other]
        }

        let transferDate = d(2026, 12, 20)
        let movedCount = storage.movePosition(
            symbol: "AAPL",
            from: src.id,
            to: dst.id,
            transferPrice: 225.0,
            transferDate: transferDate
        )

        XCTAssertEqual(movedCount, 2)

        let updatedSrc = storage.portfolios.first { $0.id == src.id }!
        let updatedDst = storage.portfolios.first { $0.id == dst.id }!

        XCTAssertEqual(updatedSrc.holdings.map(\.symbol), ["MSFT"])
        XCTAssertEqual(updatedDst.holdings.count, 2)

        let movedLot1 = updatedDst.holdings.first { $0.id == lot1.id }!
        let movedLot2 = updatedDst.holdings.first { $0.id == lot2.id }!
        XCTAssertEqual(movedLot1.quantity, 10)
        XCTAssertEqual(movedLot1.avgPrice, 150)
        XCTAssertEqual(movedLot1.purchaseDate, d(2025, 1, 15))
        XCTAssertEqual(movedLot1.leverage, 1.5)
        XCTAssertEqual(movedLot1.account, "Margin")
        XCTAssertEqual(movedLot2.quantity, 5)
        XCTAssertEqual(movedLot2.avgPrice, 180)
        XCTAssertEqual(movedLot2.purchaseDate, d(2025, 6, 1))
        XCTAssertNil(movedLot2.leverage)
        XCTAssertEqual(movedLot2.account, "Margin")

        XCTAssertEqual(updatedSrc.transactions.count, 1)
        let outTx = updatedSrc.transactions[0]
        XCTAssertEqual(outTx.type, .transferOut)
        XCTAssertEqual(outTx.symbol, "AAPL")
        XCTAssertEqual(outTx.quantity, 15, accuracy: 1e-9)
        XCTAssertEqual(outTx.price, 225.0, accuracy: 1e-9)
        XCTAssertEqual(outTx.amount, 15 * 225.0, accuracy: 1e-9)
        XCTAssertEqual(outTx.date, transferDate)
        XCTAssertEqual(outTx.account, "Margin")
        XCTAssertEqual(outTx.notes, "Moved to Long Term")

        XCTAssertEqual(updatedDst.transactions.count, 1)
        let inTx = updatedDst.transactions[0]
        XCTAssertEqual(inTx.type, .transferIn)
        XCTAssertEqual(inTx.symbol, "AAPL")
        XCTAssertEqual(inTx.quantity, 15, accuracy: 1e-9)
        XCTAssertEqual(inTx.price, 225.0, accuracy: 1e-9)
        XCTAssertEqual(inTx.amount, 15 * 225.0, accuracy: 1e-9)
        XCTAssertEqual(inTx.date, transferDate)
        XCTAssertEqual(inTx.account, "Margin")
        XCTAssertEqual(inTx.notes, "Moved from Core US")
    }

    @MainActor
    func testMovePositionMixedAccountsClearsTransactionAccount() {
        let storage = createTestStorage()
        let src = storage.createPortfolio(name: "Src")
        let dst = storage.createPortfolio(name: "Dst")

        if let sIdx = storage.portfolios.firstIndex(where: { $0.id == src.id }) {
            storage.portfolios[sIdx].holdings = [
                Holding(symbol: "NVDA", quantity: 4, avgPrice: 100, account: "NISA"),
                Holding(symbol: "NVDA", quantity: 6, avgPrice: 120, account: "Taxable"),
            ]
        }

        storage.movePosition(symbol: "NVDA", from: src.id, to: dst.id, transferPrice: 140)

        XCTAssertNil(storage.portfolios.first { $0.id == src.id }!.transactions.first?.account)
        XCTAssertNil(storage.portfolios.first { $0.id == dst.id }!.transactions.first?.account)
    }

    @MainActor
    func testMovePositionKeepsDestinationLotsSeparate() {
        let storage = createTestStorage()
        let src = storage.createPortfolio(name: "A")
        let dst = storage.createPortfolio(name: "B")

        let existingDstLot = Holding(symbol: "TSLA", quantity: 2, avgPrice: 200, purchaseDate: d(2024, 5, 1))
        let srcLot = Holding(symbol: "TSLA", quantity: 5, avgPrice: 250, purchaseDate: d(2025, 3, 10))

        if let sIdx = storage.portfolios.firstIndex(where: { $0.id == src.id }) {
            storage.portfolios[sIdx].holdings = [srcLot]
        }
        if let dIdx = storage.portfolios.firstIndex(where: { $0.id == dst.id }) {
            storage.portfolios[dIdx].holdings = [existingDstLot]
        }

        let moved = storage.movePosition(symbol: "TSLA", from: src.id, to: dst.id, transferPrice: 300)
        XCTAssertEqual(moved, 1)

        let dstHoldings = storage.portfolios.first { $0.id == dst.id }!.holdings
        XCTAssertEqual(dstHoldings.count, 2)
        XCTAssertTrue(dstHoldings.contains { $0.id == existingDstLot.id })
        XCTAssertTrue(dstHoldings.contains { $0.id == srcLot.id })
    }

    @MainActor
    func testMovePositionJapaneseMutualFundScalesAmountBy10000() {
        let storage = createTestStorage()
        let src = storage.createPortfolio(name: "NISA")
        let dst = storage.createPortfolio(name: "Specific")

        let fundCode = "0331418A" // eMAXIS Slim All Country
        if let sIdx = storage.portfolios.firstIndex(where: { $0.id == src.id }) {
            storage.portfolios[sIdx].holdings = [
                Holding(symbol: fundCode, quantity: 50000, avgPrice: 20000, purchaseDate: d(2025, 4, 1)),
            ]
        }

        storage.movePosition(symbol: fundCode, from: src.id, to: dst.id, transferPrice: 25000)

        let outTx = storage.portfolios.first { $0.id == src.id }!.transactions[0]
        let inTx = storage.portfolios.first { $0.id == dst.id }!.transactions[0]
        XCTAssertEqual(outTx.amount, (50000 * 25000) / 10000.0, accuracy: 1e-6)
        XCTAssertEqual(inTx.amount, (50000 * 25000) / 10000.0, accuracy: 1e-6)
    }

    @MainActor
    func testMovePositionFallsBackToWeightedAvgPriceOrZero() {
        let storage = createTestStorage()
        let src = storage.createPortfolio(name: "Src")
        let dst = storage.createPortfolio(name: "Dst")

        if let sIdx = storage.portfolios.firstIndex(where: { $0.id == src.id }) {
            storage.portfolios[sIdx].holdings = [
                Holding(symbol: "AMD", quantity: 10, avgPrice: 100),
                Holding(symbol: "AMD", quantity: 30, avgPrice: 140),
                Holding(symbol: "BTC-USD", quantity: 1, avgPrice: .nan),
            ]
        }

        // Missing quote price -> weighted avg = (10*100 + 30*140)/40 = 130
        storage.movePosition(symbol: "AMD", from: src.id, to: dst.id, transferPrice: nil)
        XCTAssertEqual(storage.portfolios.first { $0.id == src.id }!.transactions.first?.price ?? -1, 130, accuracy: 1e-6)

        // Unknown cost basis + invalid price -> 0
        storage.movePosition(symbol: "BTC-USD", from: src.id, to: dst.id, transferPrice: .nan)
        let btcTx = storage.portfolios.first { $0.id == dst.id }!.transactions.first { $0.symbol == "BTC-USD" }
        XCTAssertEqual(btcTx?.price, 0)
        XCTAssertEqual(btcTx?.amount, 0)
    }

    @MainActor
    func testMovePositionAndMoveHoldingRejectSameOrReadOnlyPortfolios() {
        let storage = createTestStorage()
        let manualA = storage.createPortfolio(name: "Manual A")
        let manualB = storage.createPortfolio(name: "Manual B")
        let readOnly = Portfolio(
            name: "Binance",
            holdings: [Holding(symbol: "ETH-USD", quantity: 2, avgPrice: 2000)],
            sourceType: .binance(keychainId: "test-key")
        )
        storage.portfolios.append(readOnly)

        let hA = Holding(symbol: "SPY", quantity: 5, avgPrice: 500)
        if let aIdx = storage.portfolios.firstIndex(where: { $0.id == manualA.id }) {
            storage.portfolios[aIdx].holdings = [hA]
        }

        // Same portfolio
        XCTAssertEqual(storage.movePosition(symbol: "SPY", from: manualA.id, to: manualA.id, transferPrice: 510), 0)
        // Missing symbol
        XCTAssertEqual(storage.movePosition(symbol: "QQQ", from: manualA.id, to: manualB.id, transferPrice: 400), 0)
        // Read-only source
        XCTAssertEqual(storage.movePosition(symbol: "ETH-USD", from: readOnly.id, to: manualB.id, transferPrice: 3000), 0)
        // Read-only destination
        XCTAssertEqual(storage.movePosition(symbol: "SPY", from: manualA.id, to: readOnly.id, transferPrice: 510), 0)

        // Existing moveHolding also respects read-only guards
        storage.moveHolding(holdingId: hA.id, from: manualA.id, to: readOnly.id)
        let ethId = readOnly.holdings[0].id
        storage.moveHolding(holdingId: ethId, from: readOnly.id, to: manualB.id)

        XCTAssertEqual(storage.portfolios.first { $0.id == manualA.id }!.holdings.count, 1)
        XCTAssertEqual(storage.portfolios.first { $0.id == manualB.id }!.holdings.count, 0)
        XCTAssertEqual(storage.portfolios.first { $0.id == readOnly.id }!.holdings.count, 1)
        XCTAssertTrue(storage.portfolios.first { $0.id == manualA.id }!.transactions.isEmpty)
        XCTAssertTrue(storage.portfolios.first { $0.id == manualB.id }!.transactions.isEmpty)
    }

    @MainActor
    func testMovePositionReconcilesWithPortfolioTWR() {
        let storage = createTestStorage()
        let p1 = storage.createPortfolio(name: "P1")
        let p2 = storage.createPortfolio(name: "P2")

        if let i1 = storage.portfolios.firstIndex(where: { $0.id == p1.id }) {
            storage.portfolios[i1].holdings = [
                Holding(symbol: "AAPL", quantity: 10, avgPrice: 100, purchaseDate: d(2026, 10, 1)),
            ]
            storage.portfolios[i1].transactions = [
                Transaction(date: d(2026, 10, 1), symbol: "AAPL", type: .buy, quantity: 10, price: 100),
            ]
        }
        if let i2 = storage.portfolios.firstIndex(where: { $0.id == p2.id }) {
            storage.portfolios[i2].holdings = [
                Holding(symbol: "MSFT", quantity: 5, avgPrice: 200, purchaseDate: d(2026, 10, 1)),
            ]
            storage.portfolios[i2].transactions = [
                Transaction(date: d(2026, 10, 1), symbol: "MSFT", type: .buy, quantity: 5, price: 200),
            ]
        }

        storage.movePosition(symbol: "AAPL", from: p1.id, to: p2.id, transferPrice: 120, transferDate: d(2026, 10, 15))

        let hist = [
            "AAPL": [
                PricePoint(date: d(2026, 10, 1), close: 100),
                PricePoint(date: d(2026, 10, 15), close: 120),
                PricePoint(date: d(2026, 11, 1), close: 132),
            ],
            "MSFT": [
                PricePoint(date: d(2026, 10, 1), close: 200),
                PricePoint(date: d(2026, 10, 15), close: 210),
                PricePoint(date: d(2026, 11, 1), close: 220),
            ],
        ]

        let res = PortfolioTWR.evaluate(
            PortfolioTWR.Inputs(
                portfolios: storage.portfolios.map {
                    PortfolioTWR.PortfolioInput(
                        name: $0.name,
                        holdings: $0.holdings,
                        transactions: $0.transactions
                    )
                },
                historyBySymbol: hist,
                currentPriceBySymbol: ["AAPL": 132, "MSFT": 220],
                rateBySymbol: ["AAPL": 1, "MSFT": 1],
                periods: [(.m1, d(2026, 10, 1))],
                today: d(2026, 11, 1)
            ),
            calendar: cal
        )

        XCTAssertTrue(res.mismatchedSymbols.isEmpty)
        XCTAssertTrue(res.excludedPortfolios.isEmpty)
        XCTAssertNotNil(res.returns[.m1] ?? nil)
    }

    @MainActor
    func testMovePositionNetZeroLotsSkipsZeroQtyTransaction() {
        let storage = createTestStorage()
        let src = storage.createPortfolio(name: "Hedge")
        let dst = storage.createPortfolio(name: "Archive")

        if let sIdx = storage.portfolios.firstIndex(where: { $0.id == src.id }) {
            storage.portfolios[sIdx].holdings = [
                Holding(symbol: "SPY", quantity: 5, avgPrice: 500),
                Holding(symbol: "SPY", quantity: -5, avgPrice: 510),
            ]
        }

        let moved = storage.movePosition(symbol: "SPY", from: src.id, to: dst.id, transferPrice: 505)
        XCTAssertEqual(moved, 2)
        XCTAssertTrue(storage.portfolios.first { $0.id == src.id }!.holdings.isEmpty)
        XCTAssertEqual(storage.portfolios.first { $0.id == dst.id }!.holdings.count, 2)
        XCTAssertTrue(storage.portfolios.first { $0.id == src.id }!.transactions.isEmpty)
        XCTAssertTrue(storage.portfolios.first { $0.id == dst.id }!.transactions.isEmpty)
    }
}
