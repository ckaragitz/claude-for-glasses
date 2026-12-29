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

  /// A finished job doesn't get new work without a plan, and `.code` is what's planned.
  func testAProjectWhereEverythingHasFinishedGetsANewTask() {
    let done = SpokenSession(id: "p", title: "Speed up search", project: "shop-api", finished: true), other = SpokenSession(id: "d", title: "Dark mode", project: "family-site")
    let more = SpokenSession(id: "q", title: "Webhook retries", project: "shop-api", finished: true), busy = SpokenSession(id: "w", title: "Checkout totals", project: "shop-api")
    let short = ["in shop-api, fix the checkout bug", "with shop-api, can you fix the checkout bug", "for the shop-api integration, can you fix the checkout bug", "fix the checkout bug in the shop project"]
    for s in said + short {
      XCTAssertEqual(VoiceRouter.route(s, ctx([done, other])), .code(s, cloud: false), s)
      XCTAssertEqual(VoiceRouter.route(s, ctx([done, more, other])), .code(s, cloud: false), s + " (doesn't ask which finished one)")
      XCTAssertEqual(VoiceRouter.route(s, ctx([done, busy, other])), .tellSession("w", "fix the checkout bug"), s + " (one is still working there)")
    }
    for s in ["tell shop-api to fix the checkout bug", "have shop-api fix the checkout bug"] {
      XCTAssertEqual(VoiceRouter.route(s, ctx([done, more, other])), .code(s, cloud: false), s)
      XCTAssertEqual(VoiceRouter.route(s, ctx([done, busy, other])), .tellSession("w", "fix the checkout bug"), s)
    }
    XCTAssertEqual(VoiceRouter.route("ask shop-api why the totals changed", ctx([done, other])), .tellSession("p", "why the totals changed"), "it knows what it did")
    // Said without a comma, or about it instead of in it.
    var c = ctx([SpokenSession(id: "b", title: "Dim the lights", project: "Beach House", finished: true)]); c.projects = ["Beach House"]
    for s in ["in beach house add a night mode", "tell me what's in the Beach House project"] { XCTAssertEqual(VoiceRouter.route(s, c), .code(s, cloud: false), s) }
  }

  func testAFinishedJobThatsNamedGoesOn() {
    let c = ctx([SpokenSession(id: "p", title: "Speed up search", project: "shop-api", finished: true), SpokenSession(id: "q", title: "Webhook retries", project: "shop-api", finished: true)])
    for s in ["tell the webhook one to add a test", "for the webhook retries, can you add a test", "in the shop-api webhook session, add a test"] {
      XCTAssertEqual(VoiceRouter.route(s, c), .tellSession("q", "add a test"), s)
    }
    XCTAssertEqual(VoiceRouter.route("tell the shop-api one to add a test", c), .whichSession("the shop-api one", ["p", "q"], task: "add a test"), "they said it's a session they mean")
    XCTAssertEqual(VoiceRouter.route("how's the webhook one going?", c), .openSession("q"))
  }

  func testAFinishedJobOnTheDisplay() {
    var c = ctx([SpokenSession(id: "p", title: "Speed up search", project: "shop-api", finished: true), SpokenSession(id: "d", title: "Dark mode", project: "family-site", finished: true)])
    c.projects = ["shop-api", "family-site"]; c.runUp = true; c.runDone = true; c.runProject = "shop-api"
    let same = "in the shop-api project, add a test"
    XCTAssertEqual(VoiceRouter.route(same, c), .followUp(same), "it's about the one they see")
    for s in ["in the family-site project, add a test", "with family-site, can you add a test"] { XCTAssertEqual(VoiceRouter.route(s, c), .code(s, cloud: false), s) }
    c.runProject = nil
    XCTAssertEqual(VoiceRouter.route(same, c), .code(same, cloud: false), "an agent's job is on the display")
  }

  func testAProjectOfOneWordWhileAJobIsUp() {
    var c = ctx([]); c.projects = ["recipes", "App", "shop-api"]; c.runUp = true; c.runProject = "shop-api"
    for done in [false, true] {
      c.runDone = done
      for s in ["in recipes, fix the date bug", "In Recipes fix the date bug", "for recipes add a search box", "in recipes, translate the menu", "in recipes I want to add a search box",
                "in recipes, the date is wrong, fix it"] { XCTAssertEqual(VoiceRouter.route(s, c), .code(s, cloud: false), s) }
      for s in ["in the recipes, fix the dates too", "in general, make it shorter", "in recipe cards, use a bigger font", "in recipes", "in app fix the header", "add recipes to the menu", "on recipes the menu is cut off", "in recipes what's left to do?"] {
        XCTAssertEqual(VoiceRouter.route(s, c), .followUp(s), s)
      }
    }
    c.runProject = "recipes"
    XCTAssertEqual(VoiceRouter.route("in recipes, fix the date bug", c), .followUp("in recipes, fix the date bug"))
    c.runProject = "shop-api"; c.approvalUp = true
    XCTAssertEqual(VoiceRouter.route("in recipes, fix the date bug", c), .ask("in recipes, fix the date bug"))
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
    // What can't be told anything from here isn't planned first, only to be refused after the yes.
    let takes = [CodeSession.Origin.glasses, .keyboard, .terminal, .cloud, .open, .background, .cowork, .project].filter { CodeSession(id: "x", title: "x", project: "x", lastModified: Date(), origin: $0, busy: false).takesTasks }
    XCTAssertEqual(takes, [.glasses, .keyboard, .terminal, .cloud, .background])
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
    func read(_ pieces: [String]) -> (shown: String, HandOver) {
      var h = HandOver(), shown = ""
      for p in pieces { shown += h.take(p) ?? "" }
      return (shown, h)
    }
    let (shown, h) = read(["", "[[", "code: Beach", " House]] dim the", " lights at ten"])
    XCTAssertEqual(shown, "")
    XCTAssertEqual(h.request, .init(place: .project("Beach House"), task: "dim the lights at ten"))
    XCTAssertEqual(h.rest, "")
    XCTAssertEqual(read(["[[session: 2]] add a test"]).1.request, .init(place: .session(2), task: "add a test"))
    XCTAssertEqual(read(["[[sh", "ow: 3]]"]).1.request, .init(place: .show(3), task: ""))
    XCTAssertEqual(read(["\n[[code]]\nlist my\ndownloads"]).1.request, .init(place: .anywhere, task: "list my\ndownloads"))
    for answer in ["[1] is the first", "It's sunny.", "[", "[[session: which]] hm"] {
      let (shown, h) = read(answer.map(String.init))
      XCTAssertNil(h.request, answer)
      XCTAssertEqual(shown + h.rest, answer)
    }
  }

  func testAnAgentsTaskAboutAProject() {
    let mine = ["Photo Book", "Shop API"]
    for t in ["In the photo book project, find three things that could be better", "in photo book, find three things that could be better", "what's in the shop API folder", "Look through the photo-book repo for dead code"] {
      XCTAssertTrue(VoiceRouter.belongsToCode(t, projects: mine), t)
    }
    for t in ["Research the best carry-on bag", "Make a slide deck about the photo book project", "Compare three photo book printers", "Plan a trip in the Alps for the family"] {
      XCTAssertFalse(VoiceRouter.belongsToCode(t, projects: mine), t)
    }
  }

  func testWhatChatIsToldAboutTheComputer() {
    let s = [CodeSession(id: "a", title: "Fix the lights", project: "Beach House", lastModified: Date(), origin: .glasses, busy: true),
             CodeSession(id: "b", title: "New cover", project: "PhotoBook", lastModified: Date(), origin: .terminal, busy: false),
             CodeSession(id: "c", title: "Tidy up", project: "PhotoBook", lastModified: Date(), origin: .open, busy: true)]
    XCTAssertEqual(HandOver.context(projects: [CodeProject(name: "Beach House", folder: "BoardThing"), CodeProject(name: "PhotoBook")], sessions: s), """
      Claude Code is connected to their computer.
      Their projects there: Beach House (folder BoardThing); PhotoBook
      Open sessions:
      1. Beach House: Fix the lights (working)
      2. PhotoBook: New cover (finished, ready for more)
      3. PhotoBook: Tidy up (working, can be shown but not told anything)
      """)
  }
}
