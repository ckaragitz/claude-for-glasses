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
    /// What came with what was there, when nothing of that was replaced.
    public var added: String? { was.flatMap { node.note.hasPrefix($0 + "\n") ? String(node.note.dropFirst($0.count + 1)) : nil } }
    public var changed: Bool { was != nil && added == nil }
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
    return all.filter(\.changed) + all.filter { !$0.changed }
  }

  public func verdicts(on sent: [OfferedFact]) -> [Verdict] {
    var all = known
    let no = dropped.map { Set($0.marks) }
    return zip(sent, newsEach(sent.map(\.entry))).map { f, new in
      guard let new else { return .skip }
      let e = new.entry, each = Self.each(e.name, e.note, but: node(like: e)?.note).map(marks)
      if no.contains(marks(e.name + " " + e.note)) || !each.isEmpty && each.allSatisfy(no.contains) { return f.asked ? .ask(was: new.was) : .skip }
      guard f.sync else { return .ask(was: new.was) }
      if let there = node(like: e), !fromClaude.contains(there.id) || loses(e) { return .ask(was: new.was) }
      if clash(e, with: all) != nil || each.contains(where: { m in no.contains { Self.close(m, $0) } }) { return .ask(was: new.was) }
      all += told(e, claudes: true)
      return .save(was: new.was)
    }
  }

  /// What to show with each of these before it's kept: what it would replace, and what else is close to it, here or
  /// earlier among these.
  public func compared(_ entries: [MemoryDelta.Entry]) -> [News] {
    var all = known
    return zip(entries, newsEach(entries)).map { e, new in
      let new = new ?? News(entry: e)
      // What goes with their own words is shown next to those.
      let theirs = e.adds ? node(like: e).flatMap { fromClaude.contains($0.id) || $0.note.isEmpty ? nil : $0.said } : nil
      let near = theirs ?? clash(new.entry, with: all)
      all += told(e, claudes: true)
      return News(entry: e, was: new.was, near: near)
    }
  }

  // MARK: What may not fit

  /// One fact, to compare others with.
  private struct Told {
    /// What it's about: its kind and name.
    var about: String
    /// The name's words, for a person or a project. Much the same can be true of two of those.
    var subject: Set<UInt64>?
    var said: String
    var marks: Set<UInt64>
    /// The same without the name.
    var words: Set<UInt64>
    /// In Claude's words, and not theirs.
    var claudes: Bool
  }

  private var known: [Told] { nodes.flatMap { told(.init(kind: $0.kind, name: $0.name, note: $0.note), claudes: fromClaude.contains($0.id)) } }

  private func told(_ e: MemoryDelta.Entry, claudes: Bool) -> [Told] {
    let lines = Self.lines(e.note), subject = [.person, .project].contains(e.kind) ? marks(e.name) : nil
    return (lines.isEmpty ? [""] : lines).map {
      Told(about: "\(e.kind.rawValue) \(Self.key(e.name))", subject: subject, said: MemoryNode(kind: e.kind, name: e.name, note: $0).said, marks: marks(e.name + " " + $0), words: marks($0), claudes: claudes)
    }
  }

  /// The closest one that may not be true together with this. Nil when there's none.
  private func clash(_ e: MemoryDelta.Entry, with all: [Told]) -> String? {
    var best: (said: String, hits: Int)?
    for new in told(e, claudes: true) {
      for old in all {
        let same = old.about == new.about
        // A correction stands in for these.
        if same, !e.adds { continue }
        if old.claudes, let one = new.subject, let other = old.subject, one.isDisjoint(with: other) { continue }
        let (a, b) = same ? (new.words, old.words) : (new.marks, old.marks), hits = a.intersection(b).count
        if hits > best?.hits ?? 0, old.claudes ? disagree(a, b) : Self.close(a, b) { best = (old.said, hits) }
      }
    }
    return best?.said
  }

  /// Claude knows a lot about some things, and most of that shares words. So its own facts only stand in each other's
  /// way when they say nearly the same, or when just one of two that are close says "not" or "was".
  private func disagree(_ a: Set<UInt64>, _ b: Set<UInt64>) -> Bool {
    if Double(a.intersection(b).count) >= 0.6 * Double(max(a.count, b.count)) { return true }
    let not = Set(Self.denials.map(mark)), more = not.union(Self.helpers.map(mark))
    return a.isDisjoint(with: not) != b.isDisjoint(with: not) && Self.close(a.subtracting(more), b.subtracting(more))
  }

  /// A correction that would take away more than the one fact it corrects. That's the one in much the same words, or
  /// when there's none, the only one that's missing in it.
  func loses(_ e: MemoryDelta.Entry) -> Bool {
    guard !e.adds, !e.note.isEmpty, let there = node(like: e) else { return false }
    let new = marks(e.note), gone = Self.lines(there.note).filter { !Self.has(e.note, $0) }
    let lost = gone.filter { let m = marks($0); return Double(m.intersection(new).count) < 0.5 * Double(m.count) }
    let instead = Self.lines(e.note).contains { !Self.has(there.note, $0) }
    return lost.count > (instead && lost.count == gone.count ? 1 : 0)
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
    drop(a.node.name, a.node.note, but: was, whole: a.changed)
    arrivals.removeAll { $0.id == id }
    revert(id, to: was, theirs: a.changed)
  }

  /// They've looked.
  public mutating func looked() { arrivals = [] }

  // MARK: What they don't want

  /// They were asked about these and said no.
  public mutating func decline(_ entries: [MemoryDelta.Entry]) { for e in entries { drop(e.name, e.note, but: node(like: e)?.note, whole: !e.adds) } }

  /// Each fact by itself, because it can come in again with others. What's in `kept` stays. A correction is known by all
  /// of it too, because it can be what it leaves out that they didn't want.
  mutating func drop(_ name: String, _ note: String, but kept: String? = nil, whole: Bool = false) {
    for text in Self.each(name, note, but: kept) + (whole ? [name + " " + note] : []) {
      let m = marks(text)
      if m.isEmpty || dropped.contains(where: { Set($0.marks) == m }) { continue }
      dropped = (dropped + [Dropped(marks: m.sorted())]).suffix(500)
    }
  }

  /// They want exactly this after all: they said it themselves, or kept it.
  mutating func welcome(_ name: String, _ note: String) {
    guard !dropped.isEmpty else { return }
    let all = (Self.each(name, note) + [name + " " + note]).map(marks)
    dropped.removeAll { all.contains(Set($0.marks)) }
  }

  /// The facts in a note, each with what it's about.
  private static func each(_ name: String, _ note: String, but kept: String? = nil) -> [String] {
    let all = lines(note), kept = Set(kept.map(lines) ?? [])
    return all.isEmpty ? [name] : all.filter { !kept.contains($0) }.map { name + " " + $0 }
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
    return Set(plain.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !Self.filler.contains($0) }.map(mark))
  }

  private func mark(_ w: String) -> UInt64 {
    (w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? w.dropLast() : w[...]).utf8.reduce(14_695_981_039_346_656_037 ^ salt) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
  }

  private static let denials = ["not", "no", "never", "without", "was", "were", "used", "former", "formerly", "ex"]
  private static let helpers = ["do", "does", "did", "to", "any", "anymore", "longer"]

  private static let filler: Set<String> = [
    "a", "an", "the", "i", "my", "me", "your", "his", "her", "their", "our", "am", "is", "are", "be", "it", "its", "of", "in", "on", "at", "for", "and",
    "with", "that", "this", "has", "have", "name", "named", "called", "who", "which", "user", "wearer",
  ]
}
