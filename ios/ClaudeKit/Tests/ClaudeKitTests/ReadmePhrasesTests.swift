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
    guard case .assistant(let about) = try route("Claude, take notes, I'm meeting the launch team") else { return XCTFail() }
    XCTAssertEqual(about?.contains("launch team"), true)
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
