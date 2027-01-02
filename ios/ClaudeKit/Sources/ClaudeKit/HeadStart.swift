import Foundation

/// A question that's on its way to Claude while the glasses still wait for the wearer to go on. When they don't, the answer is there that much
/// sooner. When they do, it's dropped as if it was never asked, and the whole question goes out instead.
public final class HeadStart: Sendable {
  public let question: String
  /// Everything that has come in so far, and what's still to come. For whoever takes it.
  public let answer: AsyncStream<HudEvent>
  private let decide: AsyncStream<Bool>.Continuation
  private let pump: Task<Void, Never>

  /// `ask` gets to know whether it counts, once that's known. `spent` hears what it cost when it was dropped, because that's billed anyway.
  public init(_ question: String, spent: @escaping @Sendable (Double) -> Void = { _ in },
              ask: @escaping @Sendable (_ sure: @escaping @Sendable () async -> Bool) async -> AsyncStream<HudEvent>) {
    let (answer, out) = AsyncStream<HudEvent>.makeStream()
    let (decision, decide) = AsyncStream<Bool>.makeStream()
    let verdict = Task<Bool, Never> {
      for await taken in decision { return taken }
      return false
    }
    let pump = Task<Void, Never> {
      defer { out.finish() }
      guard !Task.isCancelled else { return }
      for await e in await ask({ await verdict.value }) {
        // Not before it's taken: this one may bring the day to its limit, and it was asked before that.
        if case .spent(let d) = e, await !verdict.value { spent(d) } else { out.yield(e) }
      }
    }
    out.onTermination = { _ in pump.cancel() }
    self.question = question
    self.answer = answer
    self.decide = decide
    self.pump = pump
  }

  /// The same question. Capitals and the marks at the end of a word can still change once the glasses call the sentence over, and a "please"
  /// more or less asks nothing else. Every other word counts: an answer that's thrown away costs a second, and a wrong one is wrong.
  public func fits(_ said: String) -> Bool {
    let now = Self.meaning(said)
    return !now.isEmpty && now == Self.meaning(question)
  }

  private static func meaning(_ s: String) -> [Substring] {
    var words = s.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").split(whereSeparator: \.isWhitespace).map { said -> Substring in
      var word = said
      // "5!" is another number than 5.
      let marks = said.contains(where: \.isNumber) ? ".,?;:…" : ".,?!;:…"
      while let last = word.last, marks.contains(last) { word.removeLast() }
      return word
    }.filter { !["", "um", "uh"].contains($0) }
    while words.count > 1, let first = words.first, ["hey", "ok", "okay", "so", "well", "oh", "please"].contains(first) { words.removeFirst() }
    // "How do you say please" is about the word.
    if words.count > 2, words.last == "please", !words.contains(where: { ["say", "spell", "write", "type", "pronounce", "translate", "sign", "word"].contains($0) }) { words.removeLast() }
    return words.flatMap { word -> [Substring] in
      for (short, whole) in [("what's", "what"), ("who's", "who"), ("where's", "where"), ("how's", "how"), ("when's", "when"), ("it's", "it"), ("that's", "that")] where word == short { return [Substring(whole), "is"] }
      return [word]
    }
  }

  /// They were done, so this is the question.
  public func take() {
    decide.yield(true)
    decide.finish()
  }

  /// They went on, or closed the listening screen.
  public func drop() {
    decide.finish()
    pump.cancel()
  }
}
