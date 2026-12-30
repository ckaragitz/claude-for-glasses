import Foundation

// What Claude remembers about the wearer's world: people, projects, decisions
// and to-dos, linked to each other. It lives in one file on the phone. The entries
// that bear on a question go along with it, and all there's room for when it's about them.

public struct MemoryNode: Sendable, Equatable, Codable, Identifiable {
  public enum Kind: String, Sendable, Codable, CaseIterable { case person, project, decision, todo, fact }
  public var id: String
  public var kind: Kind
  public var name: String
  /// Several facts about the same thing are on a line each.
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

  /// Something said in one sentence, which is named after its own first words. With more facts under it, a name is a name.
  public var isSentence: Bool {
    name.hasSuffix("…") ? note.hasPrefix(name.dropLast()) : !note.isEmpty && note.hasPrefix(name) && !note.contains(where: \.isNewline)
  }

  /// Name and note in one line.
  public var said: String { note.isEmpty ? name : isSentence ? note : "\(name): \(note)" }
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
    /// It got done, by what was said.
    public var done: Bool
    /// It goes with what's known by that name. Otherwise it replaces it.
    public var adds: Bool
    public init(kind: MemoryNode.Kind, name: String, note: String, owner: String? = nil, due: String? = nil, done: Bool = false, adds: Bool = false) {
      self.adds = adds
      self.done = done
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
  /// What was saved without asking and hasn't been looked at yet. See MemorySync.swift.
  var arrivals: [Arrival] = []
  /// What they took back or forgot, so it doesn't come in again by itself.
  var dropped: [Dropped] = []
  /// The ones whose words are Claude's, saved without asking. What they said, changed or kept is theirs.
  var fromClaude: Set<String> = []
  var salt = UInt64.random(in: 1 ... .max)
  public init() {}

  private enum CodingKeys: CodingKey { case nodes, links, arrivals, dropped, fromClaude, salt }

  // Files from before there was more than nodes and links have to open too.
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    nodes = try c.decode([MemoryNode].self, forKey: .nodes)
    links = try c.decode([MemoryLink].self, forKey: .links)
    arrivals = (try? c.decodeIfPresent([Arrival].self, forKey: .arrivals)) ?? []
    fromClaude = (try? c.decodeIfPresent(Set<String>.self, forKey: .fromClaude)) ?? []
    if let salt = try? c.decodeIfPresent(UInt64.self, forKey: .salt) {
      self.salt = salt
      dropped = (try? c.decodeIfPresent([Dropped].self, forKey: .dropped)) ?? []
    }
  }

  /// The salt is only there to blur what was dropped, so two that know the same are the same.
  public static func == (a: Self, b: Self) -> Bool {
    a.nodes == b.nodes && a.links == b.links && a.arrivals == b.arrivals && a.dropped == b.dropped && a.fromClaude == b.fromClaude
  }

  /// Takes back one change, from what it was right after to what it was before, and leaves everything since as it is.
  /// What it had added doesn't come in again by itself.
  public mutating func undo(from after: MemoryGraph, to before: MemoryGraph) {
    let was = Dictionary(before.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), then = Dictionary(after.nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let undone = nodes.filter { then[$0.id] == $0 && was[$0.id] != $0 }
    for n in undone where was[n.id]?.note != n.note { drop(n.name, n.note, but: was[n.id]?.note) }
    nodes = nodes.compactMap { then[$0.id] == $0 ? was[$0.id] : $0 }
    let made = Set(after.links).subtracting(before.links), ids = Set(nodes.map(\.id))
    links = links.filter { !made.contains($0) } + before.links.filter { !after.links.contains($0) && !links.contains($0) }
    links.removeAll { !ids.contains($0.from) || !ids.contains($0.to) }
    fromClaude = fromClaude.union(undone.map(\.id).filter(before.fromClaude.contains)).intersection(ids)
  }

  static func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

  /// The facts in a note.
  static func lines(_ note: String) -> [String] { note.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

  /// One of the facts in this note already says so, and not the opposite.
  static func has(_ note: String, _ line: String) -> Bool {
    let all = lines(note), parts = lines(note.replacingOccurrences(of: #"[.!?;]\s"#, with: "\n", options: .regularExpression))
    return (all + parts).contains { key($0).contains(key(line)) && denies($0) == denies(line) }
  }

  /// Adds what's new and updates what changed. Entries with the same kind and name are the same thing.
  public mutating func merge(_ d: MemoryDelta, at date: Date = Date()) {
    for var e in d.entries where !e.name.isEmpty {
      // One thing that came up doesn't stand in for all that's known.
      if loses(e) { e.adds = true }
      put(e, at: date)
    }
    for t in d.ties {
      guard let a = nodes.first(where: { Self.key($0.name) == Self.key(t.from) }),
            let b = nodes.first(where: { Self.key($0.name) == Self.key(t.to) }), a.id != b.id else { continue }
      links.removeAll { ($0.from == a.id && $0.to == b.id) || ($0.from == b.id && $0.to == a.id) }
      links.append(MemoryLink(from: a.id, to: b.id, label: t.label))
    }
  }

  private mutating func put(_ e: MemoryDelta.Entry, at date: Date) {
    if let i = nodes.firstIndex(where: { $0.kind == e.kind && Self.key($0.name) == Self.key(e.name) }) {
      let was = nodes[i].note
      let note = e.adds ? ([was] + Self.lines(e.note).filter { !Self.has(was, $0) }).filter { !$0.isEmpty }.joined(separator: "\n") : e.note
      if !note.isEmpty, note != was { nodes[i].note = note; fromClaude.remove(nodes[i].id) }
      nodes[i].updated = date
      if let o = e.owner, !o.isEmpty { nodes[i].owner = o }
      if let d = e.due, !d.isEmpty { nodes[i].due = d }
      // Coming up again doesn't reopen something that's finished.
      if e.done, nodes[i].done == nil { nodes[i].done = date }
    } else if !(e.kind == .todo && e.done) {
      nodes.append(MemoryNode(kind: e.kind, name: e.name, note: e.note, updated: date,
                              owner: e.owner.flatMap { $0.isEmpty ? nil : $0 }, due: e.due.flatMap { $0.isEmpty ? nil : $0 }))
    }
  }

  /// Something the wearer asked to have remembered, in their own words.
  @discardableResult
  public mutating func remember(_ said: String, kind: MemoryNode.Kind = .fact, at date: Date = Date()) -> MemoryNode {
    let text = said.prefix(1).uppercased() + said.dropFirst()
    welcome("", text)
    // Saying the same thing twice doesn't make two of it.
    if let i = nodes.firstIndex(where: { $0.kind == kind && $0.done == nil && Self.key($0.note) == Self.key(text) }) { nodes[i].updated = date; fromClaude.remove(nodes[i].id); return nodes[i] }
    let words = text.split(separator: " ")
    let node = MemoryNode(kind: kind, name: words.prefix(6).joined(separator: " ") + (words.count > 6 ? "…" : ""), note: text, updated: date)
    nodes.append(node)
    tie([node.id])
    return node
  }

  /// Ties entries to the people and projects they name, and to what names them.
  private mutating func tie(_ fresh: Set<String>) {
    func spaced(_ s: String) -> String { " " + s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " " }
    let named = nodes.filter { [.person, .project].contains($0.kind) && $0.done == nil }.map { ($0, spaced($0.name)) }.filter { $0.1.count > 3 }
    var tied = Set(links.flatMap { ["\($0.from) \($0.to)", "\($0.to) \($0.from)"] })
    for n in nodes where n.done == nil {
      let text = spaced(n.name + " " + n.note)
      for (to, name) in named where to.id != n.id && (fresh.contains(n.id) || fresh.contains(to.id)) && text.contains(name) {
        guard tied.insert("\(n.id) \(to.id)").inserted, tied.insert("\(to.id) \(n.id)").inserted else { continue }
        links.append(MemoryLink(from: n.id, to: to.id, label: "about"))
      }
    }
  }

  // MARK: Bringing things in

  /// Something from elsewhere that isn't known here yet, and what it would replace.
  public struct News: Sendable, Equatable {
    public var entry: MemoryDelta.Entry
    public var was: String?
    /// Something else in much the same words. It could be a repeat, or the opposite.
    public var near: String?
    public init(entry: MemoryDelta.Entry, was: String? = nil, near: String? = nil) { self.entry = entry; self.was = was; self.near = near }
  }

  /// What these would add or change. Things that are known already, in any wording of name and note, are left out.
  /// One line about something doesn't replace all that's known about it.
  public func news(in entries: [MemoryDelta.Entry]) -> [News] {
    newsEach(entries.map { e in var e = e; if loses(e) { e.adds = true }; return e }).compactMap { $0 }
  }

  /// The same, with nil for each that's known.
  func newsEach(_ entries: [MemoryDelta.Entry]) -> [News?] {
    func subject(_ k: MemoryNode.Kind) -> Bool { k == .person || k == .project }
    // The same words under another name are the same thing, but two people or two projects can have a lot in common.
    let named = Set(nodes.flatMap { n in ([n.note] + Self.lines(n.note)).map { Self.key(n.name + $0) } }).union(nodes.map { Self.key($0.note) })
    let known = Set(nodes.map { Self.key($0.note) }.filter { !$0.isEmpty }), loose = Set(nodes.filter { !subject($0.kind) }.map { Self.key($0.note) }.filter { !$0.isEmpty })
    func has(_ e: MemoryDelta.Entry, _ said: String) -> Bool { (subject(e.kind) ? loose : known).contains(Self.key(said)) || named.contains(Self.key(e.name + said)) }
    return entries.map { e in
      let same = node(like: e)
      if e.note.isEmpty { return e.name.isEmpty || same != nil ? nil : News(entry: e) }
      // Said within what's here already, unless a "not" makes it the opposite.
      let new = has(e, e.note) ? [] : Self.lines(e.note).filter { line in !has(e, line) && !(same.map { Self.has($0.note, line) } ?? false) }
      if new.isEmpty, !leavesOut(e, of: same) { return nil }
      guard e.adds else { return News(entry: e, was: same.flatMap { $0.note.isEmpty ? nil : $0.note }) }
      var more = e
      more.note = new.joined(separator: "\n")
      return News(entry: more)
    }
  }

  /// A correction that says again only some of the facts that are here, so the others don't hold any more.
  private func leavesOut(_ e: MemoryDelta.Entry, of same: MemoryNode?) -> Bool {
    guard !e.adds, let same, Self.key(same.note) != Self.key(e.note) else { return false }
    let all = Self.lines(same.note)
    return all.count > 1 && all.contains { !Self.has(e.note, $0) }
  }

  private static func denies(_ s: String) -> Bool {
    s.range(of: #"\b(not|no|never|without|was|were|used to|former|formerly|ex)\b|n['’]t\b"#, options: [.regularExpression, .caseInsensitive]) != nil
  }

  /// The one that's about the same thing: the same kind and name.
  func node(like e: MemoryDelta.Entry) -> MemoryNode? {
    e.name.isEmpty ? nil : nodes.first { $0.kind == e.kind && Self.key($0.name) == Self.key(e.name) }
  }

  /// Adds things from elsewhere, tied to the people and projects they name. One with the same kind and name is corrected,
  /// or added to when it says so.
  public mutating func add(_ entries: [MemoryDelta.Entry], at date: Date = Date()) {
    let had = Set(nodes.map(\.id))
    // Corrections first, so they don't take away what comes with them.
    for e in entries.filter({ !$0.adds }) + entries.filter(\.adds) {
      welcome(e.name, e.note)
      // Without a name it's a sentence, the same as something they said.
      if !e.name.isEmpty { put(e, at: date) }
      else if !e.note.isEmpty {
        let n = remember(e.note, kind: e.kind, at: date)
        if let i = nodes.firstIndex(where: { $0.id == n.id }) { nodes[i].owner = e.owner ?? n.owner; nodes[i].due = e.due ?? n.due }
      }
    }
    let known = Set(entries.map { "\($0.kind.rawValue) \(Self.key($0.name))" })
    tie(Set(nodes.filter { !had.contains($0.id) || known.contains("\($0.kind.rawValue) \(Self.key($0.name))") }.map(\.id)))
  }

  /// Changes what it says. An empty name leaves the old one.
  public mutating func edit(_ id: String, name: String, note: String, at date: Date = Date()) {
    guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines), note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty || !note.isEmpty, name != nodes[i].name || note != nodes[i].note else { return }
    // It's theirs now, and what it said before shouldn't come back.
    drop(nodes[i].name, nodes[i].note)
    fromClaude.remove(id)
    arrivals.removeAll { $0.id == id }
    // One that was named after its own first words still is.
    if nodes[i].isSentence, name == nodes[i].name, !note.isEmpty {
      let words = (Self.lines(note).first ?? note).split(whereSeparator: \.isWhitespace)
      nodes[i].name = words.prefix(6).joined(separator: " ") + (words.count > 6 ? "…" : "")
    } else if !name.isEmpty { nodes[i].name = name }
    nodes[i].note = note
    nodes[i].updated = date
    welcome(nodes[i].name, note)
    tie([id])
  }

  /// Puts back what it said before. When they chose that over something else, it's theirs from then on.
  mutating func revert(_ id: String, to note: String, theirs: Bool = true) {
    guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
    nodes[i].note = note
    if theirs { fromClaude.remove(id) }
  }

  public var openTodos: [MemoryNode] { nodes.filter { $0.kind == .todo && $0.done == nil }.sorted { $0.updated > $1.updated } }

  public mutating func setDone(_ id: String, _ done: Bool, at date: Date = Date()) {
    guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
    nodes[i].done = done ? date : nil
  }

  /// Puts back something that was just forgotten.
  public mutating func restore(_ node: MemoryNode, _ ties: [MemoryLink]) {
    guard !nodes.contains(where: { $0.id == node.id }) else { return }
    welcome(node.name, node.note)
    nodes.append(node)
    links += ties.filter { l in [l.from, l.to].allSatisfy { id in nodes.contains { $0.id == id } } }
  }

  /// The thing a phrase clearly points at: the newest, if a few fit. Nil when nothing does.
  public func find(_ said: String, kind: MemoryNode.Kind? = nil) -> MemoryNode? { pick(said, kind: kind)?.node }

  /// The same, with the one fact it points at when the entry has several, or nil there when it's all of it. Nothing said is the last thing that came in.
  public func pick(_ said: String, kind: MemoryNode.Kind? = nil) -> (node: MemoryNode, fact: String?)? {
    let newest = nodes.filter { $0.done == nil && (kind == nil || $0.kind == kind) }.sorted { $0.updated > $1.updated }
    if said.isEmpty { return newest.first.map { n in (n, Self.several(n.note)?.last) } }
    let want = Self.words(said)
    guard !want.isEmpty else { return nil }
    var best: (node: MemoryNode, fact: String?)?, top = want.count / 2
    // Newest first, so of two that fit equally well it's the one they said last.
    for n in newest {
      guard let facts = Self.several(n.note) else {
        let hits = Self.words(n.name + " " + n.note).intersection(want).count
        if hits > top { best = (n, nil); top = hits }
        continue
      }
      let named = Self.words(n.name).intersection(want).count
      if named > top { best = (n, nil); top = named }
      for f in facts.reversed() {
        let hits = Self.words(n.name + " " + f).intersection(want).count
        if hits > top { best = (n, f); top = hits }
      }
    }
    return best
  }

  private static func several(_ note: String) -> [String]? {
    let all = lines(note)
    return all.count > 1 ? all : nil
  }

  /// Takes one fact out of an entry with several. Returns where it was.
  private mutating func take(_ fact: String, from id: String) -> Int? {
    guard let i = nodes.firstIndex(where: { $0.id == id }) else { return nil }
    var all = Self.lines(nodes[i].note)
    guard all.count > 1, let at = all.firstIndex(of: fact) else { return nil }
    all.remove(at: at)
    nodes[i].note = all.joined(separator: "\n")
    arrivals.removeAll { $0.id == id }
    return at
  }

  /// Forgets one fact, and leaves the others by that name. Returns where it was, to put it back.
  public mutating func forget(_ fact: String, in id: String) -> Int? {
    guard let n = nodes.first(where: { $0.id == id }), let at = take(fact, from: id) else { return nil }
    drop(n.name, fact)
    return at
  }

  public mutating func restore(_ fact: String, in id: String, at: Int) {
    guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
    welcome(nodes[i].name, fact)
    var all = Self.lines(nodes[i].note)
    guard !all.contains(fact) else { return }
    all.insert(fact, at: min(max(at, 0), all.count))
    nodes[i].note = all.joined(separator: "\n")
  }

  /// One of several to-dos by the same name is done, and the others stay open. Returns the finished one, and where it was.
  public mutating func finish(_ fact: String, in id: String, at date: Date = Date()) -> (id: String, at: Int)? {
    guard let n = nodes.first(where: { $0.id == id }), let at = take(fact, from: id) else { return nil }
    var done = MemoryNode(kind: n.kind, name: n.name, note: fact, updated: n.updated, owner: n.owner, due: n.due)
    done.done = date
    nodes.append(done)
    return (done.id, at)
  }

  /// It isn't done after all.
  public mutating func reopen(_ done: String, _ fact: String, in id: String, at: Int) {
    nodes.removeAll { $0.id == done }
    restore(fact, in: id, at: at)
  }

  /// Open to-dos that are about someone: linked to them, naming them, or theirs.
  public func open(with person: String) -> [MemoryNode] {
    let full = Self.key(person), first = person.split(separator: " ").first.map { Self.key(String($0)) } ?? full
    // A first name alone counts only when just one person here has it.
    let known = nodes.filter { n in n.kind == .person && (Self.key(n.name) == full || Self.key(n.name) == first) }
    guard first.count > 1, known.count <= 1 else { return [] }
    let ids = Set(known.flatMap { linked(to: $0.id).map(\.node.id) })
    return openTodos.filter { t in
      ids.contains(t.id) || t.owner.map { Self.key($0) == full || Self.key($0) == first } == true
        || (t.name + " " + t.note).split { !$0.isLetter }.contains { Self.key(String($0)) == first }
    }.sorted { ($0.due == nil ? 1 : 0, $1.updated) < ($1.due == nil ? 1 : 0, $0.updated) }
  }

  private static func words(_ s: String) -> Set<String> {
    Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 2 && !common.contains($0) })
  }

  /// "What did I promise Priya?", "what's on my list", "what do I owe Sam".
  static func isAboutTodos(_ said: String) -> Bool {
    VoiceRouter.normalize(said).range(of: #"\b(promised?|owe|to[- ]?dos?|on my (list|plate)|my (tasks|list)|supposed to do|need to do|have to do|brief me|prep me|my day)\b"#,
                                      options: .regularExpression) != nil
  }

  static func isAboutThem(_ said: String) -> Bool {
    said.range(of: #"\b(i|i'm|i’m|i've|i’ve|me|my|mine|we|us|our|the (kids|boys|girls|children|baby|family|house|dog|cat))\b"#, options: [.regularExpression, .caseInsensitive]) != nil
  }

  public mutating func forget(_ id: String) {
    if let n = nodes.first(where: { $0.id == id }) { drop(n.name, n.note) }
    arrivals.removeAll { $0.id == id }
    fromClaude.remove(id)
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
    for n in nodes where n.done == nil {
      let hit = Double(words(n.name).intersection(want).count) * 3 + Double(words(n.note).intersection(want).count)
      if hit > 0 { score[n.id] = hit }
    }
    for (id, s) in score where s >= 3 {
      for (n, _) in linked(to: id) where n.done == nil { score[n.id, default: 0] += 1.5 }
    }
    return nodes.filter { score[$0.id] != nil }
      .sorted { (score[$0.id]!, $0.updated) > (score[$1.id]!, $1.updated) }
      .prefix(limit).map { $0 }
  }

  /// Memory as Claude reads it, or nil when nothing bears on the text. `asking` is for the wearer's own questions.
  /// `room` is how many characters it may take: a few thousand tokens at most, however much there is.
  public func context(for text: String, limit: Int = 12, asking: Bool = false, room: Int = 12_000) -> String? {
    var picked = relevant(to: text, limit: limit)
    func more(_ nodes: [MemoryNode]) { let had = Set(picked.map(\.id)); picked += nodes.filter { !had.contains($0.id) } }
    // Asked about promises or the list, every open to-do bears on it.
    if Self.isAboutTodos(text) { more(Array(openTodos.prefix(20))) }
    // "Who are my kids?" shares no word with "My sons are…", so a question about themselves gets everything there's room
    // for: people first, then the newest.
    if asking, Self.isAboutThem(text) {
      more(nodes.filter { $0.done == nil && $0.kind != .todo }.sorted { ($0.kind == .person ? 1 : 0, $0.updated) > ($1.kind == .person ? 1 : 0, $1.updated) })
    }
    var left = room, lines: [String] = []
    for n in picked {
      // One that they know a lot about leaves room for others.
      guard let said = line(n, within: min(left, picked.count > 1 ? room / 2 : room) - 2, for: text) else { continue }
      lines.append("- " + said)
      left -= said.count + 2
    }
    return lines.isEmpty ? nil : "What you remember that may help:\n" + lines.joined(separator: "\n")
  }

  /// Everything, newest first, for Claude on the wearer's own computer. The to-dos finished last come at the end, so
  /// Claude doesn't take them for something that's missing here.
  public var shared: [String] {
    nodes.filter { $0.done == nil }.sorted { $0.updated > $1.updated }.map(line)
      + nodes.filter { $0.done != nil }.sorted { $0.done! > $1.done! }.prefix(50).map(line)
  }

  /// All in one line, with an end to each fact.
  static func flat(_ s: String) -> String {
    lines(s).reduce("") { $0.isEmpty ? $1 : $0 + ($0.last.map { ".!?:;,".contains($0) } == true ? " " : ". ") + $1 }.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  /// The same with only the facts there's room for: the ones closest to some text, then the newest.
  private func line(_ n: MemoryNode, within room: Int, for text: String) -> String? {
    let all = line(n)
    if all.count <= room { return all }
    let facts = Self.lines(n.note), want = Self.words(text), more = " There's more about this."
    var left = room - (all.count - Self.flat(n.note).count) - more.count, kept: Set<Int> = []
    for i in facts.indices.reversed().sorted(by: { Self.words(facts[$0]).intersection(want).count > Self.words(facts[$1]).intersection(want).count }) where facts[i].count + 2 <= left {
      kept.insert(i)
      left -= facts[i].count + 2
    }
    guard facts.count > 1, !kept.isEmpty else { return nil }
    var short = n
    short.note = (facts.indices.filter(kept.contains).map { facts[$0] } + [String(more.dropFirst())]).joined(separator: "\n")
    return line(short)
  }

  private func line(_ n: MemoryNode) -> String {
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.dateFormat = "MMM d"
    let ties = linked(to: n.id).prefix(4).map { "\($0.label) \($0.node.name)" }.joined(separator: "; ")
    let who = [n.owner.map { "owner: \($0)" }, n.due.map { "due: \($0)" }].compactMap { $0 }.joined(separator: ", ")
    return "[\(n.kind.rawValue)\(n.done == nil ? "" : ", done")] \(Self.flat(n.said))" + (who.isEmpty ? "" : " [\(who)]") + (ties.isEmpty ? "" : " (\(ties))") + " (noted \(day.string(from: n.updated)))"
  }
}
