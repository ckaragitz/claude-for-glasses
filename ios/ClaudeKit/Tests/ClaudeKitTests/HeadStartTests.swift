import XCTest
@testable import ClaudeKit

final class HeadStartTests: XCTestCase {
  private func soon(_ what: String, _ yes: () -> Bool) async throws {
    for _ in 0..<500 where !yes() { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(yes(), what)
  }

  private static func answered() -> AsyncStream<HudEvent> {
    AsyncStream { c in
      for e in [HudEvent.phase(.thinking, "Thinking"), .text("Half past "), .text("five."), .spent(0.02), .done(stopReason: "end_turn", elapsedMs: 1)] { c.yield(e) }
      c.finish()
    }
  }

  /// What came in before it's taken is all still there. What it cost comes with it, and isn't counted before that.
  func testTheAnswerWaits() async {
    let dropped = LockedBox(0.0)
    let head = HeadStart("What time is it", spent: { dropped.value += $0 }) { _ in Self.answered() }
    try? await Task.sleep(for: .milliseconds(100))
    head.take()
    var got: [HudEvent] = []
    for await e in head.answer { got.append(e) }
    XCTAssertEqual(got, [.phase(.thinking, "Thinking"), .text("Half past "), .text("five."), .spent(0.02), .done(stopReason: "end_turn", elapsedMs: 1)])
    XCTAssertEqual(dropped.value, 0)
  }

  /// It's billed, whatever happens to the answer.
  func testADroppedOneStillCosts() async throws {
    let dropped = LockedBox(0.0)
    let head = HeadStart("What time is it", spent: { dropped.value += $0 }) { _ in Self.answered() }
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(dropped.value, 0)
    head.drop()
    try await soon("the cost came in") { dropped.value == 0.02 }
  }

  /// Claude stops working on it when it's dropped, and also when it's no longer wanted once it's being shown.
  func testStopsWhenDropped() async throws {
    for shown in [false, true] {
      let began = LockedBox(false), stopped = LockedBox(false)
      let head = HeadStart("What's the weather") { _ in
        AsyncStream { c in
          c.onTermination = { _ in stopped.value = true }
          c.yield(.phase(.thinking, "Thinking"))
          began.value = true
        }
      }
      try await soon("it began") { began.value }
      if shown {
        head.take()
        let reader = Task { for await _ in head.answer {} }
        reader.cancel()
        await reader.value
      } else { head.drop() }
      try await soon("it stopped") { stopped.value }
      // Whoever still waits for it isn't left hanging.
      for await _ in head.answer {}
    }
  }

  /// One that's dropped was never asked. That's also so when its answer was complete by then.
  func testOnlyWhatsTakenIsInTheConversation() async throws {
    let mac = MacChat(computers: [try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token))], key: nil)
    for (question, taken) in [("capital of France", false), ("capital of France and Spain", true), ("and Italy", true)] {
      let sure = LockedBox<Bool?>(nil)
      let head = HeadStart(question) { counts in
        mac.ask(question, photo: nil, context: nil, sure: {
          sure.value = false
          let yes = await counts()
          sure.value = yes
          return yes
        })
      }
      // The whole answer is there, and it waits to hear whether it counts.
      try await soon("it was answered") { sure.value != nil }
      taken ? head.take() : head.drop()
      var text = ""
      for await e in head.answer { if case .text(let t) = e { text += t } }
      XCTAssertEqual(sure.value, taken, question)
      if taken { XCTAssertTrue(text.contains("Heard \(question == "and Italy" ? 1 : 0) before"), text) }
    }
  }

  func testTheKeyForgetsADroppedOneToo() async throws {
    let engine = ChatEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()))
    for counts in [false, true] {
      var done = false
      for await e in engine.ask("Will it rain?", photo: nil, context: nil, sure: { counts }) { if case .done = e { done = true } }
      XCTAssertTrue(done)
      let kept = await engine.messages
      XCTAssertEqual(kept.count, counts ? 2 : 0)
    }
    // Nothing is owed for whole answers: they've said what they cost.
    let owed = await engine.takeOwed()
    XCTAssertEqual(owed, 0)
  }

  func testOnlyForTheSameWords() {
    let head = HeadStart("what's the weather in rome") { _ in AsyncStream { $0.finish() } }
    for same in ["what's the weather in rome", "What’s the weather in Rome?", " What's the weather, in Rome. "] { XCTAssertTrue(head.fits(same), same) }
    for other in ["what's the weather in rome tomorrow", "what's the weather in", "what's the weather in Rouen", ""] { XCTAssertFalse(head.fits(other), other) }
    // What's left out here would change the question.
    for (a, b) in [("what is C", "What is C++?"), ("what's 5 + 3", "What's 5 - 3?"), ("is $20 a lot", "Is €20 a lot?"), ("what's 5 times 3", "What's .5 times 3?"), ("what's 15 times 3", "What's 1.5 times 3?"), ("what is 5", "What is 5!")] {
      XCTAssertFalse(HeadStart(a) { _ in AsyncStream { $0.finish() } }.fits(b), b)
    }
  }
}
