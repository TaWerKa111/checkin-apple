import Foundation

public struct Finance: Sendable {
    public struct Month: Identifiable, Sendable {
        public let id: Date
        public let rubles: Decimal
    }

    public struct Change: Sendable {
        public let recent: DateInterval
        public let previous: DateInterval
        public let recentRubles: Decimal
        public let previousRubles: Decimal
        public let byKind: [Kind: Decimal]
        public var difference: Decimal { recentRubles - previousRubles }
    }

    public struct Reserve: Identifiable, Sendable {
        public let id: UUID
        public let category: String
        public let dueDate: Date?
        public let isOverdue: Bool
        public let isMileageForecast: Bool
        public let rubles: Decimal?
    }

    public struct Replacement: Sendable {
        public let upfront: Decimal
        public let monthlySavings: Decimal
        public var differenceAfterYear: Decimal { upfront - monthlySavings * 12 }
        public var paybackMonths: Decimal? {
            upfront > 0 && monthlySavings > 0 ? upfront / monthlySavings : nil
        }

        public init(price: Decimal, sale: Decimal, currentMonthly: Decimal, replacementMonthly: Decimal) {
            upfront = price - sale
            monthlySavings = currentMonthly - replacementMonthly
        }
    }

    public let insights: CarInsights
    public let spending: [Entry]
    public let change: Change?
    public let reserves: [Reserve]
    public let undatedReserves: [Reserve]
    public let currentMonth: DateInterval
    public let firstRecordDate: Date?
    public let reserveThrough: Date
    private let serviceDeadlines: [Reserve]
    private let entries: [Entry]
    private let today: Date
    private let calendar: Calendar

    public init(car: Car, entries: [Entry], now: Date = .now, calendar: Calendar = .current) {
        self.calendar = calendar
        let today = calendar.startOfDay(for: now)
        self.today = today
        let entries = entries.filter { $0.carID == car.id && $0.date <= now }.sorted {
            $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date
        }
        self.entries = entries
        firstRecordDate = entries.first?.date
        let spending = entries.filter { $0.kind != .mileage && $0.kopecks != 0 }
        self.spending = spending
        currentMonth = calendar.dateInterval(of: .month, for: now) ?? DateInterval(start: today, duration: 0)
        let insights = CarInsights(car: car, entries: entries, now: now, calendar: calendar)
        self.insights = insights
        if let comparison = insights.monthComparison {
            let recent = Self.inPeriod(spending, comparison.recent)
            let previous = Self.inPeriod(spending, comparison.previous)
            var changes = [Kind: Decimal]()
            for row in recent { changes[row.kind, default: 0] += Decimal(row.kopecks) / 100 }
            for row in previous { changes[row.kind, default: 0] -= Decimal(row.kopecks) / 100 }
            change = Change(recent: comparison.recent, previous: comparison.previous,
                            recentRubles: Self.total(recent), previousRubles: Self.total(previous),
                            byKind: changes)
        } else {
            change = nil
        }

        let maintenance = Maintenance(car: car, entries: entries, now: now, calendar: calendar)
        func reserve(_ deadline: Maintenance.Deadline) -> Reserve {
            let recordedDay = deadline.entry.dueDate?.date(in: calendar.timeZone)
            return Reserve(id: deadline.id, category: deadline.entry.category, dueDate: deadline.forecastDate,
                           isOverdue: deadline.isOverdue,
                           isMileageForecast: deadline.forecastDate != nil && deadline.forecastDate != recordedDay,
                           rubles: deadline.estimatedKopecks.flatMap { $0 >= 0 ? Decimal($0) / 100 : nil })
        }
        let deadlines = maintenance.deadlines.map(reserve)
        serviceDeadlines = maintenance.deadlines.filter { $0.entry.maintenanceType?.isDocument != true }.map(reserve)
        let horizon = calendar.date(byAdding: .day, value: 90, to: today) ?? today
        reserveThrough = horizon
        reserves = deadlines.filter { $0.dueDate.map { $0 <= horizon } == true }
        undatedReserves = deadlines.filter { $0.dueDate == nil }
    }

    public static func total(_ entries: [Entry]) -> Decimal {
        entries.reduce(Decimal.zero) { $0 + Decimal($1.kopecks) / 100 }
    }

    public var currentMonthRubles: Decimal {
        Self.total(Self.inPeriod(spending, currentMonth))
    }

    public var knownReserveRubles: Decimal {
        reserves.compactMap(\.rubles).reduce(0, +)
    }

    public func months(in period: DateInterval) -> [Month] {
        let grouped = Dictionary(grouping: Self.inPeriod(spending, period)) {
            calendar.dateInterval(of: .month, for: $0.date)?.start ?? $0.date
        }
        return grouped.keys.sorted().map { Month(id: $0, rubles: Self.total(grouped[$0] ?? [])) }
    }

    public func expenses(in period: DateInterval) -> [Entry] {
        Self.inPeriod(spending, period)
    }

    func expenses(since date: Date) -> [Entry] {
        spending.filter { $0.date >= calendar.startOfDay(for: date) }
    }

    func lastPlugs() -> Entry? {
        entries.last {
            guard $0.kind == .service, $0.maintenanceType == nil ||
                    $0.maintenanceType == .service || $0.maintenanceType == .replacement else { return false }
            let name = $0.category.lowercased()
            return name.contains("свеч") || name.contains("spark plug")
        }
    }

    func summerReserves() -> (period: DateInterval, items: [Reserve])? {
        var seasons = Calendar(identifier: .gregorian)
        seasons.timeZone = calendar.timeZone
        let year = seasons.component(.year, from: today)
        let nextYear = seasons.component(.month, from: today) > 8 ? year + 1 : year
        guard let start = seasons.date(from: DateComponents(year: nextYear, month: 6, day: 1)),
              let end = seasons.date(from: DateComponents(year: nextYear, month: 9, day: 1)) else { return nil }
        let period = DateInterval(start: start, end: end)
        return (period, serviceDeadlines.filter { item in
            item.dueDate.map { $0 >= max(start, today) && $0 < end } == true && !item.isOverdue
        })
    }

    private static func inPeriod(_ entries: [Entry], _ period: DateInterval) -> [Entry] {
        entries.filter { $0.date >= period.start && $0.date < period.end }
    }
}
