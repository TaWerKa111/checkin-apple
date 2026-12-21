import Foundation

public struct CarInsights: Sendable {
    public struct Summary: Sendable {
        public let recordCount: Int
        public let spendingCount: Int
        public let total: Int64
        public let byKind: [Kind: Int64]
        public let distance: Int?
        public let rublesPerKM: Double?
    }

    public struct Forecast: Sendable {
        public let month: Date
        public let expectedRubles: Double
        public let observedRange: ClosedRange<Double>
    }

    public struct FuelInterval: Identifiable, Sendable {
        public let id: UUID
        public let start: Date
        public let end: Date
        public let distance: Int
        public let liters: Double

        public var consumption: Double { 100 * liters / Double(distance) }
    }

    public struct FuelAnomaly: Sendable {
        public let interval: FuelInterval
        public let baseline: Double

        public var change: Double { interval.consumption / baseline - 1 }
    }

    public struct Comparison: Sendable {
        public let recent: DateInterval
        public let previous: DateInterval
        public let recentTotal: Int64
        public let previousTotal: Int64
        public let recentConsumption: Double?
        public let previousConsumption: Double?
    }

    public struct Month: Identifiable, Sendable {
        public let id: Date
        public let summary: Summary
    }

    public struct Year: Sendable {
        public let year: Int
        public let summary: Summary
        public let months: [Month]
    }

    public let ownership: Summary
    public let monthlyAverage: Double?
    public let forecast: Forecast?
    public let fuelIntervals: [FuelInterval]
    public let latestFuelAnomaly: FuelAnomaly?
    public let tripConsumption: Double?
    public let tripPrice: Double?
    public let monthComparison: Comparison?
    public let winterComparison: Comparison?
    public let years: [Int]

    private let rows: [Entry]
    private let months: [Date: Summary]
    private let calendar: Calendar

    public init(car: Car, entries: [Entry], now: Date = .now, calendar: Calendar = .current) {
        self.calendar = calendar
        let rows = entries.filter { $0.carID == car.id && $0.date <= now }.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            if $0.odometer != $1.odometer { return ($0.odometer ?? -1) < ($1.odometer ?? -1) }
            return $0.id.uuidString < $1.id.uuidString
        }
        self.rows = rows
        ownership = Self.summarize(rows)
        let months = Dictionary(grouping: rows) { calendar.dateInterval(of: .month, for: $0.date)?.start ?? $0.date }
            .mapValues(Self.summarize)
        self.months = months
        let recordedMonths = months.values.filter { $0.spendingCount > 0 }
        monthlyAverage = recordedMonths.isEmpty ? nil :
            recordedMonths.reduce(0.0) { $0 + Double($1.total) / 100 } / Double(recordedMonths.count)
        years = Set(rows.map { calendar.component(.year, from: $0.date) }).sorted(by: >)

        let intervals = Self.measureFuel(rows)
        fuelIntervals = intervals
        latestFuelAnomaly = Self.anomaly(in: intervals)
        let recentStart = calendar.date(byAdding: .day, value: -90, to: now) ?? now
        tripConsumption = Self.averageConsumption(intervals.filter { $0.start >= recentStart }.suffix(5))
        if let fill = rows.last(where: {
            $0.kind == .fuel && $0.date >= recentStart && $0.kopecks > 0 && ($0.milliliters ?? 0) > 0
        }), let volume = fill.milliliters {
            tripPrice = Double(fill.kopecks) * 10 / Double(volume)
        } else {
            tripPrice = nil
        }

        if let current = calendar.dateInterval(of: .month, for: now),
           let previousStart = calendar.date(byAdding: .month, value: -1, to: current.start),
           let earlierStart = calendar.date(byAdding: .month, value: -2, to: current.start),
           let thirdStart = calendar.date(byAdding: .month, value: -3, to: current.start) {
            monthComparison = Self.compare(
                recent: DateInterval(start: previousStart, end: current.start),
                previous: DateInterval(start: earlierStart, end: previousStart),
                months: months, intervals: intervals, calendar: calendar
            )
            let history = [thirdStart, earlierStart, previousStart].compactMap { months[$0] }
            if history.count == 3, history.allSatisfy({ $0.spendingCount > 0 && $0.total >= 0 }) {
                let totals = history.map { Double($0.total) / 100 }.sorted()
                forecast = Forecast(month: current.end, expectedRubles: totals.reduce(0, +) / 3,
                                    observedRange: totals[0]...totals[2])
            } else {
                forecast = nil
            }
        } else {
            monthComparison = nil
            forecast = nil
        }

        if let winter = Self.lastWinter(now: now, calendar: calendar),
           let previousStart = calendar.date(byAdding: .year, value: -1, to: winter.start),
           let previousEnd = calendar.date(byAdding: .year, value: -1, to: winter.end) {
            winterComparison = Self.compare(recent: winter, previous: DateInterval(start: previousStart, end: previousEnd),
                                            months: months, intervals: intervals, calendar: calendar)
        } else {
            winterComparison = nil
        }
    }

    public func replay(year: Int) -> Year? {
        let selected = rows.filter { calendar.component(.year, from: $0.date) == year }
        guard !selected.isEmpty else { return nil }
        let breakdown = months.keys.sorted().compactMap { date -> Month? in
            guard calendar.component(.year, from: date) == year, let summary = months[date] else { return nil }
            return Month(id: date, summary: summary)
        }
        return Year(year: year, summary: Self.summarize(selected), months: breakdown)
    }

    public static func tripCost(distance: Double, consumption: Double, price: Double) -> Double? {
        guard distance.isFinite, distance > 0, consumption.isFinite, consumption > 0,
              price.isFinite, price > 0 else { return nil }
        let cost = distance / 100 * consumption * price
        return cost.isFinite ? cost : nil
    }

    public static func annualDepreciation(value: Double, percent: Double) -> Double? {
        guard value.isFinite, value > 0, percent.isFinite, (0...100).contains(percent) else { return nil }
        return value * (percent / 100)
    }

    private static func summarize(_ rows: [Entry]) -> Summary {
        let spending = rows.filter { $0.kind != .mileage && $0.kopecks != 0 }
        let byKind = spending.reduce(into: [Kind: Int64]()) { $0[$1.kind, default: 0] += $1.kopecks }
        let total = byKind.values.reduce(0, +)
        let readings = rows.compactMap(\.odometer)
        let distance: Int?
        if let first = readings.first, let last = readings.last, first >= 0, last > first,
           zip(readings, readings.dropFirst()).allSatisfy({ $0 <= $1 }) {
            distance = last - first
        } else {
            distance = nil
        }
        // Only use costs whose dates are bracketed by actual readings.
        let rate: Double?
        if let distance, let first = rows.first(where: { $0.odometer != nil }), let last = rows.last(where: { $0.odometer != nil }),
           !spending.isEmpty, total >= 0, spending.allSatisfy({ first.date <= $0.date && $0.date <= last.date }) {
            rate = Double(total) / 100 / Double(distance)
        } else {
            rate = nil
        }
        return Summary(recordCount: rows.count, spendingCount: spending.count, total: total,
                       byKind: byKind, distance: distance, rublesPerKM: rate)
    }

    private static func measureFuel(_ rows: [Entry]) -> [FuelInterval] {
        let fillsByDate = Dictionary(grouping: rows.filter { $0.kind == .fuel }, by: \.date)
        let ambiguousDates = Set(fillsByDate.compactMap { date, fills in
            let readings = Set(fills.compactMap(\.odometer))
            return fills.count > 1 && readings.count != fills.count ? date : nil
        })
        var result: [FuelInterval] = []
        var anchor: (date: Date, km: Int)?
        var previousKM: Int?
        var liters = 0.0
        for row in rows {
            if let km = row.odometer {
                if km < 0 || previousKM.map({ km < $0 }) == true {
                    anchor = nil
                    liters = 0
                }
                previousKM = km
            }
            guard row.kind == .fuel else { continue }
            if ambiguousDates.contains(row.date) {
                anchor = nil
                liters = 0
                continue
            }
            let volume = row.milliliters ?? 0
            if row.missedFill || volume <= 0 {
                anchor = nil
                liters = 0
            }
            if volume > 0 { liters += Double(volume) / 1000 }
            guard row.fullTank else { continue }
            if let anchor, let km = row.odometer, km > anchor.km, liters > 0 {
                result.append(FuelInterval(id: row.id, start: anchor.date, end: row.date,
                                           distance: km - anchor.km, liters: liters))
            }
            if let km = row.odometer, km >= 0 {
                anchor = (row.date, km)
            } else {
                anchor = nil
            }
            liters = 0
        }
        return result
    }

    private static func anomaly(in intervals: [FuelInterval]) -> FuelAnomaly? {
        guard let latest = intervals.last, latest.distance >= 100 else { return nil }
        let history = intervals.dropLast().filter { $0.distance >= 100 }.suffix(5).map(\.consumption)
        guard history.count >= 3 else { return nil }
        let baseline = median(history)
        let deviation = median(history.map { abs($0 - baseline) })
        guard abs(latest.consumption - baseline) > max(baseline * 0.15, 3 * deviation) else { return nil }
        return FuelAnomaly(interval: latest, baseline: baseline)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
    }

    private static func averageConsumption(_ intervals: some Collection<FuelInterval>) -> Double? {
        let samples = intervals.filter { $0.distance >= 100 }
        guard samples.count >= 2 else { return nil }
        let liters = samples.reduce(0.0) { $0 + $1.liters }
        let distance = samples.reduce(0.0) { $0 + Double($1.distance) }
        return 100 * liters / distance
    }

    private static func lastWinter(now: Date, calendar: Calendar) -> DateInterval? {
        guard let year = calendar.dateInterval(of: .year, for: now)?.start,
              let march = calendar.date(byAdding: .month, value: 2, to: year),
              let end = now >= march ? march : calendar.date(byAdding: .year, value: -1, to: march),
              let start = calendar.date(byAdding: .month, value: -3, to: end) else { return nil }
        return DateInterval(start: start, end: end)
    }

    private static func compare(recent: DateInterval, previous: DateInterval, months: [Date: Summary],
                                intervals: [FuelInterval], calendar: Calendar) -> Comparison? {
        func total(_ interval: DateInterval) -> Int64? {
            var month = interval.start
            var sum: Int64 = 0
            while month < interval.end {
                guard let summary = months[month], summary.spendingCount > 0,
                      let next = calendar.date(byAdding: .month, value: 1, to: month) else { return nil }
                sum += summary.total
                month = next
            }
            return sum
        }
        guard let recentTotal = total(recent), let previousTotal = total(previous) else { return nil }
        func consumption(_ period: DateInterval) -> Double? {
            averageConsumption(intervals.filter { $0.start >= period.start && $0.end < period.end })
        }
        return Comparison(recent: recent, previous: previous, recentTotal: recentTotal, previousTotal: previousTotal,
                          recentConsumption: consumption(recent), previousConsumption: consumption(previous))
    }
}
