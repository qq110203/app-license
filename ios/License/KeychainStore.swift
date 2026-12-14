import Foundation
import Security

/// 极简 Keychain 封装：只存字符串。
/// 用 kSecAttrAccessibleAfterFirstUnlock，设备重启后首次解锁前不可读，
/// 满足“后台静默续期”又不至于锁死。
enum KeychainStore {
    private static var service: String {
        Bundle.main.bundleIdentifier ?? "app.license"
    }

    static func set(_ value: String, forKey key: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add.merge(attrs) { $1 }
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func string(forKey key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let s = String(data: data, encoding: .utf8) else { return nil }
        return s
    }

    static func remove(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

extension KeychainStore {
    // 业务用到的 key 统一放这里，避免各处写裸字符串
    static let licenseTokenKey = "license.token"
    static let installUUIDKey  = "license.installUUID"
    static let lastCheckKey    = "license.lastCheckTs"
    static let lastCodeKey     = "license.lastCode"   // 只用于续期时自动带码，不含权限信息
}
