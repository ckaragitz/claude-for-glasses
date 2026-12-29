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
    if w > 0 { return w == 1 ? "1 thread needs you" : "\(w) threads need you" }
    if r > 0 { return "\(r) ready for review" }
    return on > 0 ? "\(on) thread\(on == 1 ? "" : "s") working" : "Nothing needs you"
  }

  public func thread(_ s: ProjectSpot) -> ProjectThread? { first { $0.id == s.project }?.thread(s.thread) }
}

// MARK: On the iPhone

extension ProjectBoard {
  /// One line of a conversation: what they or Claude said, or what one Claude told another.
  public enum Line: Sendable, Equatable {
    case said(ProjectThread.Said), told(Told)
    public var at: Date { switch self { case .said(let s): s.at; case .told(let t): t.at } }
  }

  /// All that was said in a thread, and between it and the others, in order. For the orchestrator that's the project's own conversation.
  public func story(_ thread: String) -> [Line] {
    let all = (self.thread(thread)?.said ?? []).map(Line.said) + told.filter { $0.from == thread || $0.to == thread }.map(Line.told)
    return all.enumerated().sorted { $0.element.at != $1.element.at ? $0.element.at < $1.element.at : $0.offset < $1.offset }.map(\.element)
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
    case 4: (height, star, threads) = (310, Spot(x: 0.5, y: 150), at((0.2, 72), (0.8, 78), (0.2, 232), (0.8, 226)))
    case 5: (height, star, threads) = (410, Spot(x: 0.5, y: 185), at((0.19, 72), (0.81, 76), (0.17, 218), (0.83, 214), (0.5, 328)))
    default: (height, star, threads) = (430, Spot(x: 0.5, y: 200), at((0.2, 66), (0.8, 66), (0.17, 206), (0.83, 206), (0.27, 348), (0.73, 348)))
    }
  }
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
