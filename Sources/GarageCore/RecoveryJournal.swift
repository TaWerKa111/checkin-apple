import Foundation

public struct RecoveryChange: Codable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let added: Int
    public let edited: Int
    public let deleted: Int
    public let carsChanged: Bool
}

public struct RecoveryTrashItem: Codable, Identifiable, Sendable {
    public let id: UUID
    public let entryID: UUID
    public let carID: UUID
    public let deletedAt: Date
    public let date: Date
    public let category: String
    fileprivate let bytes: Int
}

public struct RecoveryJournal: Codable, Sendable {
    public fileprivate(set) var changes: [RecoveryChange] = []
    public fileprivate(set) var trash: [RecoveryTrashItem] = []
}

extension GarageStore {
    private static let recoveryJournalKey = "recovery-journal-v1"
    private static let recoveryLifetime: TimeInterval = 30 * 86_400
    private static let recoveryTrashBudget = 64 * 1_048_576

    public func recoveryJournal(now: Date = .now) throws -> RecoveryJournal {
        var journal = try readRecoveryJournal()
        try transaction {
            if try pruneRecovery(&journal, now: now) { try writeRecoveryJournal(journal) }
        }
        return journal
    }

    /// Stage local recovery rows in the same Core Data save as the live edit.
    public func saveWithRecovery(_ updated: GarageData, replacing before: GarageData, now: Date = .now) throws {
        try updated.validate()
        guard before != updated else { return }
        let previous = Dictionary(uniqueKeysWithValues: before.entries.map { ($0.id, $0) })
        let currentIDs = Set(updated.entries.map(\.id))
        let deleted = before.entries.filter { !currentIDs.contains($0.id) }
        let added = updated.entries.filter { previous[$0.id] == nil }.count
        let edited = updated.entries.filter { entry in
            previous[entry.id].map { $0 != entry } ?? false
        }.count

        do {
            var journal = try readRecoveryJournal()
            journal.changes.insert(RecoveryChange(id: UUID(), date: now, added: added, edited: edited,
                                                  deleted: deleted.count, carsChanged: before.cars != updated.cars), at: 0)
            // An undo or explicit restore consumes any old trash version of the same record.
            for item in journal.trash where currentIDs.contains(item.entryID) {
                try removeTrashPayload(item.id)
            }
            journal.trash.removeAll { currentIDs.contains($0.entryID) }
            for entry in deleted {
                // Capture the actual payload being removed, including any newer cloud edit.
                guard let payload = try row(for: "entry:" + entry.id.uuidString)?.payload else { continue }
                let saved = try JSONDecoder().decode(Entry.self, from: payload)
                guard payload.count <= Self.recoveryTrashBudget else { continue }
                let item = RecoveryTrashItem(id: UUID(), entryID: saved.id, carID: saved.carID,
                                             deletedAt: now, date: saved.date, category: saved.category,
                                             bytes: payload.count)
                try setSetting(trashKey(item.id), value: payload)
                journal.trash.insert(item, at: 0)
            }
            _ = try pruneRecovery(&journal, now: now)
            try writeRecoveryJournal(journal)
            try save(updated)
        } catch {
            context.rollback()
            throw error
        }
    }

    public func recoveryRestoreCandidate(_ id: UUID, now: Date = .now) throws -> GarageData {
        guard cloudSync == nil else { throw GarageError("Выключите синхронизацию iCloud перед восстановлением.") }
        let journal = try recoveryJournal(now: now)
        guard let item = journal.trash.first(where: { $0.id == id }),
              let payload = try setting(trashKey(id)) else {
            throw GarageError("Запись уже удалена из корзины.")
        }
        guard try row(for: "entry:" + item.entryID.uuidString)?.payload == nil else {
            throw GarageError("Запись уже есть в журнале.")
        }
        var current = try load()
        guard current.cars.contains(where: { $0.id == item.carID }) else {
            throw GarageError("Автомобиль этой записи отсутствует в гараже.")
        }
        let entry = try JSONDecoder().decode(Entry.self, from: payload)
        guard entry.id == item.entryID, entry.carID == item.carID else {
            throw GarageError("Не удалось проверить запись в корзине.")
        }
        current.entries.append(entry)
        try current.validate()
        return current
    }

    private func readRecoveryJournal() throws -> RecoveryJournal {
        guard let payload = try setting(Self.recoveryJournalKey) else { return RecoveryJournal() }
        return try JSONDecoder().decode(RecoveryJournal.self, from: payload)
    }

    private func writeRecoveryJournal(_ journal: RecoveryJournal) throws {
        try setSetting(Self.recoveryJournalKey, value: JSONEncoder().encode(journal))
    }

    private func pruneRecovery(_ journal: inout RecoveryJournal, now: Date) throws -> Bool {
        let cutoff = now.addingTimeInterval(-Self.recoveryLifetime)
        let changes = journal.changes.prefix(100).filter { $0.date >= cutoff }
        var trash: [RecoveryTrashItem] = []
        var remaining = Self.recoveryTrashBudget
        var changed = changes.count != journal.changes.count
        for item in journal.trash {
            if item.deletedAt >= cutoff && trash.count < 100 && item.bytes >= 0 && item.bytes <= remaining {
                trash.append(item)
                remaining -= item.bytes
            } else {
                try removeTrashPayload(item.id)
                changed = true
            }
        }
        journal.changes = changes
        journal.trash = trash
        return changed
    }

    private func trashKey(_ id: UUID) -> String { "recovery-trash-v1:" + id.uuidString }

    private func removeTrashPayload(_ id: UUID) throws {
        if let row = try row(for: "setting:" + trashKey(id)) { context.delete(row) }
    }
}
