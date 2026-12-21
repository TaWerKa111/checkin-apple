import Foundation
import Testing
@testable import GarageCore

struct ProSyncTests {
    private let car = Car(name: "Local fixture")
    private var scope: ProScope { .init(localCar: car.id, account: 7, remoteCar: 19) }

    private func local(amount: Int64 = 25000) -> Entry {
        Entry(carID: car.id, date: Date(timeIntervalSince1970: 1_700_000_000), category: "wash",
              kopecks: amount, receipt: Data([1, 2, 3]))
    }

    private func remote(from entry: Entry, revision: String = "v1") -> ProRemoteRecord {
        .init(id: 31, record: .project(entry), revision: revision, attachments: 1, supported: true)
    }

    @Test func localScopeAndReadOnly() {
        var other = local()
        other.carID = UUID()
        let journal = ProJournal(scope: scope)
        let row = local()
        #expect(journal.plan(entries: [row, other], remote: [], writable: true).uploads.map(\.id) == [row.id])
        #expect(journal.plan(entries: [row, other], remote: [], writable: false).uploads.isEmpty)
        #expect(journal.plan(entries: [], remote: [remote(from: row)], writable: false).downloads.count == 1)
    }

    @Test func pendingUploadSurvivesRestartWithoutDuplicateDownload() throws {
        var journal = ProJournal(scope: scope)
        let row = local()
        let upload = try #require(journal.plan(entries: [row], remote: [], writable: true).uploads.first)
        journal.stage(upload)
        journal = try JSONDecoder().decode(ProJournal.self, from: JSONEncoder().encode(journal))
        let saved = remote(from: row)
        let retry = journal.plan(entries: [row], remote: [saved], writable: true)
        #expect(retry.uploads == [upload])
        #expect(retry.downloads.isEmpty)
        journal.finish(upload, remote: saved)
        #expect(!journal.plan(entries: [row], remote: [saved], writable: true).hasChanges)
        #expect(journal.plan(entries: [], remote: [saved], writable: true).downloads.isEmpty)
    }

    @Test func serverRefreshKeepsReceiptWhileDivergenceAndDeletionStayLocal() throws {
        var journal = ProJournal(scope: scope)
        let row = local()
        let upload = try #require(journal.plan(entries: [row], remote: [], writable: true).uploads.first)
        journal.finish(upload, remote: remote(from: row))
        let revised = remote(from: local(amount: 41000), revision: "v2")
        let plan = journal.plan(entries: [row], remote: [revised], writable: true)
        let update = try #require(plan.updates.first)
        var snapshot = GarageData(cars: [car], entries: [row])
        try journal.apply(update, to: &snapshot)
        #expect(snapshot.entries.first?.receipt == row.receipt)
        #expect(snapshot.entries.first?.kopecks == 41000)
        #expect(snapshot.entries.first?.date == row.date)
        snapshot.entries[0].kopecks = 39000
        let divergence = journal.plan(entries: snapshot.entries, remote: [revised], writable: true)
        #expect(!divergence.hasChanges)
        #expect(divergence.notices.count == 1)
        #expect(!journal.plan(entries: snapshot.entries, remote: [], writable: true).hasChanges)
    }

    @Test func potentialDuplicatesRequireReview() {
        let row = local()
        let journal = ProJournal(scope: scope)
        let plan = journal.plan(entries: [row], remote: [remote(from: row)], writable: true)
        #expect(!plan.hasChanges)
        #expect(plan.notices.count == 1)
    }

    @Test func interruptedDownloadRetainsAssignedIDAndDeletedRowsStayDeleted() throws {
        var journal = ProJournal(scope: scope)
        let serverRow = remote(from: local())
        let staged = journal.stageDownload(serverRow)
        journal = try JSONDecoder().decode(ProJournal.self, from: JSONEncoder().encode(journal))
        let next = journal.plan(entries: [], remote: [serverRow], writable: true)
        #expect(next.updates.first?.id == staged.id)
        var garage = GarageData(cars: [car])
        try journal.apply(staged, to: &garage)
        #expect(garage.entries.first?.id == staged.id)
        #expect(!journal.plan(entries: [], remote: [serverRow], writable: true).hasChanges)
    }

    @Test func requestUsesServerFieldsWithoutLocalIDsOrReceiptBytes() throws {
        let body = try ProRecord.project(local()).payload()
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["amountKopecks"] as? Int == 25000)
        #expect(json["category"] as? String == "wash")
        #expect(json["receipt"] == nil && json["carID"] == nil && json["route"] == nil)
    }

    @Test @MainActor func encryptedRestorePreservesOwnershipAndBlocksOtherProviders() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var original = GarageData(cars: [car])
        var journal = ProJournal(scope: scope)
        let remoteRow = remote(from: local())
        let update = journal.stageDownload(remoteRow)
        try journal.apply(update, to: &original)
        try original.bind(journal)
        let archive = try Backup.create(original)
        let decoded = try Backup.open(archive.data, key: archive.key)
        do {
            let store = try await GarageStore(directory: folder, cloud: false)
            try store.saveWithRecovery(decoded, replacing: store.load())
            #expect(try store.dirtyKeys().allSatisfy { !$0.hasPrefix("setting:") })
        }
        await #expect(throws: GarageError.self) {
            _ = try await GarageStore(directory: folder, cloud: true)
        }
        let store = try await GarageStore(directory: folder, cloud: false)
        var restored = try store.load()
        #expect(restored == original)
        #expect(throws: GarageError.self) {
            try restored.journal(for: ProScope(localCar: car.id, account: 17, remoteCar: scope.remoteCar))
        }
        let same = try restored.journal(for: scope)
        #expect(!same.plan(entries: restored.entries, remote: [remoteRow], writable: true).hasChanges)
        restored.proJournals = nil
        try store.save(restored)
        #expect(try !store.hasProBindings())
    }

    @Test func documentRemindersNeverUploadAsService() {
        var reminder = Entry(carID: car.id, kind: .service, category: "ОСАГО", note: "private policy number")
        for type in [MaintenanceType.insurance, .inspection, .document] {
            reminder.maintenanceType = type
            let plan = ProJournal(scope: scope).plan(entries: [reminder], remote: [], writable: true)
            #expect(!plan.hasChanges)
            #expect(plan.notices.count == 1)
            #expect(!plan.notices[0].contains(reminder.note))
        }
    }
}
