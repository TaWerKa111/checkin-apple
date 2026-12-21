import Foundation
import Testing
@testable import GarageCore

struct UpgradeTests {
    @Test @MainActor func previewPayloadAndStudioPhotoSurviveUpgrade() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID()
        let rid = UUID()
        let legacyJSON = """
        {"cars":[{"id":"\(id)","name":"Demo","initialKM":15000,"photo":"AQI="}],
        "entries":[{"id":"\(rid)","carID":"\(id)","date":56789,"kind":"service","category":"Engine",
        "note":"","kopecks":13400,"fullTank":false,"missedFill":false,"dueKM":20000,"receipt":"AwQ="}]}
        """
        let legacy = try JSONDecoder().decode(GarageData.self, from: Data(legacyJSON.utf8))
        try legacy.validate()
        #expect(legacy.cars.first?.headlights == nil)
        #expect(legacy.entries.first?.maintenanceType == nil)
        var edited = legacy
        edited.cars[0].headlights = [CGPoint(x: 0.12, y: 0.42), CGPoint(x: 0.4, y: 0.37)]
        edited.cars[0].studioCutout = true
        edited.entries[0].dueDate = MaintenanceDay(.now)
        do {
            let store = try await GarageStore(directory: folder, cloud: false)
            try store.save(legacy)
            try store.save(edited)
            await #expect(throws: GarageStorageError.self) { try await store.syncNow() }
        }
        let next = try await GarageStore(directory: folder, cloud: false)
        let loaded = try next.load()
        #expect(loaded == edited)
        let backup = try Backup.create(loaded)
        #expect(try Backup.open(backup.data, key: backup.key) == edited)
    }

    @Test @MainActor func disablingCloudPreventsReconnectionAndKeepsLocalStore() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try await GarageStore(directory: directory, cloud: true)
        let previous = try #require(store.cloudSync)
        await store.stopCloud()
        previous.connect()
        #expect(store.cloudSync == nil)
        await #expect(throws: GarageStorageError.self) { try await store.syncNow() }
        let data = GarageData(cars: [Car(name: "Offline")])
        try store.save(data)
        #expect(try store.load() == data)
    }

    @Test func invalidCoordinatesAndEstimatesAreRejected() {
        var car = Car(name: "Demo")
        car.headlights = [.init(x: 1.5, y: 0.6)]
        #expect(throws: GarageError.self) { try GarageData(cars: [car]).validate() }
        car.headlights = nil
        var entry = Entry(carID: car.id, kind: .service, category: "Test")
        entry.estimatedKopecks = -1
        #expect(throws: GarageError.self) { try GarageData(cars: [car], entries: [entry]).validate() }
    }

    @Test func reclassifyingServiceDropsReminderMetadata() throws {
        let car = Car(name: "Demo")
        var entry = Entry(carID: car.id, kind: .service, category: "Engine", kopecks: 1000, dueKM: 100)
        entry.dueDate = MaintenanceDay(.now)
        entry.maintenanceType = .replacement
        entry.estimatedKopecks = 2000
        var draft = EntryDraft(entry: entry)
        draft.entry.kind = .expense
        let updated = try draft.committed(defaultCategory: "Expense")
        #expect(updated.dueDate == nil && updated.dueKM == nil)
        #expect(updated.maintenanceType == nil && updated.estimatedKopecks == nil)
    }

    @Test func monthlyOwnershipAverageCountsOnlyRecordedMonths() {
        let car = Car(name: "Demo")
        let rows = [Entry(carID: car.id, date: .distantPast, kind: .mileage, odometer: 5),
                    Entry(carID: car.id, kopecks: 12000), Entry(carID: car.id, kopecks: 1100)]
        #expect(CarInsights(car: car, entries: rows).monthlyAverage == 131)
    }
}
