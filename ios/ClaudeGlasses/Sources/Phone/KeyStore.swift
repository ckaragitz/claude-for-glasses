import Foundation
import Security
import UIKit

/// Secrets live only in this iPhone's Keychain, never in iCloud: the Claude API key,
/// the GitHub token for the coding agent (handed to Anthropic's vault and git proxy, never to
/// the sandbox), the Google Drive sign-in, the ElevenLabs key for Claude's voice, and a pairing token for each Mac or VM running Claude Code.
enum KeyStore {
  enum Account {
    case claude, github, google, elevenLabs
    case codeServer(String)

    var key: String {
      switch self {
      case .claude: "api-key"
      case .github: "github-token"
      case .google: "google-drive-token"
      case .elevenLabs: "elevenlabs-key"
      // The first one keeps the name it had when there could only be one.
      case .codeServer(let id): id == "first" ? "code-server-token" : "code-server-token.\(id)"
      }
    }
  }

  private static let service = "com.claudeforglasses.anthropic"

  private static func query(_ account: Account) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: service,
     kSecAttrAccount as String: account.key]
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

  /// The Keychain outlives the app. Someone who deleted the app and installs it again (or got a used phone)
  /// starts clean, without the old keys.
  @MainActor
  static func wipeIfNewInstall() {
    let d = UserDefaults.standard
    // Right after a restart nothing can be read yet, which would look just like a new install.
    guard UIApplication.shared.isProtectedDataAvailable, !d.bool(forKey: "installed") else { return }
    if d.data(forKey: "settings") == nil, !d.bool(forKey: "onboarded") {
      SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
    d.set(true, forKey: "installed")
  }

  static func delete(_ account: Account = .claude) {
    SecItemDelete(query(account) as CFDictionary)
  }
}
