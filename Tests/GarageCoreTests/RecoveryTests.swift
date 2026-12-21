import Foundation
import Synchronization
import Testing
@testable import GarageCore

@Suite @MainActor
struct RecoveryTests {
    @Test func historyAndTrashSurviveReopenAndRestoreReceipt() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let car = Car(name: "Гараж")
        var entry = Entry(carID: car.id, category: "Сервис", note: "Первая версия", receipt: Data([1, 2, 3]))
        let empty = GarageData()
        var full = GarageData(cars: [car], entries: [entry])
        let deleted = GarageData(cars: [car])
        do {
            let store = try await GarageStore(directory: folder, cloud: false)
            try store.saveWithRecovery(full, replacing: empty)
            let before = full
            entry.note = "Последняя версия"
            full.entries = [entry]
            try store.saveWithRecovery(full, replacing: before)
            try store.saveWithRecovery(deleted, replacing: full)
            #expect(try store.dirtyKeys().allSatisfy { !$0.hasPrefix("setting:") })
        }

        let store = try await GarageStore(directory: folder, cloud: false)
        #expect(try store.load() == deleted)
        let journal = try store.recoveryJournal()
        #expect(journal.changes.map(\.added) == [0, 0, 1])
        #expect(journal.changes.map(\.edited) == [0, 1, 0])
        #expect(journal.changes.map(\.deleted) == [1, 0, 0])
        let item = try #require(journal.trash.first)
        let candidate = try store.recoveryRestoreCandidate(item.id)
        #expect(candidate == full)
        try store.saveWithRecovery(candidate, replacing: deleted)
        #expect(try store.load() == full)
        #expect(try store.recoveryJournal().trash.isEmpty)
        #expect(throws: GarageError.self) { try store.recoveryRestoreCandidate(item.id) }
    }

    @Test func refusesToOverwriteNewerRecordAndExpiresTrash() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await GarageStore(directory: folder, cloud: false)
        let car = Car(name: "Гараж")
        let entry = Entry(carID: car.id, category: "Топливо")
        let full = GarageData(cars: [car], entries: [entry])
        let deleted = GarageData(cars: [car])
        let start = Date.now
        try store.saveWithRecovery(full, replacing: GarageData(), now: start)
        try store.saveWithRecovery(deleted, replacing: full, now: start)
        let item = try #require(try store.recoveryJournal(now: start).trash.first)
        var newer = entry
        newer.note = "Новая запись"
        // A store writer outside the journal can recreate an ID after a deletion.
        let concurrent = GarageData(cars: [car], entries: [newer])
        try store.save(concurrent)
        #expect(throws: GarageError.self) { try store.recoveryRestoreCandidate(item.id, now: start) }
        #expect(try store.load() == concurrent)
        let expired = try store.recoveryJournal(now: start.addingTimeInterval(31 * 86_400))
        #expect(expired.trash.isEmpty)
        #expect(expired.changes.isEmpty)
        #expect(try store.setting("recovery-trash-v1:" + item.id.uuidString) == nil)
    }

    @Test func invalidEditLeavesHistoryAndGarageIntact() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try await GarageStore(directory: folder, cloud: false)
        let car = Car(name: "Гараж")
        let full = GarageData(cars: [car])
        try store.saveWithRecovery(full, replacing: GarageData())
        #expect(throws: GarageError.self) {
            try store.saveWithRecovery(GarageData(cars: [car, car]), replacing: full)
        }
        #expect(try store.load() == full)
        #expect(try store.recoveryJournal().changes.count == 1)
    }

    @Test func backupsRotateAndRoundTripWithExistingFormat() async throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let keys = TestRecoveryKeys()
        let backups = RecoveryBackups(directory: folder, keys: keys)
        let garage = GarageData(cars: [Car(name: "Гараж")])
        let start = Date.now.addingTimeInterval(-10 * 86_400)
        try await backups.captureIfDue(GarageData(), now: start)
        #expect(try await backups.list(now: start).isEmpty)
        try await backups.captureIfDue(garage, now: start)
        let oldest = try #require(try await backups.list(now: start).first)
        try await backups.captureIfDue(garage, now: start.addingTimeInterval(60))
        #expect(try await backups.list(now: start).count == 1)
        for day in 1...8 {
            try await backups.captureIfDue(garage, now: start.addingTimeInterval(Double(day) * 86_400))
        }
        let listed = try await backups.list()
        #expect(listed.count == 7)
        #expect(throws: GarageError.self) { try keys.key(for: oldest.id) }
        let newest = try #require(listed.first)
        let archive = try await backups.export(newest.id)
        #expect(try Backup.open(archive.data, key: archive.key) == garage)
        #expect(try await backups.restore(newest.id) == garage)
        let manual = try Backup.create(garage)
        #expect(try RecoveryBackups.open(manual.data, key: manual.key) == garage)
        #expect(throws: GarageError.self) { try RecoveryBackups.open(manual.data, key: "wrong key") }
        #expect(throws: GarageError.self) { try RecoveryBackups.open(Data(manual.data.dropLast()), key: manual.key) }
        #expect(try await backups.list(now: .now.addingTimeInterval(31 * 86_400)).isEmpty)
        #expect(throws: GarageError.self) { try keys.key(for: newest.id) }
    }

    private func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }
}

private final class TestRecoveryKeys: RecoveryKeyStore {
    private let values = Mutex<[UUID: String]>([:])

    func save(_ key: String, for id: UUID) throws {
        values.withLock { $0[id] = key }
    }

    func key(for id: UUID) throws -> String {
        guard let key = values.withLock({ $0[id] }) else { throw GarageError("Missing key") }
        return key
    }

    func removeKey(for id: UUID) throws {
        _ = values.withLock { $0.removeValue(forKey: id) }
    }
}
