import Foundation
import GarageCore
import Security

struct RecoveryKeychain: RecoveryKeyStore {
    func save(_ key: String, for id: UUID) throws {
        var attributes = query(id)
        attributes[kSecValueData as String] = Data(key.utf8)
        #if os(iOS)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        try check(SecItemAdd(attributes as CFDictionary, nil))
    }

    func key(for id: UUID) throws -> String {
        var attributes = query(id)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        try check(SecItemCopyMatching(attributes as CFDictionary, &result))
        guard let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            throw GarageError("Ключ этой копии недоступен.")
        }
        return key
    }

    func removeKey(for id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func query(_ id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "tech.dadg.CheckIn.Recovery",
            kSecAttrAccount as String: id.uuidString,
            kSecAttrSynchronizable as String: false
        ]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw GarageError("Не удалось получить доступ к ключам в Связке ключей (\(status)).")
        }
    }
}
