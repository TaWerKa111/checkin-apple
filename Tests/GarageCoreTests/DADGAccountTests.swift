import Foundation
import Testing
@testable import GarageCore

private final class MemoryAccountStore: DADGAccountStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: DADGAccount?

    func load() throws -> DADGAccount? {
        lock.withLock { stored }
    }

    func save(_ account: DADGAccount) throws {
        lock.withLock { stored = account }
    }

    func clear() throws {
        lock.withLock { stored = nil }
    }
}

@Test func dadgConfigurationValidatesHTTPSCallbackAndDefaults() throws {
    let config = try DADGIDConfiguration()
    #expect(config.issuer == "https://id.dadg.ru")
    #expect(config.clientID == "checkin-apple")
    #expect(config.callbackHost == "drivein.dadg.ru")
    #expect(config.callbackPath == "/auth/dadg/apple/callback")

    #expect(throws: Error.self) {
        _ = try DADGIDConfiguration(redirectURI: "checkin://callback")
    }
    #expect(throws: Error.self) {
        _ = try DADGIDConfiguration(redirectURI: "http://127.0.0.1:9091/callback")
    }
    #expect(throws: Error.self) {
        _ = try DADGIDConfiguration(clientID: "bad client")
    }
}

@Test func dadgAuthServiceBuildsAuthorizeURLAndConsumesTransactionOnce() async throws {
    let config = try DADGIDConfiguration()
    let store = MemoryAccountStore()
    let service = DADGAuthService(configuration: config, store: store)

    let url = try await service.beginSignIn(requirePasskey: true)
    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    #expect(components.scheme == "https")
    #expect(components.host == "id.dadg.ru")
    #expect(components.path == "/oauth2/authorize")
    #expect(items["client_id"] == "checkin-apple")
    #expect(items["redirect_uri"] == config.redirectURI)
    #expect(items["response_type"] == "code")
    #expect(items["scope"] == "openid")
    #expect(items["code_challenge_method"] == "S256")
    #expect(items["acr_values"] == "urn:dadg:acr:passkey-uv")
    #expect((items["state"] ?? "").count == 43)
    #expect((items["nonce"] ?? "").count == 43)

    // Invalid callback must fail and consume the pending transaction so it cannot be replayed.
    let badCallback = URL(string: "https://drivein.dadg.ru/auth/dadg/apple/callback?state=wrong&code=abc")!
    await #expect(throws: GarageError.self) {
        _ = try await service.completeSignIn(callbackURL: badCallback)
    }
    await #expect(throws: GarageError.self) {
        _ = try await service.completeSignIn(callbackURL: badCallback)
    }
}

@Test func dadgAuthServiceCancelAndSignOutClearState() async throws {
    let config = try DADGIDConfiguration()
    let store = MemoryAccountStore()
    let saved = DADGAccount(
        issuer: "https://id.dadg.ru",
        subject: "sub_0123456789abcdef9999",
        acr: "urn:dadg:acr:passkey-uv",
        authTime: Date(timeIntervalSince1970: 1_750_000_000)
    )
    try store.save(saved)

    let service = DADGAuthService(configuration: config, store: store)
    #expect(try await service.currentAccount() == saved)
    #expect(saved.acrDisplayName == "Ключ доступа (Passkey)")
    #expect(saved.shortSubject == "sub_0123…ef9999")

    _ = try await service.beginSignIn()
    await service.cancelSignIn()
    let callback = URL(string: "https://drivein.dadg.ru/auth/dadg/apple/callback?state=x&code=y")!
    await #expect(throws: GarageError.self) {
        _ = try await service.completeSignIn(callbackURL: callback)
    }

    try await service.signOut()
    #expect(try await service.currentAccount() == nil)
}
