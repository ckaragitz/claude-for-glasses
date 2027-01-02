import XCTest
@testable import ClaudeKit

final class TurnTests: XCTestCase {
  func testAWholeQuestionSoundsDone() {
    for q in ["What's the weather in Lisbon", "what's the weather in lisbon?", "how long do I boil an egg", "who wrote Moby Dick", "what time is it", "is twenty twenty eight a leap year", "did the Blazers win last night",
              "okay so where is the Eiffel Tower", "can I freeze cooked rice", "could dogs eat grapes", "tell me a joke", "who is Obama?", "what’s the time", "please explain how rain forms"] {
      XCTAssertEqual(Turn.of(q), .done, q)
    }
  }

  /// A pause here isn't the end.
  func testWhatGoesOnIsntDone() {
    for q in ["what's the weather in", "remind me to", "", "what's the weather in Lisbon and", "how do I get to the"] { XCTAssertEqual(Turn.of(q), .goesOn, q) }
    for q in ["what's the capital", "what's the best", "who won the first", "what time is", "how far is it from", "how do you spell", "what's fifteen percent", "what's the weather in New", "what's the weather like", "who is", "what's Sam's", "is it true that they",
              "what's good,", "who's the most", "how old is", "why"] { XCTAssertEqual(Turn.of(q), .open, q) }
  }

  /// These may do something, so they keep the wait they have.
  func testOnlyQuestionsAreQuick() {
    for s in ["can you fix the login page in Photo Book", "could you look at the failing tests", "would you please run it again now", "set a timer for ten minutes", "play some Miles Davis", "text Sam that I'm late", "fix the login page in Photo Book", "Mike did you call Steve",
              "three of us splitting two hundred dollars what's that each"] { XCTAssertEqual(Turn.of(s), .open, s) }
  }

  func testWaits() {
    XCTAssertLessThan(Turn.done.wait, Turn.open.wait)
    XCTAssertLessThan(Turn.open.wait, Turn.goesOn.wait)
    for t in [Turn.open, .done] { XCTAssertLessThan(t.head!, t.wait) }
    XCTAssertNil(Turn.goesOn.head)
  }

  func testWhatComesAfterBelongsToIt() {
    for more in ["on Friday", "tomorrow", "in Porto", "and in Madrid", "for two people", "no I mean Porto", "sorry, I meant Porto", "actually in Porto", "when it rains", "where I live", "with kids", "Portugal", "right now", "if you don't mind the cold", "or is it Porto", "this weekend", "please"] {
      XCTAssertTrue(Turn.isMore(more), more)
    }
    for other in ["Mike, did you call Steve", "did you call Steve", "hey Sam", "I'll be right there", "yeah I know", "thanks", "what's that", "we should go", "are you coming", "Anna can you pass the salt", "it's over there", "", "um"] {
      XCTAssertFalse(Turn.isMore(other), other)
    }
  }

  func testEarlyStartsHaveLimits() {
    var starts = EarlyStarts()
    for n in 0..<EarlyStarts.perQuestion { XCTAssertTrue(starts.start(at: Double(n))) }
    XCTAssertFalse(starts.start(at: 5))
    for q in 1..<(EarlyStarts.perMinute / EarlyStarts.perQuestion) {
      starts.newQuestion()
      for n in 0..<EarlyStarts.perQuestion { XCTAssertTrue(starts.start(at: Double(5 * q + n))) }
    }
    starts.newQuestion()
    XCTAssertFalse(starts.start(at: 30), "that's enough for a minute")
    XCTAssertTrue(starts.start(at: 60), "the first one is a minute ago")
  }

  /// The first words come up at once, and then only in a pause or every three seconds, so the buttons stay long enough to press them.
  func testWordsComeUpInPauses() {
    var live = LiveWords()
    XCTAssertNil(live.change("what's", at: 10))
    XCTAssertEqual(live.shown, "what's")
    XCTAssertEqual(live.change("what's the", at: 10.3), LiveWords.pause)
    XCTAssertEqual(live.change("what's the weather", at: 12.8)!, 0.2, accuracy: 0.001)
    XCTAssertEqual(live.shown, "what's")
    live.show("what's the weather", at: 13)
    XCTAssertNil(live.change("what's the weather", at: 13.3), "it's there already")
    XCTAssertNil(live.change("what's the weather in", at: 16), "they go on, so they've waited long enough")
    XCTAssertEqual(live.shown, "what's the weather in")
    XCTAssertNil(live.change("", at: 16.1))
    XCTAssertNil(live.change("and", at: 16.2))
    XCTAssertEqual(live.change("and then", pause: LiveWords.longPause, at: 16.5), LiveWords.longPause)
  }

  func testClaudesOwnVoiceIsntMore() {
    let own = "It's 21 degrees and sunny in Lisbon today."
    for theirs in ["on Friday", "in Porto", "and sunny spells", ""] { XCTAssertEqual(Spoken.hasOwn(own, in: theirs), theirs == "and sunny spells", theirs) }
    for claudes in ["it's", "it's 21 degrees", "on Friday it's 21 degrees and"] { XCTAssertTrue(Spoken.hasOwn(own, in: claudes), claudes) }
    XCTAssertFalse(Spoken.hasOwn("", in: "in Porto"))
  }
}
