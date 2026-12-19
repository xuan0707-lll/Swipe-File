import Foundation
import Security

/// The pairing token never leaves the application's local Keychain.
struct DeviceKeychain {
    struct Failure: Error { let status: OSStatus }

    private var match: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "inspiration.next") + ".pairing.v1",
            kSecAttrAccount as String: "desktop",
            kSecAttrSynchronizable as String: false,
        ]
    }

    func read() throws -> String? {
        var query = match
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        guard let data = value as? Data, let key = String(data: data, encoding: .utf8)
        else { throw Failure(status: errSecDecode) }
        return key
    }

    func save(_ value: String) throws {
        var fields: [String: Any] = [
            kSecValueData as String: Data(value.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(match as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            fields.merge(match) { current, _ in current }
            status = SecItemAdd(fields as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func forget() throws {
        let status = SecItemDelete(match as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure(status: status)
        }
    }
}
