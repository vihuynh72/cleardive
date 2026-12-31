import DiveCore
import Foundation
import Security

/// One key for each provider, in the login keychain of this Mac. macOS lets no other app read them unasked.
struct Keychain {
    var service = "app.cleardive.ClearDive"

    /// An empty key changes nothing.
    func save(_ key: String, for provider: String) throws {
        guard !key.isEmpty else { return }
        delete(provider)
        let status = SecItemAdd(item(provider, [kSecValueData: Data(key.utf8)]), nil)
        guard status == errSecSuccess else { throw DriverError.failed("macOS could not keep the key (\(status)).") }
    }

    func key(for provider: String) -> String? {
        (find(provider, kSecReturnData) as? Data).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Leaves the key itself closed, so macOS has no reason to ask the person anything.
    func has(_ provider: String) -> Bool { find(provider, kSecReturnRef) != nil }

    /// With the old call, because the new one refuses to delete what an earlier build of the app has saved.
    @diagnose(DeprecatedDeclaration, as: ignored)
    func delete(_ provider: String) {
        if let item = find(provider, kSecReturnRef) { SecKeychainItemDelete(item as! SecKeychainItem) }
    }

    private func find(_ provider: String, _ part: CFString) -> CFTypeRef? {
        var found: CFTypeRef?
        SecItemCopyMatching(item(provider, [part: true]), &found)
        return found
    }

    private func item(_ provider: String, _ more: [CFString: Any]) -> CFDictionary {
        let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                     kSecAttrAccount: provider]
        return item.merging(more) { $1 } as CFDictionary
    }
}
