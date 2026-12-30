import XCTest
@testable import ClaudeKit

final class HeadStartTests: XCTestCase {
  private func soon(_ what: String, _ yes: () -> Bool) async throws {
    for _ in 0..<500 where !yes() { try await Task.sleep(for: .milliseconds(10)) }
    XCTAssertTrue(yes(), what)
  }

  /// What came in before anyone looked is all still there, and what it cost is known right away.
  func testTheAnswerWaits() async throws {
    let cost = LockedBox(0.0)
    let head = HeadStart("What time is it", spent: { cost.value += $0 }) {
      AsyncStream { c in
        c.yield(.phase(.thinking, "Thinking"))
        c.yield(.text("Half past "))
        c.yield(.text("five."))
        c.yield(.spent(0.02))
        c.yield(.done(stopReason: "end_turn", elapsedMs: 1))
        c.finish()
      }
    }
    try await soon("the cost came in") { cost.value == 0.02 }
    var got: [HudEvent] = []
    for await e in head.answer { got.append(e) }
    XCTAssertEqual(got, [.phase(.thinking, "Thinking"), .text("Half past "), .text("five."), .done(stopReason: "end_turn", elapsedMs: 1)])
  }

  /// Claude stops working on it when it's dropped, and also when it's no longer wanted once it's being shown.
  func testStopsWhenDropped() async throws {
    for shown in [false, true] {
      let began = LockedBox(false), stopped = LockedBox(false)
      let head = HeadStart("What's the weather") {
        AsyncStream { c in
          c.onTermination = { _ in stopped.value = true }
          c.yield(.phase(.thinking, "Thinking"))
          began.value = true
        }
      }
      try await soon("it began") { began.value }
      if shown {
        let reader = Task { for await _ in head.answer {} }
        reader.cancel()
        await reader.value
      } else { head.drop() }
      try await soon("it stopped") { stopped.value }
      // Whoever still waits for it isn't left hanging.
      for await _ in head.answer {}
    }
  }

  func testOnlyForTheSameWords() {
    let head = HeadStart("what's the weather in rome") { AsyncStream { $0.finish() } }
    for same in ["what's the weather in rome", "What’s the weather in Rome?", " What's the weather, in Rome. "] { XCTAssertTrue(head.fits(same), same) }
    for other in ["what's the weather in rome tomorrow", "what's the weather in", "what's the weather in Rouen", ""] { XCTAssertFalse(head.fits(other), other) }
  }
}
