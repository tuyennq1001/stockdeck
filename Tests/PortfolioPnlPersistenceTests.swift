import XCTest
@testable import StockDeck

@MainActor
final class PortfolioPnlPersistenceTests: XCTestCase {

    func testDailyAndMonthlyPnlRangePerScope() {
        let storage = StorageService()
        let scopeAll = "test-all-" + UUID().uuidString
        let scope1 = UUID().uuidString
        let scope2 = UUID().uuidString

        // 1. Initial should be nil
        XCTAssertNil(storage.dailyPnlRange(for: scopeAll))
        XCTAssertNil(storage.monthlyPnlRange(for: scopeAll))
        XCTAssertNil(storage.pnlViewMode(for: scopeAll))
        XCTAssertNil(storage.heroCurveMode(for: scopeAll))

        // 2. Set distinct ranges per scope
        storage.setDailyPnlRange("3M", for: scopeAll)
        storage.setMonthlyPnlRange("1Y", for: scopeAll)
        storage.setPnlViewMode("Monthly P&L", for: scopeAll)
        storage.setHeroCurveMode("Simulated", for: scopeAll)

        storage.setDailyPnlRange("6M", for: scope1)
        storage.setMonthlyPnlRange("All", for: scope1)
        storage.setPnlViewMode("Daily P&L", for: scope1)
        storage.setHeroCurveMode("Actual", for: scope1)

        storage.setDailyPnlRange("1Y", for: scope2)
        storage.setMonthlyPnlRange("3Y", for: scope2)

        // 3. Verify per-scope independence
        XCTAssertEqual(storage.dailyPnlRange(for: scopeAll), "3M")
        XCTAssertEqual(storage.monthlyPnlRange(for: scopeAll), "1Y")
        XCTAssertEqual(storage.pnlViewMode(for: scopeAll), "Monthly P&L")
        XCTAssertEqual(storage.heroCurveMode(for: scopeAll), "Simulated")

        XCTAssertEqual(storage.dailyPnlRange(for: scope1), "6M")
        XCTAssertEqual(storage.monthlyPnlRange(for: scope1), "All")
        XCTAssertEqual(storage.pnlViewMode(for: scope1), "Daily P&L")
        XCTAssertEqual(storage.heroCurveMode(for: scope1), "Actual")

        XCTAssertEqual(storage.dailyPnlRange(for: scope2), "1Y")
        XCTAssertEqual(storage.monthlyPnlRange(for: scope2), "3Y")
        XCTAssertNil(storage.pnlViewMode(for: scope2))
        XCTAssertNil(storage.heroCurveMode(for: scope2))
    }

    func testAppDataExportAndApplyRoundTrip() {
        let storage = StorageService()
        let scope1 = "portfolio-alpha"
        let scope2 = "portfolio-beta"

        storage.setDailyPnlRange("6M", for: scope1)
        storage.setMonthlyPnlRange("All", for: scope1)
        storage.setPnlViewMode("Daily P&L", for: scope1)
        storage.setHeroCurveMode("Simulated", for: scope1)

        storage.setDailyPnlRange("3M", for: scope2)
        storage.setMonthlyPnlRange("1Y", for: scope2)
        storage.setPnlViewMode("Monthly P&L", for: scope2)
        storage.setHeroCurveMode("Actual", for: scope2)

        let exported = storage.exportAppData()

        XCTAssertEqual(exported.portfolioDailyPnlRanges?[scope1], "6M")
        XCTAssertEqual(exported.portfolioMonthlyPnlRanges?[scope1], "All")
        XCTAssertEqual(exported.portfolioPnlViewModes?[scope1], "Daily P&L")
        XCTAssertEqual(exported.portfolioHeroCurveModes?[scope1], "Simulated")

        XCTAssertEqual(exported.portfolioDailyPnlRanges?[scope2], "3M")
        XCTAssertEqual(exported.portfolioMonthlyPnlRanges?[scope2], "1Y")
        XCTAssertEqual(exported.portfolioPnlViewModes?[scope2], "Monthly P&L")
        XCTAssertEqual(exported.portfolioHeroCurveModes?[scope2], "Actual")

        // New instance applying exported data
        let storage2 = StorageService()
        storage2.applyAppData(exported)

        XCTAssertEqual(storage2.dailyPnlRange(for: scope1), "6M")
        XCTAssertEqual(storage2.monthlyPnlRange(for: scope1), "All")
        XCTAssertEqual(storage2.pnlViewMode(for: scope1), "Daily P&L")
        XCTAssertEqual(storage2.heroCurveMode(for: scope1), "Simulated")

        XCTAssertEqual(storage2.dailyPnlRange(for: scope2), "3M")
        XCTAssertEqual(storage2.monthlyPnlRange(for: scope2), "1Y")
        XCTAssertEqual(storage2.pnlViewMode(for: scope2), "Monthly P&L")
        XCTAssertEqual(storage2.heroCurveMode(for: scope2), "Actual")
    }

    func testClearAllAppDataResetsPnlRanges() {
        let storage = StorageService()
        let scope = "scope-test"

        storage.setDailyPnlRange("3M", for: scope)
        storage.setMonthlyPnlRange("1Y", for: scope)
        storage.setPnlViewMode("Monthly P&L", for: scope)
        storage.setHeroCurveMode("Simulated", for: scope)
        storage.setPnlChartStyle("Cumulative", for: scope)

        XCTAssertNotNil(storage.dailyPnlRange(for: scope))
        XCTAssertNotNil(storage.heroCurveMode(for: scope))
        XCTAssertEqual(storage.pnlChartStyle(for: scope), "Cumulative")

        storage.clearAllAppData()

        XCTAssertNil(storage.dailyPnlRange(for: scope))
        XCTAssertNil(storage.monthlyPnlRange(for: scope))
        XCTAssertNil(storage.pnlViewMode(for: scope))
        XCTAssertNil(storage.heroCurveMode(for: scope))
        XCTAssertNil(storage.pnlChartStyle(for: scope))
    }

    func testCumulativePnlDailyChronologicalAndSplit() {
        let day1 = Date(timeIntervalSince1970: 1 * 86400)
        let day2 = Date(timeIntervalSince1970: 2 * 86400)
        let day3 = Date(timeIntervalSince1970: 3 * 86400)

        // Rows passed newest-first, matching DailyPnl.rows output.
        let rows = [
            DailyPnlRow(date: day3, label: "Jan 3", pnl: -20, unrealizedPnl: -20, realizedPnl: nil, pnlPercent: nil),
            DailyPnlRow(date: day2, label: "Jan 2", pnl: 150, unrealizedPnl: nil, realizedPnl: 200, pnlPercent: nil),
            DailyPnlRow(date: day1, label: "Jan 1", pnl: 100, unrealizedPnl: 100, realizedPnl: nil, pnlPercent: nil),
        ]

        let pts = CumulativePnl.from(dailyRows: rows)
        XCTAssertEqual(pts.map(\.label), ["Jan 1", "Jan 2", "Jan 3"])
        // Day 1: R=0, U=100, Net=100
        XCTAssertEqual(pts[0].cumulativeRealized, 0, accuracy: 1e-9)
        XCTAssertEqual(pts[0].cumulativeUnrealized, 100, accuracy: 1e-9)
        XCTAssertEqual(pts[0].cumulativeTotal, 100, accuracy: 1e-9)
        // Day 2: unrealized fallback = 150 - 200 = -50 -> R=200, U=50, Net=250
        XCTAssertEqual(pts[1].cumulativeRealized, 200, accuracy: 1e-9)
        XCTAssertEqual(pts[1].cumulativeUnrealized, 50, accuracy: 1e-9)
        XCTAssertEqual(pts[1].cumulativeTotal, 250, accuracy: 1e-9)
        // Day 3: R=200, U=30, Net=230
        XCTAssertEqual(pts[2].cumulativeRealized, 200, accuracy: 1e-9)
        XCTAssertEqual(pts[2].cumulativeUnrealized, 30, accuracy: 1e-9)
        XCTAssertEqual(pts[2].cumulativeTotal, 230, accuracy: 1e-9)
        XCTAssertEqual(pts[2].periodTotal, -20, accuracy: 1e-9)
    }

    func testCumulativePnlMonthlyAndEmpty() {
        XCTAssertTrue(CumulativePnl.from(dailyRows: []).isEmpty)
        XCTAssertTrue(CumulativePnl.from(monthlyRows: []).isEmpty)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let m1 = cal.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let m2 = cal.date(from: DateComponents(year: 2026, month: 2, day: 1))!

        let rows = [
            MonthlyPnlRow(monthStart: m2, label: "Feb 2026", pnl: 50, unrealizedPnl: -150, realizedPnl: 200, pnlPercent: nil),
            MonthlyPnlRow(monthStart: m1, label: "Jan 2026", pnl: 300, unrealizedPnl: 300, realizedPnl: nil, pnlPercent: nil),
        ]
        let pts = CumulativePnl.from(monthlyRows: rows, calendar: cal)
        XCTAssertEqual(pts.map(\.label), ["2026/1", "2026/2"])
        XCTAssertEqual(pts[1].cumulativeRealized, 200, accuracy: 1e-9)
        XCTAssertEqual(pts[1].cumulativeUnrealized, 150, accuracy: 1e-9)
        XCTAssertEqual(pts[1].cumulativeTotal, 350, accuracy: 1e-9)
    }
}
