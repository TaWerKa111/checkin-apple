import Foundation
import CoreData

public struct GarageConflict: Identifiable, Equatable, Sendable {
    public let id: String
    public let local: Data?
    public let remote: Data?
    let revision: String
}

extension GarageStore {
    public func conflicts() throws -> [GarageConflict] {
        let request = NSFetchRequest<GarageStorageRow>(entityName: "GarageRow")
        request.predicate = NSPredicate(format: "key BEGINSWITH %@", "pending:")
        return try context.fetch(request).compactMap { pending in
            let id = String(pending.key.dropFirst(8))
            guard let current = try row(for: id), let revision = pending.revision else { return nil }
            return GarageConflict(id: id, local: current.payload, remote: pending.payload, revision: revision)
        }.sorted { $0.id < $1.id }
    }

    func acceptIncoming(key: String, payload: Data?, position: Int64, revision: String, fields: Data) throws {
        let current = try row(for: key) ?? insertRow(key: key)
        if current.dirty && current.revision != revision && current.payload != payload {
            let pending = try row(for: "pending:" + key) ?? insertRow(key: "pending:" + key)
            pending.payload = payload
            pending.position = position
            pending.revision = revision
            pending.serverFields = fields
        } else {
            if let pending = try row(for: "pending:" + key) { context.delete(pending) }
            current.payload = payload
            current.position = position
            current.revision = revision
            current.serverFields = fields
            current.dirty = false
        }
    }

    public func resolve(_ conflict: GarageConflict, useRemote: Bool) throws {
        try transaction {
            guard let pending = try row(for: "pending:" + conflict.id), let current = try row(for: conflict.id),
                  pending.revision == conflict.revision, current.payload == conflict.local else {
                throw GarageError("This record changed again. Review its latest version.")
            }
            current.serverFields = pending.serverFields
            if useRemote {
                current.payload = pending.payload
                current.position = pending.position
                current.revision = pending.revision
                current.dirty = false
            } else {
                current.markDirty()
            }
            context.delete(pending)
        }
        cloudSync?.localChanges()
        onChange?()
    }
}
