import Foundation
import Security

private struct KeychainOperationError: LocalizedError {
    let operation: String
    let status: OSStatus

    var errorDescription: String? {
        let statusDescription = SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
        return UI("钥匙串\(operation)失败：\(statusDescription)")
    }
}

private struct InvalidKeychainDataError: LocalizedError {
    var errorDescription: String? { UI("钥匙串中的 API Key 数据格式无效。") }
}

enum KeychainHelper {
    static func save(key: String, value: String) throws {
        let data = Data(value.utf8)
        let query = baseQuery(for: key)
        let attributes = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)

        if updateStatus == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            // Explicit accessibility: the default is device-unlocked-only but is not
            // guaranteed, and this key is only ever needed while the user is active.
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainOperationError(operation: UI("保存"), status: addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw KeychainOperationError(operation: UI("更新"), status: updateStatus)
        }
    }

    static func read(key: String, defaults: UserDefaults = .standard) throws -> String? {
        if let value = try readValue(matching: baseQuery(for: key)) {
            return value
        }
        return migratedLegacyValue(for: key, defaults: defaults)
    }

    static func delete(key: String) throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainOperationError(operation: UI("删除"), status: status)
        }
    }

    /// Items written before this app scoped its entries by service are keyed by account
    /// alone. Migrate such an item forward once so an update does not silently lose the
    /// stored key — but only once, and never touch the unscoped namespace again: an
    /// account-only query can also match another application's item.
    private static func migratedLegacyValue(for key: String, defaults: UserDefaults) -> String? {
        let migrationKey = "keychain.legacyMigrationAttempted.\(key)"
        guard !defaults.bool(forKey: migrationKey) else { return nil }
        defaults.set(true, forKey: migrationKey)

        var query = legacyQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecReturnPersistentRef as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        guard
            SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let item = result as? [String: Any],
            let data = item[kSecValueData as String] as? Data,
            let reference = item[kSecValuePersistentRef as String] as? Data,
            let value = String(data: data, encoding: .utf8)
        else {
            return nil
        }

        do {
            try save(key: key, value: value)
        } catch {
            // Leave the old copy alone if the scoped write failed — losing it would lose
            // the key outright.
            return value
        }
        // Delete by persistent reference. An attribute query would also match the scoped
        // copy just written, because the account matches and the query does not constrain
        // the service — which would silently undo the migration.
        _ = SecItemDelete([kSecValuePersistentRef as String: reference] as CFDictionary)
        return value
    }

    private static func readValue(matching query: [String: Any]) throws -> String? {
        var lookup = query
        lookup.merge([
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]) { _, newValue in newValue }

        var result: AnyObject?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainOperationError(operation: UI("读取"), status: status)
        }
        guard let data = result as? Data else {
            throw InvalidKeychainDataError()
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func legacyQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: key,
        ]
    }

    /// Scoped by service as well as account. Account alone is not unique across the
    /// keychain, so another application storing the same account name would collide
    /// with — or be returned instead of — this app's key.
    private static func baseQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    private static let service = "com.example.LingoVault"
}
