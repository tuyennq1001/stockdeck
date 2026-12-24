import SwiftUI

// Desktop-window input sheets, styled in the "private banking" design system
// (Inter, emerald, cards) so they match the window instead of the small popover
// forms. They reuse the SAME StorageService/StockService logic — only the
// presentation is new. The compact popover versions stay for the menu bar.

/// A DS-styled text field with its own emerald focus ring.
struct DSTextField: View {
    var placeholder: String
    @Binding var text: String
    var mono: Bool = false
    var isFocusedBinding: FocusState<Bool>.Binding? = nil
    @FocusState private var internalFocused: Bool

    private var activeFocused: Bool {
        isFocusedBinding?.wrappedValue ?? internalFocused
    }

    var body: some View {
        Group {
            if let binding = isFocusedBinding {
                TextField(LocalizedStringKey(placeholder), text: $text)
                    .focused(binding)
            } else {
                TextField(LocalizedStringKey(placeholder), text: $text)
                    .focused($internalFocused)
            }
        }
        .textFieldStyle(.plain)
        .font(mono ? DS.figure : DS.body)
        .foregroundStyle(DS.ink)
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.cardAlt))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(activeFocused ? DS.brand : DS.hairline, lineWidth: activeFocused ? 1.5 : 1))
        .animation(.easeOut(duration: 0.15), value: activeFocused)
        .onKeyPress(phases: .down) { press in
            if (press.key == KeyEquivalent("a") || press.characters.lowercased() == "a") &&
               (press.modifiers.contains(.command) || press.modifiers.contains(.control)) {
                NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                return .handled
            }
            return .ignored
        }
    }
}

/// A DS-styled date field that combines a text field (allowing keyboard Tab focus and direct typing)
/// with a button opening a fully custom month calendar.
struct DSDatePicker: View {
    @Binding var date: Date
    @State private var showCalendar = false
    @State private var dateText: String = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("YYYY-MM-DD", text: $dateText)
                .textFieldStyle(.plain)
                .font(DS.body)
                .foregroundStyle(DS.ink)
                .focused($focused)
                .onChange(of: dateText) { _, new in
                    if let parsed = parseDateString(new) {
                        date = parsed
                    }
                }
            Spacer()
            Button { showCalendar.toggle() } label: {
                Image(systemName: "calendar")
                    .font(.system(size: 13))
                    .foregroundStyle(focused || showCalendar ? DS.brand : DS.inkSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.cardAlt))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(focused || showCalendar ? DS.brand : DS.hairline, lineWidth: focused || showCalendar ? 1.5 : 1))
        .animation(.easeOut(duration: 0.15), value: focused || showCalendar)
        .onAppear {
            dateText = dateFormatter.string(from: date)
        }
        .onChange(of: date) { _, new in
            let formatted = dateFormatter.string(from: new)
            if dateText != formatted {
                dateText = formatted
            }
        }
        .popover(isPresented: $showCalendar, arrowEdge: .bottom) {
            DSCalendar(date: $date) { showCalendar = false }
                .padding(14)
                .frame(width: 268)
                .background(DS.card)
        }
    }

    private var dateFormatter: DateFormatter {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return df
    }

    private func parseDateString(_ str: String) -> Date? {
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        let isoFormatter = ISO8601DateFormatter()
        if let d = isoFormatter.date(from: trimmed) { return d }

        let formats = ["yyyy-MM-dd", "yyyy/MM/dd", "dd/MM/yyyy", "MM/dd/yyyy", "dd-MMM-yyyy", "dd-MMM"]
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        for fmt in formats {
            df.dateFormat = fmt
            if let d = df.date(from: trimmed) { return d }
        }
        return nil
    }
}

/// A hand-built month calendar in the design system: emerald selection, warm
/// neutrals, Monday-first grid.
private struct DSCalendar: View {
    @Binding var date: Date
    let onPick: () -> Void

    @State private var month: Date = Date()
    private let cal = Calendar.current

    private var weekdaySymbols: [String] {
        // Monday-first ordering of the locale's very-short weekday symbols.
        let syms = cal.veryShortWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(syms[first...] + syms[..<first])
    }

    /// Day cells for the visible month, with leading blanks for alignment.
    private var cells: [Date?] {
        guard let firstOfMonth = cal.date(from: cal.dateComponents([.year, .month], from: month)),
              let range = cal.range(of: .day, in: .month, for: firstOfMonth) else { return [] }
        let weekdayOfFirst = cal.component(.weekday, from: firstOfMonth) // 1=Sun…7=Sat
        let leading = (weekdayOfFirst - cal.firstWeekday + 7) % 7
        var out: [Date?] = Array(repeating: nil, count: leading)
        for day in range {
            out.append(cal.date(byAdding: .day, value: day - 1, to: firstOfMonth))
        }
        return out
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.inter(13, weight: .semibold, relativeTo: .body)).foregroundStyle(DS.ink)
                Spacer()
                stepButton("chevron.left") { shift(-1) }
                stepButton("chevron.right") { shift(1) }
            }
            HStack(spacing: 0) {
                ForEach(weekdaySymbols, id: \.self) { s in
                    Text(s).font(DS.micro).foregroundStyle(DS.inkTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day { dayCell(day) } else { Color.clear.frame(height: 30) }
                }
            }
        }
        .onAppear { month = date }
    }

    private func stepButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DS.inkSecondary).frame(width: 24, height: 24)
                .background(Circle().fill(DS.cardAlt))
        }.buttonStyle(.plain)
    }

    private func dayCell(_ day: Date) -> some View {
        let selected = cal.isDate(day, inSameDayAs: date)
        let isToday = cal.isDateInToday(day)
        return Button {
            date = day
            onPick()
        } label: {
            Text("\(cal.component(.day, from: day))")
                .font(.inter(12, weight: selected ? .bold : .regular, relativeTo: .caption).monospacedDigit())
                .foregroundStyle(selected ? .white : DS.ink)
                .frame(width: 30, height: 30)
                .background(
                    Circle().fill(selected ? DS.brand : .clear)
                )
                .overlay(
                    Circle().strokeBorder(isToday && !selected ? DS.brand.opacity(0.5) : .clear, lineWidth: 1)
                )
        }.buttonStyle(.plain)
    }

    private func shift(_ months: Int) {
        if let m = cal.date(byAdding: .month, value: months, to: month) { month = m }
    }
}

/// A labelled field block: uppercase DS label above a control.
struct FieldBlock<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(label)
            content
        }
    }
}

/// Shared sheet chrome: title + Cancel, DS ground, fixed width.
struct SheetShell<Content: View>: View {
    let title: String
    let onCancel: () -> Void
    var width: CGFloat = 460
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text(LocalizedStringKey(title)).font(DS.titleXL).tracking(-0.3).foregroundStyle(DS.ink)
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(.plain)
                    .font(.inter(12, weight: .medium, relativeTo: .body))
                    .foregroundStyle(DS.inkSecondary)
                    .keyboardShortcut(.cancelAction)
                    .pointingHandCursor()
            }
            content
        }
        .padding(24)
        .frame(width: width)
        .background(DS.ground)
    }
}

/// A brand-filled primary button (Add / Save / Create).
struct PrimaryButton: View {
    let title: String
    var enabled: Bool = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(LocalizedStringKey(title))
                .font(.inter(13, weight: .semibold, relativeTo: .body))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Capsule().fill(enabled ? DS.brand : DS.inkTertiary))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .keyboardShortcut(.defaultAction)
        .pointingHandCursor()
    }
}

// MARK: - Holding form (add / add-symbol / edit)

/// Add or edit a holding, DS-styled and wide. One view for three flows.
struct HoldingFormSheet: View {
    @EnvironmentObject var stockService: StockService
    @EnvironmentObject var storageService: StorageService

    enum Mode {
        case add(portfolioId: UUID)
        case addSymbol(symbol: String, portfolioId: UUID)
        case edit(portfolioId: UUID, holding: Holding)
    }
    let mode: Mode
    let onDismiss: () -> Void

    @State private var selectedPortfolioId: UUID?
    @State private var searchText = ""
    @State private var searchResults: [SearchResult] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var selectedSymbol: String?
    @State private var quantityText = ""
    @State private var avgPriceText = ""
    @State private var leverageText = ""
    @State private var isShort = false
    @State private var purchaseDate = Date()
    @FocusState private var searchFocused: Bool
    @FocusState private var quantityFocused: Bool

    private var portfolioId: UUID {
        switch mode {
        case .add(let id), .addSymbol(_, let id), .edit(let id, _): return id
        }
    }
    private var editingHolding: Holding? {
        if case .edit(_, let h) = mode { return h }
        return nil
    }
    private var isEditing: Bool { editingHolding != nil }
    private var fixedSymbol: String? {
        switch mode {
        case .addSymbol(let s, _): return s
        case .edit(_, let h): return h.symbol
        case .add: return nil
        }
    }
    private var symbol: String? { fixedSymbol ?? selectedSymbol }

    private var title: String {
        if let h = editingHolding { return "Edit \(h.symbol)" }
        return "Add holding"
    }

    var body: some View {
        SheetShell(title: title, onCancel: onDismiss) {
            // Symbol
            if let sym = symbol {
                symbolChip(sym, removable: fixedSymbol == nil)
            } else {
                searchField
            }

            FieldBlock("Portfolio") {
                Picker("Portfolio", selection: Binding(get: {
                    selectedPortfolioId ?? portfolioId
                }, set: { newId in
                    selectedPortfolioId = newId
                })) {
                    ForEach(storageService.portfolios) { p in
                        Text(p.name).tag(p.id)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if storageService.advancedPositions {
                FieldBlock("Position") {
                    SegmentedRangePicker(options: [false, true],
                                         label: { $0 ? "Short" : "Long" },
                                         selection: $isShort)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                FieldBlock("Quantity") { DSTextField(placeholder: "0", text: $quantityText, mono: true, isFocusedBinding: $quantityFocused) }
                FieldBlock("Avg cost") { DSTextField(placeholder: "0.00", text: $avgPriceText, mono: true) }
                if storageService.advancedPositions {
                    FieldBlock("Leverage") { DSTextField(placeholder: "1×", text: $leverageText, mono: true) }
                        .frame(width: 90)
                }
            }

            FieldBlock("Purchase date") {
                DSDatePicker(date: $purchaseDate)
            }

            if let info = costBasisInfo {
                Text(info).font(DS.caption).foregroundStyle(DS.inkTertiary)
            }

            PrimaryButton(title: isEditing ? "Save" : "Add", enabled: canSave, action: save)
        }
        .onAppear(perform: prefill)
    }

    // MARK: Symbol UI

    private func symbolChip(_ sym: String, removable: Bool) -> some View {
        HStack(spacing: 10) {
            SymbolLogo(symbol: sym, size: 30)
            Text(sym).font(.inter(14, weight: .semibold, relativeTo: .body).monospacedDigit()).foregroundStyle(DS.ink)
            if let name = stockService.quotes[sym]?.name, !name.isEmpty {
                Text(name).font(DS.caption).foregroundStyle(DS.inkTertiary).lineLimit(1)
            }
            Spacer()
            if removable {
                Button { selectedSymbol = nil; searchText = ""; searchResults = []; searchFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(DS.inkTertiary)
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.cardAlt))
    }

    private var searchField: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldBlock("Symbol") {
                DSTextField(placeholder: "Symbol, name or ISIN (e.g. AAPL)", text: $searchText, isFocusedBinding: $searchFocused)
                    .onChange(of: searchText) { _, new in runSearch(new) }
            }
            if !searchResults.isEmpty {
                VStack(spacing: 0) {
                    ForEach(searchResults.prefix(6)) { r in
                        Button { select(r) } label: {
                            HStack(spacing: 8) {
                                SymbolLogo(symbol: r.symbol, size: 24)
                                Text(r.symbol).font(DS.figure).foregroundStyle(DS.ink)
                                Text(r.name).font(DS.caption).foregroundStyle(DS.inkTertiary).lineLimit(1)
                                Spacer()
                                Text(r.exchange).font(DS.micro).foregroundStyle(DS.inkTertiary)
                            }
                            .padding(.vertical, 7).padding(.horizontal, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                        if r.id != searchResults.prefix(6).last?.id {
                            Divider().overlay(DS.hairline.opacity(0.6)).padding(.horizontal, 8)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.card))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.hairline))
            }
        }
    }

    private func runSearch(_ q: String) {
        searchTask?.cancel()
        guard q.count >= 1 else { searchResults = []; return }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            searchResults = await stockService.search(query: q)
        }
    }

    private func select(_ r: SearchResult) {
        searchTask?.cancel()
        selectedSymbol = r.symbol
        searchResults = []
        if let q = stockService.quotes[r.symbol] { avgPriceText = String(format: "%.2f", q.price) }
        quantityFocused = true
    }

    // MARK: Logic

    private var canSave: Bool {
        symbol != nil &&
            Double(quantityText.replacingOccurrences(of: ",", with: ".")).map { abs($0) > 0 } == true &&
            Double(avgPriceText.replacingOccurrences(of: ",", with: ".")).map { $0 > 0 } == true
    }

    private var costBasisInfo: String? {
        guard let sym = symbol,
              let quote = stockService.quotes[sym],
              quote.currency != storageService.preferredCurrency,
              let qty = Double(quantityText.replacingOccurrences(of: ",", with: ".")),
              let price = Double(avgPriceText.replacingOccurrences(of: ",", with: ".")),
              qty != 0, price > 0 else { return nil }
        let stockSym = StorageService.currencySymbol(for: quote.currency)
        let prefSym = StorageService.currencySymbol(for: storageService.preferredCurrency)
        let rate = stockService.rate(from: quote.currency, for: purchaseDate)
        let costStock = price * abs(qty)
        return "Cost basis: \(prefSym)\(String(format: "%.2f", costStock * rate))  (\(stockSym)\(String(format: "%.2f", costStock)) × \(String(format: "%.4f", rate)))"
    }

    private func prefill() {
        selectedPortfolioId = portfolioId
        if let h = editingHolding {
            if selectedSymbol == nil {
                selectedSymbol = h.symbol
            }
            quantityText = String(format: "%.2f", abs(h.quantity))
            avgPriceText = String(format: "%.2f", h.avgPrice)
            leverageText = (h.leverage.map { $0 != 1 ? String(format: "%g", $0) : "" }) ?? ""
            isShort = h.quantity < 0
            purchaseDate = h.purchaseDate ?? Date()
            quantityFocused = true
        } else if let sym = fixedSymbol, let q = stockService.quotes[sym] {
            avgPriceText = String(format: "%.2f", q.price)
            quantityFocused = true
        } else {
            searchFocused = true
        }
    }

    private func save() {
        let destPortfolioId = selectedPortfolioId ?? portfolioId
        if let h = editingHolding {
            let advanced = storageService.advancedPositions
            guard let qty = Double(quantityText.replacingOccurrences(of: ",", with: ".")),
                  let price = Double(avgPriceText.replacingOccurrences(of: ",", with: ".")),
                  abs(qty) > 0, price > 0 else { return }
            let short = advanced ? isShort : h.quantity < 0
            let signedQty = short ? -abs(qty) : abs(qty)
            let leverage: Double? = {
                guard advanced else { return h.leverage }
                guard let l = Double(leverageText.replacingOccurrences(of: ",", with: ".")), l > 0, l != 1 else { return nil }
                return l
            }()
            storageService.updateHolding(in: portfolioId, holdingId: h.id,
                                         quantity: signedQty, avgPrice: price,
                                         purchaseDate: purchaseDate, leverage: leverage)
            if destPortfolioId != portfolioId {
                storageService.moveHolding(holdingId: h.id, from: portfolioId, to: destPortfolioId)
            }
        } else {
            let advanced = storageService.advancedPositions
            guard let sym = symbol,
                  let qty = Double(quantityText.replacingOccurrences(of: ",", with: ".")),
                  let price = Double(avgPriceText.replacingOccurrences(of: ",", with: ".")),
                  price > 0, abs(qty) > 0 else { return }
            // Keep existing direction/leverage on a plain edit with Advanced off.
            let short = advanced ? isShort : false
            let signedQty = short ? -abs(qty) : abs(qty)
            let leverage: Double? = {
                guard advanced else { return nil }
                guard let l = Double(leverageText.replacingOccurrences(of: ",", with: ".")), l > 0, l != 1 else { return nil }
                return l
            }()
            storageService.addHolding(to: destPortfolioId, symbol: sym, quantity: signedQty, avgPrice: price, purchaseDate: purchaseDate, leverage: leverage)
        }
        Task { await stockService.refreshAll(storageService: storageService) }
        onDismiss()
    }
}

// MARK: - Move position

struct TargetMovePosition: Identifiable {
    let id = UUID()
    let portfolioId: UUID
    let symbol: String
    let quote: StockQuote?
}

/// Moves every active lot of a symbol from one editable portfolio to another,
/// keeping each purchase lot separate and recording one TRANSFER_OUT /
/// TRANSFER_IN transaction pair at the regular-session close price.
struct MovePositionSheet: View {
    @EnvironmentObject var storageService: StorageService
    @EnvironmentObject var stockService: StockService

    let portfolioId: UUID
    let symbol: String
    let quote: StockQuote?
    let onDismiss: () -> Void
    var onMoved: (() -> Void)? = nil

    @State private var selectedDestinationId: UUID? = nil

    private var canonicalSymbol: String {
        StockService.canonicalSymbol(for: symbol)
    }

    private var liveQuote: StockQuote? {
        stockService.quotes[symbol]
            ?? stockService.quotes[symbol.uppercased()]
            ?? quote
    }

    private var sourcePortfolio: Portfolio? {
        storageService.portfolios.first { $0.id == portfolioId }
    }

    private var destinationPortfolios: [Portfolio] {
        storageService.portfolios.filter { !$0.isReadOnly && $0.id != portfolioId }
    }

    private var targetPortfolio: Portfolio? {
        guard let destId = selectedDestinationId else { return nil }
        return storageService.portfolios.first { $0.id == destId }
    }

    private var lotsToMove: [Holding] {
        (sourcePortfolio?.holdings ?? []).filter {
            StockService.canonicalSymbol(for: $0.symbol) == canonicalSymbol
        }
    }

    private var totalQty: Double {
        HoldingLotAggregation.totalQuantity(lotsToMove)
    }

    private var regularSessionClosePrice: Double? {
        guard let p = liveQuote?.price, p.isFinite, p > 0 else { return nil }
        return p
    }

    private var fallbackAvgPrice: Double? {
        let weighted = HoldingLotAggregation.weightedAveragePrice(lotsToMove)
        return (weighted.isFinite && weighted > 0) ? weighted : nil
    }

    private var transferPrice: Double {
        regularSessionClosePrice ?? fallbackAvgPrice ?? 0
    }

    private var isUsingFallbackPrice: Bool {
        regularSessionClosePrice == nil
    }

    private var quoteCurrency: String {
        liveQuote?.currency ?? StockService.detectedCurrency(for: symbol)
    }

    private var priceSymbol: String {
        StorageService.isIndex(symbol: symbol, type: storageService.type(for: symbol))
            ? ""
            : StorageService.currencySymbol(for: quoteCurrency)
    }

    private var destinationAlreadyHasSymbol: Bool {
        guard let target = targetPortfolio else { return false }
        return target.holdings.contains {
            StockService.canonicalSymbol(for: $0.symbol) == canonicalSymbol
        }
    }

    private var sourceHasEmptyTxWithRemainingHoldings: Bool {
        guard let src = sourcePortfolio, src.transactions.isEmpty else { return false }
        let remaining = src.holdings.filter {
            StockService.canonicalSymbol(for: $0.symbol) != canonicalSymbol
        }
        return !remaining.isEmpty
    }

    private var targetHasEmptyTxWithExistingHoldings: Bool {
        guard let target = targetPortfolio else { return false }
        return target.transactions.isEmpty && !target.holdings.isEmpty
    }

    private var canMove: Bool {
        guard let src = sourcePortfolio, !src.isReadOnly,
              let target = targetPortfolio, !target.isReadOnly,
              target.id != src.id,
              !lotsToMove.isEmpty
        else { return false }
        return true
    }

    var body: some View {
        SheetShell(title: "Move Position", onCancel: onDismiss, width: 460) {
            if sourcePortfolio?.isReadOnly == true {
                Text("Read-only portfolios cannot be modified.")
                    .font(DS.caption)
                    .foregroundStyle(DS.inkSecondary)
            } else if lotsToMove.isEmpty {
                Text("No active lots found for this symbol in the selected portfolio.")
                    .font(DS.caption)
                    .foregroundStyle(DS.inkSecondary)
            } else if destinationPortfolios.isEmpty {
                Text("Create another editable portfolio to move this position.")
                    .font(DS.caption)
                    .foregroundStyle(DS.inkSecondary)
            } else {
                // Summary card
                HStack(spacing: 12) {
                    SymbolLogo(symbol: symbol, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: StockService.beautifiedSymbol(symbol))
                            .font(DS.bodyStrong)
                            .foregroundStyle(DS.ink)
                        if let name = liveQuote?.name, !name.isEmpty {
                            Text(verbatim: name)
                                .font(DS.caption)
                                .foregroundStyle(DS.inkTertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(lotsToMove.count) lot\(lotsToMove.count == 1 ? "" : "s")")
                            .font(DS.micro)
                            .foregroundStyle(DS.inkTertiary)
                        Text("\(StorageService.formatNumber(totalQty, decimals: totalQty.truncatingRemainder(dividingBy: 1) == 0 ? 0 : 4)) sh")
                            .font(DS.figure)
                            .foregroundStyle(DS.ink)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.cardAlt))

                HStack(alignment: .top, spacing: 12) {
                    FieldBlock("From") {
                        Text(verbatim: sourcePortfolio?.name ?? "—")
                            .font(DS.body)
                            .foregroundStyle(DS.inkSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.cardAlt))
                    }

                    FieldBlock("To Portfolio") {
                        Picker("To Portfolio", selection: Binding(
                            get: { selectedDestinationId ?? destinationPortfolios.first?.id },
                            set: { selectedDestinationId = $0 }
                        )) {
                            ForEach(destinationPortfolios) { p in
                                Text(verbatim: p.name).tag(Optional(p.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(DS.cardAlt))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(DS.hairline, lineWidth: 1))
                    }
                }

                // Transfer price & date info
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Transfer transaction price")
                            .font(DS.caption)
                            .foregroundStyle(DS.inkSecondary)
                        Spacer()
                        Text(verbatim: StorageService.formatAmount(
                            transferPrice,
                            symbol: priceSymbol,
                            decimals: storageService.resolvedPriceDecimals(symbol: symbol, price: transferPrice)
                        ))
                        .font(DS.figure)
                        .foregroundStyle(DS.ink)
                    }
                    HStack {
                        Text("Transfer date")
                            .font(DS.caption)
                            .foregroundStyle(DS.inkSecondary)
                        Spacer()
                        Text(verbatim: TradeDateKey.ymdString(from: Date()))
                            .font(DS.figure)
                            .foregroundStyle(DS.inkSecondary)
                    }
                    Text("Records one TRANSFER_OUT / TRANSFER_IN pair using today's date and the regular-session close price. Each lot keeps its original purchase date, cost basis, leverage, and account.")
                        .font(DS.micro)
                        .foregroundStyle(DS.inkTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.cardAlt))

                if isUsingFallbackPrice {
                    bannerRow(
                        icon: "info.circle",
                        color: DS.brand,
                        text: fallbackAvgPrice != nil
                            ? "Regular-session quote is unavailable; weighted average cost will be used for the transfer record."
                            : "Regular-session quote and cost basis are unavailable; 0 will be recorded as the transfer price."
                    )
                }

                if abs(totalQty) <= 1e-12 {
                    bannerRow(
                        icon: "info.circle",
                        color: DS.brand,
                        text: "Net quantity is 0; lots will be moved without creating a zero-quantity transfer transaction."
                    )
                }

                if destinationAlreadyHasSymbol, let target = targetPortfolio {
                    bannerRow(
                        icon: "square.stack.3d.up",
                        color: DS.brand,
                        text: "Destination portfolio \"\(target.name)\" already holds \(StockService.beautifiedSymbol(symbol)). Lots will be kept separate without merging."
                    )
                }

                if sourceHasEmptyTxWithRemainingHoldings || targetHasEmptyTxWithExistingHoldings {
                    let affected: [String] = [
                        sourceHasEmptyTxWithRemainingHoldings ? sourcePortfolio?.name : nil,
                        targetHasEmptyTxWithExistingHoldings ? targetPortfolio?.name : nil
                    ].compactMap { $0 }
                    bannerRow(
                        icon: "exclamationmark.triangle",
                        color: .orange,
                        text: "Adding a transfer record to \(affected.joined(separator: ", ")) (which previously had no transaction history) will cause TWR to start reconciling all other holdings in that portfolio."
                    )
                }

                PrimaryButton(title: "Move Position", enabled: canMove, action: performMove)
            }
        }
        .onAppear {
            if selectedDestinationId == nil || !destinationPortfolios.contains(where: { $0.id == selectedDestinationId }) {
                selectedDestinationId = destinationPortfolios.first?.id
            }
        }
    }

    private func bannerRow(icon: String, color: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .padding(.top, 1)
            Text(verbatim: text)
                .font(DS.micro)
                .foregroundStyle(DS.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(color.opacity(0.22), lineWidth: 1))
    }

    private func performMove() {
        guard let destId = selectedDestinationId, canMove else { return }
        let moved = storageService.movePosition(
            symbol: symbol,
            from: portfolioId,
            to: destId,
            transferPrice: transferPrice,
            transferDate: Date()
        )
        if moved > 0 {
            onMoved?()
        }
        onDismiss()
    }
}

// MARK: - Rename portfolio

struct RenamePortfolioSheet: View {
    @EnvironmentObject var storageService: StorageService
    let portfolioId: UUID
    let onDismiss: () -> Void
    @State private var name: String

    init(portfolioId: UUID, currentName: String, onDismiss: @escaping () -> Void) {
        self.portfolioId = portfolioId
        self.onDismiss = onDismiss
        _name = State(initialValue: currentName)
    }

    var body: some View {
        SheetShell(title: "Rename portfolio", onCancel: onDismiss, width: 380) {
            FieldBlock("Name") { DSTextField(placeholder: "Portfolio name", text: $name) }
            PrimaryButton(title: "Save", enabled: !trimmed.isEmpty, action: save)
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }
    private func save() {
        guard !trimmed.isEmpty else { return }
        storageService.renamePortfolio(id: portfolioId, name: trimmed)
        onDismiss()
    }
}

// MARK: - Portfolio notifications

/// DS-styled create/manage sheet for a portfolio's recurring notifications.
struct PortfolioNotificationsSheet: View {
    @EnvironmentObject var storageService: StorageService
    let portfolioId: UUID
    let portfolioName: String
    let onDismiss: () -> Void

    @State private var newMode: PortfolioNotificationMode = .dailyPercent
    @State private var thresholdText = ""

    private var currencySymbol: String { StorageService.currencySymbol(for: storageService.preferredCurrency) }
    private var existing: [PortfolioNotification] { storageService.notifications(for: portfolioId) }
    private var thresholdUnit: String {
        switch newMode.thresholdKind {
        case .percent: return "%"
        case .currency: return currencySymbol
        case .hour: return "h"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Notifications · \(portfolioName)").font(DS.titleXL).tracking(-0.3).foregroundStyle(DS.ink)
                Spacer()
                Button("Done", action: onDismiss).buttonStyle(.plain)
                    .font(.inter(12, weight: .semibold, relativeTo: .body)).foregroundStyle(DS.brand)
                    .keyboardShortcut(.cancelAction)
            }

            if !existing.isEmpty {
                VStack(spacing: 0) {
                    ForEach(existing) { n in
                        HStack(spacing: 10) {
                            Image(systemName: n.mode.systemImage).font(.system(size: 12))
                                .foregroundStyle(n.isEnabled ? DS.brand : DS.inkTertiary).frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(n.mode.label).font(DS.bodyStrong).foregroundStyle(DS.ink)
                                Text(describe(n)).font(DS.micro).foregroundStyle(DS.inkTertiary)
                            }
                            Spacer()
                            DSToggle(isOn: Binding(
                                get: { n.isEnabled },
                                set: { storageService.setPortfolioNotificationEnabled(id: n.id, in: portfolioId, enabled: $0) }))
                            Button { storageService.removePortfolioNotification(id: n.id, from: portfolioId) } label: {
                                Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(DS.inkTertiary)
                            }.buttonStyle(.plain)
                        }
                        .padding(.vertical, 8)
                        if n.id != existing.last?.id { Divider().overlay(DS.hairline.opacity(0.6)) }
                    }
                }
                .padding(.horizontal, 4)
            }

            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Add notification")
                DSPicker(options: PortfolioNotificationMode.allCases.map { ($0, $0.label) },
                         selection: $newMode, width: 240)
                    .onChange(of: newMode) { prefill() }
                Text(newMode.help).font(DS.caption).foregroundStyle(DS.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text(LocalizedStringKey(thresholdFieldLabel)).font(DS.caption).foregroundStyle(DS.inkSecondary)
                    DSTextField(placeholder: placeholder, text: $thresholdText, mono: true).frame(width: 110)
                    Text(thresholdUnit).font(DS.body).foregroundStyle(DS.inkSecondary)
                    Spacer()
                }
                PrimaryButton(title: "Add", enabled: (parsed ?? 0) > 0, action: add)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.cardAlt))

            if !storageService.discordEnabled {
                Text("Tip: enable the Discord/Slack webhook in Settings to also receive these on your phone.")
                    .font(DS.micro).foregroundStyle(DS.inkTertiary)
            }
        }
        .padding(24)
        .frame(width: 460)
        .background(DS.ground)
        .onAppear(perform: prefill)
    }

    private var parsed: Double? { Double(thresholdText.replacingOccurrences(of: ",", with: ".")) }
    private var thresholdFieldLabel: String {
        switch newMode.thresholdKind {
        case .percent: return "Step"
        case .currency: return newMode == .milestone ? "Every" : "Step"
        case .hour: return "After"
        }
    }
    private var placeholder: String {
        switch newMode.thresholdKind {
        case .percent: return "1"
        case .currency: return newMode == .milestone ? "10000" : "250"
        case .hour: return "22"
        }
    }
    private func prefill() {
        thresholdText = (newMode.thresholdKind == .currency || newMode.thresholdKind == .hour)
            ? String(format: "%.0f", newMode.defaultThreshold)
            : String(format: "%g", newMode.defaultThreshold)
    }
    private func add() {
        guard let v = parsed, v > 0 else { return }
        storageService.addPortfolioNotification(PortfolioNotification(mode: newMode, threshold: v), to: portfolioId)
        prefill()
    }
    private func describe(_ n: PortfolioNotification) -> String {
        switch n.mode {
        case .dailyPercent: return "Every ±\(String(format: "%g", n.threshold))% move today"
        case .dailyAbsolute: return "Every ±\(currencySymbol)\(String(format: "%g", n.threshold)) move today"
        case .milestone: return "Every \(currencySymbol)\(String(format: "%g", n.threshold)) crossed"
        case .dailySummary: return "Daily after \(String(format: "%.0f", n.threshold)):00"
        }
    }
}

// MARK: - Watchlist search

/// DS-styled search to add symbols to the watchlist.
struct WatchlistSearchSheet: View {
    @EnvironmentObject var stockService: StockService
    @EnvironmentObject var storageService: StorageService
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var filter: AssetFilter = .all
    @State private var hoveredSymbol: String? = nil
    @FocusState private var isFieldFocused: Bool

    enum AssetFilter: String, CaseIterable {
        case all, stocks, funds, crypto
        var label: String {
            switch self {
            case .all: "All"
            case .stocks: "Stocks"
            case .funds: "Funds"
            case .crypto: "Crypto"
            }
        }
    }

    private var filteredResults: [SearchResult] {
        switch filter {
        case .all: return results
        case .stocks: return results.filter { r in
            let t = r.type.uppercased()
            return t == "EQUITY" || t == "ETF" || t == "INDEX" || t == "STOCK" || t == "FUTURE" || t == "COMMODITY"
        }
        case .funds: return results.filter { r in
            let t = r.type.uppercased()
            return t == "MUTUALFUND" || t == "MONEYMARKET" || t == "BOND"
        }
        case .crypto: return results.filter { r in
            r.type.uppercased() == "CRYPTOCURRENCY"
        }
        }
    }

    private var looksLikeISIN: Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.count == 12 && q.prefix(2).allSatisfy(\.isLetter) && q.dropFirst(2).allSatisfy { $0.isLetter || $0.isNumber }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Add to watchlist").font(DS.titleXL).tracking(-0.3).foregroundStyle(DS.ink)
                Spacer()
                Button("Done", action: onDismiss).buttonStyle(.plain)
                    .font(.inter(12, weight: .medium, relativeTo: .body)).foregroundStyle(DS.brand)
                    .keyboardShortcut(.cancelAction)
            }
            DSTextField(
                placeholder: "Symbol, name or ISIN (e.g. AAPL, Tesla)",
                text: $query,
                isFocusedBinding: $isFieldFocused
            )
                .onChange(of: query) { _, new in runSearch(new) }

            // Filter tabs
            HStack(spacing: 4) {
                ForEach(AssetFilter.allCases, id: \.self) { f in
                    Button(f.label) { filter = f }
                        .font(.inter(11, weight: .semibold, relativeTo: .caption))
                        .foregroundStyle(filter == f ? DS.ink : DS.inkTertiary)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(filter == f ? DS.cardAlt : Color.clear)
                        )
                }
            }
            .buttonStyle(.plain)
            .pointingHandCursor()

            if isSearching {
                HStack { Spacer(); DSSpinner(size: 20); Spacer() }.frame(height: 120)
            } else if filteredResults.isEmpty && query.count >= 2 {
                Text("No results").font(DS.caption).foregroundStyle(DS.inkSecondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(filteredResults) { r in
                            Button { toggle(r) } label: { resultRow(r) }
                                .buttonStyle(.plain)
                                .pointingHandCursor()
                                .onHover { inside in hoveredSymbol = inside ? r.id : nil }
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(hoveredSymbol == r.id ? DS.brand.opacity(0.06) : Color.clear)
                                 )
                            if r.id != filteredResults.last?.id {
                                Divider().overlay(DS.hairline.opacity(0.6)).padding(.horizontal, 8)
                            }
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
        }
        .padding(24)
        .frame(width: 480)
        .frame(minHeight: 300)
        .background(DS.ground)
        .onAppear {
            isFieldFocused = true
        }
    }

    private func resultRow(_ r: SearchResult) -> some View {
        HStack(spacing: 10) {
            SymbolLogo(symbol: r.watchlistSymbol, size: 28, exchange: r.exchange)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.displayTitle).font(DS.figure).foregroundStyle(DS.ink)
                if !r.displaySubtitle.isEmpty {
                    Text(r.displaySubtitle).font(DS.micro).foregroundStyle(DS.inkTertiary).lineLimit(1)
                }
            }
            Spacer()
            if !r.exchange.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "building.columns").font(.system(size: 9)).foregroundStyle(DS.inkTertiary)
                    Text(Self.friendlyExchange(r.exchange)).font(DS.micro).foregroundStyle(DS.inkTertiary)
                }
            }
            if storageService.watchlistEntry(for: r) != nil {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.up).font(.system(size: 12))
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 8)
        .contentShape(Rectangle())
    }

    private func runSearch(_ q: String) {
        searchTask?.cancel()
        guard q.count >= 2 else { results = []; return }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            isSearching = true
            let res = await stockService.search(query: q)
            guard !Task.isCancelled else { return }
            results = storageService.mergeWatchlistSearchResults(
                res,
                matching: q,
                quotes: stockService.quotes
            )
            isSearching = false
        }
    }

    /// Maps raw exchange codes (NMS, NYQ, CCC, SHZ...) to human-readable names.
    /// Unknown codes are shown as "Exchange: XXX" for clarity.
    static func friendlyExchange(_ raw: String) -> String {
        // fmt - space-preserved
        let map: [String: String] = [
            // US
            "NMS": "NASDAQ", "NYQ": "NYSE", "NCM": "NASDAQ CM",
            "ASE": "NYSE American", "BTS": "BATS",
            "PCX": "NYSE Arca", "BAT": "BATS", "CBS": "CBOE",
            "YHD": "OTC", "OTC": "OTC", "PNK": "OTC Pink",
            "OQB": "OTCQB", "OQX": "OTCQX", "PSX": "NASDAQ PSX",
            "NSM": "NASDAQ", "NSDQ": "NASDAQ", "BATS": "BATS",
            "IEX": "IEX",
            // Canada
            "TOR": "Toronto", "TSX": "Toronto", "TSV": "TSX Venture",
            "VAN": "TSX Venture", "CNQ": "CSE", "NEO": "NEO",
            // Mexico
            "MEX": "Mexico", "BMV": "Mexico",
            // UK
            "LSE": "London", "LON": "London", "IOB": "London IOB",
            "AIM": "AIM London",
            // Europe
            "FRA": "Frankfurt", "GER": "Xetra", "ETR": "Xetra",
            "STU": "Stuttgart", "BER": "Berlin", "MUN": "Munich",
            "DUS": "Dusseldorf", "HAM": "Hamburg", "HAN": "Hannover",
            "PAR": "Paris", "AMS": "Amsterdam", "BRU": "Brussels",
            "LIS": "Lisbon", "MIL": "Milan", "MCE": "Madrid",
            "SWX": "Zurich", "VIE": "Vienna", "WAR": "Warsaw",
            "OSL": "Oslo", "STO": "Stockholm", "CPH": "Copenhagen",
            "HEL": "Helsinki", "ICE": "Iceland", "RSE": "Riga",
            "TAL": "Tallinn", "VSE": "Vilnius", "BUD": "Budapest",
            "PRA": "Prague", "ATH": "Athens", "IST": "Istanbul",
            "LUX": "Luxembourg", "MLT": "Malta",
            // Nordics
            "OMX": "OMX Nordic", "NGM": "Nordic Growth",
            "FNB": "First North",
            // Japan
            "TKS": "Tokyo", "TSE": "Tokyo", "OSA": "Osaka",
            "JPX": "JPX", "JASDAQ": "JASDAQ", "NGO": "Nagoya",
            "SAP": "Sapporo", "FUK": "Fukuoka", "JP_FUND": "JP Fund",
            // China / HK / Taiwan
            "HKG": "Hong Kong", "SHA": "Shanghai", "SHE": "Shenzhen",
            "CCC": "China Connect", "SHZ": "Shenzhen Connect",
            "TWO": "Taiwan", "TPE": "Taiwan",
            // Other Asia
            "KRX": "Korea", "KOSDAQ": "KOSDAQ", "KSC": "Korea",
            "BOM": "Bombay", "NSE": "NSE India", "NSI": "NSE India",
            "SES": "Singapore", "SGX": "Singapore",
            "KLS": "Malaysia", "JKT": "Jakarta", "SET": "Thailand",
            "PSE": "Philippines", "HOSE": "Vietnam", "HNX": "Hanoi",
            "AST": "Australia", "ASX": "Australia",
            "NZS": "New Zealand",
            // Middle East
            "TLV": "Tel Aviv", "DFM": "Dubai", "ADX": "Abu Dhabi",
            "TADAWUL": "Tadawul", "QE": "Qatar", "KWT": "Kuwait",
            // Africa
            "JSE": "Johannesburg", "EGX": "Egypt", "CASA": "Casablanca",
            "NSEKE": "Nairobi",
            // South America
            "BUE": "Buenos Aires", "BOV": "Sao Paulo",
            "SGO": "Santiago", "BVC": "Colombia", "LIMA": "Lima",
            // Crypto
            "BINANCE": "Binance", "Binance": "Binance", "BIN": "Binance",
            "CRYPTO": "Crypto", "COINBASE": "Coinbase",
            // Indices / Other
            "INDEX": "Index", "CCY": "Currency",
        ]
        let upper = raw.uppercased().trimmingCharacters(in: .whitespaces)
        if let friendly = map[upper] { return friendly }
        // For unknown short codes, show as "Exch: XXX" so users know it's an exchange
        if upper.count <= 5 && upper.allSatisfy({ $0.isLetter || $0 == "_" }) {
            return "Exch: \(upper)"
        }
        return raw
    }

    private func toggle(_ r: SearchResult) {
        if let existingSymbol = storageService.watchlistEntry(for: r) {
            storageService.removeFromWatchlist(existingSymbol)
            return
        }
        let symbol = r.watchlistSymbol
        if !r.type.isEmpty { storageService.setType(r.type, for: symbol) }
        if !r.exchange.isEmpty { storageService.setExchange(r.exchange, for: symbol) }
        storageService.addToWatchlist(symbol)
        if looksLikeISIN { storageService.setISIN(query.trimmingCharacters(in: .whitespaces).uppercased(), for: symbol) }
        Task { await stockService.fetchQuotes(symbols: [symbol]) }
    }
}

// MARK: - Price alert

/// DS-styled one-shot price alert creation/editing. Pass `editing` to prefill
/// an existing alert and save changes instead of creating a new one.
/// When `symbol` is omitted, allows searching any ticker or picking from watchlist.
struct PriceAlertSheet: View {
    @EnvironmentObject var storageService: StorageService
    @EnvironmentObject var stockService: StockService
    let symbol: String?
    /// When more than one symbol, the sheet creates the same alert for every
    /// symbol (batch mode). Single-symbol use keeps `symbol` as the target.
    var suggestedSymbols: [String]? = nil
    var editing: PriceAlert? = nil
    let onDismiss: () -> Void

    @State private var selectedSymbol: String? = nil
    @State private var searchText: String = ""
    @State private var searchResults: [SearchResult] = []
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var searchFocused: Bool

    @State private var condition: AlertCondition = .priceAbove
    @State private var thresholdText = ""

    init(symbol: String? = nil, suggestedSymbols: [String]? = nil, editing: PriceAlert? = nil, onDismiss: @escaping () -> Void) {
        self.symbol = (symbol?.isEmpty == false) ? symbol : nil
        self.suggestedSymbols = suggestedSymbols
        self.editing = editing
        self.onDismiss = onDismiss
    }

    private var fixedSymbol: String? {
        if let editing { return editing.symbol }
        if let symbol, !symbol.isEmpty { return symbol }
        return nil
    }

    private var effectiveSymbol: String? {
        fixedSymbol ?? selectedSymbol
    }

    private var targets: [String] {
        if let suggestedSymbols, suggestedSymbols.count > 1 { return suggestedSymbols }
        if let sym = effectiveSymbol, !sym.isEmpty { return [sym] }
        return []
    }

    private var quote: StockQuote? {
        guard let sym = effectiveSymbol else { return nil }
        return stockService.quotes[sym]
    }

    private var currencySymbol: String {
        StorageService.currencySymbol(for: quote?.currency ?? storageService.preferredCurrency)
    }

    private var thresholdUnit: String {
        condition.thresholdKind == .price ? currencySymbol : "%"
    }

    private var isEditing: Bool { editing != nil }
    private var title: String {
        if isEditing { return "Edit Alert · \(effectiveSymbol ?? "")" }
        if targets.count > 1 { return "Set alert · \(targets.count) symbols" }
        if let sym = effectiveSymbol, !sym.isEmpty { return "Alert · \(sym)" }
        return "Add alert"
    }

    private var availableWatchlistSymbols: [String] {
        var seen = Set<String>()
        var list: [String] = []
        for wl in storageService.watchlists {
            for s in wl.symbols {
                if seen.insert(s).inserted {
                    list.append(s)
                }
            }
        }
        for p in storageService.portfolios {
            for h in p.holdings {
                if seen.insert(h.symbol).inserted {
                    list.append(h.symbol)
                }
            }
        }
        return list
    }

    var body: some View {
        SheetShell(title: title, onCancel: onDismiss, width: 440) {
            // Symbol selector if not fixed
            if let sym = effectiveSymbol {
                symbolChip(sym, removable: fixedSymbol == nil)
            } else {
                searchField
            }

            if effectiveSymbol != nil {
                FieldBlock("Condition") {
                    DSPicker(options: AlertCondition.allCases.map { ($0, $0.label) },
                             selection: $condition, width: 260)
                        .onChange(of: condition) { prefill() }
                }
                if condition.thresholdKind != .ma {
                    FieldBlock(thresholdLabel) {
                        HStack(spacing: 8) {
                            DSTextField(placeholder: placeholder, text: $thresholdText, mono: true)
                            Text(thresholdUnit).font(DS.body).foregroundStyle(DS.inkSecondary)
                        }
                    }
                } else {
                    FieldBlock(thresholdLabel) {
                        Text("\(condition.label) — fires when the price crosses this rolling average.")
                            .font(DS.caption).foregroundStyle(DS.inkSecondary)
                    }
                }
                if let q = quote {
                    Text("Current price: \(currencySymbol)\(StorageService.formatNumber(q.effectivePrice, decimals: 2))")
                        .font(DS.caption).foregroundStyle(DS.inkTertiary)
                }
                PrimaryButton(title: isEditing ? "Save changes" : "Create alert", enabled: isCreateEnabled, action: create)
            }
        }
        .onAppear(perform: prefillFromEditing)
    }

    // MARK: - Symbol Selector UI

    private func symbolChip(_ sym: String, removable: Bool) -> some View {
        HStack(spacing: 10) {
            SymbolLogo(symbol: sym, size: 28)
            Text(StockService.beautifiedSymbol(sym))
                .font(.inter(14, weight: .semibold, relativeTo: .body).monospacedDigit())
                .foregroundStyle(DS.ink)
            if let name = stockService.quotes[sym]?.name, !name.isEmpty {
                Text(name).font(DS.caption).foregroundStyle(DS.inkTertiary).lineLimit(1)
            }
            Spacer()
            if removable {
                Button {
                    selectedSymbol = nil
                    searchText = ""
                    searchResults = []
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(DS.inkTertiary)
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.cardAlt))
    }

    private var searchField: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldBlock("Symbol") {
                DSTextField(placeholder: "Search symbol, name or crypto (e.g. AAPL, BTC-USD)",
                            text: $searchText,
                            isFocusedBinding: $searchFocused)
                    .onChange(of: searchText) { _, new in runSearch(new) }
            }

            if !searchResults.isEmpty {
                VStack(spacing: 0) {
                    ForEach(searchResults.prefix(6)) { r in
                        Button { select(result: r) } label: {
                            HStack(spacing: 8) {
                                SymbolLogo(symbol: r.symbol, size: 24)
                                Text(r.symbol).font(DS.figure).foregroundStyle(DS.ink)
                                Text(r.name).font(DS.caption).foregroundStyle(DS.inkTertiary).lineLimit(1)
                                Spacer()
                                Text(r.exchange).font(DS.micro).foregroundStyle(DS.inkTertiary)
                            }
                            .padding(.vertical, 7).padding(.horizontal, 10)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .pointingHandCursor()
                        if r.id != searchResults.prefix(6).last?.id {
                            Divider().overlay(DS.hairline.opacity(0.6)).padding(.horizontal, 8)
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.card))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.hairline))
            } else if searchText.isEmpty && !availableWatchlistSymbols.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel("From your watchlist")
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(availableWatchlistSymbols, id: \.self) { sym in
                                Button { select(symbol: sym) } label: {
                                    HStack(spacing: 8) {
                                        SymbolLogo(symbol: sym, size: 22)
                                        Text(StockService.beautifiedSymbol(sym))
                                            .font(DS.figure)
                                            .foregroundStyle(DS.ink)
                                        if let name = stockService.quotes[sym]?.name, !name.isEmpty {
                                            Text(name)
                                                .font(DS.caption)
                                                .foregroundStyle(DS.inkTertiary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        if let q = stockService.quotes[sym] {
                                            let curr = StorageService.currencySymbol(for: q.currency)
                                            Text("\(curr)\(StorageService.formatNumber(q.effectivePrice, decimals: 2))")
                                                .font(DS.caption.monospacedDigit())
                                                .foregroundStyle(DS.inkSecondary)
                                        }
                                    }
                                    .padding(.vertical, 6)
                                    .padding(.horizontal, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .pointingHandCursor()
                                if sym != availableWatchlistSymbols.last {
                                    Divider().overlay(DS.hairline.opacity(0.6)).padding(.horizontal, 8)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 180)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.card))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.hairline))
                }
            }
        }
    }

    private func runSearch(_ q: String) {
        searchTask?.cancel()
        let trimmed = q.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 1 else { searchResults = []; return }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            searchResults = await stockService.search(query: trimmed)
        }
    }

    private func select(symbol sym: String) {
        searchTask?.cancel()
        selectedSymbol = sym
        searchResults = []
        searchText = ""
        if stockService.quotes[sym] == nil {
            Task {
                await stockService.fetchQuotes(symbols: [sym])
                prefill()
            }
        } else {
            prefill()
        }
    }

    private func select(result r: SearchResult) {
        searchTask?.cancel()
        selectedSymbol = r.symbol
        searchResults = []
        searchText = ""
        Task {
            await stockService.fetchQuotes(symbols: [r.symbol])
            prefill()
        }
    }

    // MARK: - Logic

    private var isCreateEnabled: Bool {
        guard let sym = effectiveSymbol, !sym.isEmpty else { return false }
        return condition.thresholdKind == .ma ? true : parsedValue != nil
    }

    private var parsedValue: Double? {
        guard let v = Double(thresholdText.replacingOccurrences(of: ",", with: ".")), v > 0 else { return nil }
        return v
    }

    private var thresholdLabel: String {
        switch condition {
        case .priceAbove, .priceBelow: return "Target price"
        case .dailyChangeUp, .dailyChangeDown: return "Daily change threshold"
        case .near52WeekHigh, .near52WeekLow: return "Proximity (within %)"
        case .priceAboveSMA200, .priceBelowSMA200: return "SMA 200"
        case .priceAboveEMA200, .priceBelowEMA200: return "EMA 200"
        case .priceAboveWeeklySMA200, .priceBelowWeeklySMA200: return "Weekly SMA 200"
        }
    }
    private var placeholder: String { condition.thresholdKind == .price ? "0.00" : "5" }

    private func prefillFromEditing() {
        if let editing {
            condition = editing.condition
            if condition.thresholdKind == .ma {
                thresholdText = ""
            } else {
                thresholdText = condition.thresholdKind == .price
                    ? String(format: "%.2f", editing.threshold)
                    : String(format: "%g", editing.threshold)
            }
        } else if let fixed = fixedSymbol {
            if stockService.quotes[fixed] == nil {
                Task {
                    await stockService.fetchQuotes(symbols: [fixed])
                    prefill()
                }
            } else {
                prefill()
            }
        } else {
            searchFocused = true
        }
    }

    private func prefill() {
        switch condition.thresholdKind {
        case .price:
            if let sym = effectiveSymbol, let q = stockService.quotes[sym] {
                thresholdText = String(format: "%.2f", q.effectivePrice)
            }
        case .percent:
            switch condition {
            case .near52WeekHigh, .near52WeekLow: thresholdText = "2"
            default: thresholdText = "5"
            }
        case .ma:
            thresholdText = ""
        }
    }

    private func create() {
        guard !targets.isEmpty else { return }
        let v: Double
        if condition.thresholdKind == .ma {
            v = 0
        } else {
            guard let parsed = parsedValue else { return }
            v = parsed
        }
        if let editing {
            storageService.updateAlert(id: editing.id, condition: condition, threshold: v)
        } else {
            for target in targets {
                storageService.addAlert(PriceAlert(symbol: target, condition: condition, threshold: v))
            }
        }
        onDismiss()
    }
}


