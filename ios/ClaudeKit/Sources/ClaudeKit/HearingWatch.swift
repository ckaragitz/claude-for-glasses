import Foundation

/// Whether the glasses really listen, from a look every two seconds. They can stop without a word about it, or hang while they start or stop,
/// and the display would go on saying "Say “Claude, …”" to a microphone that's off.
public struct HearingWatch: Sendable {
  /// How it is with the glasses' speech right now.
  public enum Speech: Sendable, Equatable {
    case hears
    /// It's on and it's being started again now and then, but nothing comes in. Something else may have the microphone.
    case silent
    case off
    /// It's starting or stopping, or it's on and nobody looks after it any more.
    case stuck
  }

  public enum Step: Sendable, Equatable {
    case nothing, start
    /// Take it off the glasses, and put on a new one.
    case replace
  }

  /// False once nothing has been heard for a while, so nobody is asked to say "Claude" then.
  public private(set) var works = true
  private var since: TimeInterval?
  /// Only this counts as hanging. Being off or silent for a while first doesn't.
  private var stuckSince: TimeInterval?
  /// Replacing it again and again wouldn't help either.
  private var notBefore: TimeInterval = 0
  /// Starting takes three seconds when it goes wrong the first time. So this is past that.
  static let patience: TimeInterval = 8

  public init() {}

  /// `wanted` is false when it's off for a reason, like a call.
  public mutating func look(_ speech: Speech, wanted: Bool, at now: TimeInterval) -> Step {
    guard wanted, speech != .hears else {
      self = HearingWatch()
      return .nothing
    }
    let began = since ?? now, deaf = now - began
    since = began
    if deaf >= 5 { works = false }
    guard speech == .stuck else {
      stuckSince = nil
      // It's off for a moment each time it's started again, so only when it still is at the next look.
      return speech == .off && deaf > 0 ? .start : .nothing
    }
    let from = stuckSince ?? now
    stuckSince = from
    guard now - from >= Self.patience, now >= notBefore else { return .nothing }
    notBefore = now + 30
    return .replace
  }
}
