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
  static func nearest(_ phrase: String, _ projects: [String]) -> String? {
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
  static func project(in request: String, _ projects: [String]) -> String? {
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

  /// Whether this needs their computer. `projects` are the names of the folders Claude Code can work in there.
  static func needsComputer(_ request: String, projects: [String]) -> Bool {
    let t = spoken(request).joined(separator: " ")
    func has(_ p: String) -> Bool { t.range(of: p, options: .regularExpression) != nil }
    if has(#"\b(in|into|inside|through|from|of|open|list|browse|search|check|read)\b.*\b(this|that|the|my) ([a-z0-9']+ ){0,5}(folder|directory|repo|repository|codebase|source code)\b"#) { return true }
    if has(#"\b(on|from) my (mac|macbook|laptop|computer)\b"#), !has(#"^(how (do|can|would|should) (i|you|we)|how to)\b"#), has(#"\b(files?|folders?|desktop|downloads|documents|projects?|repos?|code|run|open|find|list|disk)\b"#) { return true }
    return project(in: request, projects) != nil
  }
}

/// Chat passes a request on to Claude Code by answering with one word and nothing else.
public struct HandOver: Sendable {
  public static let word = "[[code]]"
  public enum Step: Sendable, Equatable { case wait, code, show(String) }
  private var held = ""
  private var settled = false
  public init() {}

  /// The next piece of an answer. The start is held back until it's clear which it is.
  public mutating func take(_ piece: String) -> Step {
    if settled { return .show(piece) }
    held += piece
    let start = held.trimmingCharacters(in: .whitespacesAndNewlines)
    if start.hasPrefix(Self.word) { return .code }
    if Self.word.hasPrefix(start) { return .wait }
    settled = true
    return .show(held)
  }

  /// What was still held back when the answer ended.
  public var rest: String { settled ? "" : held }
}
