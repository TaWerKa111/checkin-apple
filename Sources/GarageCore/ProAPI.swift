import Foundation

public actor ProAPI {
    public static let origin = URL(string: "https://drivein.dadg.ru")!
    public static let cookieName = "__Host-checkin_session"
    public static let customOriginDefaultsKey = "pro.customServerOrigin"

    public nonisolated let serverOrigin: URL

    public static func validatedOrigin(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return origin }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty else {
            throw GarageError("Укажите корректный адрес сервера (например, https://garage.example.com).")
        }
        let isLocal = host == "localhost" || host == "127.0.0.1"
        guard scheme == "https" || (scheme == "http" && isLocal) else {
            throw GarageError("Поддерживается только HTTPS (или http://localhost для локального сервера).")
        }
        var clean = URLComponents()
        clean.scheme = scheme
        clean.host = host
        clean.port = components.port
        guard let url = clean.url else {
            throw GarageError("Не удалось разобрать адрес сервера.")
        }
        return url
    }

    public struct DossierLink: Decodable, Equatable, Sendable {
        public let path: String
    }

    public struct WorkshopLink: Decodable, Equatable, Sendable {
        public let path: String
        public let expiresAt: String?
    }

    public struct CalendarFeedState: Decodable, Equatable, Sendable {
        public let active: Bool
        public let createdAt: String?
        public let rotatedAt: String?
        public let path: String?
    }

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
            case (_, "reauth_required"): "Подтвердите вход ещё раз и повторите действие."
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

    private struct DossierShareRequest: Encodable { let hideAmounts: Bool }
    private struct EmptyObject: Encodable {}

    private final class RejectRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private let session: URLSession
    private let sessions: ProSessions
    private var cookie: HTTPCookie?

    public init(cookie: HTTPCookie, origin: URL = ProAPI.origin) throws {
        try self.init(cookie: cookie, origin: origin, configuration: .ephemeral)
    }

    init(cookie: HTTPCookie, origin: URL = ProAPI.origin, configuration config: URLSessionConfiguration,
         sessions: ProSessions = .shared) throws {
        let host = origin.host?.lowercased()
        let isLocal = host == "localhost" || host == "127.0.0.1"
        let localCookie = isLocal && cookie.name == "checkin_session"
        let validTransport = origin.scheme == "https" || (origin.scheme == "http" && localCookie && !cookie.isSecure)
        guard validTransport, (localCookie || (cookie.name == Self.cookieName && cookie.isSecure)),
              cookie.domain.lowercased() == host, cookie.path == "/", !cookie.value.isEmpty,
              cookie.expiresDate.map({ $0 > .now }) ?? true else {
            throw GarageError("Сеанс Check-in недоступен. Войдите снова.")
        }
        self.serverOrigin = origin
        self.cookie = cookie
        self.sessions = sessions
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        session = URLSession(configuration: config, delegate: RejectRedirect(), delegateQueue: nil)
    }

    public func signIn() async throws -> (session: Session, remembered: Bool) {
        let account = try await verifiedAccount(expected: nil)
        try Task.checkCancellation()
        guard let cookie, let user = account.user else { throw Failure(status: 401, code: nil) }
        let remembered = await sessions.remember(cookie, origin: serverOrigin, userID: user.id)
        return (account, remembered)
    }

    func verifiedAccount(expected: Int64?) async throws -> Session {
        let status = try await loginStatus()
        if let consent = status.consentRequired, !consent.isEmpty { throw Failure(status: 403, code: "consent_required") }
        guard let user = status.user, expected == nil || expected == user.id else { throw Failure(status: 401, code: nil) }
        let account = try await account()
        if let consent = account.consentRequired, !consent.isEmpty { throw Failure(status: 403, code: "consent_required") }
        guard account.user?.id == user.id else { throw Failure(status: 401, code: nil) }
        return account
    }

    public func account() async throws -> Session { try await read("/me") }
    public func loginStatus() async throws -> Session { try await read("/auth/session") }
    public func cars() async throws -> [RemoteCar] { try await read("/cars", as: Cars.self).cars }
    public func refresh() async throws -> Session { try await read("/access/recheck", method: "POST") }
    public func forget() async {
        guard let cookie else { return }
        self.cookie = nil
        await sessions.forget(cookie, origin: serverOrigin)
    }

    public func logout() async throws {
        guard let cookie else { return }
        await forget()
        _ = try await request("/auth/logout", method: "POST", logoutCookie: cookie)
    }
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

    public func create(car: Int64, upload: ProUpload, ledgerCurrency: LedgerCurrency = .rub) async throws -> ProRemoteRecord {
        let path = "/cars/\(car)/" + upload.record.route.rawValue
        let body = try upload.record.payload(ledgerCurrency: ledgerCurrency)
        let key = "apple-v1-\(upload.localID.uuidString.lowercased())"
        switch upload.record.route {
        case .expense: return try await read(path, as: Expense.self, method: "POST", body: body, key: key).record
        case .service: return try await read(path, as: LogResult.self, method: "POST", body: body, key: key).log.record()
        case .mileage: return try await read(path, as: ReadingResult.self, method: "POST", body: body, key: key).reading.record
        }
    }

    public func deleteRecord(car: Int64, route: ProRecord.Route, id: Int64) async throws {
        guard route != .mileage else {
            throw GarageError("Сервер не поддерживает удаление ручных показаний одометра.")
        }
        _ = try await request("/cars/\(car)/\(route.rawValue)/\(id)", method: "DELETE")
    }

    public func uploadAttachment(car: Int64, route: ProRecord.Route, id: Int64, localID: UUID, data: Data) async throws {
        try Task.checkCancellation()
        let targetField: String
        switch route {
        case .expense: targetField = "expenseId"
        case .service: targetField = "serviceLogId"
        case .mileage: throw GarageError("Вложения не поддерживаются для показаний одометра.")
        }
        let (mimeType, ext) = Self.detectAttachmentType(data)
        let boundary = "CheckIn-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(targetField)\"\r\n\r\n".utf8))
        body.append(Data("\(id)\r\n".utf8))
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"receipt.\(ext)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        let url = URL(string: "/api/v1/cars/\(car)/attachments", relativeTo: serverOrigin)!.absoluteURL
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("apple-att-v1-\(localID.uuidString.lowercased())", forHTTPHeaderField: "Idempotency-Key")
        _ = try await send(req)
    }

    private static func detectAttachmentType(_ data: Data) -> (mime: String, ext: String) {
        let b = [UInt8](data.prefix(12))
        if b.count >= 8, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 {
            return ("image/png", "png")
        }
        if b.count >= 12, b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46,
           b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 {
            return ("image/webp", "webp")
        }
        if b.count >= 4, b[0] == 0x25, b[1] == 0x50, b[2] == 0x44, b[3] == 0x46 {
            return ("application/pdf", "pdf")
        }
        return ("image/jpeg", "jpg")
    }

    public func shareDossier(car: Int64, includeCosts: Bool) async throws -> URL {
        let body = try JSONEncoder().encode(DossierShareRequest(hideAmounts: !includeCosts))
        let res = try await read("/cars/\(car)/service-book/share", as: DossierLink.self, method: "POST", body: body)
        guard let url = URL(string: res.path, relativeTo: serverOrigin)?.absoluteURL else {
            throw GarageError("Сервер вернул некорректную ссылку досье.")
        }
        return url
    }

    public func revokeDossier(car: Int64) async throws {
        _ = try await request("/cars/\(car)/service-book/share", method: "DELETE")
    }

    public func createWorkshopLink(car: Int64) async throws -> (url: URL, expiresAt: String?) {
        let body = try JSONEncoder().encode(EmptyObject())
        let res = try await read("/cars/\(car)/sto-link", as: WorkshopLink.self, method: "POST", body: body)
        guard let url = URL(string: res.path, relativeTo: serverOrigin)?.absoluteURL else {
            throw GarageError("Сервер вернул некорректную ссылку для СТО.")
        }
        return (url, res.expiresAt)
    }

    public func revokeWorkshopLink(car: Int64) async throws {
        _ = try await request("/cars/\(car)/sto-link", method: "DELETE")
    }

    public func calendarFeedState() async throws -> CalendarFeedState {
        try await read("/calendar/feed", as: CalendarFeedState.self)
    }

    public func createOrRotateCalendarFeed() async throws -> URL {
        let res = try await read("/calendar/feed", as: CalendarFeedState.self, method: "POST")
        guard let path = res.path, let url = URL(string: path, relativeTo: serverOrigin)?.absoluteURL else {
            throw GarageError("Сервер не вернул адрес iCal-подписки.")
        }
        return url
    }

    public func revokeCalendarFeed() async throws {
        _ = try await request("/calendar/feed", method: "DELETE")
    }

    private func read<T: Decodable>(_ path: String, as: T.Type = T.self, method: String = "GET",
                                    body: Data? = nil, key: String? = nil) async throws -> T {
        let data = try await request(path, method: method, body: body, key: key)
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func request(_ path: String, method: String, body: Data? = nil, key: String? = nil,
                         logoutCookie: HTTPCookie? = nil) async throws -> Data {
        try Task.checkCancellation()
        let url = URL(string: "/api/v1" + path, relativeTo: serverOrigin)!.absoluteURL
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let key { request.setValue(key, forHTTPHeaderField: "Idempotency-Key") }
        return try await send(request, logoutCookie: logoutCookie)
    }

    private func send(_ input: URLRequest, logoutCookie: HTTPCookie? = nil) async throws -> Data {
        guard let credential = logoutCookie ?? cookie, credential.expiresDate.map({ $0 > .now }) ?? true else {
            await forget()
            throw Failure(status: 401, code: nil)
        }
        var request = input
        request.setValue(HTTPCookie.requestHeaderFields(with: [credential])["Cookie"], forHTTPHeaderField: "Cookie")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if logoutCookie == nil {
            if http.statusCode == 401 {
                await forget()
            } else if let header = http.value(forHTTPHeaderField: "Set-Cookie") {
                try await receiveCookie(header, for: credential)
            }
            guard cookie != nil else { throw Failure(status: 401, code: nil) }
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Failure(status: http.statusCode, code: (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error.code)
        }
        return data
    }

    private func receiveCookie(_ header: String, for sent: HTTPCookie) async throws {
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: serverOrigin)
        guard cookie != nil, let next = cookies.first(where: { $0.name == sent.name }) else { return }
        // Check-in extends the deadline without changing the session identity.
        guard next.domain.lowercased() == serverOrigin.host?.lowercased(), next.path == "/",
              next.value == sent.value, (!sent.isSecure || next.isSecure), (!sent.isHTTPOnly || next.isHTTPOnly),
              next.expiresDate.map({ $0 > .now }) ?? false else {
            await forget()
            throw Failure(status: 401, code: nil)
        }
        cookie = next
        await sessions.renew(next, origin: serverOrigin)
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
