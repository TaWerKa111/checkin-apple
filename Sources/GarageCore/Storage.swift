import CoreData
import Foundation

/// Keep one store open per directory. To change the sync preference, release it and reopen
/// the same directory. Load before editing to establish the snapshot used by incremental saves.
@MainActor
public final class GarageStore {
    /// Called after a remote import or when the background sync error changes.
    public var onChange: (() -> Void)?
    /// Background sync errors are independent of local reads and writes. Observe onChange
    /// and also read this property when attaching the observer.
    public internal(set) var syncError: (any Error)?

    let database: NSPersistentContainer
    let context: NSManagedObjectContext
    private var baseline: GarageData?
    var cloudSync: GarageCloudSync?

    public init(directory: URL, cloud: Bool) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        database = NSPersistentContainer(name: "Garage", managedObjectModel: Self.makeModel())
        let description = NSPersistentStoreDescription(url: directory.appendingPathComponent("Garage.sqlite"))
        description.type = NSSQLiteStoreType
        description.shouldAddStoreAsynchronously = true
        database.persistentStoreDescriptions = [description]
        context = database.viewContext
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            database.loadPersistentStores { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
        if cloud {
            guard try !hasProBindings() else { throw GarageError("Сначала отключите привязки Check-in Pro.") }
            let sync = GarageCloudSync(store: self)
            cloudSync = sync
            sync.connect()
        }
    }

    private static let proKey = "pro-journals-v1"

    func hasProBindings() throws -> Bool { try setting(Self.proKey) != nil }

    public func load() throws -> GarageData {
        let data = try snapshot()
        baseline = data
        return data
    }

    public func save(_ data: GarageData) throws {
        let previous = try baseline ?? snapshot()
        let carIDs = Set(data.cars.map(\.id))
        guard carIDs.count == data.cars.count, Set(data.entries.map(\.id)).count == data.entries.count else {
            throw GarageStorageError.duplicateID
        }
        guard data.entries.allSatisfy({ carIDs.contains($0.carID) }) else {
            throw GarageStorageError.missingCar
        }
        guard cloudSync == nil || !data.hasBindings else { throw GarageError("Сначала отключите iCloud.") }
        let changed = try transaction {
            if data.proJournals != previous.proJournals {
                if data.hasBindings {
                    try setSetting(Self.proKey, value: JSONEncoder().encode(data.proJournals))
                } else if let row = try row(for: "setting:" + Self.proKey) {
                    context.delete(row)
                }
            }
            try apply(data.cars, comparedWith: previous.cars, prefix: "car")
            try apply(data.entries, comparedWith: previous.entries, prefix: "entry")
            return context.hasChanges
        }
        baseline = data
        if changed { cloudSync?.localChanges() }
    }

    func transaction<Result>(_ updates: () throws -> Result) throws -> Result {
        do {
            let result = try updates()
            if context.hasChanges {
                try context.save()
            }
            return result
        } catch {
            context.rollback()
            throw error
        }
    }

    func row(for key: String) throws -> GarageStorageRow? {
        let request = NSFetchRequest<GarageStorageRow>(entityName: "GarageRow")
        request.predicate = NSPredicate(format: "key == %@", key)
        request.fetchLimit = 1
        return try context.fetch(request).first
    }

    func insertRow(key: String) -> GarageStorageRow {
        let row = NSEntityDescription.insertNewObject(forEntityName: "GarageRow", into: context) as! GarageStorageRow
        row.key = key
        return row
    }

    func dirtyKeys() throws -> [String] {
        let request = NSFetchRequest<NSDictionary>(entityName: "GarageRow")
        request.predicate = NSPredicate(format: "dirty == YES")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["key"]
        return try context.fetch(request).compactMap { $0["key"] as? String }
    }

    func setting(_ key: String) throws -> Data? {
        try row(for: "setting:" + key)?.payload
    }

    func setSetting(_ key: String, value: Data) throws {
        let key = "setting:" + key
        let row = try row(for: key) ?? insertRow(key: key)
        row.payload = value
    }

    private func snapshot() throws -> GarageData {
        let request = NSFetchRequest<GarageStorageRow>(entityName: "GarageRow")
        request.predicate = NSPredicate(format: "payload != nil AND (key BEGINSWITH %@ OR key BEGINSWITH %@)", "car:", "entry:")
        request.sortDescriptors = [NSSortDescriptor(key: "position", ascending: true), NSSortDescriptor(key: "key", ascending: true)]
        let rows = try context.fetch(request)
        let decoder = JSONDecoder()
        var cars: [Car] = []
        var entries: [Entry] = []
        for row in rows {
            guard let payload = row.payload else { continue }
            if row.key.hasPrefix("car:") {
                cars.append(try decoder.decode(Car.self, from: payload))
            } else {
                entries.append(try decoder.decode(Entry.self, from: payload))
            }
        }
        let carIDs = Set(cars.map(\.id))
        var data = GarageData(cars: cars, entries: entries.filter { carIDs.contains($0.carID) })
        if let metadata = try setting(Self.proKey) {
            data.proJournals = try decoder.decode([ProJournal].self, from: metadata)
        }
        return data
    }

    private func apply<Value: Codable & Equatable & Identifiable>(
        _ values: [Value], comparedWith previous: [Value], prefix: String
    ) throws where Value.ID == UUID {
        let previousByID = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
        let ids = values.map(\.id)
        let currentIDs = Set(ids)
        let positions = try changedPositions(for: ids, previous: previous.map(\.id), prefix: prefix)
        let encoder = JSONEncoder()
        for value in values {
            let edited = previousByID[value.id] != value
            let position = positions[value.id]
            guard edited || position != nil else { continue }
            let key = prefix + ":" + value.id.uuidString
            let existing = try row(for: key)
            // A position-only update must not rewrite a remote edit or revive a remote deletion.
            guard edited || existing?.payload != nil else { continue }
            let row = existing ?? insertRow(key: key)
            if edited { row.payload = try encoder.encode(value) }
            if let position { row.position = position }
            row.markDirty()
        }
        for value in previous where !currentIDs.contains(value.id) {
            let key = prefix + ":" + value.id.uuidString
            guard let row = try row(for: key), row.payload != nil else { continue }
            row.payload = nil
            row.markDirty()
        }
    }

    private func changedPositions(for ids: [UUID], previous: [UUID], prefix: String) throws -> [UUID: Int64] {
        let previousIDs = Set(previous)
        let currentIDs = Set(ids)
        let survivors = ids.filter { previousIDs.contains($0) }
        let sameOrder = survivors == previous.filter { currentIDs.contains($0) }
        if sameOrder && survivors.count == ids.count { return [:] }

        // Leave gaps between rows so inserts usually affect only the new rows.
        let stride: Int64 = 1024
        let original: [Int64?] = try ids.map {
            let existing = try row(for: prefix + ":" + $0.uuidString)
            return existing?.payload == nil ? nil : existing?.position
        }
        var positions = original
        if sameOrder {
            var index = 0
            while index < ids.count {
                if original[index] != nil {
                    index += 1
                    continue
                }
                let start = index
                while index < ids.count && original[index] == nil { index += 1 }
                let count = Int64(index - start)
                let next = index < ids.count ? original[index] : nil
                let left = start > 0 ? original[start - 1] : nil
                // Limit arithmetic to the range this app uses for stored positions.
                let safeRange = -(Int64.max / 4)...(Int64.max / 4)
                guard [left, next].compactMap({ $0 }).allSatisfy(safeRange.contains) else { break }
                let base = left ?? (next ?? 0) - stride * (count + 1)
                let step = next.map { ($0 - base) / (count + 1) } ?? stride
                guard step > 0 else { break }
                for offset in start..<index {
                    positions[offset] = base + step * Int64(offset - start + 1)
                }
            }
            if positions.allSatisfy({ $0 != nil }) {
                return Dictionary(uniqueKeysWithValues: ids.indices.compactMap { index in
                    guard let position = positions[index], position != original[index] else { return nil }
                    return (ids[index], position)
                })
            }
        }
        // Explicit reorders and exhausted gaps need a fresh set of positions.
        return Dictionary(uniqueKeysWithValues: ids.indices.compactMap { index in
            let position = Int64(index) * stride
            return original[index] == position ? nil : (ids[index], position)
        })
    }

    private static func makeModel() -> NSManagedObjectModel {
        let entity = NSEntityDescription()
        entity.name = "GarageRow"
        entity.managedObjectClassName = NSStringFromClass(GarageStorageRow.self)
        entity.properties = [
            attribute("key", .stringAttributeType),
            attribute("payload", .binaryDataAttributeType, optional: true),
            attribute("revision", .stringAttributeType, optional: true),
            attribute("serverFields", .binaryDataAttributeType, optional: true),
            attribute("position", .integer64AttributeType, defaultValue: 0),
            attribute("dirty", .booleanAttributeType, defaultValue: false),
        ]
        entity.uniquenessConstraints = [["key"]]
        let model = NSManagedObjectModel()
        model.entities = [entity]
        return model
    }

    private static func attribute(
        _ name: String, _ type: NSAttributeType, optional: Bool = false, defaultValue: Any? = nil
    ) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = optional
        attribute.defaultValue = defaultValue
        return attribute
    }
}

@objc(GarageStorageRow)
final class GarageStorageRow: NSManagedObject {
    @NSManaged var key: String
    @NSManaged var payload: Data?
    @NSManaged var revision: String?
    @NSManaged var serverFields: Data?
    @NSManaged var position: Int64
    @NSManaged var dirty: Bool

    func markDirty() {
        revision = UUID().uuidString
        dirty = true
    }
}

enum GarageStorageError: LocalizedError {
    case duplicateID
    case missingCar
    case cloudAccountChanged
    case cloudConsentRequired
    case cloudAccountUnavailable
    case invalidCloudRecord
    case cloudZoneDeleted

    var errorDescription: String? {
        switch self {
        case .duplicateID: "Garage records contain duplicate IDs."
        case .missingCar: "Every entry must reference a car in the garage."
        case .cloudAccountChanged: "Sync paused because this garage belongs to a different iCloud account."
        case .cloudConsentRequired: "Confirm the current iCloud account before enabling sync."
        case .cloudAccountUnavailable: "Sync paused because the iCloud account is unavailable."
        case .invalidCloudRecord: "iCloud returned an unreadable garage record."
        case .cloudZoneDeleted: "The garage’s iCloud zone was removed. Sync is paused."
        }
    }
}
