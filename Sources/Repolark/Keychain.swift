import Foundation
import RepolarkGitHub
import Security

/// The only place the token is ever stored.
enum Keychain {
    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.repolark.dev", kSecAttrAccount: "github"]
    }

    static func load() -> GitHub.Token? {
        var query = item
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(GitHub.Token.self, from: data)
    }

    /// False when the Keychain refused, so the sign-in will not survive a restart.
    static func save(_ token: GitHub.Token) -> Bool {
        guard let data = try? JSONEncoder().encode(token) else { return false }
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData: data] as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var new = item
        new[kSecValueData] = data
        return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(item as CFDictionary)
    }
}
