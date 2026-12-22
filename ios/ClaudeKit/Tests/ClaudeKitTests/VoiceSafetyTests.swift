import XCTest
@testable import ClaudeKit

/// Casual talk and questions must never allow, send, delete, wrap up or start something.
final class VoiceSafetyTests: XCTestCase {
  func testQuestionsNeverApprove() {
    var c = VoiceContext()
    c.approvalUp = true
    c.runUp = true
    for said in ["can we allow it?", "can we do it", "would you approve it?", "could you allow it", "can you do it?", "should I allow it?", "allow me to explain"] {
      XCTAssertEqual(VoiceRouter.route(said, c), .ask(said))
    }
    for said in ["yes", "Yeah.", "yes please", "uh, yes", "okay, allow it", "allow this", "go ahead please"] { XCTAssertEqual(VoiceRouter.route(said, c), .approve(true), said) }
    for said in ["nope", "no thanks", "no wait", "don't allow it", "do not allow it", "not yet", "deny that"] { XCTAssertEqual(VoiceRouter.route(said, c), .approve(false), said) }
    for said in ["okay", "sure"] { XCTAssertEqual(VoiceRouter.route(said, c), .confirmByTap, said) }
  }

  func testNoNeverPicksTheThingItRefuses() {
    var c = VoiceContext()
    c.runUp = true
    c.options = ["Send", "Just open it", "Not now"]
    for said in ["don't send it", "do not send it yet", "wait, don't send it", "who does it send it to?"] { XCTAssertEqual(VoiceRouter.route(said, c), .answer(said)) }
    XCTAssertEqual(VoiceRouter.route("send it", c), .answer("Send"))
    XCTAssertEqual(VoiceRouter.route("what's the weather tomorrow", c), .ask("what's the weather tomorrow"))
    guard case .remind(let t) = VoiceRouter.route("set a timer for five minutes", c), t.timer, t.at != nil else { return XCTFail() }
    c.options = ["Yes", "No"]
    for said in ["I don't know", "nothing yet"] { XCTAssertEqual(VoiceRouter.route(said, c), .answer(said)) }
    c.options = ["Cancel", "Overwrite"]
    XCTAssertEqual(VoiceRouter.route("cancel", c), .answer("Cancel"))
  }

  func testTalkIsNotACommand() {
    for said in ["Claude said he'd send it", "Claude and I went over it", "Okay cloud migration is next"] { XCTAssertNil(VoiceRouter.addressed(said), said) }
    for said in ["I'm working late tonight, tell me a joke", "I finished lunch, can you tell me a joke", "remember that place in Rome? What was its name?"] {
      XCTAssertEqual(VoiceRouter.route(said), .ask(said))
    }
    var c = VoiceContext()
    c.assistantOn = true
    for said in ["we're done with the budget, what's next", "wrap this up by Friday", "that's a wrap on the first item"] { XCTAssertEqual(VoiceRouter.route(said, c), .ask(said)) }
    c = VoiceContext()
    c.codeReady = true
    XCTAssertEqual(VoiceRouter.route("write a note to my doctor about my blood tests", c), .ask("write a note to my doctor about my blood tests"))
    c = VoiceContext()
    c.runUp = true
    for said in ["okay, stop that", "stop working", "cancel that"] { XCTAssertEqual(VoiceRouter.route(said, c), .stop) }
  }

  func testRemindersOnClockChangeDays() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/New_York")!
    func hour(_ said: String, _ y: Int, _ m: Int, _ d: Int) -> DateComponents {
      let now = cal.date(from: DateComponents(year: y, month: m, day: d, hour: 14, minute: 30))!
      return cal.dateComponents([.month, .day, .hour, .minute], from: Reminder.parse(said, now: now, calendar: cal)?.at ?? now)
    }
    XCTAssertEqual(hour("remind me tomorrow at 9 to call", 2027, 3, 13).hour, 9)
    XCTAssertEqual(hour("remind me tomorrow at 9 to call", 2026, 10, 31).hour, 9)
    XCTAssertEqual(hour("remind me at half past five to call", 2026, 12, 22), DateComponents(month: 12, day: 22, hour: 17, minute: 30))
    XCTAssertEqual(hour("remind me on January 5th at 3 pm to pay rent", 2026, 12, 22), DateComponents(month: 1, day: 5, hour: 15, minute: 0))
    XCTAssertEqual(hour("remind me at 5, no wait, 6 to call", 2026, 12, 22).hour, 18)
    XCTAssertEqual(hour("wake me up at 7", 2026, 12, 22), DateComponents(month: 12, day: 23, hour: 7, minute: 0))
    XCTAssertNil(Reminder.parse("remind me what Sam said"))
  }
}
