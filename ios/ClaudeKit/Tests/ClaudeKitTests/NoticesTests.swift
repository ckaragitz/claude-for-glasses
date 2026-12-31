import XCTest
@testable import ClaudeKit

/// The bell: what's on the list, in which order, and what it says once they've dealt with it.
final class NoticesTests: XCTestCase {
  let now = Date(timeIntervalSince1970: 1_800_000_000)

  func notice(_ id: String, _ kind: Notice.Kind, _ title: String = "Something", ago: Double = 60, from source: Notice.Source? = nil, line: String? = nil) -> Notice {
    Notice(id, kind, from: source ?? .run(id), title: title, line: line, at: now - ago)
  }
  func book(_ all: Notice...) -> NoticeBook {
    var b = NoticeBook()
    b.take(all, at: now)
    return b
  }

  // MARK: What's on it

  func testWhatNeedsThemComesFirstAndOnlyThatCounts() {
    let b = book(notice("slides", .done, ago: 10), notice("list", .failed, ago: 900), notice("book", .question, ago: 300), notice("trails", .review, ago: 4000), notice("shop", .approval, ago: 120))
    XCTAssertEqual(b.needs.map(\.id), ["shop", "book", "list"])
    XCTAssertEqual(b.news.map(\.id), ["slides", "trails"])
    XCTAssertEqual(b.count, 3)
    XCTAssertEqual(b.tally, "3 need you")
    XCTAssertEqual(b.headline, "3 things need you")
    XCTAssertEqual(book(notice("a", .waiting)).headline, "Something: waits for you", "one alone says what it is")
    XCTAssertEqual(book(notice("a", .waiting)).tally, "1 needs you")
  }

  func testNewsIsADotAndNeverANumber() {
    var b = book(notice("slides", .done, "Slides for the trip"))
    XCTAssertEqual(b.count, 0)
    XCTAssertNil(b.tally)
    XCTAssertTrue(b.dot)
    XCTAssertEqual(b.headline, "“Slides for the trip” is done")
    b.take([notice("slides", .done, "Slides for the trip"), notice("trails", .review, "Shorter trail names")], at: now)
    XCTAssertEqual(b.headline, "2 new things")
    // They've had the list open. It's still new there, and the bell has nothing more to say.
    b.list(["slides", "trails"])
    XCTAssertFalse(b.dot)
    XCTAssertNil(b.headline)
    XCTAssertEqual(b.news.map(\.fresh), [true, true])
    b.open { $0.id == "slides" }
    XCTAssertEqual(b["slides"]?.fresh, false)
    XCTAssertEqual(b["trails"]?.fresh, true)
    // It has been merged since, so it isn't ready for anything any more. That the slides are done stays true.
    b.take([], at: now + 60)
    XCTAssertEqual(b.news.map(\.id), ["slides"])
    // Its project comes in a moment after the app was opened again.
    b.take([notice("trails", .review, "Shorter trail names")], at: now + 90)
    XCTAssertEqual(b["trails"]?.fresh, true)
    XCTAssertFalse(b.dot, "they had seen it on the list")
  }

  func testNothingAtAll() {
    let b = NoticeBook()
    XCTAssertTrue(b.isEmpty)
    XCTAssertFalse(b.dot)
    XCTAssertNil(b.headline)
    XCTAssertEqual(b.pages, [])
    XCTAssertNil(b.next(after: []))
  }

  func testFourRowsAPageAndTheWordNewsOnce() {
    let three = ["a", "b", "c"].map { notice($0, .question) }
    var b = NoticeBook()
    b.take(three + ["d", "e", "f"].map { notice($0, .done) }, at: now)
    XCTAssertEqual(b.pages.map { $0.needs.count }, [3, 0])
    XCTAssertEqual(b.pages.map { $0.news.count }, [1, 2])
    XCTAssertEqual(b.pages.map(\.titled), [true, false])
    // The news begins right where the second page does.
    b = NoticeBook()
    b.take(three + [notice("z", .approval), notice("d", .done)], at: now)
    XCTAssertEqual(b.pages.map(\.titled), [false, true])
    XCTAssertEqual(book(notice("d", .done)).pages.map(\.titled), [true])
    // "Nothing needs you" is as high as a row.
    b = NoticeBook()
    b.take((0..<8).map { notice("n\($0)", .done, ago: Double($0)) }, at: now)
    XCTAssertEqual(b.pages.map { $0.news.map(\.id) }, [["n0", "n1", "n2"], ["n3", "n4", "n5", "n6"], ["n7"]])
    XCTAssertEqual(b.pages.map(\.titled), [true, false, false])
  }

  // MARK: What happens to it

  func testKeepsWhenItCameAndWhetherTheySawIt() {
    var b = book(notice("a", .approval, ago: 300))
    b.open { $0.id == "a" }
    // The app says it again and again, each time with a new clock.
    b.take([notice("a", .approval, ago: 0)], at: now + 5)
    XCTAssertEqual(b["a"]?.at, now - 300)
    XCTAssertEqual(b["a"]?.fresh, false)
    XCTAssertEqual(b.count, 1)
  }

  func testWhatIsSettledSomewhereElseGoesAway() {
    var b = book(notice("a", .approval), notice("b", .question))
    b.open { $0.id == "a" }
    b.take([notice("b", .question)], at: now)
    XCTAssertEqual(b.needs.map(\.id), ["b"])
    XCTAssertNil(b["a"])
    // Its computer was only asleep, so it isn't new when it's back.
    b.take([notice("a", .approval), notice("b", .question)], at: now + 600)
    XCTAssertEqual(b["a"]?.fresh, false)
    XCTAssertEqual(b.count, 2)
    b.take([], at: now + 700)
    XCTAssertTrue(b.isEmpty)
    b.take([], at: now + 100_000)
    XCTAssertEqual(b.all, [])
  }

  func testWhatTheyDidStaysAsNews() {
    var b = book(notice("a", .approval, "Change the database"), notice("b", .question))
    b.settle("a", "You allowed it", at: now + 10)
    XCTAssertEqual(b.count, 1)
    XCTAssertEqual(b.news.map(\.says), ["You allowed it"])
    XCTAssertFalse(b.dot, "they did it themselves")
    // Whoever asked hasn't heard yet, so it's still asking. That doesn't bring it back.
    b.take([notice("a", .approval, "Change the database"), notice("b", .question)], at: now + 11)
    XCTAssertEqual(b.count, 1)
    XCTAssertEqual(b["a"]?.kind, .settled)
    // It didn't get through after all.
    b.reopen { $0.id == "a" }
    b.take([notice("a", .approval, "Change the database"), notice("b", .question)], at: now + 12)
    XCTAssertEqual(b.count, 2)
    XCTAssertEqual(b.held { $0.id == "b" }?.id, "a", "so it comes up again")
    // The next thing from the same place takes its place.
    b.settle("a", "You said no", at: now + 20)
    b.take([notice("a2", .done, from: .run("a"))], at: now + 60)
    XCTAssertEqual(b.news.map(\.id), ["a2"])
    // Only what needs them can be settled.
    b.settle("a2", "You allowed it")
    XCTAssertEqual(b["a2"]?.kind, .done)
  }

  func testNewsStaysAfterItsBeenSeenAndLeavesInTheEnd() {
    var b = book(notice("a", .done))
    b.open { $0.id == "a" }
    b.take([], at: now + 3600)
    XCTAssertEqual(b.news.map(\.id), ["a"])
    b.take([], at: now + 4 * 86400)
    XCTAssertEqual(b.all, [])
    // And there's never more of it than anyone would read.
    b.take((0..<60).map { notice("n\($0)", .done, ago: Double($0)) } + [notice("old", .approval, ago: 9000)], at: now)
    XCTAssertEqual(b.news.count, NoticeBook.most)
    XCTAssertEqual(b.news.first?.id, "n0")
    XCTAssertEqual(b.needs.map(\.id), ["old"], "what needs them is never dropped for news")
  }

  func testTheSameThingIsOnlyThereOnce() {
    XCTAssertEqual(book(notice("a", .approval), notice("a", .approval)).count, 1)
    // Whichever way round it's told.
    XCTAssertEqual(book(notice("a", .approval, ago: 5), notice("b", .question, ago: 9)), book(notice("b", .question, ago: 9), notice("a", .approval, ago: 5)))
  }

  func testAnEndKeepsItsNameWhenItsToldAgain() {
    var b = NoticeBook()
    let id = b.ending("run/r1/done", at: now)
    XCTAssertEqual(id, "run/r1/done/1800000000")
    b.take([notice(id, .done, from: .run("r1"))], at: now)
    XCTAssertEqual(b.ending("run/r1/done", at: now + 3), id)
    XCTAssertNotEqual(b.ending("run/r1/done", at: now + 300), id, "it got more to do, and that's done too")
    XCTAssertNotEqual(b.ending("run/r1/failed", at: now), id)
    XCTAssertNotEqual(b.ending("run/r", at: now), id)
    b.settle(id, "x")
    XCTAssertEqual(b.ending("run/r1/done", at: now), id)
  }

  // MARK: Going through them, and what comes up by itself

  func testCatchingUpGoesFromOneToTheNext() {
    var b = book(notice("shop", .approval, ago: 10), notice("book", .question, ago: 20), notice("list", .failed, ago: 30), notice("slides", .done, ago: 5))
    XCTAssertEqual(b.next(after: [])?.id, "shop")
    XCTAssertEqual(b.place(["shop"]), "1 of 3")
    b.settle("shop", "You allowed it", at: now)
    XCTAssertEqual(b.place(["shop"]), "1 of 3", "the one they just did still counts")
    XCTAssertEqual(b.next(after: ["shop"])?.id, "book")
    // One more comes in on the way.
    b.take([notice("book", .question, ago: 20), notice("list", .failed, ago: 30), notice("new", .question, ago: 0)], at: now)
    XCTAssertEqual(b.place(["shop", "book"]), "2 of 4")
    XCTAssertNil(b.next(after: ["shop", "book", "new", "list"]))
    XCTAssertNil(book(notice("a", .approval)).place(["a"]), "there's nothing to count")
  }

  func testWhatHadToWaitComesUpOnce() {
    var b = book(notice("shop", .approval, ago: 10), notice("list", .failed, ago: 30), notice("slides", .done, ago: 50))
    XCTAssertEqual(b.held()?.id, "list", "the one that has waited longest, and never news")
    XCTAssertEqual(b.held { $0.id == "list" }?.id, "shop")
    b.show { $0.id == "list" }
    XCTAssertEqual(b.held()?.id, "shop")
    XCTAssertEqual(b["list"]?.fresh, true, "that it came up doesn't mean they looked")
    b.take([notice("shop", .approval), notice("list", .failed)], at: now + 1)
    XCTAssertEqual(b.held()?.id, "shop", "it doesn't come up again because the app says it again")
    // One that ended before the app was opened is on the list, and that's enough.
    XCTAssertNil(book(notice("night", .failed, ago: 5 * 3600)).held())
    XCTAssertNotNil(book(notice("night", .question, ago: 5 * 3600)).held())
    // Neither does one they've come across on the list.
    var c = book(notice("shop", .approval, ago: 10), notice("list", .failed, ago: 30))
    c.list(["list"])
    XCTAssertEqual(c.held()?.id, "shop")
    // "Later" means later for all of it.
    b.putOff()
    XCTAssertNil(b.held())
    XCTAssertEqual(b.count, 2)
  }

  func testIsKeptOnTheIPhone() throws {
    var b = book(notice("a", .approval, from: .thread(ProjectSpot("chan", "t1"))), notice("b", .done, from: .alert("x", session: "s", on: "mac")), notice("c", .failed, from: .unstarted("c")), notice("d", .reminder, from: .reminder("r")))
    b.settle("a", "You said no", at: now)
    XCTAssertEqual(try JSONDecoder().decode(NoticeBook.self, from: JSONEncoder().encode(b)), b)
  }

  // MARK: Where they come from

  func testFromAProject() {
    var lead = ProjectThread(id: ProjectBoard.lead, title: "", state: .idle)
    lead.at = now - 90
    lead.said = [.init(you: false, text: "All three are on their way.", at: now - 90)]
    func thread(_ id: String, _ title: String, _ state: ProjectThread.State, ago: Double, tool: String? = nil, asks: Bool = true) -> ProjectThread {
      var t = ProjectThread(id: id, title: title, state: state)
      t.at = now - ago
      if state == .needs, asks { t.ask = .init(id: "q-\(id)", text: "Now?", options: [], at: now - ago, tool: tool) }
      if state == .review || state == .idle { t.said = [.init(you: false, text: "There it is.", at: now - ago)] }
      return t
    }
    var stopped = thread("t5", "Print receipts", .needs, ago: 40, asks: false)
    stopped.stopped = "The server didn't answer."
    stopped.stoppedAt = now - 40
    var b = ProjectBoard(id: "chan", name: "Photo book", threads: [
      thread("t1", "Cover shows the wrong day", .needs, ago: 60), thread("t2", "Move sign-in", .needs, ago: 30, tool: "bash"), thread("t3", "Shorter trail names", .review, ago: 100),
      thread("t4", "Print preview", .working, ago: 1), stopped, thread("t6", "Old thing", .review, ago: 200_000), thread("t7", "Another", .idle, ago: 20),
    ])
    b.lead = lead
    let all = Notice.from(b, now: now), book = { var x = NoticeBook(); x.take(all, at: self.now); return x }()
    XCTAssertEqual(book.needs.map(\.says), ["Now?", "Stopped", "Now?"], "what it's about, and not only that there's something")
    XCTAssertEqual(book.needs.map(\.source), [.thread(ProjectSpot("chan", "t2")), .thread(ProjectSpot("chan", "t5")), .thread(ProjectSpot("chan", "t1"))])
    XCTAssertEqual(book.news.map(\.headline), ["Photo book wrote to you", "“Shorter trail names” is ready for review"])
    var quiet = ProjectAlerts()
    quiet.needs = false
    quiet.review = false
    quiet.messages = false
    quiet.turns = true
    XCTAssertEqual(Notice.from(b, wants: quiet, now: now).map(\.title), ["Cover shows the wrong day", "Move sign-in", "Print receipts", "Another"], "what needs them is on the list whatever they hear of")
  }

  func testFromATaskAReportAnAlertAndAReminder() {
    var t = PlannedTask("Make slides about our trip", kind: .job(.slides), title: "Slides for the trip", id: "p1", at: now)
    XCTAssertNil(Notice(t), "Claude's still thinking")
    t.ask([Asked("How many?")], for: 0)
    XCTAssertEqual(Notice(t)?.says, "Has a question")
    let first = Notice(t)?.id
    t.answer("Nine", to: "How many?")
    XCTAssertNil(Notice(t))
    t.planned(TaskPlan(title: "Slides", steps: ["Look", "Write"]), for: t.turn)
    XCTAssertEqual(Notice(t)?.says, "The plan is ready")
    XCTAssertNotEqual(Notice(t)?.id, first, "another turn is another thing to say yes to")

    let r = FeedbackReport(.bug, scene: FeedbackScene(screen: "Home"), at: now)
    XCTAssertEqual(Notice(r)?.says, "Waits for your words")
    XCTAssertNil(Notice(FeedbackReport(.bug, said: "The button does nothing", scene: FeedbackScene(screen: "Home"), at: now)))

    func alert(_ k: Attention.Kind, title: String = "Fix the login") -> Notice { Notice(Attention(id: "a", kind: k, sessionId: "s", title: title, project: "shop-api", text: "", requestId: nil), on: "mac", at: now) }
    XCTAssertEqual([Attention.Kind.approval, .question, .waiting, .finished].map { alert($0).needsYou }, [true, true, true, false])
    XCTAssertEqual(alert(.question).source, .alert("a", session: "s", on: "mac"))
    XCTAssertEqual(alert(.question, title: "").title, "shop-api")

    let ring = Notice(Reminder(id: "r", text: "Call Sam", at: now))
    XCTAssertEqual([ring.title, ring.says], ["Call Sam", "Reminder"])
    XCTAssertEqual(Notice(Reminder(id: "r", text: "pasta", at: now, timer: true)).says, "Timer")
    XCTAssertFalse(ring.needsYou)
  }

  func testWhyAJobDidntFinish() {
    var f = Feed()
    f.apply(.done(stopReason: "terminated", elapsedMs: 0))
    XCTAssertEqual(whyItFailed(f), "It ended before it was done, and didn't say why.")
    f.apply(.text("I made a list.\n\n- The **weather** site didn't answer"))
    XCTAssertEqual(whyItFailed(f), "The weather site didn't answer")
    f.apply(.error("The agent hit repeated errors.", retryable: false))
    XCTAssertEqual(whyItFailed(f), "The agent hit repeated errors.")
    // What it said before that is no reason.
    var unsent = Feed(phase: .done, phaseLabel: "Not sent")
    unsent.apply(.text("All tests pass."))
    unsent.apply(.done(stopReason: "not_sent", elapsedMs: 0))
    XCTAssertEqual(whyItFailed(unsent), "Your words didn't reach it.")
  }

  // MARK: By voice, and the picture

  func testAskingForThem() {
    for said in ["Notifications", "show my notifications", "What did I miss?", "check my notifications"] { XCTAssertEqual(VoiceRouter.route(said, VoiceContext()), .missed, said) }
    XCTAssertNotEqual(VoiceRouter.route("turn off notifications in the shop app", VoiceContext()), .missed)
  }

  func testWhatTheySayToAJobThatDidntFinish() {
    for said in ["Try again", "try that again please", "retry", "Yes, try again", "do it again", "again"] { XCTAssertEqual(VoiceRouter.failed(said), .retry, said) }
    for said in ["Later", "not now", "maybe later"] { XCTAssertEqual(VoiceRouter.failed(said), .later, said) }
    for said in ["Dismiss", "dismiss it", "never mind", "forget it", "I know", "got it"] { XCTAssertEqual(VoiceRouter.failed(said), .dismiss, said) }
    for said in ["Try again with the other site", "what's the weather", "set a timer for ten minutes", "stop", "leave out the rain"] { XCTAssertNil(VoiceRouter.failed(said), said) }
    XCTAssertEqual(Spoken.failed("Packing list"), ["Packing list didn't finish."])
  }

  func testTheBellFitsItsPicture() {
    let shapes = [Art.Ring.needs, .news, .quiet].map { Art.bell($0).shapes }
    XCTAssertEqual(Set(shapes).count, 3)
    for s in shapes.joined() {
      guard case .fill(let d, let x, let y, let scale, _) = s else { continue }
      let steps = Art.steps(d)
      XCTAssertEqual(steps.last, .close)
      for p in steps {
        let points: [Double] = switch p { case .move(let a, let b), .line(let a, let b): [a, b]; case .curve(let a, let b, let c, let d, let e, let f): [a, b, c, d, e, f]; case .close: [] }
        for (i, v) in points.enumerated() { XCTAssertTrue((0...64).contains(v * scale + (i % 2 == 0 ? x : y)), "\(p)") }
      }
    }
    XCTAssertTrue(Art.bell(.news).svg(star: "").contains("fill='#ffffff'"))
  }

  /// The iPhone keeps none of what a thread says, and still knows after a restart what they've seen.
  func testWhatIsWrittenDown() throws {
    let job = Notice("run/a/1", .approval, from: .run("a"), title: "Packing list", at: now), thread = Notice("shop/keys/1", .question, from: .thread(ProjectSpot("shop", "keys")), title: "Move sign-in", line: "Which one?", at: now)
    var b = NoticeBook()
    b.take([job, thread], at: now)
    b.open { $0.id == thread.id }
    let file = try JSONEncoder().encode(b.onDisk), text = String(decoding: file, as: UTF8.self)
    XCTAssertTrue(text.contains("Packing list"))
    XCTAssertFalse(text.contains("Move sign-in"))
    XCTAssertFalse(text.contains("Which one?"))
    var back = try JSONDecoder().decode(NoticeBook.self, from: file)
    XCTAssertEqual(back.needs.map(\.id), [job.id], "without its name there's nothing to show yet")
    back.take([job, thread], at: now + 60)
    XCTAssertEqual(back.count, 2)
    XCTAssertEqual(back[thread.id]?.title, "Move sign-in")
    XCTAssertEqual(back[thread.id]?.fresh, false)
    XCTAssertEqual(back.held()?.id, job.id, "the thread's question had its turn")
  }

  /// It fails, they try again, and it fails again right away. That's a new one, and not the one they've dealt with.
  func testFailingAgainRightAway() {
    var b = NoticeBook()
    let first = b.ending("run/a/failed", at: now)
    b.take([Notice(first, .failed, from: .run("a"), title: "Packing list", at: now)], at: now)
    b.settle(first, "Trying again", at: now + 10)
    b.begin(.run("a"))
    b.take([], at: now + 11)
    let second = b.ending("run/a/failed", at: now + 25)
    XCTAssertNotEqual(second, first)
    b.take([Notice(second, .failed, from: .run("a"), title: "Packing list", at: now + 25)], at: now + 26)
    XCTAssertEqual(b.count, 1)
    XCTAssertEqual(b.held()?.id, second, "and it comes up again")
  }

  /// What they've dismissed stays dismissed, however much comes after it and for as long as it's still so.
  func testDismissedStaysDismissed() {
    let old = Notice("run/a/failed/1", .failed, from: .run("a"), title: "Packing list", at: now)
    var b = NoticeBook()
    b.take([old], at: now)
    b.settle(old.id, "You dismissed it", at: now + 1)
    let later = (0..<40).map { Notice("run/\($0)/done/1", .done, from: .run("job \($0)"), title: "Job \($0)", at: now + 60 + Double($0)) }
    b.take([old] + later, at: now + 200)
    b.take([old], at: now + 4 * 86400)
    XCTAssertEqual(b.count, 0)
    // The same when that thread has written to them since.
    let ask = Notice("shop/keys/1", .approval, from: .thread(ProjectSpot("shop", "keys")), title: "Move sign-in", at: now), wrote = Notice("shop/keys/2", .message, from: ask.source, title: "Move sign-in", at: now + 5)
    b.take([ask], at: now)
    b.settle(ask.id, "You allowed it", at: now + 1)
    b.take([ask, wrote], at: now + 6)
    b.take([ask, wrote], at: now + 7)
    XCTAssertEqual(b.count, 0)
  }

  /// A yes can get lost on the way, so it's asked again. That they don't want to hear about it can't.
  func testOnlyAnAnswerCanComeBack() {
    let ask = Notice("a", .approval, from: .run("a"), title: "Database"), stop = Notice("shop/keys/1", .failed, from: .thread(ProjectSpot("shop", "keys")), title: "Move sign-in", at: now)
    var b = NoticeBook()
    b.take([ask, stop], at: now)
    b.settle(ask.id, "You allowed it", at: now + 1)
    b.settle(stop.id, "You dismissed it", dismissed: true, at: now + 1)
    XCTAssertTrue(b.isAnswered(ask.id))
    XCTAssertFalse(b.isDismissed(ask.id))
    XCTAssertTrue(b.isDismissed(stop.id))
    XCTAssertFalse(b.isAnswered(stop.id))
    b.reopen { _ in true }
    b.take([ask, stop], at: now + 700)
    XCTAssertEqual(b.needs.map(\.id), ["a"])
    // The app was closed for a while, or a lot has happened since. It opens before the computer has said anything.
    for more in [[], (0..<40).map { Notice("run/\($0)/done/1", .done, from: .run("job \($0)"), title: "Job", at: now + 4 * 86400) }] {
      var later = b
      later.take(more, at: now + 4 * 86400)
      XCTAssertNil(later[stop.id])
      XCTAssertFalse(later.all.contains { $0.title == stop.title }, "only that it was dismissed is still known")
      later.take([stop], at: now + 4 * 86400 + 5)
      XCTAssertEqual(later.needs, [])
      later.take([], at: now + 100 * 86400)
      XCTAssertEqual(later.all.filter { $0.dismissed == true }, [])
    }
  }

  /// They answered the first question of a plan, and leave the second one for later. That isn't the next thing to look at.
  func testLaterDoesntBringTheSameCardBack() {
    let plan = Notice.Source.plan("t")
    var b = NoticeBook()
    b.take([Notice("plan/t/1", .question, from: plan, title: "Trip", at: now), Notice("b", .approval, from: .run("b"), title: "Database", at: now - 60)], at: now)
    b.settle("plan/t/1", "You said: May", at: now + 1)
    b.take([Notice("plan/t/2", .question, from: plan, title: "Trip", at: now + 5), Notice("b", .approval, from: .run("b"), title: "Database", at: now - 60)], at: now + 6)
    let had = b.passed(["plan/t/1"], plan)
    XCTAssertEqual(had, ["plan/t/2"])
    XCTAssertEqual(b.next(after: had)?.id, "b")
    XCTAssertEqual(b.place(had), "1 of 2")
    XCTAssertEqual(b.passed(["b"], .run("b")), ["b"])
  }
}
