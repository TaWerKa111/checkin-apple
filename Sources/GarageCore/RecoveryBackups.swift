import Foundation

public struct RecoveryBackup: Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    fileprivate let url: URL
    fileprivate let bytes: Int
}

public protocol RecoveryKeyStore: Sendable {
    func save(_ key: String, for id: UUID) throws
    func key(for id: UUID) throws -> String
    func removeKey(for id: UUID) throws
}

public actor RecoveryBackups {
    private let directory: URL
    private let keys: any RecoveryKeyStore
    private static let interval: TimeInterval = 86_400
    private static let lifetime: TimeInterval = 30 * interval
    private static let budget = 2 * Backup.maximumBytes

    public init(directory: URL, keys: any RecoveryKeyStore) {
        self.directory = directory
        self.keys = keys
    }

    public func list(now: Date = .now) throws -> [RecoveryBackup] {
        try rotate(scan(), now: now)
    }

    public func captureIfDue(_ garage: GarageData, now: Date = .now) throws {
        let retained = try list(now: now)
        guard !garage.cars.isEmpty,
              retained.first.map({ now.timeIntervalSince($0.date) >= Self.interval }) ?? true else { return }
        try Task.checkCancellation()
        let archive = try Backup.create(garage)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        let id = UUID()
        let timestamp = Int64(now.timeIntervalSince1970.rounded(.down))
        let url = directory.appending(path: "\(timestamp)_\(id.uuidString).garage")
        try keys.save(archive.key, for: id)
        do {
            #if os(iOS)
            try archive.data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try archive.data.write(to: url, options: .atomic)
            #endif
        } catch {
            try? keys.removeKey(for: id)
            throw error
        }
        _ = try list(now: now)
    }

    public func export(_ id: UUID) throws -> (data: Data, key: String) {
        let backup = try find(id)
        return (try Self.read(backup.url), try keys.key(for: id))
    }

    public func restore(_ id: UUID) throws -> GarageData {
        let archive = try export(id)
        return try Self.open(archive.data, key: archive.key)
    }

    public static func open(_ data: Data, key: String) throws -> GarageData {
        guard data.count <= Backup.maximumBytes else {
            throw GarageError("Архив больше 512 МБ.")
        }
        do {
            return try Backup.open(data, key: key)
        } catch {
            throw GarageError("Не удалось открыть архив. Проверьте файл и ключ восстановления.")
        }
    }

    public static func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= Backup.maximumBytes else {
            throw GarageError("Выберите файл архива размером до 512 МБ.")
        }
        // Read at most one byte beyond the limit even if a selected file grows after inspection.
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: Backup.maximumBytes + 1) ?? Data()
        guard data.count <= Backup.maximumBytes else { throw GarageError("Архив больше 512 МБ.") }
        return data
    }

    private func find(_ id: UUID) throws -> RecoveryBackup {
        guard let backup = try list().first(where: { $0.id == id }) else {
            throw GarageError("Эта резервная копия больше недоступна.")
        }
        return backup
    }

    private func scan() throws -> [RecoveryBackup] {
        let properties: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        let files: [URL]
        do {
            files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(properties),
                                                                options: .skipsHiddenFiles)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            return []
        }
        return try files.compactMap { (url: URL) -> RecoveryBackup? in
            guard url.pathExtension == "garage" else { return nil }
            let components = url.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard components.count == 2, let timestamp = Int64(components[0]),
                  let id = UUID(uuidString: String(components[1])) else { return nil }
            let values = try url.resourceValues(forKeys: properties)
            guard values.isRegularFile == true, let size = values.fileSize else { return nil }
            return RecoveryBackup(id: id, date: Date(timeIntervalSince1970: Double(timestamp)), url: url, bytes: size)
        }.sorted { $0.date > $1.date }
    }

    private func rotate(_ backups: [RecoveryBackup], now: Date) throws -> [RecoveryBackup] {
        var retained: [RecoveryBackup] = []
        var remaining = Self.budget
        for backup in backups {
            if now.timeIntervalSince(backup.date) <= Self.lifetime && retained.count < 7 && backup.bytes <= remaining {
                retained.append(backup)
                remaining -= backup.bytes
            } else {
                try keys.removeKey(for: backup.id)
                try FileManager.default.removeItem(at: backup.url)
            }
        }
        return retained
    }
}
