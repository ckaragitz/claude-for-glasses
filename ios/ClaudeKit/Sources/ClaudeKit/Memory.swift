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
  public init(id: String = UUID().uuidString, kind: Kind, name: String, note: String, updated: Date = Date()) {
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
    public init(kind: MemoryNode.Kind, name: String, note: String) { self.kind = kind; self.name = name; self.note = note }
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
      } else {
        nodes.append(MemoryNode(kind: e.kind, name: e.name, note: e.note, updated: date))
      }
    }
    for t in d.ties {
      guard let a = nodes.first(where: { Self.key($0.name) == Self.key(t.from) }),
            let b = nodes.first(where: { Self.key($0.name) == Self.key(t.to) }), a.id != b.id else { continue }
      links.removeAll { ($0.from == a.id && $0.to == b.id) || ($0.from == b.id && $0.to == a.id) }
      links.append(MemoryLink(from: a.id, to: b.id, label: t.label))
    }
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
    func words(_ s: String) -> Set<String> {
      Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !Self.common.contains($0) })
    }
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
    let picked = relevant(to: text, limit: limit)
    guard !picked.isEmpty else { return nil }
    return "What you remember that may help:\n" + picked.map { n in
      let ties = linked(to: n.id).prefix(4).map { "\($0.label) \($0.node.name)" }.joined(separator: "; ")
      return "- [\(n.kind.rawValue)] \(n.name): \(n.note)" + (ties.isEmpty ? "" : " (\(ties))")
    }.joined(separator: "\n")
  }
}
