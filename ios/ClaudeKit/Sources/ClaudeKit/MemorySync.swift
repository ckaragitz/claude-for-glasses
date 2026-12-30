import Foundation

// Keeping memory in step with Claude's own, without a yes for each thing. What comes in is saved right away and listed
// until it's been looked at, so it can be taken back. What was taken back or forgotten doesn't come in again.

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

  private static let mostArrivals = 500, mostDropped = 500

  /// What was saved without asking and hasn't been looked at, changes first.
  public var arrived: [Arrived] {
    let byId = Dictionary(nodes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let all = arrivals.compactMap { a in byId[a.id].flatMap { $0.note == a.note ? Arrived(node: $0, was: a.was) : nil } }
    return all.filter { $0.was != nil } + all.filter { $0.was == nil }
  }

  /// What a computer sent that's worth having: not known here in other words, and not something they took back before.
  public func fresh(in entries: [MemoryDelta.Entry]) -> [News] {
    let known = nodes.map { marks($0.name + " " + $0.note) }
    return news(in: entries).filter { n in
      let m = marks(n.entry.name + " " + n.entry.note)
      // A correction can use the same words as what it corrects, so it's never "known".
      return !isDropped(m) && (n.was != nil || m.count < 2 || !known.contains { m.isSubset(of: $0) })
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
    }
    arrivals = arrivals.suffix(Self.mostArrivals)
  }

  /// Undoes one that was saved without asking: gone if it was new, and as before if it was changed.
  public mutating func takeBack(_ id: String) {
    guard let a = arrived.first(where: { $0.id == id }) else { return }
    guard let was = a.was else { return forget(id) }
    drop(a.node.name + " " + a.node.note)
    arrivals.removeAll { $0.id == id }
    revert(id, to: was)
  }

  /// They were asked about these and said no.
  public mutating func decline(_ entries: [MemoryDelta.Entry]) { for e in entries { drop(e.name + " " + e.note) } }

  /// They've looked.
  public mutating func looked() { arrivals = [] }

  // MARK: What they don't want

  mutating func drop(_ text: String) {
    let m = marks(text)
    guard !m.isEmpty, !dropped.contains(where: { Set($0.marks) == m }) else { return }
    dropped = (dropped + [Dropped(marks: m.sorted())]).suffix(Self.mostDropped)
  }

  /// They want it after all: they said it themselves, or kept it.
  mutating func welcome(_ text: String) {
    guard !dropped.isEmpty else { return }
    let m = marks(text)
    dropped.removeAll { Self.alike(m, Set($0.marks)) }
  }

  private func isDropped(_ m: Set<UInt64>) -> Bool { dropped.contains { Self.alike(m, Set($0.marks)) } }

  /// Says no more than what was dropped, or nearly the same.
  private static func alike(_ m: Set<UInt64>, _ gone: Set<UInt64>) -> Bool {
    guard !m.isEmpty else { return false }
    return m.isSubset(of: gone) || Double(m.intersection(gone).count) >= 0.75 * Double(m.union(gone).count)
  }

  /// The words that carry meaning, "not" and numbers too, as salted numbers that don't show what they were.
  private func marks(_ text: String) -> Set<UInt64> {
    Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { !Self.filler.contains(String($0)) && ($0.count > 1 || $0.first!.isNumber) }.map { w in
      w.utf8.reduce(14_695_981_039_346_656_037 ^ salt) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    })
  }

  private static let filler: Set<String> = [
    "the", "an", "my", "me", "your", "his", "her", "their", "our", "is", "are", "was", "were", "be", "it", "its", "of", "in", "on", "at", "to", "for", "and",
    "with", "that", "this", "has", "have", "name", "named", "called", "who", "which", "user", "wearer",
  ]
}
