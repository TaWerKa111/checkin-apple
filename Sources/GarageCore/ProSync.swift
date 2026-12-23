import Foundation

public struct ProScope: Codable, Equatable, Sendable {
    public let localCar: UUID
    public let account: Int64
    public let remoteCar: Int64
    public let origin: String?

    public var effectiveOrigin: String {
        origin ?? ProAPI.origin.absoluteString
    }

    public init(localCar: UUID, account: Int64, remoteCar: Int64, origin: String? = nil) {
        self.localCar = localCar
        self.account = account
        self.remoteCar = remoteCar
        self.origin = origin == ProAPI.origin.absoluteString ? nil : origin
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.localCar == rhs.localCar &&
        lhs.account == rhs.account &&
        lhs.remoteCar == rhs.remoteCar &&
        lhs.effectiveOrigin == rhs.effectiveOrigin
    }
}

public struct ProRecord: Codable, Equatable, Sendable {
    public enum Route: String, Codable, Sendable {
        case expense = "expenses", service = "service-logs", mileage = "odometer"
    }

    public let route: Route
    let day: String
    let category: String
    let title: String
    var amount: Int64 = 0
    var km: Int?
    var ml: Int?
    var note = ""
    var full = false
    var missed = false

    func payload(ledgerCurrency: LedgerCurrency = .rub) throws -> Data {
        struct Expense: Encodable {
            let date, category, subcategory, comment: String
            let amountKopecks: Int64
            let odometerKm: Int?
            let liters: Double?
            let isFullTank, missedPrevious: Bool
            let ledgerCurrency: String?
        }
        struct Service: Encodable {
            let doneDate, title, comment: String
            let amountKopecks: Int64?
            let odometerKm: Int?
        }
        struct Mileage: Encodable {
            let recordedDate: String
            let odometerKm: Int?
        }
        let encoder = JSONEncoder()
        switch route {
        case .expense: return try encoder.encode(Expense(date: day, category: category,
            subcategory: title == category ? "" : title, comment: note,
            amountKopecks: amount, odometerKm: km, liters: ml.map { Double($0) / 1000 },
            isFullTank: full, missedPrevious: missed,
            ledgerCurrency: ledgerCurrency == .rub ? nil : ledgerCurrency.rawValue))
        case .service: return try encoder.encode(Service(doneDate: day, title: title, comment: note,
            amountKopecks: amount == 0 ? nil : amount, odometerKm: km))
        case .mileage: return try encoder.encode(Mileage(recordedDate: day, odometerKm: km))
        }
    }

    public var description: String {
        [day, title, amount == 0 ? nil : (Decimal(amount) / 100).formatted() + " ₽",
         km.map { "\($0) км" }, ml.map { (Decimal($0) / 1000).formatted() + " л" },
         full ? "полный бак" : nil, missed ? "пропущена заправка" : nil,
         note.isEmpty ? nil : note].compactMap { $0 }.joined(separator: " · ")
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func project(_ entry: Entry) -> Self {
        let date = calendar.dateComponents([.year, .month, .day], from: entry.date)
        let day = String(format: "%04d-%02d-%02d", date.year ?? 0, date.month ?? 0, date.day ?? 0)
        let title = entry.category.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
        switch entry.kind {
        case .fuel, .expense:
            let known = ["service", "wash", "parking", "insurance", "tires", "other"]
            let category = entry.kind == .fuel ? "fuel" : known.contains(title) ? title : "other"
            return .init(route: .expense, day: day, category: category, title: title, amount: entry.kopecks,
                         km: entry.odometer, ml: entry.milliliters, note: note, full: entry.fullTank, missed: entry.missedFill)
        case .service:
            return .init(route: .service, day: day, category: "", title: title, amount: entry.kopecks,
                         km: entry.odometer, note: note)
        case .mileage:
            return .init(route: .mileage, day: day, category: "", title: "Пробег", km: entry.odometer)
        }
    }

    var canUpload: Bool {
        guard !title.isEmpty, !day.isEmpty, !note.contains("\0"),
              km.map({ (1...9_999_999).contains($0) }) ?? true else { return false }
        switch route {
        case .expense:
            return amount > 0 && title.unicodeScalars.count <= 60 && note.unicodeScalars.count <= 500 &&
                (category == "fuel" || ml == nil)
        case .service:
            return (0...10_000_000_000).contains(amount) && title.unicodeScalars.count <= 120 && note.unicodeScalars.count <= 500
        case .mileage: return km != nil
        }
    }

    func resembles(_ other: Self) -> Bool {
        guard day == other.day else { return false }
        if route != other.route {
            return amount > 0 && amount == other.amount && (route == .service || other.route == .service)
        }
        switch route {
        case .expense: return amount == other.amount
        case .service: return title.localizedCaseInsensitiveCompare(other.title) == .orderedSame
        case .mileage: return km == other.km
        }
    }

    func entry(localCar: UUID, id: UUID) -> Entry? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = Self.calendar.date(from: DateComponents(year: parts[0], month: parts[1],
                                                                  day: parts[2], hour: 12)) else { return nil }
        let kind: Kind = switch route {
        case .expense: category == "fuel" ? .fuel : .expense
        case .service: .service
        case .mileage: .mileage
        }
        let row = Entry(id: id, carID: localCar, date: date, kind: kind, category: title,
                        kopecks: amount, odometer: km, milliliters: ml, note: note, fullTank: full, missedFill: missed)
        guard (try? GarageData(cars: [Car(id: localCar, name: "Car")], entries: [row]).validate()) != nil else { return nil }
        return row
    }
}

public struct ProRemoteRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public let record: ProRecord
    let revision: String
    public let attachments: Int
    let supported: Bool
    var companionExpense: Int64? = nil

    public var key: String { "\(record.route.rawValue)/\(id)" }
}

public struct ProUpload: Equatable, Identifiable, Sendable {
    public let localID: UUID
    public let record: ProRecord
    public var id: UUID { localID }
}

public struct ProPlan: Equatable, Sendable {
    public let uploads: [ProUpload]
    public let downloads: [ProRemoteRecord]
    public let updates: [Update]
    public let deletions: [RemoteDeletion]
    public let attachmentUploads: [AttachmentUpload]
    public let notices: [String]

    public struct Update: Equatable, Identifiable, Sendable {
        public let localID: UUID
        public let remote: ProRemoteRecord
        public var id: UUID { localID }
    }

    public struct RemoteDeletion: Equatable, Identifiable, Sendable {
        public let localID: UUID
        public let remote: ProRemoteRecord
        public var id: String { remote.key }
    }

    public struct AttachmentUpload: Equatable, Identifiable, Sendable {
        public let localID: UUID
        public let remote: ProRemoteRecord
        public var id: UUID { localID }
    }

    public var hasChanges: Bool {
        !uploads.isEmpty || !downloads.isEmpty || !updates.isEmpty || !deletions.isEmpty || !attachmentUploads.isEmpty
    }
}

public struct ProJournal: Codable, Equatable, Sendable {
    public let scope: ProScope
    private var links: [UUID: Link] = [:]

    private struct Link: Codable, Equatable, Sendable {
        var local: ProRecord
        var remote: ProRemoteRecord?
        var importing = false
    }

    public init(scope: ProScope) { self.scope = scope }

    public func plan(entries: [Entry], remote: [ProRemoteRecord], writable: Bool, includeDeletions: Bool = false) -> ProPlan {
        let local = entries.filter { $0.carID == scope.localCar }
        let localByID = Dictionary(uniqueKeysWithValues: local.map { ($0.id, ProRecord.project($0)) })
        let remoteByKey = Dictionary(grouping: remote, by: \.key).compactMapValues { $0.count == 1 ? $0.first : nil }
        let mappedRemote = Set(links.values.compactMap { $0.remote?.key })
        let companionPayments = Set(links.values.compactMap { $0.remote?.companionExpense })
        let newRemote = remote.filter {
            !mappedRemote.contains($0.key) && remoteByKey[$0.key] != nil &&
                ($0.record.route != .expense || !companionPayments.contains($0.id))
        }
        let remoteByDay = Dictionary(grouping: newRemote, by: \.record.day)
        let localByDay = Dictionary(grouping: localByID.values, by: \.day)
        var uploads: [ProUpload] = []
        var downloads: [ProRemoteRecord] = []
        var updates: [ProPlan.Update] = []
        var deletions: [ProPlan.RemoteDeletion] = []
        var attachmentUploads: [ProPlan.AttachmentUpload] = []
        var notices: [String] = []
        for row in local {
            if row.maintenanceType?.isDocument == true {
                notices.append("Документ остаётся на устройстве: \(row.category).")
                continue
            }
            let record = localByID[row.id]!
            if let link = links[row.id] {
                if let previous = link.remote {
                    if let current = remoteByKey[previous.key], current != previous {
                        if record == link.local, current.supported, current.record.route == record.route,
                           current.record.entry(localCar: scope.localCar, id: row.id) != nil {
                            updates.append(.init(localID: row.id, remote: current))
                        } else {
                            notices.append("Конфликт. На устройстве: \(record.description). На сервере: \(current.record.description).")
                        }
                    } else if record != link.local || remoteByKey[previous.key] == nil {
                        notices.append("Запись оставлена без изменений: \(record.description). Серверная версия изменилась или вне доступной истории.")
                    } else if writable, row.receipt != nil, let current = remoteByKey[previous.key], current.attachments == 0 {
                        attachmentUploads.append(.init(localID: row.id, remote: current))
                    }
                } else if record == link.local, writable {
                    uploads.append(.init(localID: row.id, record: record))
                } else {
                    notices.append("Незавершённая отправка: \(link.local.description). Для повтора нужна та же запись и права на запись.")
                }
            } else if remoteByDay[record.day]?.contains(where: { record.resembles($0.record) }) == true {
                notices.append("Возможный дубль: \(record.description). Обе версии сохранены на своих местах.")
            } else if !writable || !record.canUpload {
                notices.append("Только на устройстве: \(record.description).")
            } else {
                uploads.append(.init(localID: row.id, record: record))
            }
        }
        for (id, link) in links.sorted(by: { $0.key.uuidString < $1.key.uuidString }) where localByID[id] == nil {
            if link.importing, let previous = link.remote, let current = remoteByKey[previous.key],
               current.supported, current.record.entry(localCar: scope.localCar, id: id) != nil {
                updates.append(.init(localID: id, remote: current))
            } else if link.remote == nil {
                notices.append("Отправка не подтверждена. Локальная запись отсутствует: \(link.local.description).")
            } else if includeDeletions, writable, let previous = link.remote,
                      previous.record.route != .mileage,
                      let current = remoteByKey[previous.key] {
                if current.revision == previous.revision {
                    deletions.append(.init(localID: id, remote: current))
                } else {
                    notices.append("Удаление пропущено: серверная запись изменилась (\(current.record.description)).")
                }
            }
        }
        let pending = Dictionary(grouping: links.values.filter { $0.remote == nil }.map(\.local), by: \.day)
        for item in newRemote {
            if let payment = item.companionExpense, mappedRemote.contains("expenses/\(payment)") {
                notices.append("Работа связана с уже импортированным расходом: \(item.record.description).")
                continue
            }
            guard item.supported, item.record.entry(localCar: scope.localCar, id: UUID()) != nil else {
                notices.append("Только на сервере: \(item.record.description).")
                continue
            }
            guard localByDay[item.record.day]?.contains(where: { $0.resembles(item.record) }) != true,
                  pending[item.record.day]?.contains(where: { $0.resembles(item.record) }) != true else { continue }
            downloads.append(item)
        }
        if remoteByKey.count != remote.count { notices.append("Неоднозначные серверные записи пропущены.") }
        return .init(uploads: uploads.sorted {
            ($0.record.day, $0.record.km ?? 0, $0.id.uuidString) <
                ($1.record.day, $1.record.km ?? 0, $1.id.uuidString)
        }, downloads: downloads.sorted { $0.key < $1.key },
                     updates: updates, deletions: deletions, attachmentUploads: attachmentUploads, notices: notices)
    }

    public mutating func finishDeletion(_ deletion: ProPlan.RemoteDeletion) {
        links.removeValue(forKey: deletion.localID)
    }

    public mutating func stage(_ upload: ProUpload) {
        if links[upload.localID] == nil { links[upload.localID] = Link(local: upload.record, remote: nil) }
    }

    public mutating func finish(_ upload: ProUpload, remote: ProRemoteRecord) {
        links[upload.localID] = Link(local: upload.record, remote: remote)
    }

    public mutating func stageDownload(_ remote: ProRemoteRecord) -> ProPlan.Update {
        let id = UUID()
        links[id] = Link(local: remote.record, remote: remote, importing: true)
        return .init(localID: id, remote: remote)
    }

    public mutating func apply(_ update: ProPlan.Update, to snapshot: inout GarageData) throws {
        guard let next = update.remote.record.entry(localCar: scope.localCar, id: update.localID),
              snapshot.cars.contains(where: { $0.id == scope.localCar }),
              let link = links[update.localID] else { throw GarageError("Не удалось подготовить запись.") }
        if let index = snapshot.entries.firstIndex(where: { $0.id == update.localID }) {
            guard snapshot.entries[index].carID == scope.localCar,
                  ProRecord.project(snapshot.entries[index]) == link.local else {
                throw GarageError("Запись изменилась. Обновите предпросмотр.")
            }
            if update.remote.record.day != link.local.day { snapshot.entries[index].date = next.date }
            snapshot.entries[index].kind = next.kind
            snapshot.entries[index].odometer = next.odometer
            if next.kind != .mileage {
                snapshot.entries[index].category = next.category
                snapshot.entries[index].kopecks = next.kopecks
                snapshot.entries[index].milliliters = next.milliliters
                snapshot.entries[index].note = next.note
                snapshot.entries[index].fullTank = next.fullTank
                snapshot.entries[index].missedFill = next.missedFill
            }
        } else {
            guard link.importing else { throw GarageError("Запись была удалена. Обновите предпросмотр.") }
            snapshot.entries.append(next)
        }
        let saved = snapshot.entries.first { $0.id == update.localID }!
        links[update.localID] = Link(local: ProRecord.project(saved), remote: update.remote)
    }
}

public extension GarageData {
    func journal(for scope: ProScope) throws -> ProJournal {
        let journals = proJournals ?? []
        guard cars.contains(where: { $0.id == scope.localCar }) else { throw GarageError("Автомобиль недоступен.") }
        if let existing = journals.first(where: { $0.scope.localCar == scope.localCar }) {
            guard existing.scope == scope else {
                throw GarageError("Этот автомобиль связан с другим серверным автомобилем или аккаунтом.")
            }
            return existing
        }
        guard !journals.contains(where: { $0.scope.remoteCar == scope.remoteCar && $0.scope.effectiveOrigin == scope.effectiveOrigin }) else {
            throw GarageError("Этот серверный автомобиль уже связан с другим локальным автомобилем.")
        }
        return ProJournal(scope: scope)
    }

    mutating func bind(_ journal: ProJournal) throws {
        _ = try self.journal(for: journal.scope)
        var journals = proJournals ?? []
        journals.removeAll { $0.scope == journal.scope }
        journals.append(journal)
        proJournals = journals
    }
}
