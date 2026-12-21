import Foundation

public struct ProAPI: Sendable {
    public static let origin = URL(string: "https://drivein.dadg.ru")!
    public static let cookieName = "__Host-checkin_session"

    public struct User: Decodable, Sendable {
        public let id: Int64
        public let displayName: String
    }

    public struct Access: Decodable, Sendable {
        public let tier: String
        public let role: String?
        public let read_only: Bool?
        public let subscribe_url: String?
        public let tributeUrl: String?

        public var pro: Bool {
            tier == "club" || ["owner", "whitelist", "club_member"].contains(role ?? "")
        }
        public var writable: Bool { tier != "read_only" && read_only != true }
        public var canSubscribe: Bool { !(subscribe_url ?? tributeUrl ?? "").isEmpty }
    }

    public struct Session: Decodable, Sendable {
        public let user: User?
        public let access: Access?
        public let consentRequired: String?
    }

    public struct RemoteCar: Decodable, Identifiable, Equatable, Sendable {
        public let id: Int64
        public let name: String
        public let archivedAt: String?
        public let accessRole: String
        public let ownerDisplayName: String?
        public let writesAllowed: Bool

        public var owner: Bool { accessRole == "owner" }
        public var active: Bool { archivedAt == nil && (owner || accessRole == "editor") }
    }

    public struct Family: Decodable, Sendable {
        public let remaining: Int
        public let members: [Member]
        public let invites: [Invite]

        public struct Member: Decodable, Identifiable, Sendable {
            public let carId: Int64
            public let userId: Int64
            public let displayName: String
            public var id: Int64 { userId }
        }

        public struct Invite: Decodable, Identifiable, Sendable {
            public let id: Int64
            public let carId: Int64
            public let redeemedAt: String?
            public let revokedAt: String?
        }
    }

    public struct Failure: LocalizedError {
        public let status: Int
        public let code: String?
        public var errorDescription: String? {
            switch (status, code) {
            case (_, "reauth_required"): "Войдите через Telegram ещё раз и повторите действие."
            case (_, "consent_required"): "Подтвердите согласие на странице входа."
            case (_, "family_limit"): "Достигнут лимит семейного доступа."
            case (_, "invite_invalid"), (_, "invite_revoked"): "Ссылка приглашения недействительна."
            case (401, _): "Сеанс завершён. Войдите снова."
            case (403, _): "Для этого действия недостаточно прав."
            case (404, _): "Автомобиль или запись больше недоступны."
            case (429, _): "Слишком много запросов. Повторите позже."
            default: "Сервер отклонил запрос (\(status))."
            }
        }
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable { let code: String }
        let error: Detail
    }
    private struct History: Decodable {
        let year: String
        let availableYears: [String]
        var expenses: [Expense]
        var serviceLogs: [Log]
        var readings: [Reading]
    }
    private struct CreatedCar: Decodable { let car: RemoteCar }
    private struct CarName: Encodable { let name: String }
    private struct Cars: Decodable { let cars: [RemoteCar] }
    private struct LogResult: Decodable { let log: Log }
    private struct ReadingResult: Decodable { let reading: Reading }
    private struct Issued: Decodable { let url: URL }
    private struct Code: Encodable { let code: String }

    private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let session: URLSession
    private let cookieHeader: String

    public init(cookie: HTTPCookie) throws {
        try self.init(cookie: cookie, configuration: .ephemeral)
    }

    init(cookie: HTTPCookie, configuration config: URLSessionConfiguration) throws {
        guard cookie.name == Self.cookieName, cookie.domain == Self.origin.host, cookie.path == "/",
              cookie.isSecure, cookie.expiresDate.map({ $0 > .now }) ?? true else {
            throw GarageError("Сеанс Check-in недоступен. Войдите через Telegram.")
        }
        cookieHeader = HTTPCookie.requestHeaderFields(with: [cookie])["Cookie"] ?? ""
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        session = URLSession(configuration: config, delegate: RejectRedirect(), delegateQueue: nil)
    }

    public func account() async throws -> Session { try await read("/me") }
    public func loginStatus() async throws -> Session { try await read("/auth/session") }
    public func cars() async throws -> [RemoteCar] { try await read("/cars", as: Cars.self).cars }
    public func refresh() async throws -> Session { try await read("/access/recheck", method: "POST") }
    public func logout() async throws { _ = try await request("/auth/logout", method: "POST") }
    public func family() async throws -> Family { try await read("/family") }

    public func issueInvite(car: Int64, key: UUID) async throws -> URL {
        let issued: Issued = try await read("/cars/\(car)/family/invites", method: "POST", key: key.uuidString)
        guard issued.url.scheme == "https", issued.url.host == "t.me" else {
            throw GarageError("Сервер вернул неизвестную ссылку.")
        }
        return issued.url
    }

    public func revokeInvite(_ id: Int64) async throws {
        _ = try await request("/family/invites/\(id)", method: "DELETE")
    }

    public func revokeMember(car: Int64, user: Int64) async throws {
        _ = try await request("/cars/\(car)/family/members/\(user)", method: "DELETE")
    }

    public func redeem(_ code: String) async throws {
        _ = try await request("/family/redeem", method: "POST", body: JSONEncoder().encode(Code(code: code)))
    }

    public func addCar(name: String) async throws -> RemoteCar {
        let body = try JSONEncoder().encode(CarName(name: name))
        return try await read("/cars", as: CreatedCar.self, method: "POST", body: body).car
    }

    public func records(car: Int64) async throws -> [ProRemoteRecord] {
        let path = "/cars/\(car)/history"
        var history = try await read(path, as: History.self)
        let years = history.availableYears
        guard years.isEmpty || (Set(years).count == years.count && years.contains(history.year)) else {
            throw GarageError("Проверьте доступные годы в истории автомобиля.")
        }
        for year in years where year != history.year {
            try Task.checkCancellation()
            guard year.utf8.count == 4, year.utf8.allSatisfy({ (48...57).contains($0) }) else {
                throw GarageError("Неизвестный год в истории автомобиля.")
            }
            let page = try await read(path + "?year=" + year, as: History.self)
            guard page.year == year, page.availableYears == years else {
                throw GarageError("История изменилась. Обновите предпросмотр.")
            }
            history.expenses += page.expenses
            history.serviceLogs += page.serviceLogs
            history.readings += page.readings
        }
        let (expenseRows, workRows, mileageRows) = (history.expenses, history.serviceLogs, history.readings)
        let byExpense = Dictionary(grouping: workRows.compactMap(\.expenseId), by: { $0 })
        return expenseRows.filter { byExpense[$0.id] == nil }.map(\.record)
            + workRows.map { $0.record(sharedPayment: $0.expenseId.map { (byExpense[$0]?.count ?? 0) > 1 } ?? false) }
            + mileageRows.filter { $0.source == "manual" }.map(\.record)
    }

    public func create(car: Int64, upload: ProUpload) async throws -> ProRemoteRecord {
        let path = "/cars/\(car)/" + upload.record.route.rawValue
        let body = try upload.record.payload()
        let key = "apple-v1-\(upload.localID.uuidString.lowercased())"
        switch upload.record.route {
        case .expense: return try await read(path, as: Expense.self, method: "POST", body: body, key: key).record
        case .service: return try await read(path, as: LogResult.self, method: "POST", body: body, key: key).log.record()
        case .mileage: return try await read(path, as: ReadingResult.self, method: "POST", body: body, key: key).reading.record
        }
    }

    private func read<T: Decodable>(_ path: String, as: T.Type = T.self, method: String = "GET",
                                    body: Data? = nil, key: String? = nil) async throws -> T {
        let data = try await request(path, method: method, body: body, key: key)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func request(_ path: String, method: String, body: Data? = nil, key: String? = nil) async throws -> Data {
        try Task.checkCancellation()
        let url = URL(string: "/api/v1" + path, relativeTo: Self.origin)!.absoluteURL
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            throw Failure(status: http.statusCode, code: (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error.code)
        }
        return data
    }
}

private struct Expense: Decodable {
    let id: Int64
    let date: String
    let datePrecision: String?
    let category: String
    let subcategory: String?
    let amountKopecks: Int64
    let odometerKm: Int?
    let liters: Double?
    let isFullTank: Bool
    let isRefund: Bool?
    let missedPrevious: Bool
    let comment: String
    let attachmentCount: Int
    let updatedAt: String

    var record: ProRemoteRecord {
        .init(id: id, record: .init(route: .expense, day: date, category: category,
                                    title: subcategory.flatMap { $0.isEmpty ? nil : $0 } ?? category,
                                    amount: isRefund == true && amountKopecks > 0 ? -amountKopecks : amountKopecks, km: odometerKm,
                                    ml: liters.flatMap { Int(exactly: ($0 * 1000).rounded()) },
                                    note: comment, full: category == "fuel" && isFullTank, missed: category == "fuel" && missedPrevious),
              revision: updatedAt, attachments: attachmentCount, supported: datePrecision != "month")
    }
}

private struct Log: Decodable {
    let id: Int64
    let kind: String
    let title: String
    let doneDate: String
    let amountKopecks: Int64?
    let odometerKm: Int?
    let comment: String
    let expenseId: Int64?
    let attachmentCount: Int
    let updatedAt: String

    func record(sharedPayment: Bool = false) -> ProRemoteRecord {
        .init(id: id, record: .init(route: .service, day: doneDate, category: "", title: title,
                                    amount: amountKopecks ?? 0, km: odometerKm, note: comment),
              revision: updatedAt, attachments: attachmentCount, supported: kind != "document" && !sharedPayment,
              companionExpense: expenseId)
    }
}

private struct Reading: Decodable {
    let id: Int64
    let odometerKm: Int
    let recordedDate: String
    let source: String
    let createdAt: String

    var record: ProRemoteRecord {
        .init(id: id, record: .init(route: .mileage, day: recordedDate, category: "", title: "Пробег",
                                    km: odometerKm),
              revision: createdAt, attachments: 0, supported: true)
    }
}
