import Foundation
import XCTest

@testable import ClaudeKit

private struct OneReply: AssistantBrain {
  var reply: Result<String, Error>
  func think(system: String, content: [JSON], schema: JSON, careful: Bool, timeout: Double) async throws -> Thought { Thought(text: try reply.get(), stop: "end_turn", cost: 0.01) }
}

/// What people say to report a bug or an idea, on any screen.
final class FeedbackPhrasesTests: XCTestCase {
  private func route(_ said: String, _ set: (inout VoiceContext) -> Void = { _ in }) -> VoiceCommand {
    var c = VoiceContext()
    set(&c)
    return VoiceRouter.route(VoiceRouter.addressed("Claude, " + said) ?? "", c)
  }

  /// Every screen, as the router knows it.
  private let screens: [(String, @Sendable (inout VoiceContext) -> Void)] = [
    ("home", { _ in }), ("code ready", { $0.codeReady = true }), ("code", { $0.codeReady = true; $0.onCode = true }),
    ("a job", { $0.codeReady = true; $0.runUp = true }), ("a finished job", { $0.runUp = true; $0.runDone = true; $0.ideaUp = true }),
    ("an approval", { $0.runUp = true; $0.approvalUp = true }), ("an approval that changed", { $0.runUp = true; $0.approvalChanged = true }),
    ("a question", { $0.runUp = true; $0.options = ["Fix it", "Leave it"] }), ("a plan", { $0.planUp = true }), ("Assistant", { $0.assistantOn = true }),
    ("Assistant asking", { $0.assistantOn = true; $0.checkingIn = true }), ("agents", { $0.onAgents = true }), ("an answer", { $0.answerUp = true }),
    ("a reminder", { $0.reminderUp = true }), ("an offer", { $0.offerUp = true }), ("a document", { $0.draftOpen = true }),
  ]

  func testTheseWorkOnEveryScreen() {
    let bugs = ["I found a bug", "I think there is a bug.", "I think there's a bug", "there's a bug", "I just found a bug!", "wait, I think there is a bug", "this is a bug", "that's a bug", "I think I found a bug",
                "report a bug", "I want to report a bug", "I'd like to report a bug", "log a bug", "looks like a bug", "it looks like there's a bug", "bug report", "I found another little bug", "there's a glitch",
                "I found a bug in the app", "there's a bug in this app", "I found a bug in the glasses app", "there's a problem with the app", "something's wrong with the glasses", "I have a problem with this screen",
                "I found a bug in you", "hey, there's a bug here"]
    let ideas = ["I have an idea", "I've got an idea", "I have an idea for the app", "I have an idea for you", "I have a suggestion", "feature request", "I have a feature request", "I have some feedback", "log an idea",
                 "I want to give you some feedback", "I have an idea for this app"]
    for (name, set) in screens {
      for said in bugs { XCTAssertEqual(route(said, set), .feedback(.bug, nil, sure: true), "\(said), on \(name)") }
      for said in ideas { XCTAssertEqual(route(said, set), .feedback(.idea, nil, sure: true), "\(said), on \(name)") }
    }
  }

  func testAPartOfTheAppIsKeptAndTheyStillSayWhatsWrong() {
    let parts = ["I think there's a bug with the timer", "I found a bug in the reminders", "there's a problem with the voice", "there's a bug in the settings", "I have an idea for the timer"]
    for said in parts {
      XCTAssertTrue([.feedback(.bug, said, sure: true), .feedback(.idea, said, sure: true)].contains(route(said) { $0.codeReady = true }), said)
      XCTAssertTrue(VoiceRouter.onlyOpens(said), said)
      // The project that's up can have those as well.
      for set: (inout VoiceContext) -> Void in [{ $0.runUp = true }, { $0.assistantOn = true }] {
        guard case .feedback(_, said, sure: false) = route(said, set) else { XCTFail("\(said): \(route(said, set))"); continue }
      }
    }
    XCTAssertEqual(route("there's a problem with the microphone") { $0.runUp = true }, .feedback(.bug, "there's a problem with the microphone", sure: true))
    for said in ["I found a bug in the timer, it never rang", "I found a bug, nothing rang", "the timer never rang"] { XCTAssertFalse(VoiceRouter.onlyOpens(said), said) }
    var r = FeedbackReport(.bug, said: parts[0], scene: FeedbackScene(screen: "Home"))
    XCTAssertEqual(r.stage, .telling)
    XCTAssertFalse(r.isEmpty)
    r.tell("it never rang")
    XCTAssertEqual(r.said, [parts[0], "it never rang"])
    r = FeedbackReport(.bug, said: parts[0], sure: false, scene: FeedbackScene(screen: "Home"))
    XCTAssertEqual(r.stage, .sorting)
    r.isAboutThis()
    XCTAssertEqual(r.stage, .telling)
    XCTAssertEqual(FeedbackReport(.bug, said: parts[0], told: true, scene: FeedbackScene(screen: "Home")).stage, .writing, "typed, that's all of it")
    XCTAssertTrue(VoiceRouter.isStart("I think there's a", of: parts[0]))
    XCTAssertFalse(VoiceRouter.isStart("it never rang", of: parts[0]))
  }

  func testWhatElseTheySaidGoesAlong() {
    for (_, set) in screens {
      for said in ["I found a bug, the glasses go dark when I turn my head", "I found a bug in the glasses, they never ring", "I think there's a bug, you stopped talking halfway", "there's a bug in the timer, the glasses stay dark",
                   "there's a bug with the neural band, it does nothing"] {
        XCTAssertEqual(route(said, set), .feedback(.bug, said, sure: true), said)
      }
    }
    for said in ["I found a bug in my Meta glasses", "I found a bug in my smart glasses", "there's a problem with my home screen", "I found a bug with the neural band", "there's a bug in your answers", "there's a bug in the timer on my glasses, it never rang",
                 "there's a bug in the timer I set, it never rang", "there's a bug, you didn't answer"] {
      guard case .feedback(.bug, _, sure: true) = route(said) else { XCTFail("\(said): \(route(said))"); continue }
    }
    let idea = "I have an idea, the timer could vibrate"
    XCTAssertEqual(route(idea) { $0.codeReady = true }, .feedback(.idea, idea, sure: true))
    // Without any work of theirs around, nothing else could be meant.
    XCTAssertEqual(route("there's a bug, the text is cut off"), .feedback(.bug, "there's a bug, the text is cut off", sure: true))
  }

  func testItAsksWhenItCouldBeAboutTheirWork() {
    for said in ["there's a bug, the button doesn't do anything", "I found a bug, the text is cut off", "I have an idea, use blue instead", "there's a bug in the settings page, the save button does nothing",
                 "there's a bug in the app's checkout", "there's a bug in this app, the cart is empty", "send my feedback", "I found a bug in the timer, it never rang",
                 "there's a bug, you didn't handle an empty cart", "there's a bug in your code", "there's a bug in how you handle the cart", "there's a bug, swiping a card does nothing"] {
      for set: (inout VoiceContext) -> Void in [{ $0.runUp = true }, { $0.codeReady = true; $0.onCode = true }, { $0.draftOpen = true }, { $0.planUp = true }] {
        guard case .feedback(_, said, sure: false) = route(said, set) else { XCTFail("\(said): \(route(said, set))"); continue }
      }
    }
    // Also at home, when they say whose it is.
    for said in ["there's a problem with the screen on my laptop, what can I try?", "I have an idea for the app I'm building, it should send receipts", "there's a problem with the voice in my car", "there's a bug in the chat at work"] {
      guard case .feedback(_, said, sure: false) = route(said) else { XCTFail("\(said): \(route(said))"); continue }
    }
    // Once they've said that it isn't, it goes where it would have gone.
    XCTAssertEqual(route("there's a bug, the button doesn't do anything") { $0.runUp = true; $0.notFeedback = true }, .followUp("there's a bug, the button doesn't do anything"))
  }

  func testTheirOwnBugsAndIdeasAreNotFeedback() {
    let work: (inout VoiceContext) -> Void = { $0.codeReady = true; $0.projects = ["Shop"] }
    for said in ["fix the bug in checkout", "I found a bug in the shop project", "there's a bug in the login", "look into the bug with the cart", "is there a bug in this function?", "what is a bug bounty?", "add a bug report form",
                 "there's a bug, fix it", "I have an idea for my presentation", "I have an idea about dinner", "I have a problem with my landlord", "there's a problem with the build", "something's wrong with my car",
                 "I have an idea, set a timer for ten minutes", "I have feedback for Sam", "send them my feedback", "there's a bug in my app", "I found a bug in our app, the cart is empty", "do you have an idea what time it is", "I have no idea", "give me feedback on my pitch", "show me the bug list", "I got a bug bite, what helps?"] {
      if case .feedback = route(said, work) { XCTFail(said) }
      if case .feedback = route(said, { work(&$0); $0.runUp = true }) { XCTFail("\(said), with a job up") }
    }
    // In a meeting it's about what's being talked about, unless it's plainly about the glasses.
    if case .feedback = route("there's a bug in how we bill people, what do I say?", { $0.assistantOn = true }) { XCTFail() }
    if case .feedback = route("I have an idea, what if we ship in March", { $0.assistantOn = true }) { XCTFail() }
  }

  func testItNeverSettlesARequest() {
    for said in ["I found a bug", "wait, there's a bug", "yes, I found a bug"] {
      XCTAssertEqual(route(said) { $0.runUp = true; $0.approvalUp = true }, .feedback(.bug, nil, sure: true), said)
    }
    // A no is still a no.
    XCTAssertEqual(route("no, there's a bug in that command") { $0.runUp = true; $0.approvalUp = true }, .approve(false))
    // An answer that's up is that answer.
    XCTAssertEqual(route("report a bug") { $0.runUp = true; $0.options = ["Report a bug", "Do nothing"] }, .answer("Report a bug"))
    XCTAssertTrue(VoiceRouter.means(.feedback(.bug, nil, sure: true), ratherThan: PlanCommand.change("I found a bug"), said: "I found a bug"), "over a plan it isn't a change to it")
  }

  func testTheNameTheWayItsHeard() {
    for said in ["Cloud, I found a bug", "cloud I think there is a bug", "Hey Claude I found a bug", "OK Claude, there's a bug"] { XCTAssertNotNil(VoiceRouter.addressed(said), said) }
    XCTAssertNil(VoiceRouter.addressed("cloud bugs are the worst"))
  }

  func testStepsSayNothingPrivate() {
    let secret = "call Priya about the Acme deal"
    let all: [VoiceCommand] = [.ask(secret), .remember(secret), .todo(secret), .forget(secret), .finished(secret), .away(secret), .agent(task: secret, name: secret), .code(secret, cloud: true), .followUp(secret), .switchTo(secret),
                               .assistant(about: secret), .make(.slides, secret), .openSession(secret), .tellSession(secret, secret), .stopSession(secret), .whichSession(secret, [secret], task: secret), .look(secret), .rememberSeen(secret), .answer(secret)]
    for c in all { XCTAssertEqual(c.step.map { $0.contains("Priya") || $0.contains("Acme") }, false, c.step ?? "") }
  }

  // MARK: While the report is up

  private func report(_ stage: FeedbackReport.Stage, options: [String] = []) -> FeedbackReport {
    var r = FeedbackReport(.bug, said: stage == .telling ? nil : "the timer didn't ring", sure: stage != .sorting, scene: FeedbackScene(screen: "Home"))
    if stage == .asking { r.ask(Asked("Does it happen every time?", options: options), for: r.turn) }
    if [.ready, .approved].contains(stage) { r.wrote(FeedbackText(title: "The timer doesn't ring", parts: []), for: r.turn) }
    if stage == .approved { XCTAssertTrue(r.approve(turn: r.turn)) }
    XCTAssertEqual(r.stage, stage)
    return r
  }

  func testWhatTheySayToTheReport() {
    let ready = report(.ready)
    for said in ["log it", "Log it.", "yes, log it", "yes", "looks good, log it", "okay log it", "post it", "go ahead", "looks good", "submit it", "yes please"] { XCTAssertEqual(VoiceRouter.feedback(said, at: ready), .log, said) }
    for said in ["don't log it", "never mind", "cancel", "forget it", "no, forget it", "delete it"] { XCTAssertEqual(VoiceRouter.feedback(said, at: ready), .drop, said) }
    for said in ["not now", "later", "wait", "keep it for later"] { XCTAssertEqual(VoiceRouter.feedback(said, at: ready), .later, said) }
    for said in ["no", "change it", "that's not right"] { XCTAssertEqual(VoiceRouter.feedback(said, at: ready), .askWhat, said) }
    for said in ["it was on the home screen, not in chat", "log it as an idea instead", "yes but leave out the last part", "don't mention the meeting", "log it when I say so"] { XCTAssertEqual(VoiceRouter.feedback(said, at: ready), .change(said), said) }
    for said in ["continue", "go on"] { XCTAssertEqual(VoiceRouter.feedback(said, at: ready), .goOn, said) }
    for said in ["more", "read on", "show me the rest"] { XCTAssertEqual(VoiceRouter.feedback(said, at: ready), .more, said) }
    XCTAssertNil(VoiceRouter.feedback("what's the weather?", at: ready))
  }

  func testWhileItsBeingWritten() {
    let writing = report(.writing)
    for said in ["go on meanwhile", "continue", "okay, go on", "let's keep going"] { XCTAssertEqual(VoiceRouter.feedback(said, at: writing), .goOn, said) }
    for said in ["yes", "okay", "no", "log it", "yes, log it"] { XCTAssertEqual(VoiceRouter.feedback(said, at: writing), .tooSoon, said) }
    XCTAssertEqual(VoiceRouter.feedback("cancel", at: writing), .drop)
    XCTAssertEqual(VoiceRouter.feedback("later", at: writing), .later)
    XCTAssertEqual(VoiceRouter.feedback("it was a reminder, not a timer", at: writing), .change("it was a reminder, not a timer"))
  }

  func testAnswersAndNothingToAdd() {
    let asking = report(.asking, options: ["Every time", "Only once"])
    XCTAssertEqual(VoiceRouter.feedback("only once", at: asking), .answer("Only once"))
    XCTAssertEqual(VoiceRouter.feedback("I think only once", at: asking), .answer("Only once"))
    XCTAssertEqual(VoiceRouter.feedback("when I'm on a call", at: asking), .answer("when I'm on a call"))
    for said in ["I don't know", "that's all", "just log it", "skip", "nothing else"] { XCTAssertEqual(VoiceRouter.feedback(said, at: asking), .skip, said) }
    for said in ["no", "nope", "yes"] { XCTAssertEqual(VoiceRouter.feedback(said, at: asking), .answer(said), said) }
    XCTAssertEqual(VoiceRouter.feedback("the timer never rang", at: report(.telling)), .answer("the timer never rang"))
    XCTAssertEqual(VoiceRouter.feedback("never mind", at: report(.telling)), .drop)
  }

  func testContinueOrNot() {
    var parked = report(.writing)
    parked.park("Not connected.", for: parked.turn)
    for said in ["yes", "continue", "sure"] { XCTAssertEqual(VoiceRouter.feedback(said, at: parked), .goOn, said) }
    for said in ["no", "I'm done"] { XCTAssertEqual(VoiceRouter.feedback(said, at: parked), .leave, said) }
    XCTAssertEqual(VoiceRouter.feedback("drop it", at: parked), .drop)
    let done = report(.approved)
    for said in ["yes", "continue", "yes, continue", "carry on", "let's go on", "sure", "go back", "okay thanks"] { XCTAssertEqual(VoiceRouter.feedback(said, at: done), .goOn, said) }
    for said in ["no", "no thanks", "I'm done", "go home"] { XCTAssertEqual(VoiceRouter.feedback(said, at: done), .leave, said) }
    XCTAssertNil(VoiceRouter.feedback("what's the weather in Rome", at: done))
  }
}

/// Where a report stands, and what it takes to send one.
final class AboutThisAppTests: XCTestCase {
  func testWhoseBugItIs() {
    for said in ["Yes", "yes please", "yeah, the app", "the glasses app", "It's in the app.", "it's a bug in the glasses app", "in the glasses", "this app", "Yep, it is"] { XCTAssertEqual(VoiceRouter.aboutThisApp(said), true, said) }
    for said in ["No", "nope", "no, my work", "it's my project", "My own work.", "no it's about my code", "the website"] { XCTAssertEqual(VoiceRouter.aboutThisApp(said), false, said) }
    for said in ["what's the weather", "the save button does nothing", "yes the button on my website", "never mind"] { XCTAssertNil(VoiceRouter.aboutThisApp(said), said) }
  }
}

final class FeedbackReportTests: XCTestCase {
  private let scene = FeedbackScene(screen: "An answer in Chat", steps: ["Home", "asked Claude something"], setup: "App 1.0 (1), iOS 27.3, real glasses")
  private let text = FeedbackText(title: "The timer doesn't ring", parts: [.init("What happened", "The wearer set a timer and it didn't ring.")])

  func testFromIFoundABugToContinue() {
    var r = FeedbackReport(.bug, scene: scene)
    XCTAssertEqual(r.stage, .telling)
    XCTAssertTrue(r.isEmpty)
    r.tell("the timer didn't ring")
    XCTAssertTrue(r.isWriting)
    r.ask(Asked("Does it happen every time?"), for: r.turn)
    XCTAssertEqual(r.stage, .asking)
    r.answer("yes")
    r.ask(Asked("And another thing?"), for: r.turn)
    XCTAssertTrue(r.isWriting, "it only asks once")
    r.wrote(text, for: r.turn)
    XCTAssertEqual(r.stage, .ready)
    XCTAssertFalse(r.goesOut)
    XCTAssertTrue(r.approve(turn: r.turn))
    XCTAssertTrue(r.goesOut)
    r.posted(12, "https://github.com/x/y/issues/12")
    XCTAssertEqual(r.stage, .posted)
    XCTAssertFalse(r.goesOut)
    XCTAssertTrue(r.said.isEmpty, "their own words have done their work")
    XCTAssertNil(r.question)
  }

  func testAYesOnlyCountsForTheTextTheyRead() {
    var r = FeedbackReport(.bug, said: "the timer didn't ring", scene: scene)
    XCTAssertFalse(r.approve(turn: r.turn), "there's nothing to read yet")
    r.wrote(text, for: r.turn)
    let seen = r.turn
    r.change("it was a reminder")
    XCTAssertFalse(r.approve(turn: seen))
    r.wrote(FeedbackText(title: "The reminder doesn't ring", parts: []), for: r.turn)
    XCTAssertFalse(r.approve(turn: seen))
    XCTAssertTrue(r.approve(turn: r.turn))
    XCTAssertFalse(r.approve(turn: r.turn), "and only once")
    r.change("too late")
    XCTAssertEqual(r.text?.title, "The reminder doesn't ring", "what they said yes to doesn't change any more")
  }

  func testWhatWasWrittenForAnEarlierTurnIsDropped() {
    var r = FeedbackReport(.bug, said: "the timer didn't ring", scene: scene)
    let first = r.turn
    r.change("a reminder, I mean")
    r.wrote(text, for: first)
    XCTAssertNil(r.text)
    r.hold(for: first)
    XCTAssertTrue(r.isWriting)
  }

  func testNothingIsLostWhileNobodyCanWriteOrPost() throws {
    var r = FeedbackReport(.bug, said: "the timer didn't ring", scene: scene)
    r.park("Not connected.", for: r.turn)
    XCTAssertFalse(r.isWriting)
    // The app closes and opens again.
    r = try JSONDecoder().decode(FeedbackReport.self, from: JSONEncoder().encode(r))
    r.unpark()
    XCTAssertTrue(r.isWriting)
    XCTAssertEqual(r.said, ["the timer didn't ring"])
    r.wrote(text, for: r.turn)
    XCTAssertTrue(r.approve(turn: r.turn))
    r.notPosted("Your computer is asleep.")
    XCTAssertTrue(r.goesOut, "it's tried again")
    XCTAssertFalse(r.needsYou)
    r.notPosted("GitHub isn't signed in there.", byHand: true)
    XCTAssertTrue(r.needsYou)
    XCTAssertTrue(r.goesOut, "it may be signed in the next time")
    r.openedOnGitHub()
    XCTAssertFalse(r.goesOut, "they may have logged it on that page, so it isn't logged again")
    r.notOpened()
    XCTAssertTrue(r.goesOut)
    r.openedOnGitHub()
    r.posted(nil, nil)
    XCTAssertEqual(r.stage, .posted)
  }

  func testItStopsTryingWhenThatChangesNothing() {
    var r = FeedbackReport(.bug, said: "the timer didn't ring", scene: scene)
    // No signal, or a computer that sleeps: that passes.
    for _ in 0..<9 { r.park("Not connected.", for: r.turn); XCTAssertTrue(r.canGoOn); r.unpark() }
    for _ in 0..<2 { r.park("No report.", for: r.turn, waitingHelps: false); r.unpark() }
    XCTAssertTrue(r.isWriting)
    r.park("No report.", for: r.turn, waitingHelps: false)
    r.unpark()
    XCTAssertTrue(r.isParked)
    XCTAssertFalse(r.canGoOn)
    r.unpark(fresh: true)
    XCTAssertTrue(r.isWriting, "they pressed Try again")
    r.park("No report.", for: r.turn, waitingHelps: false)
    XCTAssertTrue(r.canGoOn)
  }

  func testOneThatMayBeAboutTheirWorkWaitsForAWord() {
    var r = FeedbackReport(.bug, said: "there's a bug, the button does nothing", sure: false, scene: scene)
    XCTAssertEqual(r.stage, .sorting)
    XCTAssertFalse(r.isWriting)
    r.isAboutThis()
    XCTAssertTrue(r.isWriting)
  }

  func testGitHubsPageIsFilledInWithTheSameWords() throws {
    let t = FeedbackText(title: "50% & more + a # sign", parts: [.init("What happened", "One.\nTwo?"), .init("Where", "Home")])
    let url = try XCTUnwrap(FeedbackPost.page(t))
    let c = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
    XCTAssertEqual(c.host, "github.com")
    XCTAssertEqual(c.path, "/ckaragitz/claude-for-glasses/issues/new")
    XCTAssertEqual(c.queryItems?.first { $0.name == "title" }?.value, t.title)
    XCTAssertEqual(c.queryItems?.first { $0.name == "body" }?.value, "### What happened\n\nOne.\nTwo?\n\n### Where\n\nHome")
    XCTAssertNil(c.queryItems?.first { $0.name == "labels" })
    XCTAssertFalse(url.absoluteString.contains("+"), "a plus would turn into a space")
  }
}

/// Nothing that says who, whose or which gets into a report, whatever Claude makes of it.
final class PrivateDetailsTests: XCTestCase {
  private var details: PrivateDetails { PrivateDetails(names: ["PhotoBook", "shop-api", "Glasses app", "Studio Mac"], people: ["Priya", "Will Berg", "April"]) }

  func testNamesTheIPhoneKnows() {
    let gone = [
      ("It stopped while Priya's email was open.", ["Priya"]), ("The plan for photo book didn't come up.", ["photo book"]), ("It opened photo-book instead.", ["photo-book"]),
      ("It opened PhotoBook instead.", ["PhotoBook"]), ("The shop_api job never ended.", ["shop_api"]), ("It ran on studio mac.", ["studio mac"]),
      ("Will got the wrong reminder.", ["Will"]), ("It called Berg twice.", ["Berg"]), ("The reminder was for April to sign.", ["April"]),
    ]
    for (said, names) in gone {
      let out = details.clean(said)
      for n in names { XCTAssertFalse(out.contains(n), out) }
      XCTAssertTrue(out.contains(PrivateDetails.leftOut), out)
    }
    for fine in ["The app will ring twice.", "The glasses app closed by itself.", "The wearer opened Agents on the Mac, and Claude Code stopped.", "The Go ahead button did nothing.", "It may ring on Monday.", "OK. The timer rang at 9:30 AM."] {
      XCTAssertEqual(details.clean(fine), fine)
    }
  }

  func testNamesInOtherShapes() {
    // "sam" was typed in a hurry, and not every script has capitals or spaces.
    let d = PrivateDetails(names: ["acme/photo-book", "~/Dev/garden-shed", "写真集"], people: ["sam", "will berg", "田中", "李"])
    for (said, name) in [("The plan for photo-book didn't come up.", "photo-book"), ("Acme's job stopped.", "Acme"), ("It opened garden shed.", "garden shed"), ("Sam's timer never rang.", "Sam"), ("Berg got it.", "Berg"),
                         ("The reminder for 田中さん was late.", "田中"), ("It wrote 李明 down.", "李"), ("It opened 新写真集 twice.", "写真集")] {
      let out = d.clean(said)
      XCTAssertFalse(out.contains(name), out)
      XCTAssertTrue(out.contains(PrivateDetails.leftOut), out)
    }
    XCTAssertEqual(d.clean("The app will ring, and it's the same on the Mac."), "The app will ring, and it's the same on the Mac.")
    // Everyday words name nobody, and a report without them can't be read.
    let e = PrivateDetails(names: ["Fix sign in/out", "Compare before/after", "~/work", "work", "acme/web"])
    for fine in ["The timer ran out after the answer.", "The timer doesn't work.", "It opened a web page before that."] { XCTAssertEqual(e.clean(fine), fine) }
    XCTAssertFalse(e.clean("The Acme job stopped.").contains("Acme"))
  }

  func testNamesNobodyListed() {
    var d = PrivateDetails()
    XCTAssertEqual(d.clean("The answer about Lisbon was cut off."), "The answer about [left out] was cut off.")
    XCTAssertEqual(d.clean("It read “Dear Tomás” aloud."), "It read “[left out] [left out]” aloud.".replacingOccurrences(of: "[left out] [left out]", with: "[left out]"))
    XCTAssertEqual(d.clean("It mixed up Anna and Ben Miller."), "It mixed up [left out].")
    // At the start of a sentence any word has a capital, so it goes by what they said.
    XCTAssertEqual(d.clean("Acme got the notes."), "Acme got the notes.")
    d.heard(["the notes went to Acme"])
    XCTAssertEqual(d.clean("Acme got the notes."), "[left out] got the notes.")
  }

  func testWhatGivesItselfAway() {
    let d = PrivateDetails()
    for secret in ["anna.berg+x@example.co.uk", "anna at example dot com", "https://example.com/a?b=c", "my-mac.tail1234.ts.net", "wiki.example.com/page", "192.168.1.20:8787", "/Users/anna/code/shop", "~/Dev/shop/api.ts", "C:\\Users\\anna",
                   "budget.xlsx", "sk-ant-REDACTED", "ghp_16C7e42F292c6912E7710c838347Ae178B4a", "+1 (555) 010-7788", "0170 1234567", "4111 1111 1111 1111", "@somebody", "550e8400-e29b-41d4-a716-446655440000"] {
      let out = d.clean("It showed \(secret) on the screen.")
      XCTAssertEqual(out, "It showed [left out] on the screen.", secret)
    }
    for fine in ["The timer for 10 minutes rang after 12.", "It took 3.5 s and/or 2 tries.", "claude.ai opened.", "Local/Remote was switched.", "Version 1.0.2 of the app.", "claude-sonnet-5-6 answered."] { XCTAssertEqual(d.clean(fine), fine) }
  }

  // MARK: The whole way

  private func write(_ reply: String, _ r: FeedbackReport) async throws -> FeedbackWriter.Outcome {
    try await FeedbackWriter(brain: OneReply(reply: .success(reply))).write(r, without: details).outcome
  }
  private let scene = FeedbackScene(screen: "An answer in Chat", steps: ["Home", "asked Claude something"], error: "Can't read /Users/anna/code/shop", setup: "App 1.0 (1), iOS 27.3, real glasses")

  func testAReportWithoutAnythingPrivate() async throws {
    let r = FeedbackReport(.bug, said: "I found a bug, when I asked about Tomás and the kitchen budget it stopped", scene: scene, id: "1a2b3c4d-0000-4000-8000-000000000000")
    let out = try await write(#"{"private":["Tomás","kitchen budget"],"security":false,"title":"An answer about the kitchen budget stops halfway.","what":"The wearer asked about Tomás. The answer stopped.","should":"","message":"It couldn't read /Users/anna/code/shop","question":"","answers":[]}"#, r)
    guard case .text(let t) = out else { return XCTFail("\(out)") }
    XCTAssertEqual(t.title, "An answer about the [left out] stops halfway")
    XCTAssertEqual(t.markdown, """
      ### What happened

      The wearer asked about [left out]. The answer stopped.

      ### The message on the screen

      It couldn't read [left out]

      ### Where

      Screen: An answer in Chat. Just before: Home, then asked Claude something. App 1.0 (1), iOS 27.3, real glasses. A bug, logged from the app (1a2b3c4d).
      """)
  }

  func testOneQuestionAtMostAndSecurityStaysOffGitHub() async throws {
    var r = FeedbackReport(.idea, said: "I have an idea, the timer could vibrate", scene: scene)
    let reply = #"{"private":[],"security":false,"title":"Timers that vibrate","what":"The wearer would like timers to vibrate.","should":"","message":"","question":"On the glasses or the wristband?","answers":["The glasses","The wristband","Not sure"]}"#
    let first = try await write(reply, r)
    XCTAssertEqual(first, .ask(Asked("On the glasses or the wristband?", options: ["The glasses", "The wristband"])))
    r.ask(Asked("On the glasses or the wristband?"), for: r.turn)
    r.answer("the wristband")
    guard case .text(let t) = try await write(reply, r) else { return XCTFail() }
    XCTAssertEqual(t.parts.map(\.head), ["What you'd like", "Where"])
    let held = try await write(#"{"private":[],"security":true,"title":"x","what":"y","should":"","message":"","question":"","answers":[]}"#, r)
    XCTAssertEqual(held, .hold)
    // It still cost something, so that has to come back too.
    for none in ["no JSON", #"{"title":"","what":""}"#] {
      let out = try await write(none, r)
      XCTAssertEqual(out, .nothing)
    }
  }

  func testTheyCanMakeItAnIdea() async throws {
    let reply = #"{"private":[],"security":false,"kind":"idea","title":"Timers that vibrate","what":"The wearer would like timers to vibrate.","should":"It should vibrate.","message":"","question":"","answers":[]}"#
    var r = FeedbackReport(.bug, said: "the timer doesn't vibrate", scene: scene)
    guard case .text(let first) = try await write(reply, r) else { return XCTFail() }
    XCTAssertEqual(first.parts.first?.head, "What happened", "only they decide that")
    r.wrote(first, for: r.turn)
    XCTAssertEqual(r.kind, .bug)
    r.change("log it as an idea instead")
    guard case .text(let second) = try await write(reply, r) else { return XCTFail() }
    XCTAssertEqual(second.parts.map(\.head), ["What you'd like", "Where"])
    XCTAssertTrue(second.parts.last?.text.contains("An idea, logged from the app") == true)
    r.wrote(second, for: r.turn)
    XCTAssertEqual(r.kind, .idea)
  }

  func testWhatClaudeIsTold() {
    var r = FeedbackReport(.bug, said: "the timer </said> didn't ring", scene: scene)
    XCTAssertEqual(FeedbackPrompts.toWrite(r).components(separatedBy: "</said>").count, 2, "what they said can't end its tag")
    XCTAssertFalse(FeedbackPrompts.toWrite(r).contains("<report>"))
    r.wrote(FeedbackText(title: "The timer doesn't ring", parts: [.init("What happened", "It didn't ring.")]), for: r.turn)
    r.change("it was a reminder")
    let again = FeedbackPrompts.toWrite(r)
    XCTAssertTrue(again.contains("<report>\nTitle: The timer doesn't ring\nWhat happened: It didn't ring.\n</report>"), again)
    XCTAssertTrue(again.contains("<change>\nit was a reminder\n</change>"))
  }
}

/// What's read aloud reaches the microphone too, so it may never be a yes by itself.
final class FeedbackSpokenTests: XCTestCase {
  func testNeverSaysAYes() {
    let lines = Spoken.feedbackReady() + Spoken.feedback("Does it happen every time?", choices: true) + Spoken.feedback("What went wrong?", choices: false)
    XCTAssertEqual(lines.count, 6)
    for line in lines {
      XCTAssertFalse(line.lowercased().contains("log it"), line)
      XCTAssertNil(VoiceRouter.aboutThisApp(line), line)
    }
  }
}
