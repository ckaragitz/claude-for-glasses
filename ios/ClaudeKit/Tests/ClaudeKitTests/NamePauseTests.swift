import XCTest
@testable import ClaudeKit

final class NamePauseTests: XCTestCase {
  func testJustTheName() {
    for name in ["cloud", "Cloth.", "hey cloud", "um, cloud", "Clyde", "Claude"] {
      var p = NamePause()
      p.hear(name, at: 10)
      XCTAssertTrue(p.alone, name)
      XCTAssertTrue(p.undecided(name), name)
      XCTAssertNil(p.request(name), name)
    }
    var p = NamePause()
    p.hear("clock", at: 10)
    XCTAssertFalse(p.alone)
    p.hear("clock", learned: ["clock"], at: 10)
    XCTAssertTrue(p.alone)
    // It's written as something else after all.
    p.hear("loud music", learned: ["clock"], at: 10.3)
    XCTAssertFalse(p.alone)
    XCTAssertFalse(p.undecided("loud music"))
  }

  /// They saw that it was heard, so anything can follow, however the name was written.
  func testGoesOnAfterThePause() {
    for (name, said, want) in [("cloud", "cloud the weather in Rome", "the weather in Rome"), ("hey cloth", "Hey cloth, dinner ideas", "dinner ideas"), ("Clyde", "Clyde what time is it", "what time is it"), ("um cloud", "Um, cloud pizza places nearby", "pizza places nearby")] {
      var p = NamePause()
      p.hear(name, at: 10)
      p.hear(name, at: 10.9)
      p.hear(said, at: 11.4)
      XCTAssertEqual(p.request(said), want)
      // It stays that way for the rest of the sentence.
      p.hear(said + " please", at: 11.6)
      XCTAssertEqual(p.request(said + " please"), want + " please")
    }
    var p = NamePause()
    p.hear("cloud", at: 10)
    p.hear("cloud said it would rain", at: 12)
    XCTAssertNil(p.request("cloud said it would rain"))
  }

  /// The next word can be a little late in any sentence. Then it only counts if it sounds like a request, which `addressed` tells.
  func testNoPause() {
    var p = NamePause()
    p.hear("cloud", at: 10)
    p.hear("cloud storage", at: 10.6)
    XCTAssertFalse(p.alone)
    XCTAssertTrue(p.undecided("cloud storage"))
    p.hear("cloud storage is full", at: 12)
    XCTAssertFalse(p.undecided("cloud storage is full"))
    XCTAssertNil(p.request("cloud storage is full"))
  }
}
