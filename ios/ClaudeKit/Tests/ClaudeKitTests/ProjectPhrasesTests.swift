import XCTest
@testable import ClaudeKit

/// "In the shop project, fix the checkout bug": it just goes, whether or not anything's open there.
final class ProjectPhrasesTests: XCTestCase {
  private func ctx(_ s: [SpokenSession]) -> VoiceContext { var c = VoiceContext(); c.codeReady = true; c.sessions = s; return c }
  private let said = ["in the shop project, fix the checkout bug", "In the shop project fix the checkout bug", "for the shop project, can you fix the checkout bug",
                      "in my shop project, fix the checkout bug", "in the shop-api project, fix the checkout bug"]

  func testGoesToTheThreadThatsWorking() {
    let c = ctx([SpokenSession(id: "p", title: "Speed up search", project: "shop-api"), SpokenSession(id: "d", title: "Dark mode", project: "family-site")])
    for s in said { XCTAssertEqual(VoiceRouter.route(s, c), .tellSession("p", "fix the checkout bug"), s) }
  }

  func testStartsOneWhenNothingsInPlay() {
    let closed = ctx([SpokenSession(id: "p", title: "Speed up search", project: "shop-api", open: false), SpokenSession(id: "d", title: "Dark mode", project: "family-site")])
    for s in said { XCTAssertEqual(VoiceRouter.route(s, closed), .code(s, cloud: false), s) }
    for s in said { XCTAssertEqual(VoiceRouter.route(s, ctx([])), .code(s, cloud: false), s + " (no sessions at all)") }
  }

  func testOtherProjectsAreLeftAlone() {
    for s in ["for the school project, what should I write about?", "in the Manhattan Project, who was in charge?", "for my science project, find a good volcano recipe"] {
      XCTAssertEqual(VoiceRouter.route(s, ctx([])), .ask(s), s)
    }
  }

  func testAFinishedProjectThreadIsntInPlay() {
    func s(_ o: CodeSession.Origin, _ st: CodeSession.State) -> Bool { CodeSession(id: "x", title: "x", project: "x", lastModified: Date(), origin: o, busy: false, state: st).inPlay }
    XCTAssertTrue(s(.project, .working)); XCTAssertTrue(s(.project, .needs)); XCTAssertFalse(s(.project, .done))
    XCTAssertTrue(s(.terminal, .done)); XCTAssertFalse(s(.keyboard, .earlier))
  }
}
