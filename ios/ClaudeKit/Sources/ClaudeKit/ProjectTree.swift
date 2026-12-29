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
