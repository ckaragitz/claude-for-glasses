import XCTest

@testable import ClaudeKit

/// What a long job says about itself, from the events of the helper on the computer to the words on the glasses.
final class ProgressTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_000_000)
  private func at(_ s: Double) -> Date { start.addingTimeInterval(s) }

  /// The helper's own events, `s` seconds after the start.
  private func feed(_ events: [(Double, JSON)]) -> Feed {
    var f = Feed(phase: .thinking, phaseLabel: "Sending")
    for (s, e) in events {
      guard case .object(var o) = e else { continue }
      o["at"] = JSON.double((start.timeIntervalSince1970 + s) * 1000)
      for h in hudEvents(fromServer: .object(o)) { f.apply(h) }
    }
    return f
  }
  private func step(_ id: String, _ icon: String, now: String, past: String, line: String = "", small: String? = nil) -> JSON {
    ["type": "step", "id": .string(id), "status": "start", "icon": .string(icon), "label": "A step", "now": .string(now), "past": .string(past), "line": .string(line), "small": small.map { .string($0) } ?? .null]
  }
  private func end(_ id: String, _ status: String = "end", out: String? = nil) -> JSON { ["type": "step", "id": .string(id), "status": .string(status), "label": "Done", "out": out.map { .string($0) } ?? .null] }
  private let began: JSON = ["type": "began"]

  func testAJobTellsHowFarItIs() {
    var events: [(Double, JSON)] = [(0, began), (0, ["type": "phase", "phase": "thinking", "label": "Starting Claude Code"])]
    XCTAssertEqual(feed(events).state(at: at(1)), .starting)
    events += [(2, ["type": "phase", "phase": "thinking", "label": "Thinking"])]
    XCTAssertEqual(feed(events).state(at: at(3)), .thinking)
    events += [(4, step("a", "file", now: "Reading a.md", past: "Read a.md")), (5, end("a")), (5, step("b", "file", now: "Reading b.md", past: "Read b.md")), (6, end("b")),
               (7, step("c", "pencil", now: "Editing b.md", past: "Edited b.md", small: "6 lines added, 2 removed")), (8, end("c")), (9, step("d", "pencil", now: "Editing b.md", past: "Edited b.md")), (10, end("d")),
               (10, step("e", "terminal", now: "Checking the date", past: "Checked the date")), (11, end("e", "error")),
               (20, step("t", "terminal", now: "Running the tests", past: "Ran the tests", line: "Bash(npm test)", small: "npm test"))]
    let f = feed(events)
    XCTAssertEqual(f.history, [DoneStep(text: "Read 2 files"), DoneStep(text: "Edited b.md"), DoneStep(text: "Checked the date", failed: true)])
    XCTAssertEqual(f.doing, "Running the tests")
    XCTAssertEqual(f.current?.words.small, "npm test")
    XCTAssertEqual(f.lasted(until: at(68)), 68)
    XCTAssertEqual(f.state(at: at(50)), .working)
  }

  func testSilenceIsToldApart() {
    var events: [(Double, JSON)] = [(0, began), (20, step("t", "terminal", now: "Running the tests", past: "Ran the tests"))]
    // The computer is still there, but nothing's new.
    events += [(70, ["type": "alive"]), (80, ["type": "alive"])]
    XCTAssertEqual(feed(events).state(at: at(79)), .working)
    XCTAssertEqual(feed(events).state(at: at(81)), .quiet)
    XCTAssertEqual(feed(events).state(at: at(81), patient: true), .working)
    // Thinking is news.
    XCTAssertEqual(feed([(0, began), (2, ["type": "phase", "phase": "thinking", "label": "Thinking"]), (70, ["type": "alive", "thinking": true])]).state(at: at(81)), .thinking)
    XCTAssertEqual(feed(events).state(at: at(130)), .lost)
    XCTAssertEqual(feed(events).state(at: at(81), unreachable: true), .lost)
    XCTAssertEqual(feed(events).doing, "Running the tests", "the last thing seen")
    // An older helper doesn't say when, so nothing is made of its silence.
    var old = Feed()
    old.apply(.phase(.thinking, "Thinking"))
    XCTAssertEqual(old.state(at: at(9999)), .thinking)
  }

  func testTheAnswerIsWhatComesAfterTheLastStep() {
    let f = feed([(0, began), (1, ["type": "text", "text": "Let me look."]), (2, step("a", "terminal", now: "x", past: "x")), (3, end("a")), (3, ["type": "plan", "items": [["text": "One", "state": "done"], ["text": "Two", "now": "Doing two", "state": "doing"]]]),
                  (4, ["type": "text", "text": "\n\n"]), (4, ["type": "text", "text": "**Fixed.** All pass."]), (4, ["type": "next", "ideas": ["Commit this"]]), (5, ["type": "phase", "phase": "done", "label": "Done"]),
                  (5, ["type": "done", "stopReason": "end_turn", "elapsedMs": 5000])])
    XCTAssertEqual(f.answer, "**Fixed.** All pass.")
    XCTAssertEqual(f.log, [.said("Let me look."), .step("a")])
    XCTAssertEqual(f.ideas, ["Commit this"])
    XCTAssertEqual(f.plan.map(\.state), [.done, .doing])
    XCTAssertEqual(f.state(at: at(999)), .done)
    XCTAssertEqual(f.lasted(until: at(999)), 5)
    // The next turn starts from nothing.
    var next = f
    next.apply(.heard(at(60), thinking: false))
    next.apply(.began)
    XCTAssertEqual([next.answer, next.text], ["", ""])
    XCTAssertTrue(next.log.isEmpty && next.ideas.isEmpty && next.plan.isEmpty && next.steps.isEmpty && !next.done)
    XCTAssertEqual(next.lasted(until: at(61)), 1)
    XCTAssertTrue(next.isBusy)
  }

  func testItsLastWordsCountWhenAStepCameAfterThem() {
    var f = Feed()
    for e: HudEvent in [.text("All done."), .step(id: "a", status: .start, icon: .check, label: "Tidying", detail: nil), .done(stopReason: "end_turn", elapsedMs: 1)] { f.apply(e) }
    XCTAssertEqual(f.answer, "All done.")
    XCTAssertEqual(f.steps[0].status, .done)
  }

  func testTheDesktopViewReadsLikeClaudeCode() {
    var events: [(Double, JSON)] = [(0, began), (1, ["type": "said", "text": "I'll look at how the display decides when to redraw, **then** fix it."]),
      (2, step("a", "file", now: "", past: "", line: "Read(display.cpp)")), (3, end("a")), (4, step("b", "pencil", now: "", past: "", line: "Update(display.cpp)", small: "6 lines added, 2 removed")), (5, end("b")),
      (10, step("c", "terminal", now: "", past: "", line: "Bash(npm test -- --reporter dot --filter something-long)"))]
    let rows = { (f: Feed, s: Double) in desktopLines(f, now: self.at(s)).map(\.text) }
    XCTAssertEqual(rows(feed(events), 58), ["● I'll look at how the display decides", "  when to redraw, then fix it.", "● Read(display.cpp)", "● Update(display.cpp)", "  6 lines added, 2 removed",
                                            "● Bash(npm test -- --reporter dot --fi…", "  Running… 48 s"])
    XCTAssertTrue(desktopLines(feed(events), now: at(58)).allSatisfy { $0.text.reduce(0) { $0 + columns($1) } <= 39 })
    events += [(60, end("c", "error", out: "2 failed, 40 passed"))]
    XCTAssertEqual(rows(feed(events), 61).suffix(3), ["● Bash(npm test -- --reporter dot --fi…", "  2 failed, 40 passed", "✳ Thinking…"])
  }

  func testAShortVersionOfALongAnswer() {
    let long = "The intro draws the screen again while the clip plays. That's why it stutters.\n\n## What I changed\n\n" + String(repeating: "Redraws now wait until the clip is over, which takes about a second. ", count: 12) + "\n\n- One\n- Two"
    let s = shortVersion(long)
    XCTAssertGreaterThan(s.pages, 1)
    XCTAssertEqual(s.blocks, [.paragraph("**The intro draws the screen again while the clip plays.** That's why it stutters.")])
    // One that fits is shown whole.
    XCTAssertEqual(shortVersion("**Fixed.** All pass.\n\n- One").blocks.count, 2)
    XCTAssertEqual(shortVersion("**Fixed.** All pass.\n\n- One").pages, 1)
    // A first paragraph that goes on and on ends at a sentence.
    let wall = shortVersion(String(repeating: "This sentence has quite a few words in it. ", count: 30)).blocks
    guard case .paragraph(let p)? = wall.first else { return XCTFail("\(wall)") }
    XCTAssertTrue(p.count < 240 && p.hasSuffix("it."), p)
  }

  func testTimes() {
    XCTAssertEqual([stopwatch(1), stopwatch(83), stopwatch(3723)], ["0:01", "1:23", "1:02:03"])
    XCTAssertEqual([inWords(48), inWords(60), inWords(200)], ["48 seconds", "1 minute", "3 minutes"])
    XCTAssertEqual([briefly(48), briefly(245), briefly(3900)], ["48 s", "4 min", "1 h 5 min"])
    XCTAssertEqual(splitTitle("Photo Book: Fix the cover: again").project, "Photo Book")
    XCTAssertEqual(splitTitle("Fix the cover").title, "Fix the cover")
  }

  func testBetweenTwoItemsOfThePlan() {
    var f = Feed()
    f.apply(.plan([PlanItem("Look", .done), PlanItem("Fix"), PlanItem("Test")]))
    XCTAssertEqual(f.planAt, 1, "the next one, when none is going")
    f.apply(.plan([PlanItem("Look", .done), PlanItem("Fix"), PlanItem("Test", .doing)]))
    XCTAssertEqual(f.planAt, 2)
    f.apply(.plan([PlanItem("Look", .done), PlanItem("Fix", .done)]))
    XCTAssertEqual(f.planAt, 1)
    XCTAssertEqual(Feed().planAt, 0)
  }

  func testHowTheLastCommandWent() {
    var f = Feed()
    XCTAssertNil(f.outcome)
    f.apply(.step(id: "a", status: .start, icon: .terminal, label: "Running a command", detail: nil))
    XCTAssertNil(f.outcome)
    f.apply(.step(id: "a", status: .end, icon: .terminal, label: "Done", detail: nil))
    f.apply(.words(id: "a", StepWords(out: "3 tests passed")))
    XCTAssertEqual(f.outcome, "3 tests passed")
    f.apply(.step(id: "b", status: .start, icon: .file, label: "Reading a file", detail: nil))
    XCTAssertNil(f.outcome, "it's on to something else")
  }

  func testAStoppedSessionOnTheBoard() {
    XCTAssertEqual(codeSession(.object(["id": .string("a"), "state": .string("done"), "status": .string("idle"), "cut": .bool(true)]))?.cut, true)
    XCTAssertEqual(codeSession(.object(["id": .string("a"), "state": .string("done"), "status": .string("idle")]))?.cut, false)
  }

  func testSendingALongMessage() {
    for (said, message) in ["Send it.": "", "okay, send it": "", "Fix the intro. And run the tests. Send it.": "Fix the intro. And run the tests.", "fix the intro and run the tests, okay send it": "fix the intro and run the tests",
                            "and run all of the tests send it": "and run all of the tests"] {
      let d = VoiceRouter.draft(said)
      XCTAssertEqual(d?.does, .send, said)
      XCTAssertEqual(d?.message, message, said)
    }
    for said in ["make a report and send it", "when it's done, then send it", "write the email but don't send it to anyone", "add a button to send it", "I want to send the file", "it should send that automatically", "cancel the timer when the clip ends", "add more tests"] {
      XCTAssertNil(VoiceRouter.draft(said), said)
    }
    XCTAssertEqual(VoiceRouter.draft("no, start over")?.does, .startOver)
    XCTAssertEqual(VoiceRouter.draft("Never mind")?.does, .cancel)
    XCTAssertEqual(VoiceRouter.draft("don't send it")?.does, .cancel)
    XCTAssertEqual(VoiceRouter.draft("add more")?.does, .more)
  }

  /// On its page, a note is a new picture that takes the focus away, so only one they should see gets it.
  func testAutoModeIsNoNews() {
    XCTAssertNil(feed([(0, began), (1, ["type": "note", "text": "Auto mode allowed: npm test"])]).worthSaying)
    XCTAssertEqual(feed([(0, began), (1, ["type": "note", "text": "Waiting at your computer: Which day?"])]).worthSaying, "Waiting at your computer: Which day?")
    XCTAssertNil(feed([(0, began)]).worthSaying)
  }

  /// Its past comes in all at once, so it catches up with the clock here. That holds with a computer whose clock is slow, too.
  func testTellingItsPastIsCatchingUp() {
    let events: [(Double, JSON)] = [(0, began), (10, step("a", "file", now: "Reading a.md", past: "Read a.md")), (600, end("a"))]
    func lag(_ n: Int, seen: Double) -> TimeInterval { var f = feed(Array(events.prefix(n))); f.contact = at(seen); return f.lag ?? .nan }
    XCTAssertEqual(lag(2, seen: 610) - lag(3, seen: 610), 590, accuracy: 0.01)
    // As it happened, 8 seconds of which are only the clock.
    XCTAssertEqual(lag(2, seen: 18) - lag(3, seen: 608), 0, accuracy: 0.01)
    XCTAssertNil(Feed(phase: .thinking, phaseLabel: "Opening it").lag)
    func current(_ late: Double) -> Bool { var f = Feed(); f.heard = at(100); f.contact = at(100 + late); return f.isCurrent }
    XCTAssertTrue(current(0.2))
    XCTAssertFalse(current(40), "from its past, or that clock is behind")
    XCTAssertFalse(current(-40), "that clock is ahead")
    XCTAssertFalse(Feed().isCurrent)
  }

  func testOnlyATurnThatWasFollowedIsNews() {
    func live(_ seen: Double, _ there: Double, ago: Double = 0, later: Bool = true, followed: Double = 700, sent: Double? = nil, last: Bool = true) -> Bool {
      Feed.endedLive(seen: seen, there: there, ago: ago, later: later, followed: followed, sent: sent, last: last)
    }
    XCTAssertTrue(live(40, 40))
    XCTAssertTrue(live(40, 0, followed: 2), "its computer doesn't say when")
    // It went on while the iPhone slept, and came in all at once. Of a few in a row, only the last one is news.
    XCTAssertTrue(live(0.1, 600))
    XCTAssertFalse(live(0.1, 600, last: false))
    // An older session is opened, the same end is told again, or it only says once more how it stands.
    XCTAssertFalse(live(0.1, 600, followed: 0.5))
    XCTAssertFalse(live(0.1, 600, later: false))
    XCTAssertFalse(live(0, 0))
    // On a slow line the past of an older session takes longer than a second to get here.
    XCTAssertFalse(live(1.7, 37, ago: 10, later: false, followed: 1.7))
    XCTAssertFalse(live(4, 0, ago: 600, followed: 4))
    // One that was followed all along ended while the line was cut, or the computer's clock is a little behind.
    XCTAssertTrue(live(28, 16, ago: 12, followed: 28))
    XCTAssertTrue(live(2, 2, ago: 2, followed: 2))
    // They asked for it, and it was over before the first word of it got here, or that clock is further behind.
    XCTAssertTrue(live(1.5, 4, ago: 9, followed: 1.5, sent: 14))
    XCTAssertTrue(live(5, 5, ago: 15, followed: 5, sent: 6))
    // That clock is two minutes behind, and they watched it for a minute.
    XCTAssertTrue(live(60, 60, ago: 120, followed: 60, sent: 61))
    XCTAssertTrue(live(60, 660, ago: 120, followed: 60))
    // What the session did before that is still the past.
    XCTAssertFalse(live(4, 0, ago: 600, followed: 4, sent: 5))
    XCTAssertFalse(live(8, 90, ago: 600, followed: 9))
  }

  func testAskingForAnotherView() {
    var c = VoiceContext()
    c.codeReady = true
    XCTAssertEqual(VoiceRouter.route("new task", c), .dictate)
    XCTAssertEqual(VoiceRouter.route("take your time", c), .dictate)
    XCTAssertNotEqual(VoiceRouter.route("do it", c), .view(.doIt))
    c.runUp = true
    XCTAssertEqual(VoiceRouter.route("show me the desktop view", c), .view(.desktop))
    XCTAssertEqual(VoiceRouter.route("keep waiting", c), .view(.keepWaiting))
    c.runDone = true
    XCTAssertEqual(VoiceRouter.route("full answer", c), .view(.full))
    XCTAssertEqual(VoiceRouter.route("what's next?", c), .view(.ideas))
    XCTAssertNotEqual(VoiceRouter.route("do it", c), .view(.doIt), "nothing was suggested")
    c.ideaUp = true
    XCTAssertEqual(VoiceRouter.route("do it", c), .view(.doIt))
    // A yes to a request is never a yes to a suggestion.
    c.approvalUp = true
    XCTAssertEqual(VoiceRouter.route("yes", c), .approve(true))
    c = VoiceContext()
    c.answerUp = true
    XCTAssertEqual(VoiceRouter.route("read me the full answer", c), .view(.full))
    XCTAssertEqual(VoiceRouter.route("short version", c), .view(.short))
  }
}
