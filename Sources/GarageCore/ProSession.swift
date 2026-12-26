import Foundation
import Security

protocol ProSessionStore: Sendable {
    func read() throws -> Data?
    func replace(_ data: Data) throws
    func clear()
}

private struct ProKeychain: ProSessionStore {
    private let enabled = "pro.rememberedSession"
    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "tech.dadg.CheckIn.Pro",
            kSecAttrAccount as String: "current",
            kSecAttrSynchronizable as String: false
        ]
    }

    func read() throws -> Data? {
        guard UserDefaults.standard.bool(forKey: enabled) else { return nil }
        var attributes = query
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var data: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &data)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return data as? Data
    }

    func replace(_ data: Data) throws {
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes[kSecValueData as String] = data
            #if os(iOS)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            #endif
            try check(SecItemAdd(attributes as CFDictionary, nil))
        } else {
            try check(status)
        }
        UserDefaults.standard.set(true, forKey: enabled)
    }

    func clear() {
        // Block restoration even if the Keychain is locked during sign-out.
        UserDefaults.standard.removeObject(forKey: enabled)
        SecItemDelete(query as CFDictionary)
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw GarageError("Связка ключей Check-in Pro недоступна.") }
    }
}

public actor ProSessions {
    public static let shared = ProSessions(store: ProKeychain())

    private struct Saved: Codable {
        let origin: URL
        let userID: Int64
        let value: String
        let expiresAt: Date
    }

    private let store: any ProSessionStore
    private var current: Saved?

    init(store: any ProSessionStore) { self.store = store }

    public func forgetSavedSession() {
        current = nil
        store.clear()
    }

    public func restore(origin: URL) async throws -> (api: ProAPI, session: ProAPI.Session)? {
        try await restore(origin: origin, configuration: .ephemeral)
    }

    func restore(origin: URL, configuration: URLSessionConfiguration,
                 now: Date = .now) async throws -> (api: ProAPI, session: ProAPI.Session)? {
        guard origin.scheme == "https", let host = origin.host, let data = try store.read() else { return nil }
        guard let saved = try? JSONDecoder().decode(Saved.self, from: data) else {
            forgetSavedSession()
            return nil
        }
        guard saved.origin == origin else { return nil }
        guard saved.expiresAt > now, !saved.value.isEmpty, let cookie = HTTPCookie(properties: [
            .name: ProAPI.cookieName, .value: saved.value, .path: "/", .domain: host,
            .expires: saved.expiresAt, .secure: "TRUE", HTTPCookiePropertyKey("HttpOnly"): "TRUE"
        ]) else {
            forgetSavedSession()
            return nil
        }
        current = saved
        let api = try ProAPI(cookie: cookie, origin: origin, configuration: configuration, sessions: self)
        do {
            let account = try await api.verifiedAccount(expected: saved.userID)
            guard matches(cookie, origin: origin) else { return nil }
            return (api, account)
        } catch let error as ProAPI.Failure where error.status == 401 || error.code == "consent_required" {
            forget(cookie, origin: origin)
            return nil
        }
    }

    func remember(_ cookie: HTTPCookie, origin: URL, userID: Int64) -> Bool {
        guard origin.scheme == "https", cookie.name == ProAPI.cookieName, cookie.isSecure,
              cookie.isHTTPOnly, let expiry = cookie.expiresDate, expiry > .now else {
            forgetSavedSession()
            return false
        }
        let saved = Saved(origin: origin, userID: userID, value: cookie.value, expiresAt: expiry)
        do {
            try store.replace(JSONEncoder().encode(saved))
            current = saved
            return true
        } catch {
            forgetSavedSession()
            return false
        }
    }

    func renew(_ cookie: HTTPCookie, origin: URL) {
        guard let current, matches(cookie, origin: origin), current.expiresAt != cookie.expiresDate else { return }
        _ = remember(cookie, origin: origin, userID: current.userID)
    }

    func forget(_ cookie: HTTPCookie, origin: URL) {
        if matches(cookie, origin: origin) { forgetSavedSession() }
    }

    private func matches(_ cookie: HTTPCookie, origin: URL) -> Bool {
        current?.origin == origin && current?.value == cookie.value
    }
}
