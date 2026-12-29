import Foundation

/// How a computer that didn't answer is tried again. The pauses get longer each time, to save battery.
/// While the wearer has the app open they're never more than a few seconds, so they see soon that their Mac is back.
public enum Retry {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var open = false
  /// What began while the app wasn't in front and may take long. Opening the app cuts it short.
  nonisolated(unsafe) private static var slow: [UUID: @Sendable () -> Void] = [:]

  /// Whether the app is open in front of them.
  public static var looking: Bool {
    get { lock.withLock { open } }
    set {
      let cut: [@Sendable () -> Void] = lock.withLock {
        open = newValue
        guard newValue else { return [] }
        defer { slow = [:] }
        return Array(slow.values)
      }
      for stop in cut { stop() }
    }
  }

  /// Does `work`, and cancels it as soon as they're looking.
  private static func untilLooking<T: Sendable>(_ work: @escaping @Sendable () async -> T) async -> T {
    let id = UUID(), task = Task { await work() }
    let already = lock.withLock {
      if !open { slow[id] = { task.cancel() } }
      return open
    }
    if already { task.cancel() }
    defer { lock.withLock { slow[id] = nil } }
    return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
  }

  /// Asks whether a computer is there. `check` gets the seconds it may take, and `failed` says whether the last one found nobody.
  /// In a pocket the connection can be slow and start from nothing each time, and nobody's waiting for it.
  static func reaches(failed: Bool, _ check: @escaping @Sendable (Double) async -> Bool) async -> Bool {
    if !looking, await untilLooking({ await check(20) }) { return true }
    return looking && !Task.isCancelled ? await check(failed ? 10 : 5) : false
  }

  /// Waits for `pause`, or only until `soon` has passed while they're looking. That also cuts short a long pause that began before
  /// they opened the app. Returns whether it waited all of it. If not, the next pause shouldn't be longer yet.
  static func wait(_ pause: UInt64, soon: UInt64 = 3_000_000_000) async -> Bool {
    let began = ContinuousClock.now, whole = Duration.nanoseconds(Int64(pause))
    // One long sleep and not many short ones: with the phone in a pocket, each time it wakes up costs battery.
    if !looking { await untilLooking { _ = try? await Task.sleep(for: whole) } }
    let left = min(whole, .nanoseconds(Int64(soon))) - (ContinuousClock.now - began)
    if left > .zero { try? await Task.sleep(for: left) }
    return ContinuousClock.now - began >= whole
  }
}
