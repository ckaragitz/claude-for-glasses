import Foundation
import Security

/// The Claude API key, kept only in this iPhone's Keychain.
/// It is never synced to iCloud and never leaves the phone except in requests to api.anthropic.com.
enum KeyStore {
  private static let service = "com.claudeforglasses.anthropic"
  private static let account = "api-key"

  private static var query: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: service,
     kSecAttrAccount as String: account]
  }

  static func load() -> String? {
    var q = query
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  @discardableResult
  static func save(_ key: String) -> Bool {
    delete()
    var q = query
    q[kSecValueData as String] = Data(key.utf8)
    // This device only, available after first unlock (so agents can update in the background).
    q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    q[kSecAttrSynchronizable as String] = false
    return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }

  static func delete() {
    SecItemDelete(query as CFDictionary)
  }
}
