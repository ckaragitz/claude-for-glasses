import Foundation

/// "Claude…", and then they wait for a sign that it was heard. The glasses often write the name as a word like it, and only once the sentence is
/// over it's sure that nothing follows. That takes them a while, so half a second without another word is enough for the sign.
public struct NamePause: Sendable {
  /// How long nothing may follow until the listening screen comes up.
  public static let sign: TimeInterval = 0.5
  /// By now they've seen it. Whatever comes next is for Claude, also when it doesn't start like a request.
  static let seen: TimeInterval = 1

  private var name: String?
  private var since: TimeInterval = 0
  /// How long they waited after the name. Nil until another word comes.
  private var waited: TimeInterval?

  public init() {}

  /// What they've said so far in this sentence.
  public mutating func hear(_ text: String, learned: [String] = [], at now: TimeInterval) {
    if VoiceRouter.soundsLikeName(VoiceRouter.withName(text, learned)) {
      if name == nil || waited != nil { since = now }
      name = VoiceRouter.plain(text)
      waited = nil
    } else if following(text) != nil {
      if waited == nil { waited = now - since }
    } else {
      // Now it's written as something else.
      self = NamePause()
    }
  }

  /// Only the name until now.
  public var alone: Bool { name != nil && waited == nil }

  /// It's too early to tell whether they're talking to Claude: "cloud how" can become "how long" or "however".
  public func undecided(_ text: String) -> Bool { alone || following(text).map { $0.split(separator: " ").count < 2 } == true }

  /// What they said to Claude after the pause. Nil when there wasn't one, or when it's about Claude.
  public func request(_ text: String, projects: [String] = []) -> String? {
    guard let waited, waited >= Self.seen, let rest = following(text) else { return nil }
    return VoiceRouter.addressed("Claude, " + rest, projects: projects)
  }

  private func following(_ text: String) -> String? {
    guard let name else { return nil }
    // The name as it was written, whatever it was.
    let marked = VoiceRouter.withName(text, [name])
    guard let r = marked.range(of: #"^\s*(?:(?:um|uh|er|hmm|so|oh|well|ok|okay|yo|hey|hi|hello)[,.!]?\s+)*cloud[\s,.!?:]+(?=\S)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
    return String(marked[r.upperBound...])
  }
}
