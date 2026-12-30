import Foundation

// Keeping memory in step with Claude's own. A daily task in the Claude app compares the two, and what it finds is saved
// without a yes, listed until it's been looked at, and can be taken back. Only what's plainly new is saved like that.
// What could contradict something here, or what they said or changed themselves, waits for a yes.

extension MemoryGraph {
  /// Something that was saved without asking.
  struct Arrival: Sendable, Equatable, Codable {
    /// The entry it's about.
    var id: String
    /// What it said when it came. Once that has changed, there's nothing to take back.
    var note: String
    /// What it said before, when it was there already.
    var was: String?
  }

  /// Something they don't want, without what it said: only marks of its words, to know it by.
  struct Dropped: Sendable, Equatable, Codable { var marks: [UInt64] }

  /// Something new to look over.
  public struct Arrived: Sendable, Equatable, Identifiable {
    public var node: MemoryNode
    public var was: String?
    public var id: String { node.id }
  }

  /// What to do with something a computer sent, and what it would replace.
  public enum Verdict: Sendable, Equatable {
    /// It's here already, or they said no to exactly this before.
    case skip
    case save(was: String?)
    case ask(was: String?)
  }

  /// What was saved without asking and hasn't been looked at, changes first.
  public var arrived: [Arrived] {
    let byId = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let all = arrivals.compactMap { a in byId[a.id].flatMap { $0.note == a.note ? Arrived(node: $0, was: a.was) : nil } }
    return all.filter { $0.was != nil } + all.filter { $0.was == nil }
  }

  public func verdicts(on sent: [OfferedFact]) -> [Verdict] {
    let known = nodes.map { (id: $0.id, marks: marks($0.name + " " + $0.note)) }, no = dropped.map { Set($0.marks) }
    var coming: [Set<UInt64>] = [] // from the same batch
    return zip(sent, newsEach(sent.map(\.entry))).map { f, new in
      guard let new else { return .skip }
      let m = marks(f.entry.name + " " + f.entry.note)
      if no.contains(m) { return f.asked ? .ask(was: new.was) : .skip }
      guard f.sync else { return .ask(was: new.was) }
      let there = node(like: f.entry)
      if let there, !fromClaude.contains(there.id) { return .ask(was: new.was) }
      if known.contains(where: { $0.id != there?.id && Self.close(m, $0.marks) }) || (no + coming).contains(where: { Self.close(m, $0) }) { return .ask(was: new.was) }
      coming.append(m)
      return .save(was: new.was)
    }
  }

  /// What to show with each of these before it's kept: what it would replace, and what else is close to it, here or
  /// earlier among these.
  public func compared(_ entries: [MemoryDelta.Entry]) -> [News] {
    var all = nodes.map { (id: $0.id, said: $0.said, marks: marks($0.name + " " + $0.note)) }
    return zip(entries, newsEach(entries)).map { e, new in
      let m = marks(e.name + " " + e.note), same = node(like: e)?.id
      let near = all.filter { $0.id != same && Self.close(m, $0.marks) }.max { $0.marks.intersection(m).count < $1.marks.intersection(m).count }
      all.append((id: "", said: MemoryNode(kind: e.kind, name: e.name, note: e.note).said, marks: m))
      return News(entry: e, was: new?.was, near: near?.said)
    }
  }

  /// Saves these, and lists them to look over.
  public mutating func arrive(_ entries: [MemoryDelta.Entry], at date: Date = Date()) {
    let before = Dictionary(nodes.map { ($0.id, $0.note) }, uniquingKeysWith: { a, _ in a })
    add(entries, at: date)
    for n in nodes where before[n.id] != n.note {
      // Changed twice before they looked: taking it back goes to how it was at first.
      let earlier = arrivals.first { $0.id == n.id && $0.note == before[n.id] }
      arrivals.removeAll { $0.id == n.id }
      arrivals.append(Arrival(id: n.id, note: n.note, was: earlier == nil ? before[n.id] : earlier?.was))
      fromClaude.insert(n.id)
    }
  }

  /// Undoes one that was saved without asking: gone if it was new, and as before if it was changed.
  public mutating func takeBack(_ id: String) {
    guard let a = arrived.first(where: { $0.id == id }) else { return }
    guard let was = a.was else { return forget(id) }
    drop(a.node.name + " " + a.node.note)
    arrivals.removeAll { $0.id == id }
    revert(id, to: was)
  }

  /// They've looked.
  public mutating func looked() { arrivals = [] }

  // MARK: What they don't want

  /// They were asked about these and said no.
  public mutating func decline(_ entries: [MemoryDelta.Entry]) { for e in entries { drop(e.name + " " + e.note) } }

  mutating func drop(_ text: String) {
    let m = marks(text)
    guard !m.isEmpty, !dropped.contains(where: { Set($0.marks) == m }) else { return }
    dropped = (dropped + [Dropped(marks: m.sorted())]).suffix(500)
  }

  /// They want exactly this after all: they said it themselves, or kept it.
  mutating func welcome(_ text: String) {
    guard !dropped.isEmpty else { return }
    let m = marks(text)
    dropped.removeAll { Set($0.marks) == m }
  }

  /// About the same thing in much the same words. It could be a repeat, or the opposite.
  private static func close(_ a: Set<UInt64>, _ b: Set<UInt64>) -> Bool {
    !a.isEmpty && !b.isEmpty && Double(a.intersection(b).count) >= 0.6 * Double(min(a.count, b.count))
  }

  /// The words that carry meaning, "not", "was", numbers and single letters too, as salted numbers that don't show what
  /// they were. "Lives" is the same as "live".
  private func marks(_ text: String) -> Set<UInt64> {
    let plain = text.lowercased().replacingOccurrences(of: "’", with: "'")
      .replacingOccurrences(of: #"n't\b"#, with: " not", options: .regularExpression)
      .replacingOccurrences(of: #"'(s|m|re|ve|ll|d)\b"#, with: "", options: .regularExpression)
    return Set(plain.split { !$0.isLetter && !$0.isNumber }.filter { !Self.filler.contains(String($0)) }.map { w in
      (w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? w.dropLast() : w).utf8.reduce(14_695_981_039_346_656_037 ^ salt) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    })
  }

  private static let filler: Set<String> = [
    "a", "an", "the", "i", "my", "me", "your", "his", "her", "their", "our", "am", "is", "are", "be", "it", "its", "of", "in", "on", "at", "for", "and",
    "with", "that", "this", "has", "have", "name", "named", "called", "who", "which", "user", "wearer",
  ]
}
