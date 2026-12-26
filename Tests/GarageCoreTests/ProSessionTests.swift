import Foundation
import Synchronization
import Testing
@testable import GarageCore

struct ProSessionTests {
    private let store = MemoryStore()

    private func configuration(_ mode: String = "normal") -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpAdditionalHeaders = ["X-Fixture": mode]
        config.protocolClasses = [SessionServer.self]
        return config
    }

    private func client(_ mode: String = "normal", secure: Bool = true) throws -> ProAPI {
        let origin = secure ? ProAPI.origin : URL(string: "http://localhost:8080")!
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: secure ? ProAPI.cookieName : "checkin_session", .value: "first", .path: "/", .domain: origin.host!,
            .expires: Date.now.addingTimeInterval(86_400),
            HTTPCookiePropertyKey("HttpOnly"): "TRUE"
        ]
        if secure { properties[.secure] = "TRUE" }
        let cookie = try #require(HTTPCookie(properties: properties))
        return try ProAPI(cookie: cookie, origin: origin, configuration: configuration(mode),
                          sessions: ProSessions(store: store))
    }

    @Test func restartUsesServerDeadlineAndExactOrigin() async throws {
        let api = try client()
        #expect(store.read() == nil)
        let login = try await api.signIn()
        #expect(login.remembered)
        _ = try await api.cars()
        let sessions = ProSessions(store: store)
        let other = try #require(URL(string: "https://drivein.dadg.ru:8443"))
        let wrong = try await sessions.restore(origin: other, configuration: configuration())
        #expect(wrong == nil)
        let restored = try await sessions.restore(origin: ProAPI.origin, configuration: configuration(),
                                                  now: .now.addingTimeInterval(2 * 86_400))
        #expect(restored?.session.user?.id == 7)
        let expired = try await sessions.restore(origin: ProAPI.origin, configuration: configuration(),
                                                 now: .now.addingTimeInterval(8 * 86_400))
        #expect(expired == nil)
        #expect(store.read() == nil)
    }

    @Test(arguments: ["no-user", "other-user", "changed-me", "consent", "consent-me", "unauthorized", "deleted"])
    func invalidSessionIsForgotten(_ mode: String) async throws {
        _ = try await client().signIn()
        let sessions = ProSessions(store: store)
        let restored = try await sessions.restore(origin: ProAPI.origin, configuration: configuration(mode))
        #expect(restored == nil)
        #expect(store.read() == nil)
    }

    @Test func networkErrorsKeepCredentialsUntilExplicitLogout() async throws {
        _ = try await client().signIn()
        let sessions = ProSessions(store: store)
        await #expect(throws: URLError.self) {
            try await sessions.restore(origin: ProAPI.origin, configuration: configuration("offline"))
        }
        let restored = try await sessions.restore(origin: ProAPI.origin, configuration: configuration("offline-logout"))
        let api = try #require(restored?.api)
        await #expect(throws: URLError.self) { try await api.logout() }
        #expect(store.read() == nil)
        await #expect(throws: ProAPI.Failure.self) { try await api.account() }
    }

    @Test func offlineUserCanForgetLoginWithoutCompletingRestore() async throws {
        _ = try await client().signIn()
        let sessions = ProSessions(store: store)
        await #expect(throws: URLError.self) {
            try await sessions.restore(origin: ProAPI.origin, configuration: configuration("offline"))
        }
        await sessions.forgetSavedSession()
        let restored = try await sessions.restore(origin: ProAPI.origin, configuration: configuration())
        #expect(restored == nil)
        #expect(store.read() == nil)
    }

    @Test func revocationWhileConnectedAlsoClearsTheSavedCredential() async throws {
        let api = try client("revoked")
        let login = try await api.signIn()
        #expect(login.remembered)
        await #expect(throws: ProAPI.Failure.self) { try await api.cars() }
        #expect(store.read() == nil)
        await #expect(throws: ProAPI.Failure.self) { try await api.account() }
    }

    @Test func aSecureCookieCannotBeSentOverPlainHTTP() throws {
        let cookie = try #require(HTTPCookie(properties: [
            .name: ProAPI.cookieName, .value: "first", .domain: ProAPI.origin.host!, .path: "/", .secure: "TRUE"
        ]))
        let insecure = try #require(URL(string: "http://drivein.dadg.ru"))
        #expect(throws: GarageError.self) { try ProAPI(cookie: cookie, origin: insecure) }
    }

    @Test func unverifiedAndDevelopmentLoginsAreNeverSaved() async throws {
        await #expect(throws: ProAPI.Failure.self) { try await client("consent").signIn() }
        #expect(store.read() == nil)
        let login = try await client(secure: false).signIn()
        #expect(!login.remembered)
        #expect(store.read() == nil)
    }
}

private final class MemoryStore: ProSessionStore {
    private let data = Mutex<Data?>(nil)
    func read() -> Data? { data.withLock { $0 } }
    func replace(_ value: Data) { data.withLock { $0 = value } }
    func clear() { data.withLock { $0 = nil } }
}

private final class SessionServer: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let mode = request.value(forHTTPHeaderField: "X-Fixture") ?? ""
        let name = url.host == "localhost" ? "checkin_session" : ProAPI.cookieName
        guard request.value(forHTTPHeaderField: "Cookie") == "\(name)=first" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        if mode == "offline" || (mode == "offline-logout" && url.path == "/api/v1/auth/logout") {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        var status = 200
        var headers = ["Content-Type": "application/json"]
        var body = #"{"user":{"id":7,"displayName":"Fixture"}}"#
        switch url.path {
        case "/api/v1/auth/session":
            switch mode {
            case "no-user": body = #"{"user":null}"#
            case "other-user": body = #"{"user":{"id":8,"displayName":"Other"}}"#
            case "consent": body = #"{"user":{"id":7,"displayName":"Fixture"},"consentRequired":"terms"}"#
            case "unauthorized": status = 401
            case "deleted": headers["Set-Cookie"] = "\(name)=; Path=/; HttpOnly; Secure; Max-Age=0"
            default: break
            }
        case "/api/v1/me":
            if mode == "changed-me" { body = #"{"user":{"id":8,"displayName":"Other"}}"# }
            if mode == "consent-me" { body = #"{"user":{"id":7,"displayName":"Fixture"},"consentRequired":"terms"}"# }
        case "/api/v1/cars":
            if mode == "revoked" { status = 401 }
            headers["Set-Cookie"] = "\(name)=first; Path=/; HttpOnly; Secure; Max-Age=604800"
            body = #"{"cars":[]}"#
        default: status = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
