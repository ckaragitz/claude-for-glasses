import Foundation

// What of a project fits on one small screen, and what stands next to it.

extension ProjectBoard {
  /// One column under the star: a thread, or the ones there was no room for.
  public enum Branch: Sendable, Equatable {
    case thread(ProjectThread)
    case rest([ProjectThread])
  }

  /// Its threads for a picture with `most` columns. When it's only resolved ones that don't fit, they're left out.
  public func branches(_ most: Int = 4) -> [Branch] {
    let all = sorted
    if all.count <= most || all.filter({ $0.state != .done }).count == most { return all.prefix(most).map(Branch.thread) }
    return all.prefix(most - 1).map(Branch.thread) + [.rest(Array(all.dropFirst(most - 1)))]
  }

  /// One row of its screen on the glasses: a thread, what it suggests, or all the threads where there's nothing to do.
  public enum Row: Sendable, Equatable {
    case thread(ProjectThread), ideas([Idea]), quiet([ProjectThread])
  }

  /// What needs them first, and what doesn't last. The project itself is only on it while it asks something.
  public var rows: [Row] {
    let off: [ProjectThread.State] = [.finished, .idle, .done], quiet = sorted.filter { off.contains($0.state) }
    return waiting.map(Row.thread) + sorted.filter { $0.state != .needs && !off.contains($0.state) }.map(Row.thread) + (ideas.isEmpty ? [] : [.ideas(ideas)])
      + (quiet.count > 1 ? [.quiet(quiet)] : quiet.map(Row.thread))
  }
  /// The threads behind that last row.
  public var quiet: [ProjectThread] { rows.lazy.compactMap { if case .quiet(let q) = $0 { q } else { nil } }.first ?? [] }

  /// What needs them first, then what's at work, then the rest. At work, the one where a thread started last comes first, and not the one that
  /// reported last: that changes every few seconds. The orchestrator only counts when it's alone, because it wakes up for each of its threads.
  public static func inOrder(_ all: [ProjectBoard]) -> [ProjectBoard] {
    var places: [String: (group: Int, at: Date)] = [:]
    for b in all {
      let on = b.threads.filter { $0.state == .working }, started = (on.isEmpty && b.lead.state == .working ? [b.lead] : on).map { $0.began ?? $0.since }.max()
      places[b.id] = (b.waiting.isEmpty ? started == nil ? 2 : 1 : 0, started ?? b.at)
    }
    return all.sorted { a, b in
      guard let x = places[a.id], let y = places[b.id] else { return false }
      if x.group != y.group { return x.group < y.group }
      return x.at != y.at ? x.at > y.at : a.id < b.id
    }
  }

  /// All of a computer's projects, as it sent them, except the ones with `newer` news: those stay as they are `now`, or stay away.
  public static func latest(_ all: [ProjectBoard], keeping newer: Set<String>, of now: [ProjectBoard]) -> [ProjectBoard] {
    all.filter { !newer.contains($0.id) } + now.filter { newer.contains($0.id) }
  }

  /// "1 needs you, 1 working", under its name on Home.
  public func inShort(now: Date = Date(), zone: TimeZone = .current) -> String {
    if waiting.isEmpty, let r = resting { return r.status(now: now, zone: zone) }
    func count(_ s: ProjectThread.State) -> Int { threads.filter { $0.state == s }.count }
    let w = waiting.count, on = count(.working)
    let parts = [w == 0 ? "" : "\(w) need\(w == 1 ? "s" : "") you", count(.review) == 0 ? "" : "\(count(.review)) ready for review", on > 0 ? "\(on) working" : lead.state == .working ? "Working" : ""].filter { !$0.isEmpty }
    return parts.isEmpty ? (threads.isEmpty ? "No threads yet" : "Nothing needs you") : parts.prefix(2).joined(separator: ", ")
  }

  /// "1 needs you", "2 to review", "3 working".
  public var tally: String? {
    let w = waiting.count, r = threads.filter { $0.state == .review }.count, on = threads.filter { $0.state == .working }.count
    if w > 0 { return "\(w) need\(w == 1 ? "s" : "") you" }
    if r > 0 { return "\(r) to review" }
    return on > 0 ? "\(on) working" : nil
  }

  /// A dot for each of its threads, what needs them first.
  public func dots(_ most: Int = 4) -> [ThreadLook.Style] { sorted.filter { $0.state != .done }.prefix(most).map { ThreadLook($0).style } }

  /// What the orchestrator told this thread last, if that's news to it.
  public func word(to thread: String, now: Date = Date()) -> Told? {
    told.last { $0.to == thread && now.timeIntervalSince($0.at) < 3600 }
  }
}

extension [ProjectBoard] {
  /// Everything that waits for them, in all projects, what waits longest first. What's ready to review comes after that.
  public var catchUp: [(board: ProjectBoard, thread: ProjectThread)] {
    let all = flatMap { b in b.waiting.map { (board: b, thread: $0) } }.sorted { ($0.thread.ask?.at ?? $0.thread.stoppedAt ?? $0.thread.at) < ($1.thread.ask?.at ?? $1.thread.stoppedAt ?? $1.thread.at) }
    return all + flatMap { b in b.sorted.filter { $0.state == .review }.map { (board: b, thread: $0) } }
  }

  /// "3 threads need you", "2 ready for review", "All working".
  public var status: String {
    let w = reduce(0) { $0 + $1.waiting.count }, r = reduce(0) { $0 + $1.threads.filter { $0.state == .review }.count }, on = reduce(0) { $0 + $1.threads.filter { $0.state == .working }.count }
    // A project can need them itself, and that isn't a thread.
    let own = first { $0.lead.state == .needs }
    if w > 0 { return own != nil ? (w == 1 ? "\(own!.name) needs you" : "\(w) need you") : w == 1 ? "1 thread needs you" : "\(w) threads need you" }
    if r > 0 { return "\(r) ready for review" }
    return on > 0 ? "\(on) thread\(on == 1 ? "" : "s") working" : "Nothing needs you"
  }

  public func thread(_ s: ProjectSpot) -> ProjectThread? { first { $0.id == s.project }?.thread(s.thread) }
}

// MARK: A question on the glasses

extension ProjectThread.Ask {
  /// One screenful of a question: words of it, some of its choices, or both.
  public struct Page: Sendable, Equatable {
    public var question: String?, options: Range<Int>, notes: Bool
    init(question: String? = nil, options: Range<Int> = 0..<0, notes: Bool = false) { self.question = question; self.options = options; self.notes = notes }
  }

  /// With its choices it's short enough to leave room for the thread's big picture above it.
  public var isShort: Bool {
    guard !late, tool == nil, pages.count == 1, pages[0].options.count == options.count else { return false }
    let notes = pages[0].notes ? self.notes : []
    let rows = options.indices.reduce(0) { sum, i in
      sum + 34 + 36 * Self.rows(options[i], best == i ? 23 : 31).count + (notes.indices.contains(i) && !notes[i].isEmpty ? 28 * Self.rows(notes[i], 38).count : 0)
    }
    return 36 * Self.rows(withoutLinks(text, pulls: true), 36).count + rows <= 250
  }

  /// Nothing of a question is cut off, because they can't answer what they can't read. Its choices come on a page of their own when
  /// there's no room for them, and what follows from each only when there's room for that too.
  public var pages: [Page] {
    // An address can be what it's about, so it's only made short.
    let q = withoutLinks(text, pulls: true), room = 376, long = Self.rows(q, 36), all = 0..<min(options.count, 4)
    let asks = 10 + (q.count > 80 ? 36 * long.count : 48 * Self.rows(q, 25).count)
    func height(_ i: Int, _ notes: Bool) -> Int {
      let wide = best == i ? 23 : 31, note = notes && self.notes.indices.contains(i) ? self.notes[i] : ""
      return 34 + 36 * Self.rows(options[i], wide).count + (note.isEmpty ? 0 : 28 * Self.rows(note, wide * 5 / 4).count)
    }
    func choices(_ notes: Bool) -> Int { all.reduce(0) { $0 + height($1, notes) } }
    let parts = stride(from: 0, to: long.count, by: 10).map { Page(question: long[$0..<min($0 + 10, long.count)].joined(separator: " ")) }
    if all.isEmpty || late { return parts }
    let notes = self.notes.contains { !$0.isEmpty }
    if notes, asks + choices(true) <= room { return [Page(question: q, options: all, notes: true)] }
    if asks + choices(false) <= room { return [Page(question: q, options: all)] }
    if notes, choices(true) <= room { return parts + [Page(options: all, notes: true)] }
    var out: [Page] = [], from = 0, used = 0
    for i in all {
      if i > from, used + height(i, false) > room { out.append(Page(options: from..<i)); (from, used) = (i, 0) }
      used += height(i, false)
    }
    return parts + out + [Page(options: from..<all.upperBound)]
  }

  /// About how the display breaks a text into lines of `wide` letters.
  static func rows(_ s: String, _ wide: Int) -> [String] {
    var out: [String] = []
    for w in s.split(whereSeparator: \.isWhitespace) {
      if let l = out.last, l.count + 1 + w.count <= wide { out[out.count - 1] = "\(l) \(w)" } else { out.append(String(w)) }
    }
    return out.isEmpty ? [""] : out
  }
}

// MARK: On the iPhone

extension ProjectBoard {
  /// One line of a conversation: what they or Claude said, or what one Claude told another.
  public enum Line: Sendable, Equatable {
    case said(ProjectThread.Said), told(Told)
    /// A few threads that it started at once.
    case started([Told])
    public var at: Date { switch self { case .said(let s): s.at; case .told(let t): t.at; case .started(let all): all.first?.at ?? .distantPast } }
  }

  /// All that was said in a thread, and between it and the others, in order. For the orchestrator that's the project's own conversation.
  /// A question that's still open has a card of its own next to it, so it isn't in here a second time.
  public func story(_ thread: String) -> [Line] {
    let t = self.thread(thread), asks = t?.ask.flatMap { $0.tool == nil ? $0.text : nil }, open = t?.said.lastIndex { !$0.you && $0.text == asks }
    let all = (t?.said ?? []).enumerated().filter { $0.offset != open }.map { Line.said($0.element) } + told.filter { $0.from == thread || $0.to == thread }.map(Line.told)
    let lines = all.enumerated().sorted { $0.element.at != $1.element.at ? $0.element.at < $1.element.at : $0.offset < $1.offset }.map(\.element)
    guard thread == Self.lead else { return lines }
    // The first thing it told a thread, right when that began, is what started it.
    var known: Set<String> = [], out: [Line] = []
    for l in lines {
      guard case .told(let t) = l, t.from == Self.lead, known.insert(t.to).inserted, let to = self.thread(t.to), abs(to.since.timeIntervalSince(t.at)) < 120 else { out.append(l); continue }
      if case .started(let before) = out.last { out[out.count - 1] = .started(before + [t]) } else { out.append(.started([t])) }
    }
    // One alone says more with its own words.
    return out.map { if case .started(let all) = $0, all.count == 1 { .told(all[0]) } else { $0 } }
  }

  /// Everything its threads made, and their pull requests, the newest first.
  public var files: [(thread: ProjectThread, made: ProjectThread.Made)] {
    ([lead] + threads).flatMap { t -> [(thread: ProjectThread, made: ProjectThread.Made)] in
      t.made.map { (t, $0) } + (t.pull.map { p in [(t, ProjectThread.Made(kind: .link, title: "Pull request \(p.number)", url: p.url, at: t.at))] } ?? [])
    }.sorted { $0.made.at > $1.made.at }
  }
}

/// Where the star and the threads around it go on the iPhone. Across is a part of the width, and down is in points.
public struct Orbit: Sendable, Equatable {
  public struct Spot: Sendable, Equatable { public var x: Double, y: Double }
  public var height: Double, star: Spot, threads: [Spot]
  /// More than this don't fit around it.
  public static let most = 6

  public init(_ n: Int) {
    func at(_ p: (Double, Double)...) -> [Spot] { p.map { Spot(x: $0.0, y: $0.1) } }
    switch n {
    case ...0: (height, star, threads) = (180, Spot(x: 0.5, y: 90), [])
    case 1: (height, star, threads) = (290, Spot(x: 0.5, y: 80), at((0.5, 205)))
    case 2: (height, star, threads) = (240, Spot(x: 0.5, y: 100), at((0.19, 120), (0.81, 120)))
    case 3: (height, star, threads) = (330, Spot(x: 0.5, y: 130), at((0.19, 76), (0.81, 76), (0.5, 248)))
    case 4: (height, star, threads) = (330, Spot(x: 0.5, y: 168), at((0.2, 84), (0.8, 88), (0.2, 250), (0.8, 246)))
    case 5: (height, star, threads) = (424, Spot(x: 0.5, y: 200), at((0.2, 84), (0.8, 88), (0.17, 232), (0.83, 228), (0.5, 344)))
    default: (height, star, threads) = (444, Spot(x: 0.5, y: 212), at((0.2, 84), (0.8, 84), (0.17, 226), (0.83, 226), (0.27, 364), (0.73, 364)))
    }
  }

  /// Its name goes above it, because its line comes from right below.
  public func namedAbove(_ i: Int) -> Bool { star.y - threads[i].y > 70 }
}

extension Art {
  /// One circle alone, with room around it for its light. The circle is `size` across, and the picture is `Art.room` times that.
  public static func alone(_ look: ThreadLook, size: Double) -> Art {
    let w = size * room
    return Art(width: w, height: w, node(look, x: w / 2, y: w / 2, size: size))
  }
  public static let room = 1.34
}

/// How long ago, as short as it can be: "now", "4 min", "2 h", "yesterday", "Mon", "Jun 3".
public func ago(_ d: Date, now: Date = Date(), zone: TimeZone = .current) -> String {
  let s = now.timeIntervalSince(d)
  if s < 60 { return "now" }
  if s < 3600 { return "\(Int(s / 60)) min" }
  var cal = Calendar(identifier: .gregorian)
  cal.timeZone = zone
  if cal.isDate(d, inSameDayAs: now) || s < 6 * 3600 { return "\(Int(s / 3600)) h" }
  if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(d, inSameDayAs: y) { return "yesterday" }
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.timeZone = zone
  f.dateFormat = s < 6 * 86400 ? "EEE" : "MMM d"
  return f.string(from: d)
}

/// Words for a small screen: without Markdown, and with addresses made short, because nobody reads or opens them there. A pull request
/// that has its own card beside them is left out, and with `pulls` it's called by its number.
public func withoutLinks(_ s: String, pulls: Bool = false) -> String {
  var t = plainInline(s.replacing(/!?\[([^\]]*)\]\([^)]*\)/) { String($0.1) })
  guard t.contains("://") else { return t }
  // With what comes after it, such as a comment on it, but not the end of the sentence.
  let pull = /https:\/\/github\.com\/[\w.\-]+\/[\w.\-]+\/pull\/(\d+)(?:[\/?#][\w\-.\/=&%#?+~]*[\w\-\/=&%#+~]|\/)?/
  if pulls { t = t.replacing(pull) { "pull request \($0.1)" } } else {
    let gone = t.replacing(/\s*[(<]?https:\/\/github\.com\/[\w.\-]+\/[\w.\-]+\/pull\/\d+(?:[\/?#][\w\-.\/=&%#?+~]*[\w\-\/=&%#+~]|\/)?[)>]?/, with: "")
    // "Have a look: " with nothing after it.
    if gone != t { t = gone.replacing(/\s*[:,]\s*(?=$|\n)/, with: ".").replacing(/:\s*(?=[.!?])/, with: "") }
  }
  t = t.replacing(/https?:\/\/[^\s)>\]—–“”]*[^\s)>\].,;:!?—–“”]/) { m in
    let url = String(m.0), all = URLComponents(string: url), parts = (all?.path ?? "").split(separator: "/")
    guard let name = domainOf(url) else { return "a link" }
    let host = name + (all?.port.map { ":\($0)" } ?? ""), more = all?.query != nil ? "?…" : all?.fragment != nil ? "#…" : ""
    return (parts.isEmpty ? host : parts.count == 1 ? "\(host)/\(parts[0])" : "\(host)/…/\(parts.last!)") + more
  }
  return t.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The first rows of something long, for a card. Nil when all of it fits.
public func opening(of text: String, rows: Int = 10, wide: Int = 38) -> String? {
  var left = rows, out: [Substring] = []
  let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
  // A line or two more take less room than a button that shows them.
  if lines.reduce(0, { $0 + max(1, ($1.count + wide - 1) / wide) }) <= rows + 2 { return nil }
  for l in lines where left > 0 {
    out.append(l.prefix(left * wide))
    left -= max(1, (l.count + wide - 1) / wide)
  }
  return out.joined(separator: "\n")
}
