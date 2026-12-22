import Foundation
import Security

/// Secrets, kept only in this iPhone's Keychain and never synced to iCloud:
/// the Claude API key (sent only to api.anthropic.com), and for Code mode a
/// GitHub token (handed to Anthropic's vault and git proxy, never to the agent's
/// sandbox) or the pairing token for your own Claude Code server.
enum KeyStore {
  enum Account: String {
    case claude = "api-key"
    case github = "github-token"
    case codeServer = "code-server-token"
  }

  private static let service = "com.claudeforglasses.anthropic"

  private static func query(_ account: Account) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: service,
     kSecAttrAccount as String: account.rawValue]
  }

  static func load(_ account: Account = .claude) -> String? {
    var q = query(account)
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }

  @discardableResult
  static func save(_ key: String, _ account: Account = .claude) -> Bool {
    delete(account)
    var q = query(account)
    q[kSecValueData as String] = Data(key.utf8)
    // This device only, available after first unlock (so agents can update in the background).
    q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    q[kSecAttrSynchronizable as String] = false
    return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }

  static func delete(_ account: Account = .claude) {
    SecItemDelete(query(account) as CFDictionary)
  }
}
