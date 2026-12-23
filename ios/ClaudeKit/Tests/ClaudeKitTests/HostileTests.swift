import XCTest
@testable import ClaudeKit

/// Unlucky input that used to lose something.
final class HostileTests: XCTestCase {
  /// Rows the display would need, as roughly as it wraps.
  private func rows(_ page: [MDBlock]) -> Int {
    page.reduce(0) { n, b in
      switch b {
      case .paragraph(let s), .bullet(let s), .numbered(_, let s): n + max(1, (s.reduce(0) { $0 + columns($1) } + 39) / 40)
      case .heading: n + 2
      case .code(let s, _, _): n + s.split(separator: "\n").count + 2
      }
    }
  }

  func testNoPageIsTallerThanTheDisplayAndNothingIsLost() {
    let words = Array(repeating: "alpha bravo charlie delta echo", count: 30).joined(separator: " ")
    for text in [(1...15).map { "- item\($0)" }.joined(separator: "\n"), (1...12).map { "\($0). step\($0)" }.joined(separator: "\n"), "- " + words, "1. " + words, words,
                 String(repeating: "これは長い日本語の文章です。", count: 40)] {
      let pages = paginate(parseMarkdown(text), budget: 320, fit: .regular)
      for p in pages { XCTAssertLessThanOrEqual(rows(p), 11, text.prefix(20).description) }
      let all = pages.flatMap { $0 }.map { b in switch b { case .paragraph(let s), .bullet(let s), .numbered(_, let s), .heading(let s), .code(let s, _, _): s } }.joined(separator: " ")
      for w in ["item4", "item15", "step12", "echo"] where text.contains(w) { XCTAssertTrue(all.contains(w), w) }
      XCTAssertGreaterThanOrEqual(all.filter { !$0.isWhitespace }.count + 60, text.filter { !$0.isWhitespace }.count)
    }
  }

  func testBoldAcrossPagesIsClosedOnEach() {
    let long = "**" + Array(repeating: "Bring the signed form with you.", count: 30).joined(separator: " ") + "**"
    let pages = paginate(parseMarkdown(long), budget: 320, fit: .regular)
    XCTAssertGreaterThan(pages.count, 1)
    for p in pages { for case .paragraph(let s) in p { XCTAssertEqual(s.components(separatedBy: "**").count % 2, 1, s) } }
  }

  /// A card that comes back after a failed send gets its own full wait.
  func testAnOldClockNeverSettlesANewCard() async {
    let s = RunState()
    async let first = s.waitForDecision("a", timeout: 0.4)
    try? await Task.sleep(nanoseconds: 200_000_000)
    await s.decide("a", allow: true)
    let one = await first
    XCTAssertEqual(one, true)
    _ = await s.reopenDecision("a")
    async let second = s.waitForDecision("a", timeout: 5)
    try? await Task.sleep(nanoseconds: 400_000_000)
    await s.decide("a", allow: true)
    let two = await second
    XCTAssertEqual(two, true)
  }

  func testAFollowUpAtTheLimitIsKeptOnce() async {
    let s = RunState()
    await s.hold("make it blue")
    let a = await s.takeHeld(), b = await s.takeHeld()
    XCTAssertEqual(a, "make it blue")
    XCTAssertNil(b)
  }

  func testAnApprovalNamesTheAppAndTheStepOnce() {
    let t = "mcp__google_calendar__create_recurring_event"
    XCTAssertEqual(approvalAction(t), "Use Google Calendar")
    XCTAssertEqual(toolStep(t), "Create recurring event")
    XCTAssertEqual(approvalAction("mcp__claude_ai_Slack__send_message"), "Use Slack")
    XCTAssertEqual(fullAction("Run a command", tool: "bash"), "Run a command")
    XCTAssertEqual(fullAction(approvalAction(t), tool: t), "Use Google Calendar: Create recurring event")
  }

  func testAnApprovalTooLongToShowSaysSo() {
    XCTAssertNil(missing("ls"))
    XCTAssertNotNil(missing("ls\n… and 40 more characters, not shown"))
    XCTAssertNotNil(missing(nil))
  }
}
