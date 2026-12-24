import XCTest
@testable import StockDeck

final class JapaneseFundTests: XCTestCase {

    @MainActor
    func testJapaneseMutualFundSymbolDetection() {
        let stockService = StockService.shared
        XCTAssertTrue(stockService.isJapaneseMutualFund("9I31223A"))
        XCTAssertTrue(stockService.isJapaneseMutualFund("03311187"))
        XCTAssertTrue(stockService.isJapaneseMutualFund("0331423B"))
        XCTAssertTrue(stockService.isJapaneseMutualFund("9I31223A.JP"))

        XCTAssertFalse(stockService.isJapaneseMutualFund("AAPL"))
        XCTAssertFalse(stockService.isJapaneseMutualFund("GOOGL"))
        XCTAssertFalse(stockService.isJapaneseMutualFund("PLTR"))
        XCTAssertFalse(stockService.isJapaneseMutualFund("AMZNF"))
        XCTAssertFalse(stockService.isJapaneseMutualFund("7203.T"))
        XCTAssertFalse(stockService.isJapaneseMutualFund("^GSPC"))
        XCTAssertFalse(stockService.isJapaneseMutualFund("BTC-USD"))
    }

    func testJapaneseBrokerCSVImportParsing() {
        let csvContent = """
        約定日,受渡日,ファンド名,分配金,口座,取引,買付方法,数量［口］,単価,経費,為替レート
        2024/1/30,2024/2/2,iFreeNEXT NASDAQ100インデックス,再投資型,NISAつみたて投資枠,買付,積立,"32,432","30,834",0,-
        2024/3/11,2024/3/14,iFreeNEXT NASDAQ100インデックス,受取型,NISAつみたて投資枠,買付,積立,"15,884","31,478",0,-
        2024/6/11,2024/6/14,楽天・Ｓ＆Ｐ５００インデックス・ファンド(楽天・Ｓ＆Ｐ５００),再投資型,NISAつみたて投資枠,買付,積立,"74,025","13,509",0,-
        2024/11/14,2024/11/20,auAM Nifty50インド株ファンド,再投資型,NISA成長投資枠,買付,通常,"81,633","12,250",0,-
        2025/8/19,2025/8/22,iFreeNEXT NASDAQ100インデックス,受取型,NISAつみたて投資枠,解約,,"15,884","41,791",0,-
        2026/1/8,2026/1/14,楽天・プラス・Ｓ＆Ｐ５００インデックス・ファンド(楽天・プラス・Ｓ＆Ｐ５００),再投資型,NISAつみたて投資枠,買付,積立,"28,298","17,669",0,-
        """

        let portfolios = SpreadsheetIO.parseCSV(content: csvContent)
        XCTAssertNotNil(portfolios)
        XCTAssertGreaterThanOrEqual(portfolios?.count ?? 0, 1)

        let nisaTsumitate = portfolios?.first(where: { $0.name.contains("つみたて") })
        XCTAssertNotNil(nisaTsumitate)

        // Verify iFreeNEXT NASDAQ100 net units across lots: (32,432 + 15,884) - 15,884 = 32,432
        let totalNasdaqQty = nisaTsumitate?.holdings.filter({ $0.symbol == "04317188" || $0.symbol.contains("NASDAQ100") }).reduce(0) { $0 + $1.quantity } ?? 0
        XCTAssertEqual(totalNasdaqQty, 32432, accuracy: 0.1)

        // Verify Rakuten Plus S&P500 holding (merging both 2024 and 2026 purchases across lots)
        let totalPlusQty = nisaTsumitate?.holdings.filter({ $0.symbol == "9I31223A" }).reduce(0) { $0 + $1.quantity } ?? 0
        XCTAssertEqual(totalPlusQty, 102323, accuracy: 1.0)

        // Verify NISA Growth portfolio (NISA成長投資枠)
        let nisaGrowth = portfolios?.first(where: { $0.name.contains("成長") })
        XCTAssertNotNil(nisaGrowth)
        let niftyHolding = nisaGrowth?.holdings.first(where: { $0.symbol == "AY311238" })
        XCTAssertNotNil(niftyHolding)
        XCTAssertEqual(niftyHolding?.quantity ?? 0, 81633, accuracy: 0.1)
        XCTAssertEqual(niftyHolding?.avgPrice ?? 0, 12250, accuracy: 1.0)
    }

    func testParseJapaneseFundTemplateFile() {
        let templateURL = URL(fileURLWithPath: "template/tradehistory(INVST)_20260728.csv")
        guard FileManager.default.fileExists(atPath: templateURL.path) else { return }

        let portfolios = SpreadsheetIO.parseJapaneseFundCSV(from: templateURL)
        XCTAssertNotNil(portfolios)
        XCTAssertGreaterThanOrEqual(portfolios?.count ?? 0, 1)

        let allHoldings = portfolios?.flatMap { $0.holdings } ?? []
        XCTAssertGreaterThanOrEqual(allHoldings.count, 2)
    }

    func testGenerateAndParseJapaneseFundXLSXTemplate() {
        guard let xlsxData = SpreadsheetIO.generateJapaneseFundTemplateXLSXData() else {
            XCTFail("Failed to generate Japanese Fund XLSX template data")
            return
        }

        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".xlsx")
        try? xlsxData.write(to: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let portfolios = SpreadsheetIO.parseJapaneseFundCSV(from: tempURL)
        XCTAssertNotNil(portfolios, "Parsing generated Japanese Fund XLSX template should return portfolios")
        XCTAssertGreaterThanOrEqual(portfolios?.count ?? 0, 1)

        let allHoldings = portfolios?.flatMap { $0.holdings } ?? []
        XCTAssertGreaterThanOrEqual(allHoldings.count, 3, "Generated template should contain Japanese fund holdings")
    }

    func testParseJapaneseFundHistory() {
        // Mirrors the real Yahoo Japan `/quote/<code>/history` table: a date in
        // the `<th scope="row">` header, then 基準価額 as the first numeric cell.
        let html = """
        <table>
        <tr class="_Table__row_t3ju0_24"><th scope="row" class="_Table__header_t3ju0_1 styles-module-scss-module__001sWW__FundsHistoryContainer__cell">2026/8/6</th><td class="_Table__data_t3ju0_1"><span class="_StyledNumber_1arhg_1 _StyledNumber--vertical_1arhg_24"><span class="_StyledNumber__item_1arhg_6 _StyledNumber__item--small_1arhg_40"><span class="_StyledNumber__value_1arhg_9">19,940</span></span></span></td><td class="_Table__data_t3ju0_1"><span class="_StyledNumber__value_1arhg_9">-4</span></td></tr>
        <tr class="_Table__row_t3ju0_24 _Table__row--even_t3ju0_24"><th scope="row" class="_Table__header_t3ju0_1 styles-module-scss-module__001sWW__FundsHistoryContainer__cell">2026/8/5</th><td class="_Table__data_t3ju0_1"><span class="_StyledNumber__value_1arhg_9">19,944</span></td><td class="_Table__data_t3ju0_1"><span class="_StyledNumber__value_1arhg_9">+368</span></td></tr>
        <tr class="_Table__row_t3ju0_24"><th scope="row" class="_Table__header_t3ju0_1 styles-module-scss-module__001sWW__FundsHistoryContainer__cell">2026/8/3</th><td class="_Table__data_t3ju0_1"><span class="_StyledNumber__value_1arhg_9">19,090</span></td><td class="_Table__data_t3ju0_1"><span class="_StyledNumber__value_1arhg_9">-466</span></td></tr>
        </table>
        """

        let points = StockService.parseJapaneseFundHistory(html: html)

        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0].close, 19090, accuracy: 0.001)
        XCTAssertEqual(points[1].close, 19944, accuracy: 0.001)
        XCTAssertEqual(points[2].close, 19940, accuracy: 0.001)
        XCTAssertEqual(points.map(\.date).sorted(), points.map(\.date))

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let firstDay = calendar.dateComponents([.day], from: points[0].date).day
        XCTAssertEqual(firstDay, 3)
    }

    func testParseJapaneseFundQuoteFromDOM() {
        // Mirrors real Yahoo Finance Japan DOM with _BasePriceBoard and _StyledNumber__value
        let htmlPositive = """
        <title>楽天・プラス・S&amp;P500インデックス・ファンド【9I31223A】：基準価格・投資信託情報 - Yahoo!ファイナンス</title>
        <section class="_BasePriceBoard_k0vsv_10 _CommonPriceBoard_b3h1j_1">
            <span class="_StyledNumber__value_1arhg_9">19,952</span>
            <dt class="_PriceChangeLabel__term_hse06_35">前日比</dt>
            <span class="_StyledNumber__value_1arhg_9">+389</span>
            <span class="_StyledNumber__value_1arhg_9">+1.99</span>
        </section>
        """

        let quote = StockService.parseJapaneseFundQuote(html: htmlPositive, symbol: "9I31223A", targetCode: "9I31223A")
        XCTAssertNotNil(quote)
        XCTAssertEqual(quote?.price, 19952.0)
        XCTAssertEqual(quote?.change, 389.0)
        XCTAssertEqual(quote?.changePercent ?? 0, 1.99, accuracy: 0.001)
        XCTAssertEqual(quote?.regularMarketPreviousClose, 19952.0 - 389.0)
        XCTAssertEqual(quote?.name, "楽天・プラス・Ｓ＆Ｐ５００インデックス・ファンド")

        // Mirrors real Yahoo Finance Japan DOM with negative change
        let htmlNegative = """
        <title>楽天・高配当株式・日本ファンド【9I312252】：基準価格・投資信託情報 - Yahoo!ファイナンス</title>
        <section class="_BasePriceBoard_k0vsv_10 _CommonPriceBoard_b3h1j_1">
            <span class="_StyledNumber__value_1arhg_9">15,365</span>
            <dt class="_PriceChangeLabel__term_hse06_35">前日比</dt>
            <span class="_StyledNumber__value_1arhg_9">-158</span>
            <span class="_StyledNumber__value_1arhg_9">-1.02</span>
        </section>
        """

        let quoteNeg = StockService.parseJapaneseFundQuote(html: htmlNegative, symbol: "9I312252", targetCode: "9I312252")
        XCTAssertNotNil(quoteNeg)
        XCTAssertEqual(quoteNeg?.price, 15365.0)
        XCTAssertEqual(quoteNeg?.change, -158.0)
        XCTAssertEqual(quoteNeg?.changePercent ?? 0, -1.02, accuracy: 0.001)
    }

    func testParseJapaneseFundQuoteFromJSONScript() {
        // Mirrors Next.js preloaded state script tag with escaped quotes
        let htmlJSON = """
        <title>eMAXIS Slim 米国株式(S&amp;P500)【03311187】：基準価格 - Yahoo!ファイナンス</title>
        <script>
        {\\"priceBoard\\":{\\"code\\":\\"03311187\\",\\"price\\":{\\"value\\":\\"44,842\\",\\"changePrice\\":\\"876\\",\\"changePriceRate\\":\\"1.99\\",\\"updateDate\\":\\"9/24\\"}
        </script>
        """

        let quote = StockService.parseJapaneseFundQuote(html: htmlJSON, symbol: "03311187", targetCode: "03311187")
        XCTAssertNotNil(quote)
        XCTAssertEqual(quote?.price, 44842.0)
        XCTAssertEqual(quote?.change, 876.0)
        XCTAssertEqual(quote?.changePercent ?? 0, 1.99, accuracy: 0.001)
    }

    func testJapaneseMutualFundTradingDayAndSessionOpen() {
        let iso = ISO8601DateFormatter()
        let fridayMiddayJST = iso.date(from: "2026-09-25T13:28:00+09:00")!
        let saturdayMorningJST = iso.date(from: "2026-09-26T10:00:00+09:00")!
        let sundayAfternoonJST = iso.date(from: "2026-09-27T15:00:00+09:00")!

        let jpTz = TimeZone(identifier: "Asia/Tokyo")!

        // Weekday (Friday 13:28 JST): Both isTradingDay and isSessionOpen must be TRUE
        XCTAssertTrue(MarketCategory.isTradingDay(symbol: "9I31223A", at: fridayMiddayJST, customTimeZone: jpTz))
        XCTAssertTrue(MarketCategory.isSessionOpen(symbol: "9I31223A", at: fridayMiddayJST, customTimeZone: jpTz))

        // Weekends (Saturday & Sunday JST): Both must be FALSE
        XCTAssertFalse(MarketCategory.isTradingDay(symbol: "9I31223A", at: saturdayMorningJST, customTimeZone: jpTz))
        XCTAssertFalse(MarketCategory.isSessionOpen(symbol: "9I31223A", at: saturdayMorningJST, customTimeZone: jpTz))
        XCTAssertFalse(MarketCategory.isTradingDay(symbol: "9I31223A", at: sundayAfternoonJST, customTimeZone: jpTz))
        XCTAssertFalse(MarketCategory.isSessionOpen(symbol: "9I31223A", at: sundayAfternoonJST, customTimeZone: jpTz))
    }

    func testJapaneseFundAggregateAveragePricePreservesStandardScale() {
        let holding = Holding(symbol: "9I31223A", quantity: 1_036_239, avgPrice: 17886.68)
        let quote = StockQuote(
            symbol: "9I31223A",
            name: "楽天・プラス・S&P500",
            price: 20130.0,
            change: -67.0,
            changePercent: -0.33,
            currency: "JPY"
        )
        let position = PortfolioViewModel.ValuationPosition(
            holding: holding,
            portfolioId: UUID(),
            quote: quote,
            currency: "JPY",
            rate: 1.0,
            costRate: 1.0,
            isJapaneseFund: true,
            isMarketActive: true,
            type: "MUTUAL_FUND",
            hasLiveQuote: true
        )
        let snapshot = PortfolioViewModel.ValuationSnapshot(
            positions: [position],
            secondaryCurrency: "",
            secondaryRate: nil
        )

        let result = PortfolioViewModel.computeValuation(snapshot)
        let aggregate = result.aggregates["9I31223A"]
        XCTAssertNotNil(aggregate)
        // Average price must be quoted per 10,000 口 (~17,886.68), NOT per 1 口 (1.7886)
        XCTAssertEqual(aggregate?.avgPrice ?? 0, 17886.68, accuracy: 1e-2)
        // Native cost must still be properly scaled down by 10,000 for total Yen:
        // (17886.68 / 10000) * 1,036,239 ≈ 1,853,488.07 JPY
        XCTAssertEqual(aggregate?.nativeCost ?? 0, (17886.68 / 10000.0) * 1_036_239, accuracy: 1.0)
    }

    func testJapaneseFundMultipleLotsWeightedAveragePrice() {
        let lot1 = Holding(symbol: "9I31223A", quantity: 50_000, avgPrice: 16000.0)
        let lot2 = Holding(symbol: "9I31223A", quantity: 50_000, avgPrice: 18000.0)
        let quote = StockQuote(
            symbol: "9I31223A",
            name: "楽天・プラス・S&P500",
            price: 20000.0,
            change: 0,
            changePercent: 0,
            currency: "JPY"
        )
        let pid = UUID()
        let pos1 = PortfolioViewModel.ValuationPosition(
            holding: lot1, portfolioId: pid, quote: quote, currency: "JPY",
            rate: 1.0, costRate: 1.0, isJapaneseFund: true, isMarketActive: true,
            type: "MUTUAL_FUND", hasLiveQuote: true
        )
        let pos2 = PortfolioViewModel.ValuationPosition(
            holding: lot2, portfolioId: pid, quote: quote, currency: "JPY",
            rate: 1.0, costRate: 1.0, isJapaneseFund: true, isMarketActive: true,
            type: "MUTUAL_FUND", hasLiveQuote: true
        )
        let snapshot = PortfolioViewModel.ValuationSnapshot(
            positions: [pos1, pos2],
            secondaryCurrency: "",
            secondaryRate: nil
        )

        let result = PortfolioViewModel.computeValuation(snapshot)
        let aggregate = result.aggregates["9I31223A"]
        XCTAssertNotNil(aggregate)
        // Weighted average of 16,000 and 18,000 for equal quantities is 17,000
        XCTAssertEqual(aggregate?.avgPrice ?? 0, 17000.0, accuracy: 1e-4)
    }

    func testMergePriceHistoryPreservesOlderDaysAndUpdatesNewerRollingWindow() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        func d(_ day: Int) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 1, day: day))!
        }

        let existing = [
            PricePoint(date: d(1), close: 100),
            PricePoint(date: d(2), close: 101),
            PricePoint(date: d(3), close: 102),
            PricePoint(date: d(4), close: 103),
        ]
        // Incoming rolling window has fewer points (3 < 4), updates day 4, and adds day 5 & 6.
        let incoming = [
            PricePoint(date: d(4), close: 103.5),
            PricePoint(date: d(5), close: 104),
            PricePoint(date: d(6), close: 105),
        ]

        let merged = StockService.mergePriceHistory(existing: existing, incoming: incoming, calendar: cal)
        XCTAssertEqual(merged.map(\.date), [d(1), d(2), d(3), d(4), d(5), d(6)])
        XCTAssertEqual(merged.map(\.close), [100, 101, 102, 103.5, 104, 105])
    }

    func testBNSOLIsRecognizedAsStandardCrypto() {
        XCTAssertTrue(StorageService.isStandardCryptoSymbol("BNSOL"))
        XCTAssertTrue(StorageService.isStandardCryptoSymbol("BNSOL-USD"))
    }
}

