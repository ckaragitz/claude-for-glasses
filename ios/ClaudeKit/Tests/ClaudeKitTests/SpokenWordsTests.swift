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
