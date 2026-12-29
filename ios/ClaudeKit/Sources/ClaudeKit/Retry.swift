import Foundation

/// The pause before a computer that didn't answer is tried again. It gets longer each time, to save battery.
/// While the wearer has the app open it's never more than a few seconds, so they see soon that their Mac is back.
public enum Retry {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var open = false
  /// The pauses that began while the app wasn't in front. Opening it wakes them.
  nonisolated(unsafe) private static var asleep: [UUID: Task<Void, Never>] = [:]

  /// Whether the app is open in front of them.
  public static var looking: Bool {
    get { lock.withLock { open } }
    set {
      let wake: [Task<Void, Never>] = lock.withLock {
        open = newValue
        guard newValue else { return [] }
        defer { asleep = [:] }
        return Array(asleep.values)
      }
      for nap in wake { nap.cancel() }
    }
  }

  /// How many seconds a computer gets to answer. In a pocket the connection can be slow and start from nothing each time, and nobody's
  /// waiting for it.
  static var patience: Double { looking ? 5 : 20 }

  /// Waits for `pause`, or only until `soon` has passed while they're looking. That also cuts short a long pause that began before
  /// they opened the app. Returns whether it waited all of it. If not, the next pause shouldn't be longer yet.
  static func wait(_ pause: UInt64, soon: UInt64 = 3_000_000_000) async -> Bool {
    let began = ContinuousClock.now, whole = Duration.nanoseconds(Int64(pause))
    // One long sleep and not many short ones: with the phone in a pocket, each time it wakes up costs battery.
    let id = UUID(), nap = Task { _ = try? await Task.sleep(for: whole) }
    lock.withLock {
      if open { nap.cancel() } else { asleep[id] = nap }
    }
    await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
    lock.withLock { asleep[id] = nil }
    let left = min(whole, .nanoseconds(Int64(soon))) - (ContinuousClock.now - began)
    if left > .zero { try? await Task.sleep(for: left) }
    return ContinuousClock.now - began >= whole
  }
}
