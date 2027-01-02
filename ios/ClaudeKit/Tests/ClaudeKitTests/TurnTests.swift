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

  /// The glasses call a sentence over in a longer pause, also in the middle of it.
  func testAQuestionCalledOverInTheMiddleWaitsForTheRest() {
    for s in ["what's the weather in", "What's the weather in?", "how do I get to", "remind me to", "set a timer for", "tell me a", "who wrote the", "what's the tallest building in", "what's the meaning of", "what's that in", "is it far to the",
              "fix the login page and", "make a slide deck about", "what's the weather um", "um", "I found a bug in the"] {
      XCTAssertTrue(VoiceRouter.stopsShort(s), s)
    }
    for s in ["", "what is that", "tell me about that", "what's the weather in Lisbon", "who wrote Moby Dick", "stop", "what's going on", "What's it for?", "what is this about", "who are they talking about", "what am I looking at", "what are you waiting for", "I'm in"] {
      XCTAssertFalse(VoiceRouter.stopsShort(s), s)
    }
  }

  func testACommandThatEndsOnASmallWordIsWhole() {
    for s in ["hold on", "hang on", "voice on", "turn your voice on", "what are my agents working on"] { XCTAssertFalse(VoiceRouter.stopsShort(s), s) }
    var c = VoiceContext()
    c.checkingIn = true
    XCTAssertFalse(VoiceRouter.stopsShort("carry on", c))
    c = VoiceContext()
    c.options = ["Plan A", "Plan B"]
    XCTAssertFalse(VoiceRouter.stopsShort("plan A", c))
    XCTAssertTrue(VoiceRouter.stopsShort("the one with the", c))
    c = VoiceContext()
    c.approvalUp = true
    XCTAssertFalse(VoiceRouter.stopsShort("no, hold on", c))
  }

  /// Said alone after half a question, it means that they're starting over. "Close" closes, also for someone whose "Claude" comes out like that.
  func testTheNameAloneIsntACommand() {
    for s in ["Claude", "Claude.", "cloud", "Cloud?", "hey Claude", "clod", "clause", "clawed", "Claude Claude"] { XCTAssertFalse(VoiceRouter.isCommand(s), s) }
    XCTAssertTrue(VoiceRouter.isCommand("close"))
  }

  func testTheRestIsPutToIt() {
    XCTAssertEqual(Turn.whole("What's the weather in", then: "Lisbon"), "What's the weather in Lisbon")
    XCTAssertEqual(Turn.whole("What's the weather in.", then: "Lisbon?"), "What's the weather in Lisbon?")
    XCTAssertEqual(Turn.whole("", then: "Lisbon"), "Lisbon")
    // Nothing more came, so it stays as it was.
    XCTAssertEqual(Turn.whole("What is a boat hook for?", then: ""), "What is a boat hook for?")
    // They've begun again, or don't want it any more.
    XCTAssertEqual(Turn.whole("What's the weather in", then: "what's the weather in Lisbon"), "what's the weather in Lisbon")
    XCTAssertEqual(Turn.whole("fix the login page and", then: "never mind"), "never mind")
    for s in ["be quiet", "stop", "close", "cancel that"] { XCTAssertEqual(Turn.whole("what's the weather in", then: s), s) }
    for s in ["the next stop", "home", "the cloud"] { XCTAssertEqual(Turn.whole("how do I get to", then: s), "how do I get to \(s)") }
    // Only a yes or no while something waits for one.
    var c = VoiceContext()
    XCTAssertEqual(Turn.whole("is the", then: "no", c), "is the no")
    c.approvalUp = true
    for s in ["no", "allow"] { XCTAssertEqual(Turn.whole("what does it do to the", then: s, c), s) }
  }

  func testWhatComesAfterBelongsToIt() {
    for more in ["on Friday", "tomorrow", "in Porto", "and in Madrid", "for two people", "no I mean Porto", "sorry, I meant Porto", "actually in Porto", "when it rains", "where I live", "with kids", "right now", "if you don't mind the cold", "or Porto", "this weekend",
                 "next to the river", "Friday", "on the weekend", "in a small pan", "last night", "by train", "times two", "divided by three"] {
      XCTAssertEqual(Turn.isMore(more), true, more)
    }
  }

  /// Someone next to them, or something new. The glasses write it word by word, so the start of it has to be told apart too.
  func testWhatSomeoneElseSaysDoesnt() {
    for other in ["Mike, did you call Steve", "did you call Steve", "hey Sam are you hungry", "I'll be right there", "yeah I know", "thanks", "what's that", "we should go", "are you coming", "Anna can you pass the salt", "it's over there", "", "um", "please",
                  "and then he left", "and I told her that", "but what about Steve", "when are you coming", "that's so funny", "this is great", "no I don't think so", "actually I think we're done", "right over there", "cloud stop", "Claude, what's the time", "and Claude stop",
                  "by the way, did you call Steve", "of course", "in fact he did", "for sure", "in a minute", "at least try it", "to be honest", "on my way"] {
      let words = other.split(separator: " ")
      for n in 0...words.count { XCTAssertNotEqual(Turn.isMore(words.prefix(n).joined(separator: " ")), true, words.prefix(n).joined(separator: " ")) }
    }
    // For some, the first word isn't enough to tell.
    for start in ["on", "by the", "and", "when", "no I", "times"] { XCTAssertNil(Turn.isMore(start), start) }
    for other in ["", "Mike", "did", "are you", "Claude", "by the way", "thanks"] { XCTAssertEqual(Turn.isMore(other), false, other) }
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
}
