import Foundation
import DADGID

public struct DADGAccount: Codable, Equatable, Sendable {
    public let issuer: String
    public let subject: String
    public let acr: String
    public let authTime: Date
    public let linkID: String?
    public let linkGeneration: Int64?
    public let signedInAt: Date

    public init(issuer: String, subject: String, acr: String, authTime: Date,
                linkID: String? = nil, linkGeneration: Int64? = nil, signedInAt: Date = .now) {
        self.issuer = issuer
        self.subject = subject
        self.acr = acr
        self.authTime = authTime
        self.linkID = linkID
        self.linkGeneration = linkGeneration
        self.signedInAt = signedInAt
    }

    public init(identity: DADGID.Identity, signedInAt: Date = .now) {
        self.init(
            issuer: identity.issuer,
            subject: identity.subject,
            acr: identity.acr,
            authTime: identity.authTime,
            linkID: identity.linkID,
            linkGeneration: identity.linkGeneration,
            signedInAt: signedInAt
        )
    }

    public var identityKey: String { "\(issuer)|\(subject)" }

    public var shortSubject: String {
        guard subject.count > 16 else { return subject }
        return "\(subject.prefix(8))…\(subject.suffix(6))"
    }

    public var acrDisplayName: String {
        switch acr {
        case "urn:dadg:acr:passkey-uv": "Ключ доступа (Passkey)"
        case "urn:dadg:acr:telegram": "Telegram"
        case "urn:dadg:acr:password": "Пароль"
        case "urn:dadg:acr:email-otp": "Код на почту"
        default: acr
        }
    }
}

public struct DADGIDConfiguration: Equatable, Sendable {
    public static let defaultIssuer = "https://id.dadg.ru"
    public static let defaultClientID = "checkin-apple"
    public static let defaultRedirectURI = "https://drivein.dadg.ru/auth/dadg/apple/callback"

    public let issuer: String
    public let clientID: String
    public let redirectURI: String
    public let callbackHost: String
    public let callbackPath: String

    public init(issuer: String = defaultIssuer,
                clientID: String = defaultClientID,
                redirectURI: String = defaultRedirectURI) throws {
        // Validate via DADGID.Client and require an HTTPS callback for ASWebAuthenticationSession.
        _ = try DADGID.Client(DADGID.Config(issuer: issuer, clientID: clientID, redirectURI: redirectURI))
        guard let components = URLComponents(string: redirectURI),
              components.scheme == "https",
              let host = components.host, !host.isEmpty,
              !components.path.isEmpty else {
            throw GarageError("Неверная конфигурация DADG ID: требуется HTTPS callback.")
        }
        self.issuer = issuer
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.callbackHost = host
        self.callbackPath = components.path
    }

    public static func fromBundle(_ bundle: Bundle = .main) throws -> DADGIDConfiguration {
        let issuer = (bundle.object(forInfoDictionaryKey: "DADGIDIssuer") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clientID = (bundle.object(forInfoDictionaryKey: "DADGIDClientID") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let redirectURI = (bundle.object(forInfoDictionaryKey: "DADGIDRedirectURI") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return try DADGIDConfiguration(
            issuer: (issuer?.isEmpty == false ? issuer! : defaultIssuer),
            clientID: (clientID?.isEmpty == false ? clientID! : defaultClientID),
            redirectURI: (redirectURI?.isEmpty == false ? redirectURI! : defaultRedirectURI)
        )
    }

    public func sdkConfig(requirePasskey: Bool = false) -> DADGID.Config {
        DADGID.Config(issuer: issuer, clientID: clientID, redirectURI: redirectURI, requirePasskey: requirePasskey)
    }
}

public protocol DADGAccountStore: Sendable {
    func load() throws -> DADGAccount?
    func save(_ account: DADGAccount) throws
    func clear() throws
}

public actor DADGAuthService {
    private struct PendingAttempt {
        let generation: UInt64
        let client: DADGID.Client
        let transaction: DADGID.Transaction
    }

    public nonisolated let configuration: DADGIDConfiguration
    private let store: any DADGAccountStore
    private var pending: PendingAttempt?
    private var generation: UInt64 = 0

    public init(configuration: DADGIDConfiguration, store: any DADGAccountStore) {
        self.configuration = configuration
        self.store = store
    }

    public func currentAccount() throws -> DADGAccount? {
        try store.load()
    }

    public func beginSignIn(requirePasskey: Bool = false) throws -> URL {
        generation &+= 1
        do {
            let client = try DADGID.Client(configuration.sdkConfig(requirePasskey: requirePasskey))
            let attempt = try client.begin()
            pending = PendingAttempt(generation: generation, client: client, transaction: attempt.transaction)
            return attempt.authorizationURL
        } catch let error as DADGID.SignInError {
            pending = nil
            throw Self.mapError(error)
        }
    }

    public func cancelSignIn() {
        generation &+= 1
        pending = nil
    }

    public func completeSignIn(callbackURL: URL) async throws -> DADGAccount {
        // Consume the single-use transaction atomically before any network redemption.
        guard let attempt = pending else {
            throw GarageError("Сеанс входа DADG ID не найден или уже завершён. Попробуйте снова.")
        }
        pending = nil
        do {
            let identity = try await attempt.client.finish(attempt.transaction, callback: callbackURL)
            // Ensure neither cancelSignIn(), signOut(), nor a newer attempt invalidated this redemption.
            guard generation == attempt.generation else {
                throw CancellationError()
            }
            let account = DADGAccount(identity: identity)
            try store.save(account)
            return account
        } catch let error as DADGID.SignInError {
            throw Self.mapError(error)
        }
    }

    public func signOut() throws {
        generation &+= 1
        pending = nil
        try store.clear()
    }

    static func mapError(_ error: DADGID.SignInError) -> GarageError {
        switch error {
        case .invalidConfiguration:
            GarageError("Неверная конфигурация DADG ID.")
        case .invalidTransaction:
            GarageError("Сеанс входа устарел. Начните вход через DADG ID заново.")
        case .invalidCallback:
            GarageError("Некорректный ответ от DADG ID. Повторите вход.")
        case .issuerRequestFailed:
            GarageError("Не удалось связаться с id.dadg.ru. Проверьте сеть и повторите попытку.")
        case .invalidIdentity:
            GarageError("Не удалось проверить подпись DADG ID. Повторите вход.")
        }
    }
}
