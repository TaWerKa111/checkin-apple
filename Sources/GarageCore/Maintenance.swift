import Foundation

public enum MaintenanceType: String, Codable, CaseIterable, Sendable {
    case service, replacement, summerTires, winterTires, insurance, inspection, document

    public var isTire: Bool { self == .summerTires || self == .winterTires }
    public var isDocument: Bool { self == .insurance || self == .inspection || self == .document }
}

/// A calendar deadline keeps the same civil date when synced across time zones.
public struct MaintenanceDay: Codable, Equatable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(_ date: Date, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        year = calendar.component(.year, from: date)
        month = calendar.component(.month, from: date)
        day = calendar.component(.day, from: date)
    }

    public func date(in timeZone: TimeZone = .current) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              Self(date, timeZone: timeZone) == self else { return nil }
        return date
    }
}

public struct Maintenance: Sendable {
    public struct Deadline: Identifiable, Sendable {
        public var id: UUID { entry.id }
        public let entry: Entry
        public let remainingKM: Int?
        /// Earlier of the calendar deadline and the estimated mileage deadline.
        public let forecastDate: Date?
        public let estimatedKopecks: Int64?
        public let isOverdue: Bool
        public let isDueToday: Bool
    }

    public struct Reminder: Equatable, Sendable {
        public let entryID: UUID
        public let leadDays: Int
        public let fireDate: Date
    }

    public let currentKM: Int
    public let deadlines: [Deadline]
    public let replacements: [Entry]
    public let tireHistory: [Entry]
    public var fittedTires: Entry? { tireHistory.first }
    public let documents: [Entry]
    public let serviceHistory: [Entry]
    public let forecastKopecks: Int64
    public let unpricedForecastCount: Int

    public init(car: Car, entries: [Entry], now: Date = .now, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        let rows = entries.filter { $0.carID == car.id && $0.date < tomorrow }
            .sorted {
                if $0.date != $1.date { return $0.date > $1.date }
                if $0.odometer != $1.odometer { return ($0.odometer ?? -1) > ($1.odometer ?? -1) }
                return $0.id.uuidString < $1.id.uuidString
            }
        currentKM = max(car.initialKM, rows.compactMap(\.odometer).max() ?? 0)
        let mileage = Self.mileageTrend(rows, currentKM: currentKM, calendar: calendar)
        var latest = [Key: Entry]()
        var costs = [Key: Int64]()
        var replacements = [Entry]()
        var tireHistory = [Entry]()
        var serviceHistory = [Entry]()

        for row in rows where row.kind == .service {
            let type = row.maintenanceType ?? .service
            let key = Key(entry: row, type: type)
            if latest[key] == nil { latest[key] = row }
            let costKey = Key(entry: row, type: type, combineTireSeasons: false)
            if costs[costKey] == nil, row.kopecks > 0 { costs[costKey] = row.kopecks }
            if type == .replacement { replacements.append(row) }
            if type.isTire { tireHistory.append(row) }
            if type == .service { serviceHistory.append(row) }
        }

        self.replacements = replacements
        self.tireHistory = tireHistory
        self.serviceHistory = serviceHistory
        documents = rows.filter {
            guard $0.kind == .service, let type = $0.maintenanceType, type.isDocument else { return false }
            return latest[Key(entry: $0, type: type)]?.id == $0.id
        }
        let odometer = currentKM
        deadlines = latest.values.compactMap { row in
            let remaining = row.dueKM.map { $0 - odometer }
            let dueDay = row.dueDate?.date(in: calendar.timeZone).map { calendar.startOfDay(for: $0) }
            guard remaining != nil || dueDay != nil else { return nil }

            let mileageDay = remaining.flatMap { km -> Date? in
                guard km > 0 else { return today }
                guard let mileage else { return nil }
                let days = ceil(Double(km) / mileage.kmPerDay)
                guard days <= 3650 else { return nil }
                guard let projection = calendar.date(byAdding: .day, value: Int(days), to: mileage.day),
                      projection >= today else { return nil }
                return projection
            }
            let estimate = [dueDay, mileageDay].compactMap { $0 }.min()
            let costKey = Key(entry: row, type: row.maintenanceType ?? .service, combineTireSeasons: false)
            return Deadline(
                entry: row, remainingKM: remaining, forecastDate: estimate,
                estimatedKopecks: row.estimatedKopecks ?? costs[costKey],
                isOverdue: (remaining ?? 0) < 0 || dueDay.map { $0 < today } == true,
                isDueToday: remaining == 0 || dueDay == today
            )
        }.sorted {
            if $0.isOverdue != $1.isOverdue { return $0.isOverdue }
            if $0.forecastDate != $1.forecastDate {
                return ($0.forecastDate ?? .distantFuture) < ($1.forecastDate ?? .distantFuture)
            }
            if $0.remainingKM != $1.remainingKM {
                return ($0.remainingKM ?? .max) < ($1.remainingKM ?? .max)
            }
            return $0.id.uuidString < $1.id.uuidString
        }

        let horizon = calendar.date(byAdding: .day, value: 90, to: today) ?? today
        let upcoming = deadlines.filter { deadline in
            deadline.forecastDate.map { $0 <= horizon } ?? false
        }
        forecastKopecks = upcoming.reduce(0) { total, deadline in
            let estimate = max(0, deadline.estimatedKopecks ?? 0)
            let (sum, overflow) = total.addingReportingOverflow(estimate)
            return overflow ? Int64.max : sum
        }
        unpricedForecastCount = upcoming.count { $0.estimatedKopecks == nil }
    }

    public func reminders(after now: Date, calendar: Calendar = .current) -> [Reminder] {
        deadlines.flatMap { deadline -> [Reminder] in
            guard !deadline.isOverdue, let day = deadline.forecastDate else { return [] }
            return [7, 0].compactMap { leadDays in
                guard let reminderDay = calendar.date(byAdding: .day, value: -leadDays, to: day),
                      let fireDate = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: reminderDay),
                      fireDate > now else { return nil }
                return Reminder(entryID: deadline.id, leadDays: leadDays, fireDate: fireDate)
            }
        }.sorted {
            if $0.fireDate != $1.fireDate { return $0.fireDate < $1.fireDate }
            return $0.entryID.uuidString < $1.entryID.uuidString
        }
    }

    private struct Key: Hashable {
        let type: MaintenanceType
        let name: String

        init(entry: Entry, type: MaintenanceType, combineTireSeasons: Bool = true) {
            self.type = type.isTire && combineTireSeasons ? .summerTires : type
            switch type {
            case .summerTires, .winterTires, .insurance, .inspection:
                name = ""
            case .service, .replacement, .document:
                name = entry.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
        }
    }

    private static func mileageTrend(
        _ rows: [Entry], currentKM: Int, calendar: Calendar
    ) -> (day: Date, kmPerDay: Double)? {
        guard let newest = rows.first(where: { $0.odometer != nil }),
              let end = newest.odometer, end == currentKM else { return nil }
        let lastDay = calendar.startOfDay(for: newest.date)
        // Use up to 90 days of recent readings and ignore same-day readings.
        let oldest = rows.last { row in
            guard let start = row.odometer, start < end else { return false }
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: row.date), to: lastDay).day ?? 0
            return (1...90).contains(days)
        }
        guard let oldest, let start = oldest.odometer, start < end,
              let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: oldest.date), to: lastDay).day
        else { return nil }
        return (lastDay, Double(end - start) / Double(days))
    }
}
