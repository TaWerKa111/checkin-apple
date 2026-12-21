import Foundation

public struct VehiclePassport: Codable, Equatable, Sendable {
    public struct Specifications: Codable, Equatable, Sendable {
        public var vin: String?
        public var trim: String?
        public var engine: String?
        public var transmission: String?
        public var color: String?
        public var paintCode: String?
        public var frontTireSize: String?
        public var rearTireSize: String?
        public var frontPressureBar: Double?
        public var rearPressureBar: Double?

        public init() {}
    }

    public var specifications = Specifications()
    public var records: [PassportRecord] = []

    public static let maximumRecords = 160
    public static let maximumPhotoBytes = 256 * 1024
    public static let maximumTotalPhotoBytes = 2 * 1024 * 1024

    public init() {}

    public func validate() throws {
        let specs = specifications
        if let vin = specs.vin {
            let alphabet = "0123456789ABCDEFGHJKLMNPRSTUVWXYZ".utf8
            guard vin.utf8.count == 17, vin.utf8.allSatisfy({ alphabet.contains($0) }) else {
                throw GarageError("VIN должен содержать 17 цифр или латинских букв без I, O и Q.")
            }
        }
        let specsText = [specs.trim, specs.engine, specs.transmission, specs.color, specs.paintCode,
                         specs.frontTireSize, specs.rearTireSize]
        guard specsText.allSatisfy({ Self.validText($0, bytes: 256) }),
              [specs.frontPressureBar, specs.rearPressureBar].allSatisfy({ $0.map { (0.1...20).contains($0) } ?? true }) else {
            throw GarageError("Проверьте характеристики и давление в шинах (0,1–20 бар).")
        }
        guard records.count <= Self.maximumRecords, Set(records.map(\.id)).count == records.count else {
            throw GarageError("В паспорте может быть до \(Self.maximumRecords) уникальных записей.")
        }
        var photoBytes = 0
        for record in records {
            try record.validate()
            photoBytes += record.photo?.count ?? 0
        }
        guard photoBytes <= Self.maximumTotalPhotoBytes else {
            throw GarageError("Фотографии в паспорте занимают больше 2 МБ. Удалите несколько фотографий.")
        }
    }

    fileprivate static func validText(_ value: String?, bytes: Int) -> Bool {
        guard let value else { return true }
        return value.utf8.count <= bytes && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct PassportRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case owner, part, document, warranty, modification, purchase, trip, event

        public var requiresDay: Bool {
            switch self {
            case .modification, .purchase, .trip, .event: true
            default: false
            }
        }

        public var allowsDay: Bool { self != .part }
        public var allowsEndDay: Bool { self == .owner || self == .document || self == .warranty }
        public var allowsOdometer: Bool { requiresDay }
    }

    public var id: UUID
    public var kind: Kind
    public var title: String
    public var value: String?
    public var notes: String?
    public var day: MaintenanceDay?
    public var endDay: MaintenanceDay?
    public var odometer: Int?
    public var photo: Data?

    public init(id: UUID = UUID(), kind: Kind, title: String = "", day: MaintenanceDay? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.day = day
    }

    fileprivate func validate() throws {
        guard VehiclePassport.validText(title, bytes: 256),
              VehiclePassport.validText(value, bytes: 256),
              VehiclePassport.validText(notes, bytes: 2048),
              kind != .part || value != nil else {
            throw GarageError("Проверьте название, номер детали и длину текста записи.")
        }
        let start = day?.date()
        let end = endDay?.date()
        guard (!kind.requiresDay || start != nil),
              (day == nil || (kind.allowsDay && start != nil)),
              (endDay == nil || (kind.allowsEndDay && end != nil)),
              end.map({ end in start.map { $0 <= end } ?? true }) ?? true,
              odometer.map({ kind.allowsOdometer && (0...9_999_999).contains($0) }) ?? true else {
            throw GarageError("Проверьте даты записи и пробег.")
        }
        if let photo, !(1...VehiclePassport.maximumPhotoBytes).contains(photo.count) {
            throw GarageError("Фотография записи должна занимать до 256 КБ.")
        }
    }
}

public struct VehicleBiography: Sendable {
    public struct Moment: Identifiable, Equatable, Sendable {
        public enum Source: Equatable, Sendable {
            case record(UUID, PassportRecord.Kind)
            case service(UUID)
            case mileage(UUID, milestone: Int)
        }

        public let id: String
        public let date: Date
        public let source: Source
        public let odometer: Int?
    }

    public let moments: [Moment]
    public let currentKM: Int

    public init(car: Car, entries: [Entry], timeZone: TimeZone = .current) {
        var moments = [Moment]()
        var readings = [(date: Date, id: UUID, odometer: Int, isPurchase: Bool)]()
        for record in car.passport?.records ?? [] {
            guard let date = record.day?.date(in: timeZone), record.kind.requiresDay else { continue }
            moments.append(Moment(id: "record-\(record.id)", date: date,
                                  source: .record(record.id, record.kind), odometer: record.odometer))
            if let km = record.odometer {
                readings.append((date, record.id, km, record.kind == .purchase))
            }
        }
        for entry in entries where entry.carID == car.id {
            if entry.kind == .service {
                moments.append(Moment(id: "service-\(entry.id)", date: entry.date,
                                      source: .service(entry.id), odometer: entry.odometer))
            }
            if let km = entry.odometer { readings.append((entry.date, entry.id, km, false)) }
        }

        // A milestone is dated by the first reading that establishes it.
        // Several thresholds crossed between readings produce one milestone.
        var highest = car.initialKM
        for reading in readings.sorted(by: {
            if $0.date != $1.date { return $0.date < $1.date }
            if $0.isPurchase != $1.isPurchase { return $0.isPurchase }
            if $0.odometer != $1.odometer { return $0.odometer > $1.odometer }
            return $0.id.uuidString < $1.id.uuidString
        }) {
            let milestone = reading.odometer / 10_000 * 10_000
            if !reading.isPurchase && milestone > highest {
                moments.append(Moment(id: "mileage-\(reading.id)-\(milestone)", date: reading.date,
                                      source: .mileage(reading.id, milestone: milestone), odometer: reading.odometer))
            }
            highest = max(highest, reading.odometer)
        }
        self.currentKM = highest
        self.moments = moments.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.id < $1.id
        }
    }
}
