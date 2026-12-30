import Foundation

/// A question that's on its way to Claude while the glasses still wait for the wearer to go on. When they don't, the answer is there that much
/// sooner. When they do, it's dropped, and the whole question goes out instead.
public final class HeadStart: Sendable {
  /// How long they have to be quiet. The answer takes about another second, and the question counts after two.
  public static let pause: TimeInterval = 1

  public let question: String
  /// Everything that has come in so far, and what's still to come.
  public let answer: AsyncStream<HudEvent>
  private let pump: Task<Void, Never>

  /// `spent` hears right away what it costs, because that's billed also when the answer is dropped.
  public init(_ question: String, spent: @escaping @Sendable (Double) -> Void = { _ in }, ask: @escaping @Sendable () async -> AsyncStream<HudEvent>) {
    let (stream, out) = AsyncStream<HudEvent>.makeStream()
    let pump = Task {
      defer { out.finish() }
      guard !Task.isCancelled else { return }
      for await e in await ask() {
        if case .spent(let d) = e { spent(d) } else { out.yield(e) }
      }
    }
    out.onTermination = { _ in pump.cancel() }
    self.question = question
    self.pump = pump
    answer = stream
  }

  /// The same words. Punctuation and capitals can still change once the glasses call the sentence over.
  public func fits(_ said: String) -> Bool { Self.words(said) == Self.words(question) }

  private static func words(_ s: String) -> [Substring] { s.lowercased().split { !$0.isLetter && !$0.isNumber } }

  /// They went on, or closed the listening screen.
  public func drop() { pump.cancel() }
}
