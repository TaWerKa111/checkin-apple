import Foundation

public struct TripPlace: Codable, Equatable, Sendable {
    public let name: String
    public let latitude: Double
    public let longitude: Double

    public init?(name: String, latitude: Double, longitude: Double) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        guard !name.isEmpty, (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct TripState: Codable, Equatable, Sendable {
    public var started: [UUID: Date] = [:]
    public var places: [UUID: TripPlace] = [:]

    public init() {}

    public func visits(carID: UUID, entries: [Entry]) -> [Entry] {
        entries.filter { $0.carID == carID && Self.supportsPlace($0.kind) && places[$0.id] != nil }
            .sorted { $0.date > $1.date }
    }

    public static func supportsPlace(_ kind: Kind) -> Bool {
        kind == .fuel || kind == .service
    }

    public func costs(carID: UUID, entries: [Entry], through end: Date = .now) -> Decimal {
        guard let start = started[carID] else { return 0 }
        return entries.lazy.filter {
            $0.carID == carID && $0.kind != .mileage && $0.date >= start && $0.date <= end
        }.reduce(Decimal.zero) { $0 + Decimal($1.kopecks) } / 100
    }
}

public extension TripWatchDraft {
    func entry(carID: UUID) throws -> Entry {
        guard isValid else { throw GarageError("Проверьте данные с Apple Watch.") }
        return Entry(id: id, carID: carID, date: date, kind: kind == .fuel ? .fuel : .mileage,
                     category: kind == .fuel ? "Топливо" : "Пробег",
                     kopecks: kopecks ?? 0, odometer: odometer, milliliters: milliliters)
    }
}
