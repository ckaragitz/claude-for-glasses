import ClaudeKit
import Foundation

/// Notes from an Assistant session. The transcript itself is never saved.
struct SavedNote: Codable, Equatable, Identifiable {
  var id = UUID()
  var title: String
  var text: String
  var date = Date()
}

/// Notes and memory: one encrypted file on this iPhone, left out of backups and iCloud.
struct Library: Codable, Equatable {
  var notes: [SavedNote] = []
  var memory = MemoryGraph()

  private static var file: URL? {
    guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
    return dir.appendingPathComponent("library.json")
  }

  static func load() -> Library {
    guard let file, let data = try? Data(contentsOf: file) else { return Library() }
    return (try? JSONDecoder().decode(Library.self, from: data)) ?? Library()
  }

  /// Returns false when it couldn't be written, so the app never claims a note is safe when it isn't.
  @discardableResult
  func save() -> Bool {
    guard var file = Self.file, let data = try? JSONEncoder().encode(self) else { return false }
    do {
      #if os(iOS)
      try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
      #else
      try data.write(to: file, options: .atomic)
      #endif
    } catch { return false }
    var v = URLResourceValues()
    v.isExcludedFromBackup = true
    try? file.setResourceValues(v)
    return true
  }
}
