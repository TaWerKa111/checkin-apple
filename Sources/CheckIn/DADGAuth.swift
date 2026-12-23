import Foundation
import GarageCore
import SwiftUI

#if CLOUD_ENABLED
import AuthenticationServices
import Security

#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct DADGKeychainStore: DADGAccountStore {
    private let service = "tech.dadg.CheckIn.DADGID"
    private let accountKey = "current"

    func load() throws -> DADGAccount? {
        var attributes = baseQuery()
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = result as? Data else { return nil }
        return try JSONDecoder().decode(DADGAccount.self, from: data)
    }

    func save(_ account: DADGAccount) throws {
        let data = try JSONEncoder().encode(account)
        let updateStatus = SecItemUpdate(
            baseQuery() as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            try check(updateStatus)
            return
        }
        var attributes = baseQuery()
        attributes[kSecValueData as String] = data
        #if os(iOS)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        try check(SecItemAdd(attributes as CFDictionary, nil))
    }

    func clear() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey,
            kSecAttrSynchronizable as String: false
        ]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw GarageError("Не удалось получить доступ к Связке ключей для DADG ID (\(status)).")
        }
    }
}

@MainActor
private final class DADGWebAuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let window: ASPresentationAnchor

    init(window: ASPresentationAnchor) {
        self.window = window
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window
    }

    static func currentWindow() throws -> ASPresentationAnchor {
        #if os(macOS)
        if let window = NSApplication.shared.keyWindow
            ?? NSApplication.shared.mainWindow
            ?? NSApplication.shared.windows.first(where: \.isVisible) {
            return window
        }
        #else
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?
            .windows
            .first(where: \.isKeyWindow) {
            return window
        }
        #endif
        throw GarageError("Не найдено активное окно для входа через DADG ID.")
    }
}

@Observable
@MainActor
final class DADGAuthController {
    private(set) var account: DADGAccount?
    private(set) var busy = false
    var message = ""

    private let service: DADGAuthService?
    private var authTask: Task<Void, Never>?
    private var activeSession: ASWebAuthenticationSession?
    private var activeAnchor: DADGWebAuthAnchor?

    init() {
        let store = DADGKeychainStore()
        do {
            let config = try DADGIDConfiguration.fromBundle()
            self.service = DADGAuthService(configuration: config, store: store)
        } catch {
            self.service = nil
            self.message = error.localizedDescription
            return
        }
        do {
            self.account = try store.load()
        } catch {
            self.message = error.localizedDescription
        }
    }

    func signIn(requirePasskey: Bool = false) {
        guard !busy, let service else { return }
        let window: ASPresentationAnchor
        do {
            window = try DADGWebAuthAnchor.currentWindow()
        } catch {
            message = error.localizedDescription
            return
        }
        busy = true
        message = ""
        let anchor = DADGWebAuthAnchor(window: window)
        activeAnchor = anchor
        authTask = Task { @MainActor in
            defer {
                busy = false
                activeSession = nil
                activeAnchor = nil
                authTask = nil
            }
            do {
                let authURL = try await service.beginSignIn(requirePasskey: requirePasskey)
                let host = service.configuration.callbackHost
                let path = service.configuration.callbackPath
                let callbackURL = try await runWebAuth(url: authURL, host: host, path: path, anchor: anchor)
                try Task.checkCancellation()
                account = try await service.completeSignIn(callbackURL: callbackURL)
                message = "Вход через DADG ID выполнен."
            } catch is CancellationError {
                await service.cancelSignIn()
                message = ""
            } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
                await service.cancelSignIn()
                message = ""
            } catch {
                await service.cancelSignIn()
                message = error.localizedDescription
            }
        }
    }

    func cancelActiveSignIn() {
        activeSession?.cancel()
        authTask?.cancel()
        if let service {
            Task { await service.cancelSignIn() }
        }
    }

    func signOut() {
        guard !busy, let service else { return }
        busy = true
        message = ""
        authTask = Task { @MainActor in
            defer {
                busy = false
                authTask = nil
            }
            do {
                try await service.signOut()
                account = nil
                message = "Сеанс DADG ID завершён. Локальный гараж сохранён."
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func runWebAuth(url: URL, host: String, path: String, anchor: DADGWebAuthAnchor) async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                var finished = false
                let resume: @MainActor (Result<URL, Error>) -> Void = { [weak self] result in
                    guard !finished else { return }
                    finished = true
                    self?.activeSession = nil
                    continuation.resume(with: result)
                }

                let session = ASWebAuthenticationSession(
                    url: url,
                    callback: .https(host: host, path: path)
                ) { callbackURL, error in
                    Task { @MainActor in
                        if let error {
                            resume(.failure(error))
                        } else if let callbackURL {
                            resume(.success(callbackURL))
                        } else {
                            resume(.failure(GarageError("Не получен адрес возврата от DADG ID.")))
                        }
                    }
                }
                session.presentationContextProvider = anchor
                session.prefersEphemeralWebBrowserSession = false
                activeSession = session
                if !session.start() {
                    resume(.failure(GarageError("Не удалось открыть окно входа DADG ID.")))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.activeSession?.cancel()
            }
        }
    }
}

struct DADGAccountSection: View {
    @State private var auth = DADGAuthController()
    @State private var requirePasskey = false
    @State private var confirmingSignOut = false

    var body: some View {
        Section("DADG ID") {
            if let account = auth.account {
                LabeledContent("Статус") {
                    Label("Подключён", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                }
                LabeledContent("Идентификатор", value: account.shortSubject)
                    .textSelection(.enabled)
                LabeledContent("Способ входа", value: account.acrDisplayName)
                LabeledContent("Вход выполнен", value: account.authTime.formatted(date: .abbreviated, time: .shortened))
                if let linkID = account.linkID {
                    LabeledContent("Привязка", value: linkID)
                }
                Button("Выйти из DADG ID", role: .destructive) { confirmingSignOut = true }
                    .disabled(auth.busy)
                    .confirmationDialog("Выйти из аккаунта DADG ID?", isPresented: $confirmingSignOut, titleVisibility: .visible) {
                        Button("Выйти", role: .destructive) { auth.signOut() }
                        Button("Отмена", role: .cancel) {}
                    } message: {
                        Text("Локальные автомобили и записи останутся на этом устройстве.")
                    }
            } else {
                Text("Вход через DADG ID необязателен: гараж работает локально без аккаунта. Авторизация проходит в системном браузере по OIDC + PKCE.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Требовать ключ доступа (Passkey)", isOn: $requirePasskey)
                    .disabled(auth.busy)
                HStack {
                    Button("Войти через DADG ID", systemImage: "person.badge.key.fill") {
                        auth.signIn(requirePasskey: requirePasskey)
                    }
                    .disabled(auth.busy)
                    if auth.busy {
                        Spacer()
                        ProgressView().controlSize(.small)
                    }
                }
            }
            if !auth.message.isEmpty {
                Text(auth.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onDisappear { auth.cancelActiveSignIn() }
    }
}
#else
struct DADGAccountSection: View {
    var body: some View {
        Section("DADG ID") {
            Text("Вход через DADG ID доступен в подписанной сборке с Associated Domains (webcredentials:drivein.dadg.ru). Эта локальная сборка хранит гараж офлайн.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
#endif
