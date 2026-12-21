import Foundation
import Testing
@testable import GarageCore

@Suite @MainActor
struct StorageTests {
    @Test func roundTripsOrderedRecordsAndReceiptsAfterReopen() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = Car(name: "First", initialKM: 222)
        let second = Car(name: "Second")
        let entry = Entry(carID: first.id, kopecks: 1229, receipt: Data(repeating: 0xA5, count: 1_100_000))
        let data = GarageData(cars: [second, first], entries: [entry])
        do {
            let store = try await GarageStore(directory: directory, cloud: false)
            #expect(try store.load() == GarageData())
            try store.save(data)
        }
        let reopened = try await GarageStore(directory: directory, cloud: false)
        #expect(try reopened.load() == data)
        #expect(reopened.syncError == nil)
    }

    @Test func savesOnlyChangedRowsAndPersistsDeletion() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var car = Car(name: "Original")
        let entry = Entry(carID: car.id)
        let carKey = "car:" + car.id.uuidString
        let entryKey = "entry:" + entry.id.uuidString
        do {
            let store = try await GarageStore(directory: directory, cloud: false)
            try store.save(GarageData(cars: [car], entries: [entry]))
            let carRow = try #require(try store.row(for: carKey))
            let originalRevision = carRow.revision
            let entryRevision = try store.row(for: entryKey)?.revision
            car.name = "Edited"
            try store.save(GarageData(cars: [car], entries: [entry]))
            #expect(try store.row(for: carKey)?.objectID == carRow.objectID)
            #expect(carRow.revision != originalRevision)
            #expect(try store.row(for: entryKey)?.revision == entryRevision)
            let editedRevision = carRow.revision
            try store.save(GarageData(cars: [car]))
            #expect(carRow.revision == editedRevision)
        }
        let reopened = try await GarageStore(directory: directory, cloud: false)
        #expect(try reopened.load() == GarageData(cars: [car]))
        let tombstone = try #require(try reopened.row(for: entryKey))
        #expect(tombstone.payload == nil)
        #expect(tombstone.dirty)
    }

    @Test func rejectsInvalidSnapshotsWithoutChangingStoredData() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await GarageStore(directory: directory, cloud: false)
        let car = Car(name: "Original")
        let original = GarageData(cars: [car])
        try store.save(original)
        #expect(throws: GarageStorageError.duplicateID) {
            try store.save(GarageData(cars: [car, car]))
        }
        #expect(throws: GarageStorageError.missingCar) {
            try store.save(GarageData(cars: [car], entries: [Entry(carID: UUID())]))
        }
        #expect(try store.load() == original)
    }

    @Test func staleSnapshotPreservesNewRemoteRowsAndUneditedRemoteValues() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await GarageStore(directory: directory, cloud: false)
        let car = Car(name: "Original")
        try store.save(GarageData(cars: [car]))
        var remote = car
        remote.name = "Remote edit"
        let remoteCar = Car(name: "Remote addition")
        try store.transaction {
            let edited = try #require(try store.row(for: "car:" + car.id.uuidString))
            edited.payload = try JSONEncoder().encode(remote)
            edited.dirty = false
            let added = store.insertRow(key: "car:" + remoteCar.id.uuidString)
            added.payload = try JSONEncoder().encode(remoteCar)
            added.position = 1
        }
        let entry = Entry(carID: car.id)
        try store.save(GarageData(cars: [car], entries: [entry]))
        #expect(try store.load() == GarageData(cars: [remote, remoteCar], entries: [entry]))
    }

    @Test func deletingFirstRowDoesNotQueueTheSurvivorForUpload() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await GarageStore(directory: directory, cloud: false)
        let first = Car(name: "First")
        let second = Car(name: "Second")
        try store.save(GarageData(cars: [first, second]))
        let survivor = try #require(try store.row(for: "car:" + second.id.uuidString))
        let revision = survivor.revision
        let position = survivor.position
        try store.transaction { survivor.dirty = false }
        try store.save(GarageData(cars: [second]))
        #expect(try store.load() == GarageData(cars: [second]))
        #expect(survivor.position == position)
        #expect(survivor.revision == revision)
        #expect(!survivor.dirty)
    }

    @Test func openingWithSyncEnabledRequiresStoredConsent() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await GarageStore(directory: directory, cloud: true)
        if store.syncError == nil {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.onChange = { continuation.resume() }
            }
            store.onChange = nil
        }
        #expect(store.syncError as? GarageStorageError == .cloudConsentRequired)
        #expect(try store.setting("owner") == nil)
        let data = GarageData(cars: [Car(name: "Offline")])
        try store.save(data)
        #expect(try store.load() == data)
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    }
}
