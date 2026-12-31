import XCTest
@testable import ClaudeKit

/// Claude Projects: what the helper sends, what's said about it and when, and what people say to it.
final class ProjectsTests: XCTestCase {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  func thread(_ id: String, _ title: String, _ state: ProjectThread.State, ask: ProjectThread.Ask? = nil, last: String? = nil, ago: Double = 60) -> ProjectThread {
    var t = ProjectThread(id: id, title: title, state: state)
    t.at = now - ago
    t.ask = ask
    if let last { t.said = [.init(you: false, text: last, at: now - ago)] }
    return t
  }
  func question(_ id: String = "q1", tool: String? = nil) -> ProjectThread.Ask { .init(id: id, text: "Which **day**?", options: tool == nil ? ["The photos", "The order"] : [], at: now - 60, tool: tool) }
  /// What the helper makes of a thread that waits, when nobody says for what.
  let unsaid = ProjectThread.Ask(id: "blocked-cmsg_1", text: "It's waiting for you in the Claude app. It can't say here what for.", at: Date(timeIntervalSince1970: 1_800_000_000), late: true)
  var book: ProjectBoard {
    ProjectBoard(id: "chan_book", name: "Photo book", threads: [
      thread("cmsg_1", "Cover shows the wrong day", .needs, ask: question()), thread("cmsg_2", "Faster photo upload", .review, last: "Done."), thread("cmsg_3", "Print preview", .working),
    ])
  }
  var shop: ProjectBoard { ProjectBoard(id: "chan_shop", name: "Shop Checkout", threads: [thread("cmsg_4", "Remember cards", .working), thread("cmsg_5", "Print receipts", .idle, last: "Stopped here.")]) }

  // MARK: The helper

  func testReadsProjectsFromTheHelperAndAnswersThem() async throws {
    let c = CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token)!
    let (all, setup) = try await c.boards()
    XCTAssertFalse(setup.open)
    let b = try XCTUnwrap(all.first { $0.id == "chan_demo" }), blurry = try XCTUnwrap(b.thread("cmsg_blurry"))
    XCTAssertEqual(b.name, "Photo book")
    XCTAssertEqual(blurry.state, .needs)
    XCTAssertEqual(blurry.ask?.options, ["Sharpen them", "Leave them out"])
    XCTAssertEqual(b.sorted.first?.id, "cmsg_blurry")
    XCTAssertEqual(b.thread("cmsg_share")?.pull?.number, 12)
    XCTAssertFalse(b.thread("cmsg_share")!.made.isEmpty)
    XCTAssertEqual(b.ideas.count, 2)
    XCTAssertEqual(b.thread(ProjectBoard.lead)?.id, ProjectBoard.lead)

    let alerts = c.alerts()
    let heard = Task { for await a in alerts { if case .board(let id) = a { return id } }; return "" }
    try await Task.sleep(nanoseconds: 500_000_000)
    let told = try await c.tell("chan_demo", "cmsg_blurry", "Sharpen them")
    XCTAssertEqual(told.board.thread("cmsg_blurry")?.state, .working)
    let id = await heard.value
    XCTAssertEqual(id, "chan_demo")

    let store = try await c.board("chan_shop"), keys = try XCTUnwrap(store.thread("cmsg_keys")), ask = try XCTUnwrap(keys.ask)
    XCTAssertEqual(ask.tool, "Bash")
    XCTAssertEqual(ask.detail, "npm run db:migrate -- --env test")
    XCTAssertEqual(store.thread("cmsg_cards")?.stopped == nil, false)
    let after = try await c.decide("chan_shop", "cmsg_keys", ask: ask.id, allow: true)
    XCTAssertEqual(after.thread("cmsg_keys")?.state, .working)
    do { _ = try await c.decide("chan_shop", "cmsg_keys", ask: ask.id, allow: false); XCTFail("answered twice") } catch {}
    try await c.rename("chan_shop", to: "The shop")
    let renamed = try await c.board("chan_shop").name
    XCTAssertEqual(renamed, "The shop")
    try await c.rename("chan_shop", to: "Shop checkout")
  }

  func testSomethingNewFromTheHelperIsNoError() {
    XCTAssertEqual(ProjectThread(["id": "a", "title": "A", "state": "sleeping"])?.state, .idle)
    XCTAssertNil(ProjectBoard(["id": "a", "name": "A"]))
    XCTAssertEqual(codeAlert(["type": "board", "id": "chan_1"]), .board("chan_1"))
  }

  // MARK: In a few words

  func testStatusUsesTheClaudeAppsWords() {
    let utc = TimeZone(identifier: "UTC")!
    XCTAssertEqual(book.threads[0].status(now: now), "Asks you: Which day?")
    let delete = ProjectThread.Ask(id: "d", text: "Delete the artifact “Trip plan”", tool: "mcp__claude-artifacts__delete_artifact")
    XCTAssertEqual(thread("a", "A", .needs, ask: delete).status(now: now), "Asks you: Delete the artifact “Trip plan”?", "what it wants, not only that it wants something")
    var there = delete
    there.late = true
    XCTAssertEqual(thread("a", "A", .needs, ask: there).status(now: now), "Asks in the Claude app: Delete the artifact “Trip plan”?")
    XCTAssertEqual(thread("a", "A", .needs, ask: unsaid).status(now: now), "Waits for you in the Claude app")
    XCTAssertEqual(thread("a", "A", .finished).status(now: now), "Finished")
    var t = thread("a", "A", .review)
    t.pull = .init(url: "https://github.com/a/b/pull/48", number: 48, checks: .passed)
    XCTAssertEqual(t.status(now: now), "Finished, pull request 48 can go in")
    // Nobody said how its checks are doing, or it's over.
    t.pull?.checks = nil
    XCTAssertEqual(t.status(now: now), "Finished, pull request 48 is open")
    t.pull?.state = .closed
    XCTAssertEqual(t.status(now: now), "Finished, pull request 48 is closed")
    t.pull?.state = .open
    t.pull?.checks = .failed
    XCTAssertEqual(t.status(now: now), "Finished, but a check failed")
    t.state = .landing; t.pull?.checks = .running
    XCTAssertEqual(t.status(now: now), "Merging when the checks pass")
    t = thread("a", "A", .working)
    t.steps = [PlanItem("x", .done), PlanItem("y", .doing)]; t.session = "s"
    XCTAssertEqual(t.status(now: now), "Working: y")
    t.steps = [PlanItem("x", .done), PlanItem("Run all the tests", now: "Running all the tests", .doing)]
    XCTAssertEqual(t.status(now: now), "Working: running all the tests")
    t.steps = [PlanItem("x", .done), PlanItem("CI is green", .doing)]
    XCTAssertEqual(t.status(now: now), "Working: CI is green")
    t.steps = [PlanItem("x", .done), PlanItem("y", .todo)]
    XCTAssertEqual(t.status(now: now), "Working, 1 of 2 steps done")
    t = thread("a", "A", .resting)
    t.until = now + 3600   // 2027-01-15, 9:00 in UTC
    XCTAssertEqual(t.status(now: now, zone: utc), "Resting until 9 AM")
    t.until = now + 3 * 86400 + 900
    XCTAssertEqual(t.status(now: now, zone: utc), "Resting until Mon 8:15 AM")
    t = thread("a", "A", .needs)
    t.stopped = "No access"
    XCTAssertEqual(t.status(now: now), "Stopped: No access")

    XCTAssertEqual(book.status(now: now), "Has a question")
    XCTAssertEqual(shop.status(now: now), "1 working")
    var b = book
    b.threads += [t, thread("c", "C", .needs, ask: question(tool: "Bash"))]
    XCTAssertEqual(b.status(now: now), "Has a question, wants your OK, 1 stopped")
    XCTAssertEqual(b.brief(now: now), "3 need you")
    b.threads = [thread("a", "A", .finished), thread("b", "B", .finished), thread("c", "C", .finished)]
    XCTAssertEqual([b.status(now: now), b.tally ?? "", [b].status], ["Nothing needs you", "", "Nothing needs you"], "finished ones aren't waiting for anyone")
    XCTAssertTrue([b].catchUp.isEmpty)
    b.threads[0] = thread("a", "A", .needs, ask: unsaid)
    XCTAssertEqual(b.status(now: now), "1 waits in the Claude app")
    b.threads = [thread("a", "A", .resting), thread("b", "B", .done)]
    XCTAssertNotNil(b.resting)
    b.threads.append(thread("f", "F", .finished))
    XCTAssertNotNil(b.resting, "one that's finished isn't at work")
    b.threads.append(thread("c", "C", .working))
    XCTAssertNil(b.resting, "one of them can still work")
  }

  func testAProjectIsAListWithWhatNeedsThemFirst() {
    func shown(_ b: ProjectBoard) -> [String] {
      b.rows.map { switch $0 { case .thread(let t): t.title; case .ideas(let i): "\(i.count) ideas"; case .quiet(let q): "\(q.count) quiet" } }
    }
    var b = book
    XCTAssertEqual(shown(b), ["Cover shows the wrong day", "Faster photo upload", "Print preview"])
    XCTAssertEqual(b.inShort(now: now), "1 needs you, 1 ready for review")
    b.threads.append(thread("d", "Fix the title font", .done))
    XCTAssertEqual(shown(b).last, "Fix the title font", "one alone has its own row")
    XCTAssertTrue(b.quiet.isEmpty)
    b.threads += [thread("e", "Photo captions", .finished), thread("f", "Dark mode", .idle)]
    b.ideas = [.init(title: "Page numbers")]
    XCTAssertEqual(shown(b), ["Cover shows the wrong day", "Faster photo upload", "Print preview", "1 ideas", "3 quiet"])
    XCTAssertEqual(b.quiet.map(\.title), ["Photo captions", "Dark mode", "Fix the title font"])
    b.lead = thread(ProjectBoard.lead, "Orchestrator", .needs, ask: question("l"))
    XCTAssertEqual(shown(b).first, "Orchestrator")
    XCTAssertEqual(shop.inShort(now: now), "1 working")
    XCTAssertEqual(ProjectBoard(id: "x", name: "X").inShort(now: now), "No threads yet")
    XCTAssertEqual(ProjectBoard(id: "x", name: "X", threads: [thread("a", "A", .finished)]).inShort(now: now), "Nothing needs you")
  }

  func testAShortQuestionLeavesRoomForItsPicture() {
    XCTAssertTrue(question().isShort)
    XCTAssertTrue(ProjectThread.Ask(id: "a", text: "What should it be called?").isShort)
    XCTAssertFalse(ProjectThread.Ask(id: "a", text: "Which one?", options: ["One", "Two", "Three", "Four"]).isShort)
    XCTAssertFalse(ProjectThread.Ask(id: "a", text: String(repeating: "A long one. ", count: 30)).isShort)
    XCTAssertFalse(question(tool: "Bash").isShort)
  }

  func testEveryThreadGetsAnIconThatFits() {
    let want: [String: ThreadTopic] = ["Cover shows the wrong day": .calendar, "Faster photo upload": .upload, "Print preview": .page, "Share a book by link": .link, "Sign in with passkeys": .key, "Fix the blurry photos": .image,
                                       "Remember cards": .money, "Dark mode": .paint, "Build the thing": .tool, "Zzz": .code, "Fix the crash": .bug]
    for (title, topic) in want { XCTAssertEqual(ThreadTopic.of(title), topic, title) }
    XCTAssertEqual(Set(ThreadTopic.allCases.map(\.symbol)).count, ThreadTopic.allCases.count)
  }

  // MARK: What to say, and when

  func testEachThingIsSaidOnceAndAgainAfterTenMinutes() {
    var w = ProjectWatch()
    let first = w.take([book, shop], now: now)
    XCTAssertEqual(first.map(\.headline), ["Cover shows the wrong day needs you", "Faster photo upload is ready for review"])
    XCTAssertEqual(first[0].text, "Which day?")
    XCTAssertEqual(w.take([book, shop], now: now + 300), [])
    XCTAssertEqual(w.next([book, shop]), now + 600)
    XCTAssertEqual(w.take([book, shop], now: now + 601).map(\.headline), ["Cover shows the wrong day still needs you"], "only what waits for them")
    XCTAssertNil(w.next([book, shop]))
    XCTAssertEqual(w.take([book, shop], now: now + 2000), [], "twice is enough")

    var b = book
    b.threads[0].ask = question("q2")
    XCTAssertEqual(w.take([b, shop], now: now + 2100).map(\.kind), [.question], "a new question is news")
    b.threads[0].ask = nil
    b.threads[0].stopped = "No access"
    XCTAssertEqual(w.take([b], now: now + 2200).map(\.kind), [.stopped])
    // It comes back from the app's own storage.
    let kept = try? JSONDecoder().decode(ProjectWatch.self, from: JSONEncoder().encode(w))
    XCTAssertEqual(kept, w)
  }

  func testAThreadThatOnlyFinishedAsksForNothing() {
    var w = ProjectWatch(), b = book
    b.threads = [thread("a", "Fix the photos", .finished, last: "They're sharp now."), thread("b", "Print preview", .needs, ask: unsaid)]
    let news = w.take([b], now: now)
    XCTAssertEqual(news.map(\.headline), ["Fix the photos is done", "Print preview waits for you in the Claude app"])
    XCTAssertEqual(news.map(\.waits), [false, false], "no alarm when nobody can say what it's about")
    XCTAssertNil(w.next([b]), "and it isn't said twice")
    b.threads[1].ask = .init(id: "p", text: "Merge pull request 12 in GitHub", at: now, tool: "mcp__github__merge")
    let wants = w.take([b], now: now)
    XCTAssertEqual(wants.map(\.headline), ["Print preview wants your OK"])
    XCTAssertEqual(wants.map(\.text), ["Merge pull request 12 in GitHub?"])
    b.threads.remove(at: 1)
    b.lead = thread(ProjectBoard.lead, "Orchestrator", .finished, last: "All of it is in.")
    XCTAssertEqual(w.take([b], now: now).map(\.kind), [.message])
  }

  func testNoAlertForWhatTheyLookAtOrDontWant() {
    var w = ProjectWatch(), quiet = ProjectAlerts()
    XCTAssertEqual(w.take([book], now: now, looking: "chan_book"), [])
    var glasses = ProjectWatch()
    XCTAssertEqual(glasses.take([book], now: now, wearing: "chan_book").map(\.waits), [true], "what waits is said, also while its project is up on the glasses")
    XCTAssertEqual(w.take([book], now: now + 5), [], "they saw it")
    XCTAssertEqual(w.next([book], now: now + 900, looking: "chan_book"), now + 960, "once they look away, and not all the time until then")
    quiet.needs = false
    XCTAssertNil(w.next([book], now: now + 900, wants: quiet), "nothing to wait for when it won't be said")
    quiet.needs = true
    w = ProjectWatch()
    quiet.review = false
    XCTAssertEqual(w.take([book], now: now, wants: quiet).map(\.kind), [.question])
    // Nothing at a plan's limit, and nothing old, like after a night with the app closed.
    w = ProjectWatch()
    let old = ProjectBoard(id: "c", name: "C", threads: [thread("a", "A", .resting), thread("b", "B", .review, last: "x", ago: 9000), thread("d", "D", .needs, ask: .init(id: "q", text: "?", at: now - 9000), ago: 9000)])
    XCTAssertEqual(w.take([old], now: now).map(\.kind), [.question], "a question still waits")
    // A turn is only news for those who want it.
    w = ProjectWatch()
    XCTAssertEqual(w.take([shop], now: now), [])
    quiet.turns = true
    w = ProjectWatch()
    XCTAssertEqual(w.take([shop], now: now, wants: quiet).map(\.headline), ["Print receipts finished a turn"])
    // The orchestrator's result is one message, also once its turn is over.
    w = ProjectWatch()
    var lead = shop
    lead.lead.state = .working
    lead.lead.said = [.init(you: false, text: "All done.", at: now)]
    XCTAssertEqual(w.take([lead], now: now).map(\.kind), [.message])
    lead.lead.state = .review
    XCTAssertEqual(w.take([lead], now: now + 30), [])
    w = ProjectWatch()
    // The orchestrator writes to them.
    var b = shop
    b.lead.said = [.init(you: false, text: "All done", at: now)]
    XCTAssertEqual(w.take([b], now: now).map(\.headline), ["Shop Checkout wrote to you"])
    XCTAssertEqual((try? JSONDecoder().decode(ProjectAlerts.self, from: Data("{}".utf8))), ProjectAlerts())
  }

  func testWhatTheProjectMadeOfYourWords() {
    var after = book
    after.threads.append(thread("cmsg_9", "Photo on the back cover", .working))
    after.told = [.init(from: ProjectBoard.lead, to: "cmsg_3", text: "Bigger numbers", at: now), .init(from: "cmsg_2", to: "lead", text: "Done", at: now)]
    let a = ProjectAnswer(from: book, to: after)
    XCTAssertEqual(a.headline, "1 new thread, 1 told")
    XCTAssertEqual(a.told.map(\.title), ["Print preview"])
    XCTAssertNil(a.says)
    XCTAssertNil(ProjectAnswer(from: book, to: book).headline)
    after.threads[2].said = [.init(you: true, text: "Need me?", at: now), .init(you: false, text: "No, I'm fine.", at: now)]
    let own = ProjectAnswer(from: book, to: after, for: "cmsg_3")
    XCTAssertEqual(own.says, "No, I'm fine.")
    XCTAssertNil(own.headline, "a thread's answer is about itself")
  }

  // MARK: Out loud

  private func ctx(_ up: ProjectSpot? = nil) -> VoiceContext {
    var c = VoiceContext()
    c.boards = [book, shop]
    c.codeReady = true
    c.projects = ["photo-book"]
    c.projectUp = up
    return c
  }

  func testProjectsAndThreadsByName() {
    let lead = ProjectSpot("chan_book"), preview = ProjectSpot("chan_book", "cmsg_3"), cover = ProjectSpot("chan_book", "cmsg_1")
    let want: [(String, ProjectCommand)] = [
      ("Show my projects", .list), ("projects", .list),
      ("Open Photo Book", .open(lead)), ("open the photo book project", .open(lead)), ("How's Photo Book doing?", .open(lead)),
      ("Tell Photo Book to add a photo on the back cover", .tell(lead, "add a photo on the back cover")),
      ("Tell Photo Book not to merge please", .tell(lead, "not to merge please")), ("Please tell Photo Book to delete the Drafts, please.", .tell(lead, "delete the Drafts, please.")),
      ("Tell Photo Book to print it at 8:30", .tell(lead, "print it at 8:30")),
      ("Tell the Photo Book project that the page size is 8 by 10", .tell(lead, "the page size is 8 by 10")),
      ("Ask Photo Book how far the cover is", .tell(lead, "how far the cover is")),
      ("In the photo book project, make the numbers bigger", .tell(lead, "make the numbers bigger")),
      ("For Photo Book: use the new Logo", .tell(lead, "use the new Logo")),
      ("Tell Print preview to show two pages", .tell(preview, "show two pages")),
      ("tell the preview thread to use A4", .tell(preview, "use A4")),
      ("open the cover thread", .open(cover)), ("Show me the wrong day one", .open(cover)),
      ("Stop print preview", .stop(preview)), ("Tell Print Preview to stop", .stop(preview)),
      ("Does print preview need me?", .needMe(preview)),
      ("Catch me up on my projects", .catchUp),
    ]
    for (said, c) in want { XCTAssertEqual(VoiceRouter.route(said, ctx()), .project(c), said) }
    // Names as people write them, and as they say them.
    var odd = ctx()
    odd.boards = [ProjectBoard(id: "app", name: "MyApp for iOS", threads: [thread("i", "iPhone layout", .working), thread("g", "GitHub sign-in", .working), thread("p", "PhotoGrid", .working)])]
    for (said, id) in [("open the iPhone layout thread", "i"), ("open iphone layout", "i"), ("open the GitHub thread", "g"), ("open the photo grid thread", "p"), ("open photogrid", "p")] {
      XCTAssertEqual(VoiceRouter.route(said, odd), .project(.open(ProjectSpot("app", id))), said)
    }
    XCTAssertEqual(VoiceRouter.route("open my app for ios", odd), .project(.open(ProjectSpot("app"))))
    // Two threads start with "Print".
    guard case .project(.which(_, let which)) = VoiceRouter.route("tell the print thread to hurry", ctx()) else { return XCTFail() }
    XCTAssertEqual(which.count, 2)
    XCTAssertEqual(VoiceRouter.route("tell the print thread to hurry", ctx(lead)), .project(.tell(preview, "hurry")), "the project that's up comes first")
  }

  func testWithAProjectUp() {
    let lead = ProjectSpot("chan_book"), preview = ProjectSpot("chan_book", "cmsg_3")
    XCTAssertEqual(VoiceRouter.route("Make the page numbers bigger", ctx(preview)), .project(.tell(preview, "Make the page numbers bigger")))
    XCTAssertEqual(VoiceRouter.route("fix the bug in the login code", ctx(lead)), .project(.tell(lead, "fix the bug in the login code")), "not a job on the Mac")
    XCTAssertEqual(VoiceRouter.route("tell the project I'm done", ctx(preview)), .project(.tell(lead, "I'm done")))
    XCTAssertEqual(VoiceRouter.route("tell it to wait", ctx(preview)), .project(.stop(preview)))
    XCTAssertEqual(VoiceRouter.route("show the threads", ctx(lead)), .project(.threads))
    XCTAssertEqual(VoiceRouter.route("Do you need me?", ctx(preview)), .project(.needMe(preview)))
    XCTAssertEqual(VoiceRouter.route("What's the weather in Rome?", ctx(lead)), .ask("What's the weather in Rome?"))
    XCTAssertEqual(VoiceRouter.route("go home", ctx(lead)), .home)
    XCTAssertEqual(VoiceRouter.route("set a timer for 5 minutes", ctx(lead)).step, "set a timer")
    var c = ctx(lead)
    c.ideasUp = true
    XCTAssertEqual(VoiceRouter.route("start them all", c), .project(.startAll))
    XCTAssertEqual(VoiceRouter.route("yes", c), .project(.tell(lead, "yes")), "it can be about something else on that screen")
    c.ideasAsked = true
    XCTAssertEqual(VoiceRouter.route("yes", c), .project(.startAll))
    c.ideasUp = false; c.ideasAsked = false; c.mergeUp = true
    XCTAssertEqual(VoiceRouter.route("merge it", c), .project(.merge))
    c.mergeUp = false
    XCTAssertEqual(VoiceRouter.route("merge it", c), .project(.tell(lead, "merge it")))
    // Its question, and its approval, go the same way as a job's.
    c.options = ["The photos", "The order"]
    XCTAssertEqual(VoiceRouter.route("the first one", c), .answer("The photos"))
    c.options = nil; c.approvalUp = true
    XCTAssertEqual(VoiceRouter.route("allow it", c), .approve(true))
  }

  func testEverythingElseGoesWhereItAlwaysWent() {
    for said in ["What's the weather?", "Tell me about photo books", "Remind me to print receipts at five", "Open the garage", "show me the preview", "Stop", "ask Research to compare photo printers", "tell me a joke",
                 "remember that the cover is blue", "What's on my list?", "go back", "next"] {
      var none = ctx(), agents = ctx()
      none.boards = []
      none.agents = ["Research"]; agents.agents = ["Research"]
      XCTAssertEqual(VoiceRouter.route(said, agents), VoiceRouter.route(said, none), said)
    }
    var c = ctx()
    c.assistantOn = true
    XCTAssertEqual(VoiceRouter.route("tell Photo Book to add a page", c), .ask("tell Photo Book to add a page"), "in a meeting it's the talk's")
  }

  func testWithoutProjectsTheirFoldersAreMeant() {
    var none = ctx()
    none.boards = []
    none.onlyFolders = true
    for said in ["my projects", "Show me my projects", "projects", "How are my projects doing?", "show me all my projects"] {
      XCTAssertEqual(VoiceRouter.route(said, ctx()), .project(.list), said)
      // The same on every screen: never words for a job, or a new one.
      for set: (inout VoiceContext) -> Void in [{ _ in }, { $0.runUp = true }, { $0.onCode = true }, { $0.onAgents = true }, { $0.draftOpen = true }] {
        var c = none
        set(&c)
        XCTAssertEqual(VoiceRouter.route(said, c), .ask(said), said)
      }
      var late = none
      late.onlyFolders = false
      XCTAssertEqual(VoiceRouter.route(said, late), .project(.list), "their computer hasn't said yet, and the page asks it again")
    }
    for said in ["Show my Claude projects", "show me my cloud projects", "open Claude Code projects"] {
      XCTAssertEqual(VoiceRouter.route(said, none), .project(.list), "the page says how to connect them")
    }
    none.onlyFolders = false; none.codeReady = false
    XCTAssertEqual(VoiceRouter.route("my projects", none), .ask("my projects"), "there's no computer that could have any")
  }

  func testAProjectIsNoChangeToThePlanThatsUp() {
    func elsewhere(_ said: String, question: [String]? = nil, _ set: (inout VoiceContext) -> Void = { _ in }) -> Bool {
      var c = ctx()
      c.planUp = true
      set(&c)
      return VoiceRouter.plan(said, question: question).map { VoiceRouter.means(VoiceRouter.route(said, c), ratherThan: $0, said: said) } ?? true
    }
    for said in ["my projects", "open Photo Book", "show me the photo book project", "catch me up on my projects", "tell Photo Book to add a back cover", "Can you tell Photo Book to add a back cover?", "OK, tell Photo Book to wait for me",
                 "ask Photo Book how far the cover is", "does Print preview need me?", "stop print preview", "how's Photo Book doing?", "open the cover thread", "tell the print thread to hurry", "open the print thread"] { XCTAssertTrue(elsewhere(said), said) }
    for said in ["in Photo Book, make the numbers bigger", "for Photo Book, use the new logo", "have the cover show two photos", "show the print preview", "go through them", "make it blue"] { XCTAssertFalse(elsewhere(said), said) }
    XCTAssertTrue(elsewhere("my projects") { $0.boards = []; $0.onlyFolders = true }, "Claude names their folders, and the plan stays as it is")
    // An answer to its question, unless it can only mean the page.
    for said in ["Projects", "my projects"] { XCTAssertFalse(elsewhere(said, question: ["Chat", "Code"]), said) }
    XCTAssertTrue(elsewhere("show me my projects", question: ["Chat", "Code"]))
    XCTAssertFalse(elsewhere("in Photo Book, make the numbers bigger", question: ["Bigger", "Smaller"]), "it goes by all they said, not by the option")
    // The same over a report.
    func leaves(_ said: String) -> Bool { VoiceRouter.means(VoiceRouter.route(said, ctx()), ratherThan: FeedbackCommand.answer(said), said: said) }
    XCTAssertFalse(leaves("Projects"), "Which screen was it?")
    XCTAssertFalse(leaves("Tell Photo Book to add a page did nothing"), "that's what's wrong")
    XCTAssertTrue(leaves("open Photo Book"))
  }
}

final class ThreadArtTests: XCTestCase {
  private func thread(_ id: String, _ state: ProjectThread.State) -> ProjectThread { ProjectThread(id: id, title: "Thread \(id)", state: state) }

  func testEveryIconIsALineThatCanBeDrawn() {
    for t in ThreadTopic.allCases {
      let steps = Art.steps(t.path)
      XCTAssertGreaterThan(steps.count, 2, t.rawValue)
      guard case .move = steps.first else { return XCTFail("\(t) doesn't begin with a place") }
      for s in steps {
        let points: [Double] = switch s { case .move(let x, let y), .line(let x, let y): [x, y]; case .curve(let a, let b, let c, let d, let e, let f): [a, b, c, d, e, f]; case .close: [] }
        XCTAssertTrue(points.allSatisfy { (0...24).contains($0) }, t.rawValue)
      }
    }
    XCTAssertEqual(Art.steps("M1 2L3 4C5 6 7 8 9 10ZM1.5 -2"), [.move(1, 2), .line(3, 4), .curve(5, 6, 7, 8, 9, 10), .close, .move(1.5, -2)])
  }

  func testTheTreeHasRoomForFour() {
    func board(_ states: [ProjectThread.State]) -> ProjectBoard { ProjectBoard(id: "b", name: "B", threads: states.enumerated().map { thread("\($0)", $1) }) }
    func shown(_ b: ProjectBoard) -> [Int] { b.branches().map { if case .rest(let r) = $0 { -r.count } else { 1 } } }
    XCTAssertEqual(shown(board([])), [])
    XCTAssertEqual(shown(board([.working, .done])), [1, 1], "a resolved one is there while there's room")
    XCTAssertEqual(shown(board([.working, .done, .needs, .review])), [1, 1, 1, 1])
    XCTAssertEqual(shown(board([.working, .done, .needs, .review, .working, .done])), [1, 1, 1, 1], "only resolved ones don't fit")
    XCTAssertEqual(shown(board([.working, .needs, .review, .working, .working, .done])), [1, 1, 1, -3])
    guard case .thread(let first) = board([.working, .done, .needs, .review, .working]).branches()[0] else { return XCTFail() }
    XCTAssertEqual(first.state, .needs)
  }

  func testNamesFitUnderTheirCircle() {
    XCTAssertEqual(Art.wrap("Print preview", width: 200, size: 22, .regular, lines: 2), ["Print preview"])
    XCTAssertEqual(Art.balanced("Cover shows the wrong day", width: 300, size: 22, .regular).count, 1)
    let two = Art.balanced("Cover shows the wrong day of it", width: 270, size: 22, .regular)
    XCTAssertEqual(two.count, 2)
    XCTAssertGreaterThan(two[1].count, 8, "no word stands alone")
    for (title, width) in [("Internationalization", 90.0), ("A very long title that never seems to end at all", 130), ("", 130), ("🎉🎉🎉🎉🎉🎉🎉🎉", 60)] {
      let rows = Art.balanced(title, width: width, size: 22, .semibold)
      XCTAssertLessThanOrEqual(rows.count, 2)
      for r in rows { XCTAssertLessThanOrEqual(Art.measure(r, size: 22, .semibold), width, title) }
    }
  }

  func testCatchingUpTakesWhatWaitsLongestFirst() {
    var a = thread("a", .needs), b = thread("b", .needs)
    a.ask = .init(id: "1", text: "?", at: Date(timeIntervalSince1970: 200))
    b.ask = .init(id: "2", text: "?", at: Date(timeIntervalSince1970: 100))
    let boards = [ProjectBoard(id: "x", name: "X", threads: [a, thread("r", .review), thread("w", .working)]), ProjectBoard(id: "y", name: "Y", threads: [b])]
    XCTAssertEqual(boards.catchUp.map(\.thread.id), ["b", "a", "r"])
    XCTAssertEqual(boards.status, "2 threads need you")
    var own = boards
    own[0].lead.state = .needs
    XCTAssertEqual(own.status, "3 need you", "the project itself isn't a thread")
    XCTAssertEqual([ProjectBoard(id: "x", name: "Trail Map", lead: ProjectThread(id: "lead", title: "", state: .needs))].status, "Trail Map needs you")
    XCTAssertEqual(boards[0].tally, "1 needs you")
    XCTAssertEqual(boards[0].dots(), [.needs, .review, .working])
  }

  func testTheOrchestratorLooksLikeAStar() {
    var lead = ProjectThread(id: ProjectBoard.lead, title: "Orchestrator", state: .needs)
    lead.ask = .init(id: "1", text: "?")
    let look = ThreadLook(lead)
    XCTAssertNil(look.topic)
    XCTAssertNotEqual(look.disc, 0xD97757, "a coral star on coral can't be seen")
    XCTAssertTrue(Art.node(look, x: 0, y: 0, size: 100).contains { if case .star = $0 { true } else { false } })
    XCTAssertFalse(Art.title(look, "Photo <Book> & more", "x").svg(star: "").contains("<Book>"))
  }

  func testCirclesAroundTheStarKeepApart() {
    for n in 1...Orbit.most {
      let o = Orbit(n), w = 358.0
      XCTAssertEqual(o.threads.count, n)
      // The circle, and two lines of its name below or above it.
      let boxes = o.threads.indices.map { i in (x: o.threads[i].x * w - 56 ... o.threads[i].x * w + 56, y: o.namedAbove(i) ? o.threads[i].y - 78 ... o.threads[i].y + 42 : o.threads[i].y - 42 ... o.threads[i].y + 78) }
      for (i, a) in boxes.enumerated() {
        XCTAssertGreaterThanOrEqual(a.x.lowerBound, 0, "\(n)")
        XCTAssertLessThanOrEqual(a.x.upperBound, w, "\(n)")
        XCTAssertGreaterThanOrEqual(a.y.lowerBound, 0, "\(n)")
        XCTAssertLessThanOrEqual(a.y.upperBound, o.height, "\(n)")
        for b in boxes.dropFirst(i + 1) { XCTAssertFalse(a.x.overlaps(b.x) && a.y.overlaps(b.y), "\(n)") }
        let s = o.threads[i]
        XCTAssertGreaterThan(hypot(s.x * w - o.star.x * w, s.y - o.star.y), 40 + 38, "\(n)")
        // No line runs through a name.
        let name = o.namedAbove(i) ? s.y - 74 ... s.y - 40 : s.y + 40 ... s.y + 74
        for to in o.threads { for k in stride(from: 0.0, through: 1, by: 0.02) {
          let x = (o.star.x + (to.x - o.star.x) * k) * w, y = o.star.y + (to.y - o.star.y) * k
          XCTAssertFalse((s.x * w - 54 ... s.x * w + 54).contains(x) && name.contains(y), "\(n): \(i)")
        } }
      }
    }
  }

  func testThreadsStartedAtOnceAreOneLine() {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    func new(_ id: String, _ s: Double) -> ProjectThread { var t = ProjectThread(id: id, title: id, state: .working); t.since = t0 + s; return t }
    var b = ProjectBoard(id: "b", name: "Book", threads: [new("a", 1), new("b", 2), new("c", 500)])
    b.lead.said = [.init(you: true, text: "Go", at: t0), .init(you: false, text: "Two are on it.", at: t0 + 10)]
    b.told = [.init(from: "lead", to: "a", text: "A", at: t0 + 1), .init(from: "lead", to: "b", text: "B", at: t0 + 2), .init(from: "lead", to: "a", text: "More", at: t0 + 20), .init(from: "lead", to: "c", text: "C", at: t0 + 501)]
    XCTAssertEqual(b.story("lead"), [.said(b.lead.said[0]), .started(Array(b.told[0...1])), .said(b.lead.said[1]), .told(b.told[2]), .told(b.told[3])])
    XCTAssertEqual(b.story("a"), [.told(b.told[0]), .told(b.told[2])])
  }

  func testAnOpenQuestionIsOnlyOnItsCard() {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    var t = ProjectThread(id: "a", title: "Path", state: .needs)
    t.said = [.init(you: false, text: "Gravel or wood?", at: t0), .init(you: true, text: "Gravel or wood?", at: t0 + 1), .init(you: false, text: "Gravel or wood?", at: t0 + 2)]
    t.ask = .init(id: "q", text: "Gravel or wood?", options: [], at: t0 + 2, tool: nil)
    var b = ProjectBoard(id: "b", name: "Garden", threads: [t])
    XCTAssertEqual(b.story("a"), [.said(t.said[0]), .said(t.said[1])], "only the one that's still open")
    b.threads[0].ask = nil
    XCTAssertEqual(b.story("a").count, 3, "once it's answered, it's a part of what was said")
    b.threads[0].ask = .init(id: "ok", text: "Gravel or wood?", options: [], at: t0 + 2, tool: "Bash")
    XCTAssertEqual(b.story("a").count, 3, "a request isn't something it said")
  }

  func testNoCheckMarkOnAFailedCheck() {
    var t = ProjectThread(id: "a", title: "Path", state: .review)
    XCTAssertEqual(ThreadLook(t).mark, .ready)
    t.pull = .init(url: "https://github.com/example/garden/pull/7", number: 7, checks: .failed)
    XCTAssertNil(ThreadLook(t).mark)
  }

  func testTheTimeInASentence() throws {
    let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York")), now = Date(timeIntervalSince1970: 1_798_480_000)
    let soon = atClock(now + 600, now: now, zone: zone), later = atClock(now + 3 * 86400, now: now, zone: zone)
    XCTAssertTrue(soon.hasPrefix("at ") && !soon.hasPrefix("at at"), soon)
    XCTAssertNotNil(later.wholeMatch(of: /on [A-Z][a-z]+ at \d.*/), later)
  }

  func testWordsWithoutAddresses() {
    let pr = "https://github.com/example/photo-book/pull/12"
    XCTAssertEqual(withoutLinks("It's ready for you to look at: \(pr)"), "It's ready for you to look at.")
    XCTAssertEqual(withoutLinks("It's **ready** (\(pr)). Have a look."), "It's ready. Have a look.")
    XCTAssertEqual(withoutLinks("[Pull request 12](\(pr)) is ready, see \(pr)."), "Pull request 12 is ready, see.")
    XCTAssertEqual(withoutLinks("At 9:30: nothing"), "At 9:30: nothing")
    XCTAssertEqual(withoutLinks("Deploy to https://staging.example.com or https://www.example.com/shop/main?"), "Deploy to staging.example.com or example.com/…/main?")
    XCTAssertEqual(withoutLinks("Merge \(pr) first?", pulls: true), "Merge pull request 12 first?")
    XCTAssertEqual(withoutLinks("Merge \(pr)?", pulls: true), "Merge pull request 12?")
    XCTAssertEqual(withoutLinks("Answered here: \(pr)#issuecomment-345."), "Answered here.")
    XCTAssertEqual(withoutLinks("See \(pr)/files/abc123, please", pulls: true), "See pull request 12, please")
    XCTAssertEqual(withoutLinks("See \(pr)/files—does it look right?", pulls: true), "See pull request 12—does it look right?")
    XCTAssertEqual(withoutLinks("\(pr)/files,\(pr.replacing("12", with: "13"))", pulls: true), "pull request 12,pull request 13")
    XCTAssertEqual(withoutLinks("Is https://example.com/a—or b—it?"), "Is example.com/a—or b—it?")
    XCTAssertEqual(withoutLinks("Keep http://localhost:3000 or http://localhost:4000/?"), "Keep localhost:3000 or localhost:4000?")
    XCTAssertEqual(withoutLinks("Is https://example.com/find?q=map#top it?"), "Is example.com/find?… it?")
  }

  func testALongQuestionIsReadToItsEnd() {
    let short = ProjectThread.Ask(id: "a", text: "Sharpen them?", options: ["Yes", "No"], notes: ["Takes a minute.", ""])
    XCTAssertEqual(short.pages, [.init(question: "Sharpen them?", options: 0..<2, notes: true)])
    let words = (1...60).map { "word\($0)" }.joined(separator: " "), four = (1...4).map { "Choice \($0) that takes up more than one whole line" }
    let long = ProjectThread.Ask(id: "b", text: words, options: four, notes: four), pages = long.pages
    XCTAssertGreaterThan(pages.count, 2)
    XCTAssertEqual(pages.compactMap(\.question).joined(separator: " "), words, "not a word is missing")
    XCTAssertEqual(pages.flatMap { Array($0.options) }, [0, 1, 2, 3], "and every choice is there, in order")
    XCTAssertEqual(pages.last?.options, 3..<4, "four that take two lines each don't fit on one page")
    XCTAssertTrue(pages.allSatisfy { ($0.question == nil) != $0.options.isEmpty })
    XCTAssertTrue(ProjectThread.Ask(id: "c", text: words).pages.allSatisfy(\.options.isEmpty))
    XCTAssertEqual(ProjectThread.Ask(id: "d", text: "").pages.count, 1)
  }

  func testTheStartOfALongCommand() {
    XCTAssertNil(opening(of: "npm test"))
    XCTAssertNil(opening(of: Array(repeating: "x", count: 12).joined(separator: "\n")))
    XCTAssertEqual(opening(of: (1...20).map(String.init).joined(separator: "\n")), (1...10).map(String.init).joined(separator: "\n"))
    XCTAssertEqual(opening(of: String(repeating: "x", count: 1000))?.count, 380)
  }

  func testWhatCanGoIn() {
    XCTAssertTrue(ProjectThread.Pull(url: "", number: 1, checks: .running).canMerge)
    XCTAssertFalse(ProjectThread.Pull(url: "", number: 1, checks: .failed).canMerge)
    XCTAssertFalse(ProjectThread.Pull(url: "", number: 1, draft: true).canMerge)
    XCTAssertFalse(ProjectThread.Pull(url: "", number: 1, state: .merged).canMerge)
  }

  func testTopicsThatOnlyLookLikeOne() {
    XCTAssertEqual(ThreadTopic.of("Do these things in this order"), .list)
    XCTAssertEqual(ThreadTopic.of("Show old orders"), .cart)
    XCTAssertNotEqual(ThreadTopic.of("Water the plants"), .list)
    XCTAssertEqual(ThreadTopic.of("Planning"), .list)
  }

  func testWhatWasSaidInOrder() {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    var b = ProjectBoard(id: "p", name: "Photo Book", threads: [ProjectThread(id: "a", title: "Print preview", state: .working), ProjectThread(id: "b", title: "Search", state: .idle)])
    b.lead.said = [.init(you: true, text: "Go", at: t0), .init(you: false, text: "Two threads are on it", at: t0 + 20)]
    b.told = [.init(from: ProjectBoard.lead, to: "a", text: "8 by 10", at: t0 + 10), .init(from: "b", to: "a", text: "Search is done", at: t0 + 30)]
    XCTAssertEqual(b.story(ProjectBoard.lead), [.said(b.lead.said[0]), .told(b.told[0]), .said(b.lead.said[1])])
    XCTAssertEqual(b.story("a"), b.told.map(ProjectBoard.Line.told))
    XCTAssertEqual(b.story("gone"), [])
    b.threads[0].made = [.init(kind: .page, title: "Three pages", url: "https://claude.ai/x", at: t0)]
    b.threads[1].pull = .init(url: "https://github.com/example/photo-book/pull/48", number: 48)
    XCTAssertEqual(b.files.map(\.made.title), ["Pull request 48", "Three pages"])
  }

  func testHowLongAgo() {
    let zone = TimeZone(identifier: "UTC")!, now = Date(timeIntervalSince1970: 1_781_010_900), before: [TimeInterval] = [10, 240, 7200, 20 * 3600, 3 * 86400, 9 * 86400] // Tue Jun 9 2026, 1:15 PM
    XCTAssertEqual(before.map { ago(now.addingTimeInterval(-$0), now: now, zone: zone) }, ["now", "4 min", "2 h", "yesterday", "Sat", "May 31"])
    XCTAssertEqual(ago(now + 5, now: now, zone: zone), "now")
  }

  func testAnOldAnswerDoesntReplaceWhatChangedSince() {
    func b(_ id: String, _ says: String) -> ProjectBoard { var b = ProjectBoard(id: id, name: id, threads: []); b.lead.said = [.init(you: false, text: says, at: Date(timeIntervalSince1970: 0))]; return b }
    // Meanwhile "a" got an answer, "c" was taken off the list and "d" is new. "x" is no longer there.
    let got = ProjectBoard.latest([b("a", "1"), b("b", "2"), b("c", "1")], keeping: ["a", "c", "d"], of: [b("a", "3"), b("b", "1"), b("d", "1"), b("x", "1")])
    XCTAssertEqual(got.map { "\($0.id)\($0.lead.last?.text ?? "")" }, ["b2", "a3", "d1"])
  }

  func testRowsStandStillWhileThreadsReport() {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func t(_ id: String, _ state: ProjectThread.State, began: Double? = nil, since: Double = 0, at: Double) -> ProjectThread {
      var t = ProjectThread(id: id, title: id, state: state); t.began = began.map { t0 + $0 }; t.since = t0 + since; t.at = t0 + at; return t
    }
    // Who reports last doesn't matter, only who started last. "old" got new work, and an older helper doesn't say when.
    var b = ProjectBoard(id: "b", name: "B", threads: [t("old", .working, began: 9, since: 1, at: 40), t("new", .working, began: 5, since: 5, at: 50), t("unsaid", .working, since: 7, at: 60), t("done1", .finished, since: 9, at: 10), t("done2", .finished, at: 20)])
    let order = ["old", "unsaid", "new", "done2", "done1"]
    XCTAssertEqual(b.sorted.map(\.id), order)
    b.threads[1].at = t0 + 90
    XCTAssertEqual(b.sorted.map(\.id), order)

    // The same for projects: what needs them, what's at work, and then the one with the latest news.
    func p(_ id: String, _ threads: [ProjectThread], at: Double, lead: Double? = nil) -> ProjectBoard {
      var b = ProjectBoard(id: id, name: id, lead: t("lead", lead == nil ? .idle : .working, began: lead, at: 0), threads: threads); b.at = t0 + at; return b
    }
    var all = [p("quiet", [t("a", .finished, at: 5)], at: 70), p("quieter", [], at: 60), p("one", [t("c", .working, began: 7, at: 60)], at: 60, lead: 30), p("two", [t("d", .working, began: 8, at: 50)], at: 50),
               p("thinks", [], at: 40, lead: 6), p("asks", [t("e", .needs, at: 1)], at: 1)]
    let places = ["asks", "two", "one", "thinks", "quiet", "quieter"]
    XCTAssertEqual(ProjectBoard.inOrder(all).map(\.id), places)
    all[2].at = t0 + 100
    all[2].lead.began = t0 + 90
    XCTAssertEqual(ProjectBoard.inOrder(all).map(\.id), places)
  }
}
