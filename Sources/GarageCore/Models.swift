import CoreGraphics
import Foundation

public struct Car: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var initialKM: Int
    public var photo: Data? = nil
    public var studioCutout: Bool?
    public var headlights: [CGPoint]?
    public var details: String? = nil
    public var passport: VehiclePassport?
    public var currency: LedgerCurrency? = nil
    public var effectiveCurrency: LedgerCurrency { currency ?? .rub }
    public init(id: UUID = UUID(), name: String, initialKM: Int = 0, currency: LedgerCurrency? = nil) {
        self.id = id
        self.name = name
        self.initialKM = initialKM
        self.currency = currency
    }
}

public enum Kind: String, Codable, CaseIterable, Sendable {
    case fuel, service, expense, mileage
}

public struct Entry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var carID: UUID
    public var date: Date
    public var kind: Kind
    public var category: String
    public var kopecks: Int64
    public var odometer: Int?
    public var milliliters: Int?
    public var note: String
    public var fullTank: Bool
    public var missedFill: Bool
    public var dueKM: Int?
    public var dueDate: MaintenanceDay? = nil
    public var maintenanceType: MaintenanceType? = nil
    public var estimatedKopecks: Int64? = nil
    public var fuelGrade: String? = nil
    public var receipt: Data?
    public var fx: EntryFX? = nil
    public init(id: UUID = UUID(), carID: UUID, date: Date = .now, kind: Kind = .expense,
                category: String = "", kopecks: Int64 = 0, odometer: Int? = nil, milliliters: Int? = nil,
                note: String = "", fullTank: Bool = false, missedFill: Bool = false,
                dueKM: Int? = nil, receipt: Data? = nil) {
        self.id = id
        self.carID = carID
        self.date = date
        self.kind = kind
        self.category = category
        self.kopecks = kopecks
        self.odometer = odometer
        self.milliliters = milliliters
        self.note = note
        self.fullTank = fullTank
        self.missedFill = missedFill
        self.dueKM = dueKM
        self.receipt = receipt
    }
}

public struct GarageData: Codable, Equatable, Sendable {
    public var cars: [Car]
    public var entries: [Entry]
    // Local store metadata. Backups retain account provenance, CloudKit never sees it.
    public var proJournals: [ProJournal]?
    public var hasBindings: Bool { proJournals?.isEmpty == false }
    public init(cars: [Car] = [], entries: [Entry] = []) {
        self.cars = cars
        self.entries = entries
    }
}
