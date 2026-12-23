import Foundation

public struct Report: Sendable {
    public let total: Int64
    public let byCategory: [String: Int64]
    public let months: [Date: Int64]
    public let currentKM: Int
    public let distance: Int
    public let litersPer100KM: Double?
    public let costPerKM: Double?
    public let services: [Entry]

    public init(car: Car, entries: [Entry], calendar: Calendar = .current) {
        var categories = [String: Int64]()
        var periods = [Date: Int64]()
        var lastFill: Int?
        var volume = 0.0
        var covered = 0
        var measured = 0.0
        var latest = [String: Entry]()
        var low: Int?
        var high = 0
        for row in entries.filter({ $0.carID == car.id }).sorted(by: {
            if $0.date != $1.date { return $0.date < $1.date }
            return ($0.odometer ?? 0) < ($1.odometer ?? 0)
        }) {
            if let km = row.odometer {
                low = min(low ?? km, km)
                high = max(high, km)
            }
            if row.kind == .service { latest[row.category.lowercased()] = row }
            if row.kind == .mileage { continue }
            categories[row.category, default: 0] += row.kopecks
            if let month = calendar.dateInterval(of: .month, for: row.date)?.start {
                periods[month, default: 0] += row.kopecks
            }
            guard row.kind == .fuel else { continue }
            if row.missedFill || row.milliliters == nil {
                lastFill = nil
                volume = 0
            }
            volume += Double(row.milliliters ?? 0) / 1000
            if row.fullTank {
                if let start = lastFill, let end = row.odometer, end > start {
                    measured += volume
                    covered += end - start
                }
                lastFill = row.odometer
                volume = 0
            }
        }
        currentKM = max(high, car.initialKM)
        distance = max(0, high - (low ?? high))
        total = categories.values.reduce(0, +)
        costPerKM = distance > 0 ? Double(total) / 100 / Double(distance) : nil
        litersPer100KM = covered > 0 ? measured * 100 / Double(covered) : nil
        months = periods
        byCategory = categories
        services = latest.values.filter { $0.dueKM != nil }.sorted { ($0.dueKM ?? 0) < ($1.dueKM ?? 0) }
    }
}

public struct GarageError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public extension GarageData {
    func validate() throws {
        for car in cars { try car.passport?.validate() }
        if let journals = proJournals {
            let remoteKeys = Set(journals.map { "\($0.scope.effectiveOrigin)#\($0.scope.remoteCar)" })
            guard Set(journals.map(\.scope.localCar)).count == journals.count,
                  remoteKeys.count == journals.count,
                  journals.allSatisfy({ $0.scope.remoteCar > 0 && $0.scope.account > 0 }) else {
                throw GarageError("Некорректная привязка Check-in Pro.")
            }
        }
        let ids = Set(cars.map(\.id))
        guard ids.count == cars.count, Set(entries.map(\.id)).count == entries.count,
              entries.count <= 1_000_000,
              cars.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  ($0.headlights?.count ?? 0) <= 2 &&
                  ($0.headlights ?? []).allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) } &&
                  ($0.photo?.count ?? 0) <= 5_242_880 && (0...9_999_999).contains($0.initialKM) }) else { throw GarageError("Invalid garage or duplicate identifiers.") }
        for item in entries {
            guard (item.dueDate == nil || item.dueDate?.date() != nil),
                  (0...9_000_000_000_000).contains(item.estimatedKopecks ?? 0),
                  ids.contains(item.carID), (-9_000_000_000_000...9_000_000_000_000).contains(item.kopecks),
                  (0...9_999_999).contains(item.odometer ?? 0), (0...9_999_999).contains(item.dueKM ?? 0),
                  (1...10_000_000).contains(item.milliliters ?? 1),
                  (item.kind != .mileage || (item.odometer != nil && item.kopecks == 0)),
                  (item.receipt?.count ?? 0) <= 5_242_880,
                  !item.category.isEmpty else { throw GarageError("Invalid entry. Check car, amount, mileage and receipt size.") }
        }
    }
}

public func scaled(_ text: String, digits: Int) -> Int64? {
    let clean = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
    let sign: Int64 = clean.first == "-" ? -1 : 1
    let parts = clean.dropFirst(sign == -1 ? 1 : 0).split(separator: ".", omittingEmptySubsequences: false)
    guard (0...3).contains(digits), (1...2).contains(parts.count), !parts[0].isEmpty,
          parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return nil }
    let fraction = parts.count == 2 ? String(parts[1]) : ""
    guard fraction.count <= digits else { return nil }
    return Int64(String(parts[0]) + fraction + String(repeating: "0", count: digits - fraction.count)).map { $0 * sign }
}
