import ClaudeKit
import Foundation

/// Notes from an Assistant session. The transcript itself is never saved.
struct SavedNote: Codable, Equatable, Identifiable {
  var id = UUID()
  var title: String
  var text: String
  var date = Date()
}

/// A job, so it can be picked up again after the app closes.
struct RunRecord: Codable, Equatable, Identifiable {
  enum Place: Codable, Equatable {
    case agent
    /// Code, or Cowork, at one of the places set up for it.
    case target(String)
  }
  struct File: Codable, Equatable {
    var name: String
    /// Its name in this app's folder. The folder itself can move.
    var saved: String
    var driveId: String?
    var driveLink: URL?
  }
  var id: String
  var sessionId: String
  var title: String
  var mode: String
  var place: Place
  var started: Date
  var finished = false
  /// What it said at the end.
  var text = ""
  /// They asked for it from the glasses or the phone. False for one that was only opened to watch.
  var ours: Bool? = nil
  var files: [File] = []
  var spent = 0.0
  /// What the agent's copies are called, so one that never arrived is fetched after a restart.
  var fileIds: [String]?
  var ended: Date?
  /// How it ended, when that wasn't on its own.
  var reason: String?
  /// Given to an agent, though Claude Code does it.
  var handed: Bool?
  /// Finished, and not looked at yet.
  var fresh: Bool?
  /// What they said to it last, for as long as that hasn't got there.
  var unsent: String?
}

/// Notes and memory: one encrypted file on this iPhone, left out of backups and iCloud.
struct Library: Codable, Equatable {
  var notes: [SavedNote] = []
  var memory = MemoryGraph()
  /// The board of a session that's still going, so a crash or an empty battery doesn't lose it.
  var draft: SavedNote?
  var reminders: [Reminder] = []
  var runs: [RunRecord] = []
  /// Tasks that aren't running yet, with what was said about them.
  var planned: [PlannedTask] = []
  /// Bugs and ideas about this app, with what they said about them until they're logged.
  var reports: [FeedbackReport] = []
  var spend = Spend()
  /// What's on the bell, and what they've seen of it.
  var notices = NoticeBook()
  /// Things still to be deleted from the wearer's Anthropic account.
  var cleanup: [RemoteItem] = []
  /// Sessions the wearer chose to keep in their account. Only "Erase everything" deletes them.
  var kept: [RemoteItem] = []
  /// Meetings that already got their heads-up, and the last morning they were greeted.
  var toldAbout: [String] = []
  var greeted: Date?
  /// When the glasses were last off, for "what did I miss?".
  var awaySince: Date?
  /// The file is there but couldn't be opened yet (right after a restart, before the first unlock).
  /// Nothing is saved over it until it can be.
  var locked = false

  private enum CodingKeys: CodingKey { case notes, memory, draft, reminders, runs, planned, reports, notices, spend, cleanup, kept, toldAbout, greeted, awaySince }

  init() {}

  // Older files don't have everything, and one bad part shouldn't cost the rest.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    notes = try c.decodeIfPresent([SavedNote].self, forKey: .notes) ?? []
    memory = try c.decodeIfPresent(MemoryGraph.self, forKey: .memory) ?? MemoryGraph()
    draft = try? c.decodeIfPresent(SavedNote.self, forKey: .draft)
    reminders = (try? c.decodeIfPresent([Reminder].self, forKey: .reminders)) ?? []
    runs = (try? c.decodeIfPresent([RunRecord].self, forKey: .runs)) ?? []
    planned = (try? c.decodeIfPresent([PlannedTask].self, forKey: .planned)) ?? []
    reports = (try? c.decodeIfPresent([FeedbackReport].self, forKey: .reports)) ?? []
    spend = (try? c.decodeIfPresent(Spend.self, forKey: .spend)) ?? Spend()
    notices = (try? c.decodeIfPresent(NoticeBook.self, forKey: .notices)) ?? NoticeBook()
    cleanup = (try? c.decodeIfPresent([RemoteItem].self, forKey: .cleanup)) ?? []
    kept = (try? c.decodeIfPresent([RemoteItem].self, forKey: .kept)) ?? []
    toldAbout = (try? c.decodeIfPresent([String].self, forKey: .toldAbout)) ?? []
    greeted = try? c.decodeIfPresent(Date.self, forKey: .greeted)
    awaySince = try? c.decodeIfPresent(Date.self, forKey: .awaySince)
  }

  private static var file: URL? {
    guard let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
    return dir.appendingPathComponent("library.json")
  }

  static func load() -> Library {
    guard let file, FileManager.default.fileExists(atPath: file.path) else { return Library() }
    guard let data = try? Data(contentsOf: file) else {
      var waiting = Library()
      waiting.locked = true
      return waiting
    }
    if let good = try? JSONDecoder().decode(Library.self, from: data) { return good }
    // Damaged. Keep it next door instead of letting the next save write over it.
    let aside = file.deletingLastPathComponent().appendingPathComponent("library-\(Int(Date().timeIntervalSince1970)).json")
    var waiting = Library()
    waiting.locked = (try? FileManager.default.moveItem(at: file, to: aside)) == nil
    return waiting
  }

  /// Deletes the file, and any damaged ones kept beside it.
  static func erase() {
    guard let dir = file?.deletingLastPathComponent(), let all = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
    for f in all where f.lastPathComponent.hasPrefix("library") { try? FileManager.default.removeItem(at: f) }
  }

  /// Returns false when it couldn't be written, so the app never claims a note is safe when it isn't.
  @discardableResult
  func save() -> Bool {
    guard !locked, var file = Self.file, let data = try? JSONEncoder().encode(self) else { return false }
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
