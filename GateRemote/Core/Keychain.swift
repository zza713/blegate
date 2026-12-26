import Foundation
import Security

// MARK: - 为每套中转站单独存储密钥

enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.dazha.blegate",
         kSecAttrAccount as String: account]
    }

    static func set(_ value: String, account: String) -> Bool {
        guard !value.isEmpty else { return false }
        var attributes = query(account)
        let changes = [kSecValueData as String: Data(value.utf8)]
        let result = SecItemUpdate(attributes as CFDictionary, changes as CFDictionary)
        if result == errSecSuccess { return true }
        guard result == errSecItemNotFound else { return false }
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    /// 空串表示尚未填写，nil 表示本次无法读取。
    static func get(account: String) -> String? {
        var attributes = query(account)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &item)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(account: String) -> Bool {
        let result = SecItemDelete(query(account) as CFDictionary)
        return result == errSecSuccess || result == errSecItemNotFound
    }
}
