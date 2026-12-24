import Foundation
#if canImport(Security)
import Security
#endif

enum KeychainKeys {
    static let accessToken = "flc.accessToken"
    static let churchContext = "flc.churchContext"
    static let activeRoleScopeKey = "flc.activeRoleScopeKey"
    static let biometricSetupSkipped = "hineni.biometricSetupSkipped"
    static let installId = "flc.checkin.installId"
    static let deviceFingerprint = "flc.checkin.fp.v1"
    static let supabaseMintedToken = "flc.sbAccessToken"
    static let themePreference = "flc.themePreference"
    static let cachedGraphMember = "flc.cachedGraphMember.v1"
}

enum KeychainStore {
    private static let service = "com.firstlovecenter.hineni"

    static func get(_ key: String) -> String? {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
        #else
        return UserDefaults.standard.string(forKey: "\(service).\(key)")
        #endif
    }

    static func set(_ value: String?, for key: String) {
        #if canImport(Security)
        guard let value else {
            delete(key)
            return
        }
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(addQuery as CFDictionary, nil)
        }
        #else
        if let value {
            UserDefaults.standard.set(value, forKey: "\(service).\(key)")
        } else {
            UserDefaults.standard.removeObject(forKey: "\(service).\(key)")
        }
        #endif
    }

    static func delete(_ key: String) {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        #else
        UserDefaults.standard.removeObject(forKey: "\(service).\(key)")
        #endif
    }

    static func getJSON<T: Decodable>(_ type: T.Type, for key: String) -> T? {
        guard let raw = get(key), let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func setJSON<T: Encodable>(_ value: T?, for key: String) {
        guard let value, let data = try? JSONEncoder().encode(value), let str = String(data: data, encoding: .utf8) else {
            delete(key)
            return
        }
        set(str, for: key)
    }
}
