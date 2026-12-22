import XCTest

@testable import ClaudeKit

/// The things that make it feel like it's paying attention.
final class HelpfulTests: XCTestCase {
  // Tuesday, December 22, 2026, 8:05 AM in New York.
  private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }()
  private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 8, minute: 5))! }
  private func at(_ minutes: Double) -> Date { now.addingTimeInterval(minutes * 60) }

  func testNewPhrases() {
    var c = VoiceContext()
    c.lookOn = true
    let plain: [(String, VoiceCommand)] = [
      ("off the record", .quiet), ("pause", .quiet), ("stop recording", .quiet), ("thanks", .home), ("new conversation", .newChat),
      ("what did I miss?", .missed), ("I'm in Rome this week", .away("Rome")), ("I'm in New York until Friday", .away("New York")), ("I'm home", .away(nil)),
      ("I'm in a meeting", .ask("I'm in a meeting")), ("I'm in Zoom right now", .ask("I'm in Zoom right now")),
      ("remember this wine", .rememberSeen("wine")), ("remember where I parked", .rememberSeen("where I parked")), ("remember this", .rememberSeen("")),
      ("remember this is the good entrance", .remember("this is the good entrance")), ("save that", .saveAnswer), ("go quiet", .quiet),
    ]
    for (said, want) in plain { XCTAssertEqual(VoiceRouter.route(said, c), want, said) }

    c.reminderUp = true
    XCTAssertEqual(VoiceRouter.route("got it", c), .reminderDone)
    XCTAssertEqual(VoiceRouter.route("snooze", c), .reminderAgain)
    c.reminderUp = false
    c.offerUp = true
    XCTAssertEqual(VoiceRouter.route("yes", c), .offer(true))
    XCTAssertEqual(VoiceRouter.route("no thanks", c), .offer(false))
    c.offerUp = false
    c.answerUp = true
    XCTAssertEqual(VoiceRouter.route("what does that mean?", c), .ask("what does that mean?"), "about the answer, not the room")
    XCTAssertEqual(VoiceRouter.route("remember that", c), .saveAnswer)
    c.answerUp = false
    c.assistantOn = true
    XCTAssertEqual(VoiceRouter.route("stop recording", c), .quiet, "it pauses, and the notes so far stay")
    c.options = ["Staging", "Production"]
    XCTAssertEqual(VoiceRouter.route("push it to production", c), .confirmByTap, "someone else in the room could have said it")
  }

  func testRepeatsAndNamedTimers() throws {
    func p(_ s: String) -> Reminder.Parsed? { Reminder.parse(s, now: now, calendar: cal) }
    let pasta = try XCTUnwrap(p("set a pasta timer for eight minutes"))
    XCTAssertEqual(pasta.text, "pasta")
    XCTAssertTrue(pasta.timer)
    XCTAssertEqual(pasta.at, at(8))
    let pills = try XCTUnwrap(p("remind me every day at nine to take my pills"))
    XCTAssertEqual(pills.every, .daily)
    XCTAssertEqual(pills.text, "take my pills")
    XCTAssertEqual(pills.at, cal.date(bySettingHour: 9, minute: 0, second: 0, of: now))
    XCTAssertEqual(p("remind me every Monday at 10 to send the report")?.every, .weekly(2))
    let r = Reminder(text: "standup", at: at(0), every: .weekdays)
    let friday = Reminder(text: "standup", at: at(3 * 1440), every: .weekdays)
    XCTAssertEqual(r.next(after: now, calendar: cal), at(1440))
    XCTAssertEqual(friday.next(after: at(3 * 1440), calendar: cal), at(6 * 1440), "over the weekend")
    XCTAssertEqual(Reminder.date(in: "Friday", now: now, calendar: cal).map { cal.component(.weekday, from: $0) }, 6)
    XCTAssertNil(Reminder.date(in: "soon", now: now, calendar: cal))
  }

  func testHeadsUpOnlyWhenSomethingIsOpen() {
    var g = MemoryGraph()
    g.merge(MemoryDelta(entries: [.init(kind: .person, name: "Priya Shah", note: "Runs events"),
                                  .init(kind: .todo, name: "Send the pricing sheet", note: "Priya needs it for the deck", owner: "me", due: "Friday"),
                                  .init(kind: .todo, name: "Book the venue", note: "For the fall event", owner: "Priya"),
                                  .init(kind: .todo, name: "Buy milk", note: "Buy milk", owner: "me")],
                        ties: [.init(from: "Priya Shah", to: "Send the pricing sheet", label: "waiting on")]))
    let m = CalendarItem(title: "Launch review", start: at(9), end: at(39), people: ["Priya Shah"])
    let h = DayPlan.headsUp([m], memory: g, at: now)
    XCTAssertEqual(h?.with, "Priya")
    XCTAssertEqual(Set(h?.lines ?? []), ["You owe Priya: Send the pricing sheet, due Friday", "Waiting on Priya: Book the venue"])
    XCTAssertNil(DayPlan.headsUp([m], memory: g, at: at(-5)), "too early")
    XCTAssertNil(DayPlan.headsUp([m], memory: g, at: at(10)), "already started")
    XCTAssertNil(DayPlan.headsUp([CalendarItem(title: "Dentist", start: at(9), end: at(39), people: ["Dr. Lee"])], memory: g, at: now), "nothing open, nothing said")
  }

  func testMorningLine() {
    let day = [CalendarItem(title: "Launch review", start: at(115), end: at(145)), CalendarItem(title: "Lunch with Sam", start: at(235), end: at(295))]
    let todo = MemoryNode(kind: .todo, name: "Pricing sheet", note: "", owner: "me", due: "today")
    XCTAssertEqual(DayPlan.morning(day, todos: [todo], reminders: [], at: now, calendar: cal), "Launch review at 10:00, then 1 more. Due today: Pricing sheet.")
    XCTAssertEqual(DayPlan.morning([], todos: [], reminders: [], at: now, calendar: cal), "")
  }

  func testCalendarSaysHowFarItCanSee() {
    let t = DayPlan.text([], from: now, zone: cal.timeZone)
    XCTAssertTrue(t.contains("Dec 22") && t.contains("Dec 29") && t.contains("can't see past"), t)
  }

  func testSettingsSavedBeforeAFieldExistedStillOpen() throws {
    let old = try JSONDecoder().decode(Situation.self, from: Data(#"{"name":"Sam","city":"Boston","about":""}"#.utf8))
    XCTAssertEqual(old.here, "Boston")
    var s = old
    s.away = "Rome"
    XCTAssertEqual(s.here, "Rome")
    XCTAssertTrue(s.text(at: now).contains("Rome right now"))
  }

  func testMemoryKeepsUpWithWhatGotDone() throws {
    var g = MemoryGraph()
    g.merge(MemoryDelta(entries: [.init(kind: .todo, name: "Book the venue", note: "For the fall event", owner: "me")]))
    g.merge(MemoryDelta(entries: [.init(kind: .todo, name: "Book the venue", note: "Booked", owner: "me", done: true), .init(kind: .todo, name: "Old thing", note: "", done: true)]))
    XCTAssertTrue(g.openTodos.isEmpty)
    XCTAssertEqual(g.nodes.count, 1, "something finished before it was ever noted isn't worth keeping")
    XCTAssertNil(g.context(for: "what about the venue?"), "what's done doesn't come up again")
    g.merge(MemoryDelta(entries: [.init(kind: .todo, name: "Book the venue", note: "Came up again", owner: "me")]))
    XCTAssertTrue(g.openTodos.isEmpty, "mentioning it doesn't undo it")
    let a = g.remember("The garage code is on the fridge", kind: .fact), b = g.remember("the garage code is on the fridge", kind: .fact)
    XCTAssertEqual(a.id, b.id)
  }
}

/// What a job does when the wearer, the signal or the account gets in the way.
final class JobTests: XCTestCase {
  private func approval(_ id: String) -> HudEvent { .approval(Approval(id: id, tool: "bash", summary: id, action: "Run this", code: id)) }

  func testCardsStayUntilTheyreAnswered() {
    var f = Feed()
    f.apply(approval("a"))
    f.apply(approval("b"))
    f.apply(.phase(.thinking, "Thinking"))
    XCTAssertEqual(f.approval?.id, "a", "other work going on doesn't take it away")
    f.apply(.resolved(id: "a", label: "Approved"))
    XCTAssertEqual(f.approval?.id, "b", "the next one comes up")
    f.apply(.done(stopReason: "end_turn", elapsedMs: 1))
    XCTAssertFalse(f.needsYou)
  }

  func testAChangedCodingAgentLeavesNothingBehind() async throws {
    let gone = Box()
    let old = CodeSetup(agentId: "agent_old", environmentId: "env_old", vaultId: "vlt_old", model: "x", webAccess: true, pullRequests: true, tokenPrint: "")
    let e = CodeAgentEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()), settings: AgentSettings(),
                            code: CodeTarget(name: "Agent", backend: .agent, repos: ["a/b"], pullRequests: false), githubToken: "t", setup: old,
                            discard: { gone.add($0) }, saveSetup: { _ in })
    let s = try await e.prepare()
    XCTAssertNil(s.vaultId)
    XCTAssertEqual(Set(gone.items), [RemoteItem(.agent, "agent_old"), RemoteItem(.environment, "env_old"), RemoteItem(.vault, "vlt_old")])
  }

  func testNotesAreNotTheTranscript() async throws {
    let a = AssistantEngine(config: ClaudeConfig(apiKey: "sk-test", baseURL: try FakeAPI.url()), about: nil, memory: MemoryGraph(), pause: 30)
    await a.hear("something private", toClaude: false)
    let notes = await a.notesSoFar(), talk = await a.context()
    XCTAssertFalse(notes.contains("something private"))
    XCTAssertTrue(talk.contains("something private"))
  }

  func testPricesFollowTheModel() {
    let u: JSON = ["input_tokens": 1_000_000, "output_tokens": 1_000_000]
    XCTAssertEqual(Spend.cost(of: u, model: "claude-sonnet-5-6"), 12, accuracy: 0.001)
    XCTAssertEqual(Spend.cost(of: u, model: "claude-haiku-5-5"), 0.6, accuracy: 0.001)
    XCTAssertEqual(Spend.cost(of: u), 24, accuracy: 0.001)
  }

  private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [RemoteItem] = []
    var items: [RemoteItem] { lock.withLock { all } }
    func add(_ i: [RemoteItem]) { lock.withLock { all += i } }
  }
}
