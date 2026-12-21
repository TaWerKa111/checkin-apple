import CloudKit
import Foundation

extension GarageStore {
    public func stopCloud() async {
        let previous = cloudSync
        cloudSync = nil
        await previous?.stop()
        syncError = nil
    }

    public func syncNow() async throws -> Int {
        guard let cloudSync else { throw GarageStorageError.cloudConsentRequired }
        try await cloudSync.synchronize()
        return try dirtyKeys().count
    }

    /// Resolves the account to which the user's consent will apply.
    public static func currentCloudAccount() async throws -> String {
        try await GarageCloudSync.account(in: GarageCloudSync.makeContainer())
    }

    /// After consent, verifies the account again and persists an immutable binding.
    public func authorizeCloud(account: String) async throws {
        let current = try await Self.currentCloudAccount()
        try Task.checkCancellation()
        guard try !hasProBindings() else { throw GarageError("Сначала отключите привязки Check-in Pro.") }
        guard current == account else { throw GarageStorageError.cloudAccountChanged }
        let owner = Data(current.utf8)
        if let bound = try setting("owner") {
            guard bound == owner else { throw GarageStorageError.cloudAccountChanged }
        } else {
            try transaction { try setSetting("owner", value: owner) }
        }
    }
}

/// The signed app needs CloudKit and push notification capabilities. Deploy the
/// GarageItem record type (asset payload, string revision, integer position and
/// integer deleted) to production before shipping. Account binding is per SQLite
/// store and survives opt-out. Reopen the store to retry a paused sync.
@MainActor
final class GarageCloudSync {
    private weak var store: GarageStore?
    private var container: CKContainer?
    private var engine: CKSyncEngine?
    private var owner: String?
    private var zoneID: CKRecordZone.ID?
    private var connection: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var retryDelay = 5
    private var monitor: StorageAccountObserver?
    private let assets = StorageAssets()

    init(store: GarageStore) {
        self.store = store
        monitor = StorageAccountObserver { [weak self] in
            await self?.accountDidChange()
        }
    }

    func stop() async {
        // Fence off callbacks before yielding. An account-change notification may already be queued.
        store = nil
        monitor = nil
        retry?.cancel()
        let connecting = connection
        connecting?.cancel()
        let previous = engine
        engine = nil
        await previous?.cancelOperations()
        await connecting?.value
        assets.clean()
    }

    func connect() {
        guard store != nil, connection == nil, engine == nil else { return }
        retry?.cancel()
        retry = nil
        connection = Task { [weak self] in
            await self?.start()
        }
    }

    private func start() async {
        defer { connection = nil }
        do {
            guard let bound = try store?.setting("owner") else {
                throw GarageStorageError.cloudConsentRequired
            }
            let container = container ?? Self.makeContainer()
            self.container = container
            let owner = try await Self.account(in: container)
            try Task.checkCancellation()
            guard let store else { return }
            guard bound == Data(owner.utf8) else { throw GarageStorageError.cloudAccountChanged }
            let zoneID = CKRecordZone.ID(zoneName: "Garage-v1-" + owner)
            let state = try store.setting("engine").map {
                try JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0)
            }
            let dirty = try store.dirtyKeys()
            self.owner = owner
            self.zoneID = zoneID
            let engine = CKSyncEngine(.init(database: container.privateCloudDatabase, stateSerialization: state, delegate: StorageSyncDelegate(sync: self)))
            self.engine = engine
            if state == nil {
                engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            }
            enqueue(dirty)
            retryDelay = 5
            report(nil)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            report(error)
            if let error = error as? CKError,
               [.networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .accountTemporarilyUnavailable].contains(error.code) {
                let delay = max(Double(retryDelay), error.retryAfterSeconds ?? 0)
                retryDelay = min(retryDelay * 2, 60)
                retry = Task { [weak self] in
                    do {
                        try await Task.sleep(for: .seconds(delay))
                    } catch {
                        return
                    }
                    self?.connect()
                }
            }
        }
    }

    deinit {
        retry?.cancel()
        connection?.cancel()
        if let engine {
            Task { await engine.cancelOperations() }
        }
    }

    static func makeContainer() -> CKContainer {
        CKContainer(identifier: "iCloud.tech.dadg.CheckIn")
    }

    static func account(in container: CKContainer) async throws -> String {
        guard try await container.accountStatus() == .available else {
            throw GarageStorageError.cloudAccountUnavailable
        }
        return try await container.userRecordID().recordName
    }

    private func accountDidChange() async {
        retry?.cancel()
        connection?.cancel()
        let connecting = connection
        let previous = engine
        engine = nil
        await previous?.cancelOperations()
        await connecting?.value
        connect()
    }

    func synchronize() async throws {
        await connection?.value
        try Task.checkCancellation()
        guard let engine, let container, let store else {
            throw store?.syncError ?? GarageStorageError.cloudAccountUnavailable
        }
        let current = try await Self.account(in: container)
        guard engine === self.engine, current == owner else { throw GarageStorageError.cloudAccountChanged }
        try Task.checkCancellation()
        // Send pending changes (including zone creation) before fetching a new device's records.
        report(nil)
        enqueue(try store.dirtyKeys())
        try await engine.sendChanges()
        try Task.checkCancellation()
        guard engine === self.engine else { throw GarageStorageError.cloudAccountChanged }
        try await engine.fetchChanges()
        guard engine === self.engine else { throw GarageStorageError.cloudAccountChanged }
        if let error = store.syncError { throw error }
    }

    func localChanges() {
        guard engine != nil, let store else { return }
        do {
            enqueue(try store.dirtyKeys())
        } catch {
            report(error)
        }
    }

    private func enqueue(_ keys: [String]) {
        guard let engine, let zoneID, !keys.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: keys.map {
            .saveRecord(CKRecord.ID(recordName: $0, zoneID: zoneID))
        })
    }

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard syncEngine === engine, let container, let zoneID else { return nil }
        do {
            let current = try await Self.account(in: container)
            guard syncEngine === engine, let store else { return nil }
            guard current == owner else {
                pause(GarageStorageError.cloudAccountChanged)
                return nil
            }
            var records: [CKRecord] = []
            for change in syncEngine.state.pendingRecordZoneChanges where context.options.scope.contains(change) {
                guard case .saveRecord(let id) = change, id.zoneID == zoneID else { continue }
                guard let row = try store.row(for: id.recordName), row.dirty, try store.row(for: "pending:" + id.recordName) == nil else {
                    syncEngine.state.remove(pendingRecordZoneChanges: [change])
                    continue
                }
                records.append(try makeRecord(for: row, id: id))
                if records.count == 50 { break }
            }
            return records.isEmpty ? nil : .init(recordsToSave: records)
        } catch {
            report(error)
            return nil
        }
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard syncEngine === engine, let store, let zoneID else { return }
        do {
            switch event {
            case .accountChange(let event):
                switch event.changeType {
                case .signIn(let current) where current.recordName == owner:
                    break
                case .signOut:
                    pause(GarageStorageError.cloudAccountUnavailable)
                default:
                    pause(GarageStorageError.cloudAccountChanged)
                }
            case .stateUpdate(let event):
                let state = try JSONEncoder().encode(event.stateSerialization)
                try store.transaction { try store.setSetting("engine", value: state) }
            case .fetchedDatabaseChanges(let event):
                if event.deletions.contains(where: { $0.zoneID == zoneID }) {
                    pause(GarageStorageError.cloudZoneDeleted)
                }
            case .fetchedRecordZoneChanges(let event):
                let changed = try store.transaction {
                    for modification in event.modifications where modification.record.recordID.zoneID == zoneID {
                        try importRecord(modification.record, into: store)
                    }
                    for deletion in event.deletions where deletion.recordID.zoneID == zoneID {
                        guard let row = try store.row(for: deletion.recordID.recordName) else { continue }
                        if row.dirty {
                            row.serverFields = nil
                        } else {
                            store.context.delete(row)
                        }
                    }
                    return store.context.hasChanges
                }
                if changed { store.onChange?() }
            case .sentRecordZoneChanges(let event):
                try acknowledge(event, in: store, zoneID: zoneID)
            case .sentDatabaseChanges(let event):
                if let failure = event.failedZoneSaves.first(where: { $0.zone.zoneID == zoneID }) {
                    report(failure.error)
                }
            case .didFetchRecordZoneChanges(let event) where event.zoneID == zoneID:
                if let error = event.error { report(error) }
            case .didSendChanges:
                assets.clean()
            default:
                break
            }
        } catch {
            // Keep the last committed cursor so a failed import can replay on reopen.
            pause(error)
        }
    }

    private func importRecord(_ record: CKRecord, into store: GarageStore) throws {
        let key = record.recordID.recordName
        let parts = key.split(separator: ":")
        guard record.recordType == "GarageItem", parts.count == 2, let id = UUID(uuidString: String(parts[1])),
              let revision = record["revision"] as? String, let position = record["position"] as? Int64,
              let deleted = record["deleted"] as? Int64 else {
            throw GarageStorageError.invalidCloudRecord
        }
        let payload: Data?
        if deleted == 1 {
            payload = nil
        } else {
            guard let url = (record["payload"] as? CKAsset)?.fileURL else { throw GarageStorageError.invalidCloudRecord }
            let data = try Data(contentsOf: url)
            switch parts[0] {
            case "car":
                let car = try JSONDecoder().decode(Car.self, from: data)
                guard car.id == id else { throw GarageStorageError.invalidCloudRecord }
                try GarageData(cars: [car]).validate()
            case "entry":
                let entry = try JSONDecoder().decode(Entry.self, from: data)
                guard entry.id == id else { throw GarageStorageError.invalidCloudRecord }
                try GarageData(cars: [Car(id: entry.carID, name: "Pending")], entries: [entry]).validate()
            default:
                throw GarageStorageError.invalidCloudRecord
            }
            payload = data
        }
        try store.acceptIncoming(key: key, payload: payload, position: position, revision: revision, fields: serverFields(of: record))
    }

    private func acknowledge(
        _ event: CKSyncEngine.Event.SentRecordZoneChanges, in store: GarageStore, zoneID: CKRecordZone.ID
    ) throws {
        var retry: [String] = []
        var failure: (any Error)?
        try store.transaction {
            for record in event.savedRecords where record.recordID.zoneID == zoneID {
                guard let row = try store.row(for: record.recordID.recordName) else { continue }
                row.serverFields = serverFields(of: record)
                if row.revision == (record["revision"] as? String) {
                    row.dirty = false
                } else if row.dirty {
                    retry.append(row.key)
                }
            }
            for failed in event.failedRecordSaves where failed.record.recordID.zoneID == zoneID {
                guard let row = try store.row(for: failed.record.recordID.recordName), row.dirty else { continue }
                switch failed.error.code {
                case .serverRecordChanged:
                    if let server = failed.error.serverRecord {
                        try importRecord(server, into: store)
                    } else {
                        failure = failed.error
                    }
                case .unknownItem:
                    row.serverFields = nil
                    retry.append(row.key)
                default:
                    failure = failed.error
                }
            }
        }
        enqueue(retry)
        if !event.failedRecordSaves.isEmpty { store.onChange?() }
        if let failure {
            report(failure)
        } else if !event.savedRecords.isEmpty {
            report(nil)
        }
    }

    private func makeRecord(for row: GarageStorageRow, id: CKRecord.ID) throws -> CKRecord {
        let record: CKRecord
        if let data = row.serverFields {
            let decoder = try NSKeyedUnarchiver(forReadingFrom: data)
            decoder.requiresSecureCoding = true
            defer { decoder.finishDecoding() }
            guard let decoded = CKRecord(coder: decoder), decoded.recordID == id else {
                throw GarageStorageError.invalidCloudRecord
            }
            record = decoded
        } else {
            record = CKRecord(recordType: "GarageItem", recordID: id)
        }
        record["revision"] = row.revision
        record["position"] = row.position
        record["deleted"] = Int64(row.payload == nil ? 1 : 0)
        // Write a marker asset for tombstones so the previous asset is replaced.
        record["payload"] = try assets.stage(row.payload ?? Data("deleted".utf8))
        return record
    }

    private func serverFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private func pause(_ error: any Error) {
        let previous = engine
        engine = nil
        if let previous {
            Task { await previous.cancelOperations() }
        }
        report(error)
    }

    private func report(_ error: (any Error)?) {
        guard let store else { return }
        let changed = store.syncError != nil || error != nil
        store.syncError = error
        if changed { store.onChange?() }
    }
}

@MainActor
private final class StorageSyncDelegate: CKSyncEngineDelegate {
    private weak var sync: GarageCloudSync?

    init(sync: GarageCloudSync) {
        self.sync = sync
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        await sync?.handleEvent(event, syncEngine: syncEngine)
    }

    func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        await sync?.nextRecordZoneChangeBatch(context, syncEngine: syncEngine)
    }
}

private final class StorageAccountObserver {
    private let token: NSObjectProtocol

    init(handler: @escaping @Sendable () async -> Void) {
        token = NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: nil) { _ in
            Task { await handler() }
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(token)
    }
}

private final class StorageAssets {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    func stage(_ data: Data) throws -> CKAsset {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file, options: .atomic)
        return CKAsset(fileURL: file)
    }

    func clean() {
        try? FileManager.default.removeItem(at: directory)
    }

    deinit {
        clean()
    }
}
