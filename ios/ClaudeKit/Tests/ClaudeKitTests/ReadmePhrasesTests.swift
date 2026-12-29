import XCTest
@testable import ClaudeKit

/// Everything the README says you can say.
final class ReadmePhrasesTests: XCTestCase {
  private func route(_ said: String, _ set: (inout VoiceContext) -> Void = { _ in }) throws -> VoiceCommand {
    var c = VoiceContext()
    c.codeReady = true
    c.agents = ["Research"]
    c.targets = ["My Mac", "Cloud box"]
    set(&c)
    return VoiceRouter.route(try XCTUnwrap(VoiceRouter.addressed(said)), c)
  }

  func testPhrases() throws {
    XCTAssertEqual(try route("Claude, what's the weather this afternoon?"), .ask("what's the weather this afternoon?"))
    guard case .assistant(let about) = try route("Claude, take notes, I'm meeting the Acme team") else { return XCTFail() }
    XCTAssertEqual(about?.contains("Acme team"), true)
    guard case .make(.slides, _) = try route("Claude, let's make a presentation from this") else { return XCTFail() }
    for on in [true, false] {
      let said = "Claude, turn these ideas into a slide deck"
      XCTAssertEqual(try route(said) { $0.assistantOn = on }, .make(.slides, "turn these ideas into a slide deck"))
    }
    XCTAssertEqual(try route("Claude, make these slides into a document for Priya"), .make(.document, "make these slides into a document for Priya"))
    XCTAssertEqual(try route("Claude, make a flyer for Saturday's planting day"), .make(.design, "make a flyer for Saturday's planting day"))
    XCTAssertEqual(try route("Claude, turn this into a one-pager"), .make(.design, "turn this into a one-pager"))
    guard case .ask = try route("Claude, what makes a good poster?") else { return XCTFail() }
    XCTAssertEqual(try route("Claude, make the second slide shorter") { $0.draftOpen = true }, .followUp("make the second slide shorter"))
    for said in ["turn these ideas into a slide deck in Cowork", "open this in co-work", "make a presentation in co work"] {
      XCTAssertEqual(try route("Claude, " + said), .make(.cowork, said))
    }
    XCTAssertEqual(try route("Claude, wrap up and open it in Cowork") { $0.assistantOn = true }, .wrapUp(.cowork))
    XCTAssertEqual(try route("Claude, how do connectors work in Cowork?"), .ask("how do connectors work in Cowork?"))
    XCTAssertEqual(try route("Claude, send it") { $0.options = ["Send", "Just open it", "Not now"] }, .answer("Send"))
    guard case .code = try route("Claude, refactor the document endpoint into a module") else { return XCTFail() }
    guard case .agent(let task, "Research") = try route("Claude, ask Research to compare the top three") else { return XCTFail() }
    XCTAssertEqual(task, "compare the top three")
    guard case .code(_, cloud: false) = try route("Claude, look into this auth middleware") else { return XCTFail() }
    guard case .code(_, cloud: false) = try route("Claude, can you look into this middleware for auth?") else { return XCTFail() }
    XCTAssertEqual(try route("Claude, switch to the cloud box"), .switchTo("Cloud box"))
    XCTAssertEqual(try route("Claude, capture this") { $0.assistantOn = true }, .capture)
    XCTAssertEqual(try route("Claude, what should I ask?") { $0.assistantOn = true }, .nudge)
    XCTAssertEqual(try route("Claude, wrap up and make slides") { $0.assistantOn = true }, .wrapUp(.slides))
  }

  func testEverydayPhrases() throws {
    XCTAssertEqual(try route("Claude, brief me"), .brief)
    XCTAssertEqual(try route("Claude, I found a bug"), .feedback(.bug, nil, sure: true))
    XCTAssertEqual(try route("Claude, I have an idea"), .feedback(.idea, nil, sure: true))
    XCTAssertEqual(try route("Claude, what can I say?"), .help)
    XCTAssertEqual(try route("Claude, how are my jobs doing?"), .showAgents)
    XCTAssertEqual(try route("Claude, any new emails from Sam?"), .ask("any new emails from Sam?"))
    XCTAssertTrue(Work.isMail("any new emails from Sam?"))
    XCTAssertEqual(try route("Claude, prep me for my next meeting"), .ask("prep me for my next meeting"))
    XCTAssertTrue(DayPlan.isAbout("prep me for my next meeting"))
    XCTAssertEqual(try route("Claude, what did I promise Priya?"), .ask("what did I promise Priya?"))
    XCTAssertEqual(try route("Claude, remember that Priya likes oat milk."), .remember("Priya likes oat milk"))
    XCTAssertEqual(try route("Claude, forget that."), .forget(""))
    XCTAssertEqual(try route("Claude, undo that."), .undo)
    XCTAssertEqual(try route("Claude, add the security review to my list."), .todo("the security review"))
    XCTAssertEqual(try route("Claude, mark the security review as done."), .finished("the security review"))
    guard case .remind(let r) = try route("Claude, remind me at five to call Sam"), r.text == "call Sam", r.at != nil else { return XCTFail() }
    guard case .remind(let t) = try route("Claude, set a timer for ten minutes."), t.timer, t.text.isEmpty, t.at != nil else { return XCTFail() }
    XCTAssertEqual(try route("Claude, bigger text."), .textSize(bigger: true))
    XCTAssertEqual(try route("Claude, show me that again."), .showLast)
  }

  func testItsOwnVoice() throws {
    for said in ["read it to me", "read that out loud", "read me the answer out loud", "say that out loud", "read out loud"] {
      XCTAssertEqual(try route("Claude, \(said).") { $0.talks = true }, .readAloud, said)
      XCTAssertEqual(try route("Claude, \(said)."), .readAloud, "\(said): it says how to turn it on")
    }
    for said in ["read me the rest", "read me the full answer", "read it", "read that"] {
      XCTAssertEqual(try route("Claude, " + said) { $0.talks = true; $0.answerUp = true }, .readAloud, said)
    }
    XCTAssertEqual(try route("Claude, read me the full answer") { $0.answerUp = true }, .view(.full))
    guard case .readAloud = try route("Claude, read it to me") else { return XCTFail() }
    XCTAssertEqual(try route("Claude, read it to me") { $0.options = ["Postgres", "Read it to me"] }, .answer("Read it to me"))
    for said in ["turn your voice off", "voice off", "turn the voice off", "stop talking to me", "don't read your answers out loud"] { XCTAssertEqual(try route("Claude, " + said), .voice(false), said) }
    for said in ["turn on your voice", "voice on", "talk to me", "read your answers out loud"] { XCTAssertEqual(try route("Claude, " + said), .voice(true), said) }
    XCTAssertEqual(try route("Claude, stop talking"), .stop)
    for said in ["read the sign to me", "talk to me about Rome", "is the voice on the radio famous?"] {
      let c = try route("Claude, " + said)
      XCTAssertFalse([.readAloud, .voice(true), .voice(false)].contains(c), said)
    }
  }

  func testPlanPhrases() {
    XCTAssertEqual(VoiceRouter.plan("skip", question: ["The front cover", "Every cover"]), .skip(all: false))
    XCTAssertEqual(VoiceRouter.plan("leave the calendar page alone", question: nil), .change("leave the calendar page alone"))
    XCTAssertEqual(VoiceRouter.plan("switch it to the cloud", question: nil), .move(.remote))
    XCTAssertEqual(VoiceRouter.plan("go ahead", question: nil), .go(nil))
    XCTAssertEqual(VoiceRouter.plan("run it in the cloud", question: nil), .go(.cloud))
    XCTAssertTrue(VoiceRouter.onlyAsks("what's left to do in the shop project?"))
  }

  func testProjectPhrases() throws {
    let book = ProjectBoard(id: "book", name: "Photo Book", threads: [ProjectThread(id: "p", title: "Print preview", state: .working)]), lead = ProjectSpot("book")
    XCTAssertEqual(try route("Claude, tell Photo Book to add page numbers") { $0.boards = [book] }, .project(.tell(lead, "add page numbers")))
    XCTAssertEqual(try route("Claude, what needs me?") { $0.boards = [book] }, .nextSession)
    XCTAssertEqual(try route("Claude, does Print preview need me?") { $0.boards = [book] }, .project(.needMe(ProjectSpot("book", "p"))))
    XCTAssertEqual(try route("Claude, start all of them") { $0.boards = [book]; $0.projectUp = lead; $0.ideasUp = true }, .project(.startAll))
  }

  func testSpokenCodeFindsTheOpenTerminal() {
    func s(_ id: String, _ project: String, _ o: CodeSession.Origin) -> CodeSession {
      CodeSession(id: id, title: id, project: project, lastModified: Date(), origin: o, busy: false)
    }
    let list = [s("a", "shop-api", .terminal), s("b", "family-photos", .keyboard)]
    XCTAssertEqual(openTerminal(for: "look into this middleware for auth", in: list)?.id, "a")
    XCTAssertNil(openTerminal(for: "in family-photos, fix the upload", in: list))
    XCTAssertNil(openTerminal(for: "in a new session, fix the tests", in: list))
    XCTAssertNil(openTerminal(for: "fix the tests", in: list + [s("c", "blog", .terminal)]), "two open: don't guess")
  }
}
