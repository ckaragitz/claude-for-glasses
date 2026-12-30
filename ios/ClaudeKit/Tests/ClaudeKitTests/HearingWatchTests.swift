import XCTest
@testable import ClaudeKit

final class HearingWatchTests: XCTestCase {
  /// A look every two seconds, with what came of each.
  private func looks(_ speech: [HearingWatch.Speech], wanted: Bool = true, _ w: inout HearingWatch, from: TimeInterval = 100) -> [HearingWatch.Step] {
    speech.enumerated().map { w.look($0.element, wanted: wanted, at: from + 2 * Double($0.offset)) }
  }

  func testStartsAgain() {
    var w = HearingWatch()
    // It's off for a moment every 45 seconds. That's how it goes on listening.
    XCTAssertEqual(looks([.hears, .off, .hears, .stuck, .hears], &w), Array(repeating: .nothing, count: 5))
    XCTAssertTrue(w.works)
    // After a photo nothing else starts it.
    XCTAssertEqual(looks([.off, .off, .off], &w), [.nothing, .start, .start])
    XCTAssertTrue(w.works)
    _ = w.look(.off, wanted: true, at: 106)
    XCTAssertFalse(w.works)
    _ = w.look(.hears, wanted: true, at: 108)
    XCTAssertTrue(w.works)
  }

  func testHangs() {
    var w = HearingWatch()
    let steps = looks(Array(repeating: .stuck, count: 21), &w)
    XCTAssertEqual(steps.indices.filter { steps[$0] == .replace }, [4, 19])
    XCTAssertEqual(steps.filter { $0 == .start }.count, 0)
    XCTAssertFalse(w.works)
    // Hearing for a moment gives the next time its own patience.
    _ = w.look(.hears, wanted: true, at: 200)
    XCTAssertEqual(looks(Array(repeating: .stuck, count: 5), &w, from: 202).last, .replace)
  }

  /// Something else may have the microphone, so it isn't fought over. But nobody is asked to say "Claude" then.
  func testSilent() {
    var w = HearingWatch()
    XCTAssertEqual(looks(Array(repeating: .silent, count: 30), &w), Array(repeating: .nothing, count: 30))
    XCTAssertFalse(w.works)
    // It's still started again now and then, which goes through starting and stopping. That's no reason to replace it.
    XCTAssertFalse(looks([.silent, .stuck, .silent, .off, .stuck, .stuck, .silent], &w, from: 160).contains(.replace))
  }

  func testOffForAReason() {
    var w = HearingWatch()
    XCTAssertEqual(looks(Array(repeating: .off, count: 10), wanted: false, &w), Array(repeating: .nothing, count: 10))
    XCTAssertTrue(w.works)
    // The call is over. What came before doesn't count.
    XCTAssertEqual(w.look(.off, wanted: true, at: 130), .nothing)
  }
}
