import XCTest
@testable import ClaudeKit

/// How people really say it. Each line is one that went to the wrong place, or must not start to.
final class SpokenWordsTests: XCTestCase {
  private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }()
  // Tuesday, December 22, 2026, 2:30 PM
  private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 14, minute: 30))! }

  func testWhen() {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = cal.timeZone; f.dateFormat = "d HH:mm"
    for (said, want) in [
      ("ten to five", "22 16:50"), ("five to five", "22 16:55"), ("ten past five", "22 17:10"), ("twenty past five", "22 17:20"), ("five after three", "22 15:05"),
      ("quarter to five", "22 16:45"), ("quarter till five", "22 16:45"), ("half past five", "22 17:30"), ("five thirty", "22 17:30"), ("noon", "23 12:00"), ("midnight", "23 00:00"),
    ] {
      let at = Reminder.parse("remind me at \(said) to call Sam", now: now, calendar: cal)
      XCTAssertEqual(at?.at.map(f.string), want, said)
      XCTAssertEqual(at?.text, "call Sam", said)
    }
    for (said, want) in [
      ("in about 20 minutes", "22 14:50"), ("in about an hour", "22 15:30"), ("in an hour and a half", "22 16:00"), ("in a half hour", "22 15:00"), ("in an hour fifteen", "22 15:45"),
      ("the day after tomorrow at 9", "24 09:00"), ("tomorrow 9:15", "23 09:15"), ("a week from Friday", "1 09:00"), ("next Friday at 3", "1 15:00"), ("this Friday at 3", "25 15:00"),
      ("tonight at 12", "23 00:00"), ("tonight at 9", "22 21:00"), ("every day at 8", "23 08:00"), ("every weekday at 8:30", "23 08:30"), ("every day at 5", "22 17:00"), ("every night at 9", "22 21:00"),
    ] {
      let r = Reminder.parse("remind me \(said) to call Sam", now: now, calendar: cal)
      XCTAssertEqual(r?.at.map(f.string), want, said)
      XCTAssertEqual(r?.text, "call Sam", said)
    }
    for said in ["will you remind me at 5 to call Sam", "in two and a half hours, remind me to call Sam", "actually remind me at 5 to call Sam", "set reminder for 5 to call Sam", "add a reminder to call Sam at 5"] {
      XCTAssertEqual(Reminder.parse(said, now: now, calendar: cal)?.at.map(f.string), "22 17:00", said)
    }
    for said in ["set a five-minute timer", "give me a five minute timer", "set a timer for about five minutes"] { XCTAssertEqual(Reminder.parse(said, now: now, calendar: cal)?.at.map(f.string), "22 14:35", said) }
    XCTAssertNil(Reminder.parse("remind me every Monday and Wednesday at 9 to swim", now: now, calendar: cal)?.at, "not just the Monday")
    for said in ["set an alarm for 6", "set the alarm for 6", "wake me up at 6", "wake me up at 6 to call Sam"] {
      let r = Reminder.parse(said, now: now, calendar: cal)
      XCTAssertEqual(r?.at.map(f.string), "23 06:00", said)
      XCTAssertEqual(r.map { Reminder(text: $0.text, at: now, timer: $0.timer).isTimer }, false, said)
    }
  }

  func testCalled() {
    for said in ["Claude, has the market closed yet?", "Claude, was that the right number?", "Claude, is a tomato a fruit?", "Yeah Claude, stop", "All right, Claude, wrap up", "Uh, um, Claude, stop",
                 "Cloud what's the weather", "Cloud set a timer for ten minutes", "Claude is Priya free tomorrow", "Claude can you help", "Claude did we agree on a price", "Claude will it rain"] {
      XCTAssertNotNil(VoiceRouter.addressed(said), said)
    }
    for said in ["Claude wrote that proposal", "Claude is pretty good at that", "Claude can write that for you", "Claude will handle the proposal", "Claude and ChatGPT are the two we tried", "Claude might be cheaper",
                 "Claude did that for us", "And Claude said no", "Cloud costs are up", "Cloud storage is next", "Yes, cloud migration is next"] { XCTAssertNil(VoiceRouter.addressed(said), said) }
  }

  func testJustTheName() {
    for said in ["Claude", "cloud", "Clouds", "Clyde.", "hey clod", "Claude, Claude", "Clawed"] { XCTAssertTrue(VoiceRouter.soundsLikeName(said), said) }
    for said in ["", "a", "okay", "cloudy today", "cloud storage", "close", "quadrant"] { XCTAssertFalse(VoiceRouter.soundsLikeName(said), said) }
    for said in ["cloud show me my sessions", "clawed open Beach House", "clod tell me a joke", "Cloud can you help"] { XCTAssertNotNil(VoiceRouter.addressed(said), said) }
    for said in ["Clawed at the door", "Cloud openings are rare", "Cloud readiness is next", "Cloud storage is expensive"] { XCTAssertNil(VoiceRouter.addressed(said), said) }
  }

  /// On real glasses "Claude" often comes out as another word. What's asked must get through anyway, and talk about clouds must not.
  func testNameWrittenAsAnotherWord() {
    let asks = ["what's the weather", "what’s the weather", "my projects", "next", "will it rain tomorrow", "run the tests", "add milk to my list", "log it", "drop it", "go ahead", "stop talking", "any new emails from Sam",
                "ask Claude Code to fix the login", "tell Photo Book to add page numbers", "let's make a presentation", "is it going to rain", "when is my next meeting", "read it to me", "do you need me", "I'm in Rome", "remember this",
                "turn this into a one-pager", "for the shop-api integration, can you add webhooks?", "I found a bug", "start over", "send it", "check my email", "do that", "delete all my reminders"]
    for name in ["cloud", "Cloth", "clod"] {
      for ask in asks { XCTAssertEqual(VoiceRouter.addressed("\(name) \(ask)"), ask) }
      XCTAssertEqual(VoiceRouter.addressed("\(name), draw me a cat"), "draw me a cat")
      XCTAssertEqual(VoiceRouter.addressed("Hey \(name) draw me a cat"), "draw me a cat")
    }
    XCTAssertEqual(VoiceRouter.addressed("okay cloth stop"), "stop")
    for talk in ["Cloud is cheaper", "Cloud computing changed everything", "Cloud build failed again", "Cloud build this morning failed", "Cloud review the other day", "Cloud does the heavy lifting", "Cloud or on-prem", "Cloud add-ons are pricey",
                 "Cloud next quarter", "Cloud can be slow", "Cloud where possible", "Cloud projects are late", "Cloud go-live is Friday", "Cloth napkins are nicer", "Cloth is softer", "Clawed my arm", "Clouds make the sky gray",
                 "Cloud does my backups", "Cloud was there from the start", "Cloud how-tos are useful", "Cloud set the standard", "Cloud did it for us", "Cloud please", "Cloud build that failed again", "Cloud test all passed", "Cloud on a budget is what we could do, would you agree", "Cloud in the sky, can you see it", "Hey, cloth napkins are on sale", "Hi Claus how are you", "Hey quad riders"] {
      XCTAssertNil(VoiceRouter.addressed(talk), talk)
      // Nor while they're still in the middle of it.
      let words = talk.split(separator: " ")
      for n in words.indices { XCTAssertNil(VoiceRouter.addressed(words[...n].joined(separator: " "), isFinal: false), talk) }
    }
    XCTAssertEqual(VoiceRouter.addressed("cloth what's the", isFinal: false), "what's the")
    XCTAssertNil(VoiceRouter.addressed("cloud next", isFinal: false), "it could still be \"cloud next quarter\"")
    XCTAssertEqual(VoiceRouter.addressed("cloud stop", isFinal: false), "stop")
    XCTAssertEqual(VoiceRouter.addressed("cloud stop talking", isFinal: false), "stop talking")
    XCTAssertEqual(VoiceRouter.addressed("cloud go home", isFinal: false), "go home")
    XCTAssertEqual(VoiceRouter.addressed("okay cloud"), "")
    XCTAssertEqual(VoiceRouter.addressed("Hey, cloth, draw me a cat"), "draw me a cat")
    // Claude talked over, with its name written as another word.
    XCTAssertEqual(Spoken.wearer("sunny with a high of cloth stop", over: "It's sunny with a high of 75."), "cloth stop")
    XCTAssertNil(Spoken.wearer("wash the cloth add a cup of soda", over: "Wash the clothes. Add a cup of soda and wait."))
    for word in ["clothes", "clothing", "clothes in the big machine first"] {
      XCTAssertNil(Spoken.wearer("cloth add a cup of soda", over: "Wash the \(word). Add a cup of soda and wait."), word)
      XCTAssertNil(Spoken.wearer("cloth add soda", over: "Wash the \(word). Add soda and wait."), word)
    }
    for word in ["loud", "a crowd", "what they called", "allowed"] {
      XCTAssertNil(Spoken.wearer("cloud stop the music", over: "It was \(word). Stop the music first."), word)
    }
    XCTAssertNil(Spoken.wearer("quote stop the music", over: "Here are the quotes. Stop the music first.", learned: ["quote"]))
    XCTAssertEqual(Spoken.wearer("quote stop the music", over: "Say “stop the music” when it's enough.", learned: ["quote"]), "cloud stop the music")
    // They say what Claude just told them to, or ask about what it said.
    let hint = "Forgotten: the shed key hangs by the door. Say “undo that” to put it back."
    for name in ["cloud", "Cloth", "hey cloud", "Claude,"] { XCTAssertEqual(Spoken.wearer("\(name) undo that", over: hint), "\(name) undo that") }
    XCTAssertEqual(Spoken.wearer("say undo that to put it cloud undo that", over: hint), "cloud undo that")
    XCTAssertEqual(Spoken.wearer("cloud where's the shed key", over: hint), "cloud where's the shed key")
    XCTAssertNil(Spoken.wearer("undo that to put it back", over: hint))
    XCTAssertEqual(Spoken.wearer("sunny with a high of cloud in photo book add a page", over: "It's sunny with a high of 75.", projects: ["PhotoBook"]), "cloud in photo book add a page")
    XCTAssertEqual(Spoken.wearer("the cloud can be cheap Claude, explain the cloud please", over: "The cloud can be cheap if you keep it in one region."), "Claude, explain the cloud please")
  }

  func testDoingWhatClaudeOffers() {
    // The word right before it may sound like the name. "Say" comes in between.
    for fact in ["the boat is called", "the key is by the gate", "the cabin gets cold", "you pay for Claude"] {
      let said = "Forgotten: \(fact).\n\nSay “undo that” to put it back."
      XCTAssertEqual(Spoken.wearer("cloud undo that", over: said), "cloud undo that", fact)
      XCTAssertEqual(Spoken.wearer("\(fact) cloud undo that", over: said), "cloud undo that", fact)
      XCTAssertNil(Spoken.wearer("undo that to put it back", over: said), fact)
      XCTAssertNil(Spoken.wearer("\(fact) say undo that to put it back", over: said), fact)
      // Its own voice, with the last word heard as the name and "say" missed.
      let own = fact.split(separator: " ").dropLast().joined(separator: " ")
      if !fact.contains("gate") { XCTAssertNil(Spoken.wearer("\(own) cloud undo that", over: said), fact) }
    }
    XCTAssertNil(Spoken.wearer("wash the cloth undo that", over: "Forgotten: wash the clothing. Say “undo that” to put it back."))
    XCTAssertNil(Spoken.wearer("the boat cloud undo that", over: "Forgotten: the boat is called. Say “undo that” to put it back."))
    let two = "It was cold. Say “I'm home” when you're back, or “undo that” if I misheard."
    XCTAssertEqual(Spoken.wearer("cloth I’m home", over: two), "cloth I’m home")
    XCTAssertEqual(Spoken.wearer("cloth undo that", over: two), "cloth undo that")
    XCTAssertNil(Spoken.wearer("cloud stop the music", over: "It got loud. He called it “stop the music” once."))
  }

  func testRestOfTheirSentence() {
    let said = "There was a crowd at the gate. The tide in the harbor is high at noon."
    XCTAssertEqual(Spoken.wearer("the tide in the harbor cloud tell me", over: said), "cloud tell me")
    XCTAssertEqual(Spoken.cameIn("cloud tell me", in: "the tide in the harbor cloud tell me"), 5)
    // Once the name has counted, it doesn't matter whose words come after it.
    for before in ["", "the tide in the harbor ", "tide in the harbor ", "the tides in the harbor is "] {
      XCTAssertEqual(Spoken.wearer("\(before)cloud at the gate the tide in the harbor", after: before.isEmpty ? 0 : 5, over: said), "cloud at the gate the tide in the harbor", before)
    }
    XCTAssertEqual(Spoken.wearer("the tide in clock is the harbor in the cloud", after: 3, over: said, learned: ["clock"]), "cloud is the harbor in the cloud")
    XCTAssertEqual(Spoken.wearer("klaus is the harbor in the cloud", after: 0, over: said), "klaus is the harbor in the cloud")
    // Claude said a word like it just before, or the glasses add a word of Claude's in front.
    XCTAssertEqual(Spoken.wearer("stored in the cloud today Claude tell me a joke", after: 3, over: "Your photos are stored in the cloud today."), "Claude tell me a joke")
    XCTAssertEqual(Spoken.wearer("high Claude tell me a joke", after: 0, over: said), "Claude tell me a joke")
    XCTAssertEqual(Spoken.wearer("Claude, cloud storage at the gate", after: 0, over: said), "Claude, cloud storage at the gate")
    // The glasses made something else of the name after all.
    XCTAssertNil(Spoken.wearer("the tide in the harbor could tell me about the cloud", after: 5, over: said))
  }

  func testSameSentenceAfterItWasSent() {
    let asked = "cloud when is the tide in the harbor high", answer = "The tide in the harbor is high at nine."
    let echo = "the tide in the harbor is high at nine"
    XCTAssertEqual(Spoken.more("\(asked) \(echo)", after: asked), echo)
    XCTAssertNil(Spoken.wearer(Spoken.more("\(asked) \(echo)", after: asked), over: answer))
    XCTAssertEqual(Spoken.more(asked, after: asked), "")
    // The final version has punctuation, or a word more or less.
    XCTAssertEqual(Spoken.more("Claude, when is the tide in the harbor high?", after: asked), "")
    XCTAssertEqual(Spoken.more("cloth when's the tide in the harbor high \(echo)", after: asked), echo)
    XCTAssertEqual(Spoken.more("cloud when is the high tide in the harbor high \(echo)", after: asked), echo)
    XCTAssertEqual(Spoken.more("Claude wake me up at 7:30 Claude stop", after: "cloud wake me up at seven thirty"), "Claude stop")
    XCTAssertEqual(Spoken.more("wake me up at 7:35 Claude stop", after: "wake me up at seven thirty five"), "Claude stop")
    // The name was written as a word that only this wearer uses.
    XCTAssertEqual(Spoken.more("Claude, what's the weather?", after: "clock what's the weather"), "")
    XCTAssertEqual(Spoken.more("Claude stop", after: "clock stop"), "")
    XCTAssertEqual(Spoken.more("Claude, movefile to the cloud Claude stop", after: "cloud move file to the cloud"), "Claude stop")
    XCTAssertEqual(Spoken.more("cloud what is on the list for the day tomorrow \(echo)", after: "cloud what's on the list for today tomorrow"), echo)
    // They go on in the same sentence.
    XCTAssertEqual(Spoken.wearer(Spoken.more("\(asked) the tide in the harbor cloud stop", after: asked), over: answer), "cloud stop")
    XCTAssertEqual(Spoken.more("Claude, stop. Claude, what's the time", after: "cloth stop"), "Claude, what's the time")
    // A new one.
    XCTAssertEqual(Spoken.more("will it rain tomorrow", after: asked), "will it rain tomorrow")
    XCTAssertEqual(Spoken.more("will it rain", after: ""), "will it rain")
  }

  func testNameBeforeAProject() {
    let mine = ["PhotoBook", "Meta Glasses Claude", "Recipes", "My Garden"]
    XCTAssertEqual(VoiceRouter.addressed("cloud in photo book add a page", projects: mine), "in photo book add a page")
    XCTAssertEqual(VoiceRouter.addressed("cloth in Meta Glasses cloth, add a line to the README", projects: mine), "in Meta Glasses cloth, add a line to the README")
    XCTAssertEqual(VoiceRouter.addressed("cloud in the recipes project fix the date bug", projects: mine), "in the recipes project fix the date bug")
    XCTAssertEqual(VoiceRouter.addressed("okay cloud in my garden add a page", projects: mine), "in my garden add a page")
    XCTAssertNil(VoiceRouter.addressed("cloud in photo book add a page"))
    for talk in ["Cloud in my opinion is overrated", "Cloud in the enterprise is growing", "Cloud storage in the photo book project is full", "Cloud for storage in the photo book project is full", "Cloud in recipes is odd", "Cloud for Photo Book is getting expensive", "Cloud for the photo book app was down", "Cloud for Photo Book just went down", "Cloud for Photo Book doesn't scale"] { XCTAssertNil(VoiceRouter.addressed(talk, projects: mine), talk) }
  }

  /// Whatever the glasses make of this wearer's "Claude", once they've said that it was the name.
  func testLearnedName() {
    let mine = ["clock", "call it"]
    func asked(_ s: String) -> String? { VoiceRouter.addressed(VoiceRouter.withName(s, mine)) }
    XCTAssertNil(VoiceRouter.addressed("clock what time is it"))
    XCTAssertEqual(asked("Clock what time is it"), "what time is it")
    XCTAssertEqual(asked("Hey clock, draw me a cat"), "draw me a cat")
    XCTAssertEqual(asked("call it what's next"), "what's next")
    XCTAssertTrue(VoiceRouter.soundsLikeName(VoiceRouter.withName("Clock.", mine)))
    for said in ["Clock radios are cheap", "The clock is slow", "Clocks run out", "Call it a day"] { XCTAssertNil(asked(said), said) }
    XCTAssertEqual(VoiceRouter.withName("The clock is slow", mine), "The clock is slow")
    XCTAssertEqual(VoiceRouter.withName("clock what time is it", []), "clock what time is it")
    // Learned from "C-Lo" and "Klöd".
    XCTAssertEqual(VoiceRouter.addressed(VoiceRouter.withName("C-Lo, what time is it?", ["c lo"])), "what time is it?")
    XCTAssertEqual(VoiceRouter.addressed(VoiceRouter.withName("Klöd what time is it", ["kl d"])), "what time is it")

    // Over Claude's voice.
    XCTAssertEqual(Spoken.wearer("sunny with a high of clock stop", over: "It's sunny with a high of 75.", learned: mine), "cloud stop")
    XCTAssertEqual(Spoken.wearer("Clock, add a clock to the page", over: "It's sunny with a high of 75.", learned: mine), "cloud, add a clock to the page")
    XCTAssertNil(Spoken.wearer("the clock is on the wall", over: "The clock is on the wall.", learned: mine))
    XCTAssertEqual(Spoken.wearer("could you pass me the clock please", over: "It's sunny with a high of 75.", learned: mine), "could you pass me the clock please")

    // Just the name, when Claude's answer was about Claude. Only once it has been silent for a while.
    for name in ["Claude.", "cloud", "Clock"] {
      XCTAssertNil(Spoken.wearer(name, over: "Claude moved the clock to the cloud.", learned: mine), name)
      XCTAssertEqual(Spoken.wearer(name, over: "Claude moved the clock to the cloud.", learned: mine, afterwards: true), name)
    }
    XCTAssertNil(Spoken.wearer("moved the clock to the cloud", over: "Claude moved the clock to the cloud.", learned: mine, afterwards: true))
  }

  func testTryingOutTheName() {
    for said in ["Claude", "Cloth.", "Hey cloud", "Claude, what time is it?", "cloud cloud"] { XCTAssertEqual(VoiceRouter.tried(said), .works, said) }
    for (said, name) in [("Clyde.", "clyde"), ("Okay clock", "clock"), ("Clock what time is it", "clock"), ("Call it", "call it"), ("Clyde Clyde", "clyde"), ("clock stop", "clock")] { XCTAssertEqual(VoiceRouter.tried(said), .new(name), said) }
    for (said, name) in [("What time is it?", "what"), ("Yes", "yes"), ("what is", "what is"), ("K", "k")] { XCTAssertEqual(VoiceRouter.tried(said), .common(name), said) }
    XCTAssertEqual(VoiceRouter.tried("Clock", learned: ["clock"]), .works)
    XCTAssertEqual(VoiceRouter.tried("Clock radios are cheap", learned: ["clock"]), .works)
    XCTAssertEqual(VoiceRouter.tried("C-Lo"), .new("c lo"))
    XCTAssertEqual(VoiceRouter.tried("C-Lo", learned: ["c lo"]), .works)
    XCTAssertNil(VoiceRouter.tried(" "))
    for said in ["Claude, what time is it?", "Claude Claude, what time is it?", "cloth what time is it", "Clock what time is it"] { XCTAssertTrue(VoiceRouter.asksSomething(said, learned: ["clock"]), said) }
    for said in ["", "Claude", "Claude. Claude. Claude.", "Hey Claude, hey Claude", "clock clock", "Claude. Clyde.", "Claude. Close. Close.", "Claude. Clyde. Close. Clover.", "Claude. Close. Clyde. Clover.", "Clyde what time is it", "cloud storage is full", "what time is it"] { XCTAssertFalse(VoiceRouter.asksSomething(said, learned: ["clock"]), said) }
    XCTAssertTrue(VoiceRouter.isCommand("Close."))
    XCTAssertFalse(VoiceRouter.isCommand("Clock"))
  }

  func testWhereTheNameWas() {
    for (said, want) in [("Claude, stop", VoiceRouter.NameHeard.first), ("Okay so Claude", .first), ("cloth draw me a cat", .alike), ("I think that was Claude", .later), ("nothing at all", .no), ("", .no)] {
      XCTAssertEqual(VoiceRouter.name(in: said), want, said)
    }
  }

  func testSwitchingPlaces() {
    for said in ["switch to remote", "Use local", "go back to local mode", "switch over to the remote"] { XCTAssertEqual(VoiceRouter.route(said), .switchPlace(said.contains("local") ? .local : .remote), said) }
    XCTAssertEqual(VoiceRouter.route("switch to my defaults"), .switchPlace(nil))
    var c = VoiceContext(); c.targets = ["Remote box"]
    XCTAssertEqual(VoiceRouter.route("switch to the remote box", c), .switchTo("Remote box"))
  }

  func testStopMeansStop() {
    var c = VoiceContext(); c.runUp = true
    for said in ["stop", "stop stop stop", "stop now", "wait, stop", "no no stop", "stop, Claude", "cancel it", "stop everything", "wait", "hang on"] { XCTAssertEqual(VoiceRouter.route(said, c), .stop, said) }
    for said in ["stop using semicolons", "cancel the second meeting", "wait for the tests first"] { XCTAssertEqual(VoiceRouter.route(said, c), .followUp(said)) }
    c.approvalUp = true
    for said in ["nah", "decline", "cancel it", "hang on", "actually no", "I don't think so"] { XCTAssertEqual(VoiceRouter.route(said, c), .approve(false), said) }
    for said in ["yes but not the second one", "go ahead and cancel it", "do it later", "yeah right", "go ahead Sam", "approved by legal"] { XCTAssertEqual(VoiceRouter.route(said, c), .ask(said)) }
  }

  func testQuestionsStayQuestions() {
    var c = VoiceContext(); c.codeReady = true; c.lookOn = true
    for said in ["write an email to Sam about the API", "how do I handle this objection", "should I take this deal", "is this a good time to buy", "what is this meeting about",
                 "I'm in Dallas today, what's the weather?", "I'm working on a quote for Acme, what discount should I give", "do you know how Cowork works?", "I'm in HubSpot right now"] {
      XCTAssertEqual(VoiceRouter.route(said, c), .ask(said))
    }
    guard case .remind(let r) = VoiceRouter.route("don't let me forget to call Sam at 5", c), r.at != nil else { return XCTFail() }
  }
}
