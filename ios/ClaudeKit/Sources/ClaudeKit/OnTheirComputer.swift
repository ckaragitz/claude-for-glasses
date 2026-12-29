import Foundation

// Requests that need the wearer's own computer: its projects, folders and files. Claude Code there can see them. Chat and
// agents can't.

extension VoiceRouter {
  /// Words for what a project is, not which one.
  private static let kinds: Set<String> = ["the", "my", "a", "of", "in", "called", "named", "project", "folder", "repo", "repository", "directory", "codebase", "app"]

  /// The words in a name the way people say them: "PhotoBook" and "photo-book" are both "photo book".
  static func spoken(_ name: String) -> [String] {
    plain(name.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression).replacingOccurrences(of: "-", with: " "))
      .split(separator: " ").map { ["cloud", "cloth", "clod", "clot", "claud", "clawed", "clawd", "claus", "clause", "clyde"].contains($0) ? "claude" : String($0) }
  }

  /// "Glass" for "glasses": the recognizer drops endings.
  private static func alike(_ a: String, _ b: String) -> Bool {
    a == b || min(a.count, b.count) >= 4 && abs(a.count - b.count) <= 2 && (a.hasPrefix(b) || b.hasPrefix(a))
  }

  /// The project a phrase means, if most of the words fit one of them best.
  public static func nearest(_ phrase: String, _ projects: [String]) -> String? {
    let said = spoken(phrase).filter { !kinds.contains($0) }
    guard !said.isEmpty else { return nil }
    let scored = projects.compactMap { p -> (String, Double)? in
      let name = spoken(p).filter { !kinds.contains($0) }
      guard !name.isEmpty else { return nil }
      if name.joined() == said.joined() { return (p, 2) }
      let hit = Double(name.filter { n in said.contains { alike($0, n) } }.count) / Double(name.count)
      let back = Double(said.filter { s in name.contains { alike($0, s) } }.count) / Double(said.count)
      return hit > 0.6 && back > 0.6 ? (p, hit + back) : nil
    }
    guard let best = scored.map({ $0.1 }).max() else { return nil }
    let top = scored.filter { $0.1 == best }
    // Two by the same name: the wearer's own names come first.
    return Set(top.map { spoken($0.0) }).count == 1 ? top[0].0 : nil
  }

  /// The project a request names: "what's in the photo book folder", or "in photo book, fix the cover".
  public static func project(in request: String, _ projects: [String]) -> String? {
    let t = spoken(request).joined(separator: " ")
    for m in t.matches(of: /\b(?:in|for|on|of|about|inside|into|at|open) (?:the |my )?((?:[a-z0-9']+ ){1,6}?)(?:project|folder|repo|repository|directory|codebase|app)\b/) {
      if let hit = nearest(String(m.1), projects) { return hit }
    }
    // With nothing to say it's a project, a name counts at the start, when it has two words or more.
    guard let m = t.firstMatch(of: /^(?:in|for|on) (?:the |my )?(.+)$/) else { return nil }
    let words = m.1.split(separator: " ").map(String.init)
    return projects.filter { p in
      let name = spoken(p)
      return name.count > 1 && words.count > name.count && zip(name, words).allSatisfy { alike($0, $1) }
    }.max { $0.count < $1.count }
  }

  /// "In recipes, fix the date bug": a project whose name is one word. That word can mean something else too, so nothing goes there
  /// by this alone. It's only a reason not to take the request for the job on the display, and to let Chat work out where it belongs.
  /// "On mobile the menu is cut off" only says how something is, so that stays with the job.
  static func mayName(_ request: String, _ projects: [String]) -> String? {
    guard let m = spoken(request).joined(separator: " ").firstMatch(of: /^(?:in|for|on) ([a-z0-9']+) (.+)$/), !kinds.contains(String(m.1)) else { return nil }
    let tells = m.2.prefixMatch(of: /(?:the|a|an|its|it's|this|that|these|those|there|there's|what|what's|who|when|where|why|how|which|is|are|was|were|does|did|has|have)\b/) != nil
    guard !tells || changes(request) else { return nil }
    return projects.first { spoken($0) == [String(m.1)] }
  }

  /// Whether this needs their computer. `projects` are the names of the folders Claude Code can work in there.
  static func needsComputer(_ request: String, projects: [String]) -> Bool {
    let t = spoken(request).joined(separator: " ")
    func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
    if has(#"\b(in|into|inside|through|from|of|open|list|browse|search|check|read)\b.*\b(this|that|the|my) ([a-z0-9']+ ){0,5}(folder|directory|repo|repository|codebase|source code)\b"#) { return true }
    if has(#"\b(on|from) my (mac|macbook|laptop|computer)\b"#), !has(#"^(how (do|can|would|should) (i|you|we)|how to)\b"#), has(#"\b(files?|folders?|desktop|downloads|documents|projects?|repos?|code|run|open|find|list|disk)\b"#) { return true }
    return project(in: request, projects) != nil
  }

  /// Whether a task given to an agent is about one of their projects or folders, which only Claude Code can see. An agent
  /// would start in an empty folder. A deck or a document is the agent's, whatever it's about.
  public static func belongsToCode(_ task: String, projects: [String]) -> Bool {
    making(normalize(task)) == nil && needsComputer(task, projects: projects)
  }
}

/// A folder Claude Code can work in on their computer, by the name the wearer uses.
public struct CodeProject: Sendable, Equatable {
  public let name: String
  /// What the folder itself is called, when that's something else.
  public let folder: String?
  public init(name: String, folder: String? = nil) { self.name = name; self.folder = folder }
}

/// How Chat passes a request on to Claude Code. It sees the wearer's projects and sessions by name, so it can tell which one
/// is meant, or ask when two fit. Its answer is then "[[code: Shop API]] fix the checkout" instead of something to read.
public struct HandOver: Sendable {
  public enum Place: Sendable, Equatable {
    case project(String)
    /// By its number in the list.
    case session(Int)
    /// Only to see how that session is doing.
    case show(Int)
    /// No project of theirs, like their downloads.
    case anywhere
  }
  public struct Request: Sendable, Equatable {
    public let place: Place
    public let task: String
  }

  /// What Chat is told about their computer.
  public static func context(projects: [CodeProject], sessions: [CodeSession]) -> String {
    var lines = ["Claude Code is connected to their computer."]
    if !projects.isEmpty {
      lines.append("Their projects there: " + projects.prefix(150).map { p in p.name + (p.folder.map { " (folder \($0))" } ?? "") }.joined(separator: "; "))
    }
    if !sessions.isEmpty {
      lines.append("Open sessions:\n" + sessions.enumerated().map { i, s in
        "\(i + 1). \(s.project.isEmpty ? "" : "\(s.project): ")\(s.title) (\(s.state == .needs ? "waiting for the wearer" : s.state == .working ? "working" : "finished, ready for more")\(s.origin == .open ? ", can be shown but not told anything" : ""))"
      }.joined(separator: "\n"))
    }
    return lines.joined(separator: "\n")
  }

  /// Added when they asked for Claude Code by name, or for work on code.
  public static let mustPass = "This one is for Claude Code, so don't answer it yourself: pass it on, or ask which project."

  /// The same, said with one of those sessions on the display, by its number in the list.
  public static func mustPass(seeing session: Int?) -> String {
    mustPass + (session.map { " Session \($0) is on their display right now, so it may be about that one." } ?? "")
  }

  private static let marks = ["[[code", "[[session", "[[show"]
  private var held = ""
  private var showing = false
  public init() {}

  /// The next piece of an answer, and what to show of it. The start is held back until it's clear what it is.
  public mutating func take(_ piece: String) -> String? {
    if showing { return piece }
    held += piece
    let start = held.trimmingCharacters(in: .whitespacesAndNewlines)
    if Self.marks.contains(where: { $0.hasPrefix(start) || start.hasPrefix($0) }) { return nil }
    showing = true
    return held
  }

  /// Where it goes, once the answer is complete. Nil when it's an answer to read.
  public var request: Request? {
    guard !showing, let m = held.trimmingCharacters(in: .whitespacesAndNewlines).wholeMatch(of: /(?s)\[\[(code|session|show)\s*(?::\s*([^\]]*?))?\s*\]\](.*)/) else { return nil }
    let name = m.2.map(String.init) ?? "", task = m.3.trimmingCharacters(in: .whitespacesAndNewlines)
    if m.1 != "code" {
      let show = m.1 == "show"
      return Int(name.filter(\.isNumber)).map { Request(place: show ? .show($0) : .session($0), task: task) }
    }
    return Request(place: name.isEmpty ? .anywhere : .project(name), task: task)
  }

  /// What was held back and turned out to be an answer after all.
  public var rest: String { showing || request != nil ? "" : held }
}
