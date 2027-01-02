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

  /// Their computer holds its web searches until it hears that the question counts.
  func testTheirComputerHearsThatItCounts() async throws {
    let mac = MacChat(computers: [try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token))], key: nil)
    let wrote = LockedBox("")
    let head = HeadStart("search for the news") { mac.ask("search for the news", photo: nil, context: nil, sure: $0) }
    let reader = Task { for await e in head.answer { if case .text(let t) = e { wrote.value += t } } }
    try await Task.sleep(for: .milliseconds(600))
    XCTAssertEqual(wrote.value, "", "it waits")
    head.take()
    await reader.value
    XCTAssertTrue(wrote.value.contains("search for the news"), wrote.value)
    // One that counts from the start has nothing to wait for.
    var text = ""
    for await e in mac.ask("search for the weather", photo: nil, context: nil) { if case .text(let t) = e { text += t } }
    XCTAssertTrue(text.contains("search for the weather"), text)
  }

  /// They went on right after it counted. By then it may have been answered.
  func testOneThatsTakenBackIsForgotten() async throws {
    let mac = MacChat(computers: [try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token))], key: nil)
    func heard(_ q: String) async -> String {
      var text = ""
      for await e in mac.ask(q, photo: nil, context: nil) { if case .text(let t) = e { text += t } }
      return text
    }
    _ = await heard("capital of France")
    _ = await heard("how many live there")
    await mac.takeBack()
    await mac.takeBack()
    let text = await heard("how many live there in summer")
    XCTAssertTrue(text.contains("Heard 1 before"), text)
  }

  func testTheKeyForgetsADroppedOneToo() async throws {
    let engine = ChatEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()))
    for counts in [false, true] {
      var done = false
      for await e in engine.ask("How tall is it?", photo: nil, context: nil, sure: { counts }) { if case .done = e { done = true } }
      XCTAssertTrue(done)
      let kept = await engine.messages
      XCTAssertEqual(kept.count, counts ? 2 : 0)
    }
    // They went on after all, when it was answered already.
    await engine.takeBack()
    var kept = await engine.messages
    XCTAssertEqual(kept.count, 0)
    // Only that one. What came before it stays.
    for _ in 0..<2 { for await _ in engine.ask("How tall is it?", photo: nil, context: nil) {} }
    for _ in 0..<2 { await engine.takeBack() }
    kept = await engine.messages
    XCTAssertEqual(kept.count, 2)
    // Claude's API can't hold a search, so what needs one isn't asked before it counts.
    for await e in engine.ask("Will it rain?", photo: nil, context: nil, sure: { false }) { XCTFail("\(e)") }
    // Nothing is owed for whole answers: they've said what they cost.
    let owed = await engine.takeOwed()
    XCTAssertEqual(owed, 0)
  }

  func testOnlyForTheSameQuestion() {
    func fits(_ asked: String, _ said: String) -> Bool { HeadStart(asked) { _ in AsyncStream { $0.finish() } }.fits(said) }
    for same in ["what's the weather in rome", "What’s the weather in Rome?", " What's the weather, in Rome. ", "what is the weather in rome", "So, what's the weather in Rome, please", "um what's the uh weather in Rome"] {
      XCTAssertTrue(fits("what's the weather in rome", same), same)
    }
    for other in ["what's the weather in rome tomorrow", "what's the weather in", "what's the weather in Rouen", "what was the weather in Rome", "what's the weather not in Rome", ""] {
      XCTAssertFalse(fits("what's the weather in rome", other), other)
    }
    // What's left out here would change the question.
    for (a, b) in [("what is C", "What is C++?"), ("what's 5 + 3", "What's 5 - 3?"), ("is $20 a lot", "Is €20 a lot?"), ("what's 5 times 3", "What's .5 times 3?"), ("what's 15 times 3", "What's 1.5 times 3?"), ("what is 5", "What is 5!"),
                   ("how do you say", "How do you say please?"), ("how do you say in Spanish", "how do you say please in Spanish"), ("how do you translate", "how do you translate please"), ("is it safe", "is it not safe"), ("can I eat this", "can't I eat this"), ("", "")] {
      XCTAssertFalse(fits(a, b), b)
    }
  }
}
