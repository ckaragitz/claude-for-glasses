import Foundation

// What Claude remembers about the wearer's world: people, projects, decisions
// and to-dos, linked to each other. It lives in one file on the phone. Only the
// few entries that bear on a question go along with it.

public struct MemoryNode: Sendable, Equatable, Codable, Identifiable {
  public enum Kind: String, Sendable, Codable, CaseIterable { case person, project, decision, todo, fact }
  public var id: String
  public var kind: Kind
  public var name: String
  public var note: String
  public var updated: Date
  /// Who a to-do belongs to, when it's due (in the words that were used), and when it got done.
  public var owner: String?
  public var due: String?
  public var done: Date?
  public init(id: String = UUID().uuidString, kind: Kind, name: String, note: String, updated: Date = Date(), owner: String? = nil, due: String? = nil) {
    self.owner = owner
    self.due = due
    self.id = id
    self.kind = kind
    self.name = name
    self.note = note
    self.updated = updated
  }
}

public struct MemoryLink: Sendable, Equatable, Hashable, Codable {
  public var from: String
  public var to: String
  public var label: String
}

/// New things to remember, by name, as Claude writes them.
public struct MemoryDelta: Sendable, Equatable {
  public struct Entry: Sendable, Equatable {
    public var kind: MemoryNode.Kind
    public var name: String
    public var note: String
    public var owner: String?
    public var due: String?
    public init(kind: MemoryNode.Kind, name: String, note: String, owner: String? = nil, due: String? = nil) {
      self.kind = kind
      self.name = name
      self.note = note
      self.owner = owner
      self.due = due
    }
  }
  public struct Tie: Sendable, Equatable {
    public var from: String
    public var to: String
    public var label: String
    public init(from: String, to: String, label: String) { self.from = from; self.to = to; self.label = label }
  }
  public var entries: [Entry]
  public var ties: [Tie]
  public init(entries: [Entry] = [], ties: [Tie] = []) { self.entries = entries; self.ties = ties }
}

public struct MemoryGraph: Sendable, Equatable, Codable {
  public private(set) var nodes: [MemoryNode] = []
  public private(set) var links: [MemoryLink] = []
  public init() {}

  private static func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

  /// Adds what's new and updates what changed. Entries with the same kind and name are the same thing.
  public mutating func merge(_ d: MemoryDelta, at date: Date = Date()) {
    for e in d.entries where !e.name.isEmpty {
      if let i = nodes.firstIndex(where: { $0.kind == e.kind && Self.key($0.name) == Self.key(e.name) }) {
        if !e.note.isEmpty { nodes[i].note = e.note }
        nodes[i].updated = date
        if let o = e.owner, !o.isEmpty { nodes[i].owner = o }
        if let d = e.due, !d.isEmpty { nodes[i].due = d }
        // It came up again, so it's open again.
        nodes[i].done = nil
      } else {
        nodes.append(MemoryNode(kind: e.kind, name: e.name, note: e.note, updated: date,
                                owner: e.owner.flatMap { $0.isEmpty ? nil : $0 }, due: e.due.flatMap { $0.isEmpty ? nil : $0 }))
      }
    }
    for t in d.ties {
      guard let a = nodes.first(where: { Self.key($0.name) == Self.key(t.from) }),
            let b = nodes.first(where: { Self.key($0.name) == Self.key(t.to) }), a.id != b.id else { continue }
      links.removeAll { ($0.from == a.id && $0.to == b.id) || ($0.from == b.id && $0.to == a.id) }
      links.append(MemoryLink(from: a.id, to: b.id, label: t.label))
    }
  }

  /// Something the wearer asked to have remembered, in their own words.
  @discardableResult
  public mutating func remember(_ said: String, kind: MemoryNode.Kind = .fact, at date: Date = Date()) -> MemoryNode {
    let text = said.prefix(1).uppercased() + said.dropFirst()
    let words = text.split(separator: " ")
    let node = MemoryNode(kind: kind, name: words.prefix(6).joined(separator: " ") + (words.count > 6 ? "…" : ""), note: text, updated: date)
    nodes.append(node)
    // Tie it to the people and projects it names.
    let t = " " + text.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : " " }.joined() + " "
    for n in nodes where n.id != node.id && [.person, .project].contains(n.kind) && t.contains(" \(n.name.lowercased()) ") {
      links.append(MemoryLink(from: node.id, to: n.id, label: "about"))
    }
    return node
  }

  public var openTodos: [MemoryNode] { nodes.filter { $0.kind == .todo && $0.done == nil }.sorted { $0.updated > $1.updated } }

  public mutating func setDone(_ id: String, _ done: Bool, at date: Date = Date()) {
    guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
    nodes[i].done = done ? date : nil
  }

  /// Puts back something that was just forgotten.
  public mutating func restore(_ node: MemoryNode, _ ties: [MemoryLink]) {
    guard !nodes.contains(where: { $0.id == node.id }) else { return }
    nodes.append(node)
    links += ties.filter { l in [l.from, l.to].allSatisfy { id in nodes.contains { $0.id == id } } }
  }

  /// The one thing a phrase clearly points at, or nil when nothing does or it could be more than one.
  public func find(_ said: String, kind: MemoryNode.Kind? = nil) -> MemoryNode? {
    let want = Self.words(said)
    guard !want.isEmpty else { return nil }
    var best: MemoryNode?, top = want.count / 2, tied = false
    for n in nodes where kind == nil || n.kind == kind && n.done == nil {
      let hits = Self.words(n.name + " " + n.note).intersection(want).count
      if hits > top { best = n; top = hits; tied = false } else if hits == top, best != nil { tied = true }
    }
    return tied ? nil : best
  }

  private static func words(_ s: String) -> Set<String> {
    Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !common.contains($0) })
  }

  /// "What did I promise Priya?", "what's on my list", "what do I owe Sam".
  static func isAboutTodos(_ said: String) -> Bool {
    VoiceRouter.normalize(said).range(of: #"\b(promised?|owe|to[- ]?dos?|on my (list|plate)|my (tasks|list)|supposed to do|need to do|have to do|brief me|prep me|my day)\b"#,
                                      options: .regularExpression) != nil
  }

  public mutating func forget(_ id: String) {
    nodes.removeAll { $0.id == id }
    links.removeAll { $0.from == id || $0.to == id }
  }

  public func linked(to id: String) -> [(node: MemoryNode, label: String)] {
    links.compactMap { l in
      let other = l.from == id ? l.to : l.to == id ? l.from : nil
      return other.flatMap { o in nodes.first { $0.id == o } }.map { ($0, l.label) }
    }
  }

  private static let common: Set<String> = [
    "the", "and", "for", "with", "that", "this", "what", "when", "where", "who", "why", "how", "did", "does", "was", "were", "are", "is", "about",
    "can", "you", "tell", "from", "have", "has", "had", "will", "would", "should", "our", "your", "their", "his", "her", "its", "not", "but", "say", "said",
  ]

  /// The entries that bear on some text: the ones it names, what they're linked to, then the best word matches.
  public func relevant(to text: String, limit: Int = 12) -> [MemoryNode] {
    let words = Self.words
    let want = words(text)
    guard !want.isEmpty else { return [] }
    var score: [String: Double] = [:]
    for n in nodes {
      let hit = Double(words(n.name).intersection(want).count) * 3 + Double(words(n.note).intersection(want).count)
      if hit > 0 { score[n.id] = hit }
    }
    for (id, s) in score where s >= 3 {
      for (n, _) in linked(to: id) { score[n.id, default: 0] += 1.5 }
    }
    return nodes.filter { score[$0.id] != nil }
      .sorted { (score[$0.id]!, $0.updated) > (score[$1.id]!, $1.updated) }
      .prefix(limit).map { $0 }
  }

  /// Memory as Claude reads it, or nil when nothing bears on the text.
  public func context(for text: String, limit: Int = 12) -> String? {
    var picked = relevant(to: text, limit: limit).filter { $0.done == nil }
    // Asked about promises or the list, every open to-do bears on it.
    if Self.isAboutTodos(text) { picked += openTodos.prefix(20).filter { t in !picked.contains { $0.id == t.id } } }
    guard !picked.isEmpty else { return nil }
    return "What you remember that may help:\n" + picked.map { n in
      let ties = linked(to: n.id).prefix(4).map { "\($0.label) \($0.node.name)" }.joined(separator: "; ")
      let who = [n.owner.map { "owner: \($0)" }, n.due.map { "due: \($0)" }].compactMap { $0 }.joined(separator: ", ")
      return "- [\(n.kind.rawValue)] \(n.name): \(n.note)" + (who.isEmpty ? "" : " [\(who)]") + (ties.isEmpty ? "" : " (\(ties))")
    }.joined(separator: "\n")
  }
}
