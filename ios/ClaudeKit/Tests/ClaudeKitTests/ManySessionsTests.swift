import XCTest
@testable import ClaudeKit

/// Ten or twenty sessions at a time: finding one by name, and what needs the wearer.
final class ManySessionsTests: XCTestCase {
  private var ctx: VoiceContext {
    var c = VoiceContext()
    c.codeReady = true
    c.agents = ["Checkout Bot"]
    c.sessions = [
      SpokenSession(id: "a", title: "Checkout redesign", project: "shop-api"),
      SpokenSession(id: "b", title: "Move sign-in to passkeys", project: "shop-api"),
      SpokenSession(id: "c", title: "Dark mode", project: "family-site"),
      SpokenSession(id: "d", title: "Weekly pipeline report", project: "sales-tools"),
    ]
    return c
  }
  private func route(_ s: String, _ c: VoiceContext? = nil) -> VoiceCommand { VoiceRouter.route(s, c ?? ctx) }

  func testWhatNeedsMe() {
    for s in ["What needs me?", "what's waiting on me", "next one", "Next session."] { XCTAssertEqual(route(s), .nextSession, s) }
    for s in ["my sessions", "Status", "what's running?", "How are my sessions doing?"] { XCTAssertEqual(route(s), .showCode, s) }
    for s in ["my agents", "How are my agents doing?", "How's my job going?", "is my job done", "Show my jobs", "What's the status of my jobs?"] { XCTAssertEqual(route(s), .showAgents, s) }
    XCTAssertEqual(route("next"), .next, "still turns the page")
    var c = ctx; c.codeReady = false
    XCTAssertEqual(route("status", c), .ask("status"))
  }

  func testTellsOneOfThemByName() {
    XCTAssertEqual(route("Tell the checkout one to add Apple Pay"), .tellSession("a", "add Apple Pay"))
    XCTAssertEqual(route("tell dark mode to cover the settings page too"), .tellSession("c", "cover the settings page too"))
    XCTAssertEqual(route("Ask the pipeline report session why the totals changed"), .tellSession("d", "why the totals changed"))
    XCTAssertEqual(route("tell the shop api one to rebase"), .whichSession("the shop api one", ["a", "b"], task: "rebase"))
    XCTAssertEqual(route("tell the shop api one to move the logo"), .whichSession("the shop api one", ["a", "b"], task: "move the logo"), "words of the request never pick the session")
    XCTAssertEqual(route("have the shop api one move the logo"), .whichSession("the shop api one", ["a", "b"], task: "move the logo"))
    XCTAssertEqual(route("have dark mode cover settings"), .tellSession("c", "cover settings"))
    XCTAssertEqual(route("tell the shop api passkeys one to rebase"), .tellSession("b", "rebase"))
  }

  func testNamesTheSessionFirst() {
    var c = ctx
    c.sessions = [SpokenSession(id: "s", title: "Webhook retries", project: "shop-api"), SpokenSession(id: "w", title: "Old webhook work", project: "shop-api", open: false),
                  SpokenSession(id: "t", title: "Trip planner prototype", project: "family-site"), SpokenSession(id: "o", title: "Import albums", project: "family-photos", open: false)]
    for s in ["for the shop-api integration can you add retries", "for the shop API integration, can you add retries", "In shop-api, add retries", "for the webhook one add retries",
              "can you add retries in the webhook session", "add retries for the shop-api integration"] {
      XCTAssertEqual(route(s, c), .tellSession("s", "add retries"), s)
    }
    XCTAssertEqual(VoiceRouter.addressed("Hey Claude, for the shop-api integration can you add retries?").map { route($0, c) }, .tellSession("s", "add retries?"))
    XCTAssertEqual(route("for the shop-api integration, can you rebase"), .whichSession("the shop-api integration", ["a", "b"], task: "rebase"))
    XCTAssertEqual(VoiceRouter.choose("the passkeys one", from: ctx.sessions), "b")
    // Not about a session.
    XCTAssertEqual(route("for the trip, what should I pack?", c), .ask("for the trip, what should I pack?"))
    XCTAssertEqual(route("for dinner can you find a recipe", c), .ask("for dinner can you find a recipe"))
    c.sessions.append(SpokenSession(id: "n", title: "No project", project: ""))
    XCTAssertEqual(route("in family-photos, fix the login bug", c), .code("in family-photos, fix the login bug", cloud: false), "all closed: a new one")
    if case .tellSession = route("in shop-api, start a new session and fix the login bug", c) { XCTFail("they asked for a new one") }
  }

  func testOpensAndStopsByName() {
    XCTAssertEqual(route("Show me the dark mode one"), .openSession("c"))
    XCTAssertEqual(route("how's the checkout redesign going?"), .openSession("a"))
    XCTAssertEqual(route("Stop the pipeline report"), .stopSession("d"))
    XCTAssertEqual(route("stop"), .stop)
  }

  func testLeavesEverythingElseAlone() {
    XCTAssertEqual(route("ask Checkout Bot to refund order 12"), .agent(task: "refund order 12", name: "Checkout Bot"))
    XCTAssertEqual(route("tell me about dark mode"), .ask("tell me about dark mode"))
    XCTAssertEqual(route("tell me a joke"), .ask("tell me a joke"))
    XCTAssertEqual(route("how's the weather at the beach"), .ask("how's the weather at the beach"))
    XCTAssertEqual(route("stop the timer"), .cancelReminder)
    XCTAssertEqual(route("show me that again"), .showLast)
    XCTAssertEqual(route("ask her about the report"), .ask("ask her about the report"))
    // In a meeting, talk about work isn't an order to a session.
    var c = ctx; c.assistantOn = true
    if case .tellSession = route("tell the checkout one to add Apple Pay", c) { XCTFail("sent from a meeting") }
  }

  func testAFreeTerminalComesBeforeOneThatsAsking() {
    func s(_ id: String, _ state: CodeSession.State, _ ago: Double) -> CodeSession {
      CodeSession(id: id, title: id, project: "shop-api", lastModified: Date(timeIntervalSinceNow: -ago), origin: .terminal, busy: state != .done, state: state)
    }
    XCTAssertEqual(openTerminal(for: "in shop-api, add a test", in: [s("asking", .needs, 1), s("busy", .working, 2), s("old", .done, 900), s("free", .done, 60)])?.id, "free")
  }

  func testReadsTheBoardFromTheServer() throws {
    let s = try XCTUnwrap(codeSession(["id": "x", "title": "T", "project": "p", "lastModified": 1000, "origin": "open", "status": "waiting", "state": "needs", "note": "Has a question"]))
    XCTAssertEqual([s.state, .needs], [.needs, s.state])
    XCTAssertEqual(s.origin, .open)
    XCTAssertEqual(s.note, "Has a question")
    // A server from before this said only whether it was busy.
    XCTAssertEqual(codeSession(["id": "x", "status": "idle", "origin": "keyboard"])?.state, .earlier)
    XCTAssertEqual(codeSession(["id": "x", "status": "running", "origin": "terminal"])?.state, .working)
  }

  func testWhatCameInTogetherIsTakenInTogether() async {
    let (events, out) = AsyncStream<Int>.makeStream()
    for n in 0..<400 { out.yield(n) }
    var got: [Int] = [], turns = 0
    for await all in events.together() {
      XCTAssertFalse(all.isEmpty)
      got += all
      turns += 1
      // More comes in while the screen is worked out. Then it ends, and nothing gets lost on the way.
      try? await Task.sleep(for: .milliseconds(20))
      if got.count == 400 { for n in 400..<500 { out.yield(n) } }
      if got.count == 500 { out.yield(500); out.finish() }
    }
    XCTAssertEqual(got, Array(0...500))
    XCTAssertLessThan(turns, 20)
  }

  func testANewTurnStartsClean() {
    var f = Feed()
    f.apply(.text("First.")); f.apply(.phase(.done, "Done")); f.apply(.done(stopReason: "end_turn", elapsedMs: 1))
    XCTAssertEqual(f.text, "First.")
    f.apply(.phase(.thinking, "Thinking")); f.apply(.text("Second."))
    XCTAssertEqual(f.text, "Second.")
    XCTAssertTrue(f.isBusy)
  }
}
