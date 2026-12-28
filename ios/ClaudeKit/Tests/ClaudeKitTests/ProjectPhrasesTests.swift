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

  func testAnythingOnTheirComputerGoesToClaudeCode() {
    var c = ctx([]); c.projects = ["PhotoGlassesClaude", "shop-api", "family-site", "notes"]
    for s in ["in the photo glasses claude project, tell me what's in this folder", "tell me what's in the photo glass cloud app folder", "In Photo Glasses Claude, what's left to do?",
              "what's new in the shop-api repo?", "list the files in my downloads folder", "find the biggest files on my mac"] { XCTAssertEqual(VoiceRouter.route(s, c), .code(s, cloud: false), s) }
    XCTAssertEqual(VoiceRouter.route("have an agent list what's in the photo glass claude app folder", c), .code("list what's in the photo glass claude app folder", cloud: false))
    for s in ["what's in a Manhattan?", "in the Manhattan Project, who was in charge?", "what's a good app for running?", "what's a repository?", "for my science project, find a good volcano recipe"] {
      XCTAssertEqual(VoiceRouter.route(s, c), .ask(s), s)
    }
    var off = c; off.codeReady = false
    XCTAssertEqual(VoiceRouter.route("what's in my downloads folder?", off), .ask("what's in my downloads folder?"))
    let closed = [SpokenSession(id: "p", title: "Speed up search", project: "PhotoBook", open: false)]
    XCTAssertEqual(VoiceRouter.route("in the photo book project, fix the cover", ctx(closed)), .code("in the photo book project, fix the cover", cloud: false))
  }

  func testAskingAboutAProjectIsntCutShort() {
    let open = [SpokenSession(id: "b", title: "Dim the lights", project: "Beach House")]
    var c = ctx(open); c.projects = ["PhotoGlassesClaude", "Beach House"]
    let q = "tell me what's in the Beach House project"
    XCTAssertEqual(VoiceRouter.route(q, c), .tellSession("b", q))
    XCTAssertEqual(VoiceRouter.route("ask Claude Code to " + q, c), .tellSession("b", q))
    XCTAssertEqual(VoiceRouter.route("add a night mode in the Beach House project", c), .tellSession("b", "add a night mode"))
    XCTAssertEqual(VoiceRouter.route("Ask cloud code why the build fails", c), .code("why the build fails", cloud: false))
    XCTAssertEqual(VoiceRouter.route("ask Claude Code to list what's in the Photo Glasses cloth folder", c), .code("list what's in the Photo Glasses cloth folder", cloud: false))
  }

  func testAnotherProjectWhileASessionIsUp() {
    var c = ctx([]); c.projects = ["PhotoGlassesClaude", "shop-api"]; c.runUp = true; c.runProject = "shop-api"
    let other = "what's in the photo glasses claude folder?", same = "add a test to the checkout in the shop api project"
    XCTAssertEqual(VoiceRouter.route(other, c), .code(other, cloud: false))
    XCTAssertEqual(VoiceRouter.route(same, c), .followUp(same))
    c.approvalUp = true
    XCTAssertEqual(VoiceRouter.route(other, c), .ask(other))
  }

  func testTheNearestProject() {
    let all = ["PhotoGlassesClaude", "claude-for-glasses", "shop-api", "shop-site"]
    for s in ["photo glass cloud", "Photo Glasses cloth"] { XCTAssertEqual(VoiceRouter.nearest(s, all), "PhotoGlassesClaude", s) }
    XCTAssertEqual(VoiceRouter.nearest("photo glasses cloth", ["Photo Glasses Claude"] + all), "Photo Glasses Claude", "a name they gave comes first")
    XCTAssertEqual(VoiceRouter.nearest("claude for glasses", all), "claude-for-glasses")
    for s in ["shop", "garden", "", "the app"] { XCTAssertNil(VoiceRouter.nearest(s, all), s) }
  }

  func testATerminalInAnotherProjectIsLeftAlone() {
    let open = [CodeSession(id: "a", title: "Fix the lights", project: "Beach House", lastModified: Date(), origin: .terminal, busy: false, state: .done)]
    let all = ["PhotoGlassesClaude", "Beach House"]
    XCTAssertNil(openTerminal(for: "tell me what's in the photo glass cloud folder", in: open, projects: all))
    XCTAssertEqual(openTerminal(for: "in the beach house project, dim the lights", in: open, projects: all)?.id, "a")
    XCTAssertEqual(openTerminal(for: "dim the lights", in: open, projects: all)?.id, "a")
  }

  func testChatPassesItOn() {
    var h = HandOver()
    XCTAssertEqual(h.take("[["), .wait)
    XCTAssertEqual(h.take("code]]"), .code)
    var a = HandOver()
    XCTAssertEqual(a.take(""), .wait)
    XCTAssertEqual(a.take("[1] is"), .show("[1] is"))
    XCTAssertEqual(a.take(" next"), .show(" next"))
    XCTAssertEqual(a.rest, "")
    var b = HandOver()
    XCTAssertEqual(b.take("["), .wait)
    XCTAssertEqual(b.rest, "[")
  }
}
