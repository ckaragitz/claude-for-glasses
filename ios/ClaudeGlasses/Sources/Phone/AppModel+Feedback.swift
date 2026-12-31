import ClaudeKit
import OSLog
import UIKit

// "Claude, I found a bug", on any screen. What they were doing waits, and work that's running goes on. Claude asks what happened,
// writes a report without anything private in it, and it's logged on GitHub once they've read it and said so. Then back to where they were.
// `FeedbackReport` keeps where each one stands.

/// What a report interrupted.
struct Held {
  var screen: GlassesScreen
  var page: Int
  var before: GlassesScreen
  var beforeCard: GlassesScreen
  var cardCame: Bool
  var draft: Draft?
  var ringing: Reminder?
  /// Assistant stopped listening for this.
  var paused = false
  /// What they said, to send where it belongs when it isn't about this app.
  var words: String
  var spoken: Bool
}

extension AppModel {
  func report(_ id: String) -> FeedbackReport? { reports.first { $0.id == id } }

  /// The report on the display, also while it listens for what they say about it.
  private var reportInView: String? { (screen == .listening ? before : screen).feedbackId }

  // MARK: A new one

  func startFeedback(_ kind: FeedbackKind, said: String?, sure: Bool, words: String) {
    let spoken = bySpeech, late = settledAt != nil
    settledAt = nil
    // One that never got any further than this.
    reports.removeAll(where: \.isEmpty)
    hold(words, spoken: spoken)
    var r = FeedbackReport(kind, said: said, sure: sure, scene: scene())
    r.over = held?.screen.runId
    reports.insert(r, at: 0)
    glasses.log.notice("A report. Said right away: \(said != nil), sure: \(sure)")
    screen = .feedback(r.id)
    cardSince = .now
    hint = nil
    updateMicrophone()
    // Typed on the iPhone, it's told there too.
    if r.stage == .telling, spoken, !deaf {
      // It hasn't finished with "I found a bug", and must not take that for what's wrong.
      if late { glasses.listenAfresh(now: true) }
      listen(.feedback(r.id, asks: r.opening))
    }
    writeUp(r.id)
  }

  /// Written on the iPhone. It's read and logged there too, and the glasses stay where they are.
  func newReport(_ kind: FeedbackKind, _ words: String) {
    var at = scene()
    at.screen = "The iPhone app"
    at.error = nil
    let r = FeedbackReport(kind, said: words, told: true, scene: at)
    onPhone.insert(r.id)
    reports.insert(r, at: 0)
    writeUp(r.id)
  }

  /// Brings back the ones from before the app closed.
  func reopenReports() {
    let back = library.reports.filter { old in !reports.contains { $0.id == old.id } }
    guard !back.isEmpty else { return }
    reports += back
    reportsGoOn()
  }

  /// Where they were, what they did, and any message that was up. Only the app's own words for its screens, except for the message, which only Claude gets.
  private func scene() -> FeedbackScene {
    let at = held?.screen ?? screen
    var steps = trail
    if steps.last == at.seen { steps.removeLast() }
    var up: String?
    switch at {
    case .chat, .full(nil): up = chat.error
    case .assistant, .wrapUp: up = assistant?.problem
    case .plan(let id): up = task(id)?.problem
    default: up = at.runId.flatMap { id in runs.first { $0.id == id }?.feed.error }
    }
    if let last = lastHint, Date().timeIntervalSince(last.at) < 60 { up = [up, last.text].compactMap { $0 }.joined(separator: "\n") }
    let info = Bundle.main.infoDictionary ?? [:], version = info["CFBundleShortVersionString"] as? String ?? "?", build = info["CFBundleVersion"] as? String ?? "?"
    let setup = ["App \(version) (\(build))", "iOS \(UIDevice.current.systemVersion)", settings.simulatedGlasses ? "simulated glasses" : deaf ? "glasses not connected" : "real glasses",
                 order(for: .chat).first.map { "Chat on \($0.name)" } ?? "not set up"].joined(separator: ", ")
    return FeedbackScene(screen: at.called, steps: Array(steps.suffix(4)), error: up, setup: setup)
  }

  /// Something they did, for the steps before a bug. It's only kept while the app is open.
  func didStep(_ step: String?) {
    guard let step, trail.last != step else { return }
    trail = (trail + [step]).suffix(6)
  }

  @discardableResult
  private func change(_ id: String, _ how: (inout FeedbackReport) -> Void) -> FeedbackReport? {
    guard let i = reports.firstIndex(where: { $0.id == id }) else { return nil }
    var r = reports[i]
    how(&r)
    guard r != reports[i] else { return r }
    let news = r.turn != reports[i].turn
    reports[i] = r
    // Something else to read, and to pinch.
    if news, reportInView == id {
      page = 0
      cardSince = .now
      hint = nil
    }
    return r
  }

  private var macs: [CodeTarget] { settings.code.targets.filter { $0.backend == .server && $0.serverURL != "demo" } }

  func panel(for r: FeedbackReport) -> FeedbackPanel {
    let macs = self.macs, active = settings.code.active?.id
    return FeedbackPanel(report: r, back: held.flatMap(doing), computer: (macs.first { $0.id == active } ?? macs.first)?.name,
                         away: !macs.isEmpty && macs.allSatisfy { online[$0.id] == false })
  }

  // MARK: On hold, and back

  /// Keeps what's on the display for after the report. Only the display waits: jobs and answers go on.
  private func hold(_ words: String = "", spoken: Bool = false) {
    if screen.feedbackId != nil, held != nil {
      held?.words = words
      held?.spoken = spoken
      return
    }
    // In the middle of a longer message, the part that's there is kept. With nothing said yet, there's only what was up before.
    let message = draft.flatMap { $0.words.isEmpty ? nil : $0 }
    var now = Held(screen: screen == .listening || screen == .check ? message == nil ? before : .check : screen, page: page, before: before,
                   beforeCard: beforeCard, cardCame: cardCame, draft: message, ringing: ringing, words: words, spoken: spoken)
    listenDeadline?.cancel()
    if assisting != nil, assistant?.checkingIn == false, assistant?.writing != true {
      checkIn(.asked)
      now.paused = true
    }
    held = now
  }

  /// What they were doing, for "Continue?". Nil when that's nothing, or it isn't there any more.
  private func doing(_ h: Held) -> String? {
    guard let to = place(of: h) else { return nil }
    func quoted(_ s: String) -> String { "“\(GlassesScreens.head(s, 40))”" }
    switch to {
    case .chat, .full(nil): return prompt.map { quoted(titleFor($0)) } ?? "your answer"
    case .assistant: return "Assistant"
    case .wrapUp: return "your notes"
    case .agents: return "your jobs"
    case .code, .destinations: return "your sessions"
    case .check: return "your message"
    case .plan(let id): return task(id).map { quoted($0.title) }
    case .alert: return alerts.first.map { quoted($0.attention.title) }
    case .reminder: return "your reminder"
    case .headsUp: return headsUp.map { quoted($0.title) }
    case .starting: return sending.map { quoted($0.title) }
    case .help: return "what you can say"
    case .notices: return "your notifications"
    case .failed(let id): return notices[id].map { quoted($0.title) }
    default: return to.runId.flatMap { id in runs.first { $0.id == id } }.map { quoted($0.title) }
    }
  }

  /// Where that is by now. A request may be settled, and a job that was starting may be going.
  private func place(of h: Held) -> GlassesScreen? {
    func run(_ id: String) -> RunModel? { runs.first { $0.id == id } }
    switch h.screen {
    case .home, .quiet, .listening, .feedback: return nil
    case .chat, .full(nil): return chat.text.isEmpty && chat.error == nil && !chat.isBusy ? nil : h.screen
    case .assistant: return assisting == nil ? nil : .assistant
    case .wrapUp: return assistant == nil ? nil : .wrapUp
    case .check: return h.draft == nil ? nil : .check
    // It may have been started from the iPhone meanwhile, or taken off the list.
    case .plan(let id): return task(id) == nil ? nil : h.screen
    case .alert: return alerts.isEmpty ? nil : .alert
    case .reminder: return h.ringing == nil ? nil : .reminder
    case .headsUp: return headsUp == nil ? nil : .headsUp
    case .failed(let id): return notices[id]?.kind == .failed ? h.screen : nil
    case .starting: return sending != nil ? .starting : runs.first { $0.ours }.map { .run($0.id) }
    case .approval(let id): return run(id).map { $0.feed.approval == nil ? .run(id) : h.screen }
    case .question(let id): return run(id).map { $0.feed.question == nil ? .run(id) : h.screen }
    default:
      if let id = h.screen.runId, run(id) == nil { return nil }
      return h.screen
    }
  }

  /// Back to what they were doing, just the way it was.
  func goOn() {
    guard let h = held else { return show(assisting == nil ? .home : .assistant) }
    let to = place(of: h)
    held = nil
    if screen == .listening { cancelListening() }
    if h.paused { keepGoing(quietly: true) }
    hint = nil
    guard let to else { return show(assisting == nil ? .home : .assistant) }
    // They were going through what needs them, and this was one of those.
    if to == .notices, round?.all == true { return goOnFromBell() }
    beforeCard = h.beforeCard
    cardCame = h.cardCame
    ringing = to == .reminder ? h.ringing : ringing
    if to == .check, let d = h.draft {
      before = h.before
      listenIntent = d.intent
      draft = d
      if d.steps.isEmpty { checkDraft() } else { screen = .check }
    } else { screen = to }
    page = to == h.screen ? min(h.page, max(pageCount(of: to), 1) - 1) : 0
    // The pinch that brought it back isn't a yes to what's there.
    cardSince = .now
    updateMicrophone()
  }

  /// They'd rather not go back there. Assistant stays paused, with its notes safe.
  private func leave() {
    held = nil
    show(assisting == nil ? .home : .assistant)
  }

  /// They went on to something else by themselves, so there's nothing to come back to.
  func movedOn() {
    guard let h = held else { return }
    held = nil
    if h.paused, screen != .assistant { keepGoing(quietly: true) }
  }

  // MARK: Claude's turn

  /// Has it written, if that's what it's waiting for.
  private func writeUp(_ id: String) {
    writing.removeValue(forKey: id)?.cancel()
    guard let r = report(id), r.isWriting else { return }
    let work = Task { @MainActor [weak self] in
      guard let self else { return }
      await self.write(r)
    }
    writing[id] = work
    finishing { await work.value }
  }

  private func write(_ r: FeedbackReport) async {
    /// Still the same report, at the same point, once Claude is done.
    func still() -> Bool { !Task.isCancelled && report(r.id)?.turn == r.turn }
    let up = await firstAwake(computers), key = overToday == nil ? KeyStore.load().map { ClaudeConfig(apiKey: $0) } : nil
    guard still() else { return }
    if up.isEmpty, key == nil {
      change(r.id) { $0.park(overToday ?? (isSetUp ? Unavailable.notConnected : Unavailable.notSetUp).description, for: r.turn) }
      lookForMacs()
      if isSetUp { tryLater() }
    } else {
      let mine = epoch
      do {
        let made = try await FeedbackWriter(computers: up, key: key, remoteFirst: order(for: .chat).first == .remote).write(r, without: details())
        if epoch == mine { spent(made.cost) }
        guard still() else { return }
        change(r.id) {
          switch made.outcome {
          case .ask(let q): $0.ask(q, for: r.turn)
          case .text(let t): $0.wrote(t, for: r.turn)
          case .hold: $0.hold(for: r.turn)
          case .nothing: $0.park("Claude didn't come up with a report.", for: r.turn, waitingHelps: false)
          }
        }
        if report(r.id)?.canGoOn == true { tryLater() }
      } catch {
        guard still() else { return }
        change(r.id) { $0.park(Self.why(error, "Couldn't write it up"), for: r.turn, waitingHelps: (error as? ClaudeAPIError)?.retryable != false) }
        if report(r.id)?.canGoOn == true { tryLater() }
      }
    }
    writing[r.id] = nil
    bringUp(r.id)
  }

  /// What this iPhone knows that nobody else should read: people, projects, computers, jobs, places.
  private func details() -> PrivateDetails {
    let who = settings.situation, code = settings.code.targets, known = library.memory.nodes, coming = settings.calendar ? calendar.upcoming() ?? [] : []
    var names = code.map(\.name) + code.flatMap(\.repos) + code.compactMap(\.ownAgent?.name) + settings.agents.map(\.name) + settings.brands.map(\.name)
    names += code.compactMap { URL(string: $0.serverURL)?.host() }
    names += codeProjects.flatMap { [$0.name, $0.folder ?? ""] } + codeSessions.map(\.project) + plans.compactMap(\.project)
    names += known.filter { $0.kind == .project }.map(\.name) + [who.city, who.away]
    // The name of a job can be any word, so only when there's more than one.
    names += (runs.map(\.title) + codeSessions.map(\.title) + plans.map(\.title) + coming.map(\.title) + coming.map(\.place)).filter { $0.split(separator: " ").count > 1 }
    var d = PrivateDetails(names: names, people: [who.name] + known.filter { $0.kind == .person }.map(\.name) + known.compactMap(\.owner) + coming.flatMap(\.people))
    d.heard(known.flatMap { [$0.name, $0.note] } + [who.about])
    return d
  }

  /// There's a question, or something to read before it goes out.
  private func bringUp(_ id: String) {
    guard let r = report(id) else { return }
    guard r.needsYou else {
      // They went on, so they haven't seen why nothing came of it.
      if r.stage == .held, reportInView != id {
        notifier.post(kind: "feedback", id: id, category: "done", title: "Your report stays on your iPhone", body: "It may be about security, so it doesn't go on a public page before it's fixed.")
      }
      return
    }
    func tell() {
      notifier.post(kind: "feedback", id: id, request: String(r.turn), category: r.stage == .asking ? "question" : "done", title: r.stage == .asking ? "A question about your report" : "Your report is ready to read",
                    body: r.question?.answer == nil && r.stage == .asking ? r.question?.text ?? "" : r.title)
    }
    // One from the iPhone stays there. It may have taken a while, and then they aren't looking any more.
    if onPhone.contains(id) {
      if UIApplication.shared.applicationState != .active { tell() }
      return
    }
    raised = id
    approvalsRaised += 1
    Self.haptic(.warning)
    let shown = reportInView == id, free = shown || roomForReport
    if free, !shown { take(id) }
    if !free || glassesStatus != .connected { tell() }
    announce(r.stage == .asking ? Spoken.feedback(r.question?.text ?? "", choices: r.question?.options.isEmpty == false) : Spoken.feedbackReady()) { [weak self] in self?.report(id)?.turn == r.turn }
    guard !free else { return }
    // It waits until they're done with what they're doing.
    Task { @MainActor [weak self] in
      for _ in 0..<600 {
        try? await Task.sleep(for: .seconds(1))
        guard let self, self.report(id)?.turn == r.turn, self.reportInView != id, !self.feedbackOpen else { return }
        if self.roomForReport { return self.take(id) }
      }
    }
  }

  /// Never over something they're reading, or in the middle of anything.
  private var roomForReport: Bool { canInterrupt && !reading && screen != .quiet && screen.feedbackId == nil && !deaf }

  private func take(_ id: String) {
    hold()
    screen = .feedback(id)
    cardSince = .now
  }

  /// From the list on the iPhone.
  func showOnGlasses(_ id: String) {
    onPhone.remove(id)
    if screen == .listening { cancelListening() }
    take(id)
  }

  // MARK: Their turn

  func press(report id: String, _ p: FeedbackPress) {
    guard let r = report(id) else { return goOn() }
    // The pinch was for what was there before.
    let early = screen == .feedback(id) && ContinuousClock.now - cardSince < .seconds(1)
    switch p {
    case .about(let app):
      guard !early else { return }
      sort(id, app: app)
    case .answer(let text, let question):
      guard !early, r.question?.text == question else { return }
      change(id) { $0.answer(text) }
      writeUp(id)
    case .skip:
      change(id) { $0.answer("") }
      writeUp(id)
    case .say: ask(about: r)
    case .log(let turn):
      guard !early else { return }
      approve(r, turn: turn)
    case .later: later(id)
    case .drop:
      guard !early else { return }
      dropReport(id)
    case .goOn: goOn()
    case .leave: leave()
    }
  }

  /// Listens for what they have to say about it.
  private func ask(about r: FeedbackReport) {
    guard !deaf else { hint = "Your glasses aren't connected. Type it here instead."; return }
    // The end of the "yes" or "no" that led here must not be taken for it, and what comes next must not be taken for that end.
    if settledAt != nil {
      settledAt = nil
      glasses.listenAfresh(now: true)
    }
    listen(.feedback(r.id, asks: r.stage == .telling ? r.opening : r.stage == .asking ? r.question?.text ?? "" : "What should be different?"))
  }

  /// "The app" goes on with the report. Their own work gets what they said, as if there had been no question.
  private func sort(_ id: String, app: Bool) {
    if app {
      aboutThisApp(id)
      if let r = report(id), r.stage == .telling { ask(about: r) }
      return
    }
    let words = held?.words ?? "", spoken = held?.spoken == true, message = held?.draft != nil, old = report(id)
    reports.removeAll { $0.id == id }
    goOn()
    if message { hint = "Say “add more” to put it in your message."; return }
    guard !words.isEmpty else {
      // Brought up later, something else is on the display by now. The job they said it over gets it, and nobody else.
      if let old, let job = runs.first(where: { $0.id == old.over }), !job.feed.needsYou { submit(old.said.joined(separator: " "), intent: .followUp(runId: job.id)) }
      else { hint = "Then it's off the list. Say it again where it belongs." }
      return
    }
    before = screen
    requestWhenAsked = requestInView
    planWhenAsked = nil
    notFeedback = true
    asSpoken(spoken) { command(words) }
    notFeedback = false
  }

  /// What they said while it's up.
  func follow(_ c: FeedbackCommand, report id: String) {
    guard let r = report(id) else { return goOn() }
    // An answer or a yes only counts for what was up when they started talking.
    let asked = bySpeech ? reportWhenAsked : nil
    reportWhenAsked = nil
    let same = asked.map { $0.id == id && $0.turn == r.turn } ?? true
    screen = .feedback(id)
    switch c {
    case .answer(let text) where r.stage == .sorting:
      guard let app = VoiceRouter.aboutThisApp(text) else { hint = "Say “yes” if it's about the glasses app, or “no”."; return }
      sort(id, app: app)
    case .answer(let text) where r.stage == .telling:
      change(id) { $0.tell(text) }
      writeUp(id)
    case .answer(let text):
      guard same else { hint = "That changed while you were talking. Have a look."; return }
      change(id) { $0.answer(text) }
      writeUp(id)
    case .skip:
      change(id) { $0.answer("") }
      writeUp(id)
    case .change(let text):
      change(id) { $0.change(text) }
      writeUp(id)
    case .askWhat: ask(about: r)
    case .later: later(id)
    case .drop: dropReport(id)
    case .goOn where r.isSettled || r.isParked: goOn()
    case .goOn: if r.stage == .ready, page < pageCount(of: screen) - 1 { turnPage(1) } else { later(id) }
    case .more: if page < pageCount(of: screen) - 1 { turnPage(1) } else { hint = "That's all of it." }
    case .tooSoon: hint = "I'm still writing it. You read it before anything goes out."
    case .leave: leave()
    case .log:
      guard same else { hint = "The text changed. Have a look first."; return }
      if assisting != nil { hint = "Other people may be talking, so tap it to be sure."; return }
      if page < pageCount(of: screen) - 1 { hint = "There's more to read. Say “Claude, next”, then log it."; return }
      approve(r, turn: r.turn)
    }
  }

  /// What the field on the iPhone is for while it's up.
  var reportAsks: String? {
    guard let r = screen.feedbackId.flatMap(report) else { return nil }
    switch r.stage {
    case .telling: return r.opening
    case .asking: return "Your answer"
    case .ready: return "What should be different?"
    default: return nil
    }
  }

  /// From the list on the iPhone, where there's nothing to go back to.
  func aboutThisApp(_ id: String) {
    change(id) { $0.isAboutThis() }
    writeUp(id)
  }

  /// The same, typed on the iPhone.
  func typed(_ text: String, about r: FeedbackReport) {
    change(r.id) {
      switch $0.stage {
      case .telling: $0.tell(text)
      case .asking: $0.answer(text)
      default: $0.change(text)
      }
    }
    writeUp(r.id)
  }

  /// Their yes to the text they've read. Nothing goes out before this.
  func approve(_ r: FeedbackReport, turn: Int) {
    var yes = false
    change(r.id) { yes = $0.approve(turn: turn) }
    guard yes else { hint = "The text changed. Have a look first."; return }
    glasses.log.notice("They said yes to a report")
    notifier.clear(kind: "feedback", id: r.id)
    post(r.id)
  }

  /// Not now. It's on their iPhone, and nothing goes out by itself.
  private func later(_ id: String) {
    let r = report(id)
    if r?.isEmpty == true { reports.removeAll { $0.id == id } }
    goOn()
    if let r, !r.isEmpty { hint = r.isWriting ? "I'm writing it up. You read it before anything goes out." : "Your report is on your iPhone, in Settings under Feedback." }
  }

  /// For the band, the arrow on the iPhone, and "go back".
  func putReportAway(_ id: String) { report(id).map { $0.isSettled || $0.isParked } == true ? goOn() : later(id) }

  /// Taken off the list. They can still change their mind.
  func dropReport(_ id: String) {
    guard let r = report(id) else { return }
    let inView = reportInView == id
    removeReport(id)
    guard inView, !r.isEmpty else { return }
    hint = "Dropped. Say “undo that” to get it back."
    undo = { [weak self] in
      guard let self else { return "" }
      self.onPhone.insert(id)
      self.reports.insert(r, at: 0)
      self.writeUp(id)
      return "It's back, on your iPhone in Settings under Feedback."
    }
  }

  /// From the iPhone too, so it may be up on the glasses right now.
  func removeReport(_ id: String) {
    let inView = reportInView == id
    writing.removeValue(forKey: id)?.cancel()
    onPhone.remove(id)
    reports.removeAll { $0.id == id }
    notifier.clear(kind: "feedback", id: id)
    if inView { goOn() }
  }

  /// What comes up because of something they asked before waits until they're done telling, and have seen what became of it.
  /// "Continue?" can stay up for as long as they like, so it doesn't wait for that.
  func reportDone() async {
    func busy() -> Bool {
      guard held != nil, let r = reportInView.flatMap(report) else { return false }
      return !(r.isSettled || r.isParked) || ContinuousClock.now - cardSince < .seconds(8)
    }
    while busy(), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
  }

  /// One that this iPhone can still do something about, so it stays awake for it.
  var reportWaits: Bool { isSetUp && reports.contains { $0.isWriting || $0.canGoOn || $0.goesOut && !$0.byHand } }

  // MARK: Onto GitHub

  /// Something may work now that didn't before: the signal is back, or this app is. `fresh` for a computer or a key.
  func reportsGoOn(fresh: Bool = false) {
    for r in reports where r.isParked {
      // Not the one that's up: "Continue?" would turn into something else right under their thumb. It's next once they go on.
      if reportInView == r.id { skipped = true } else { change(r.id) { $0.unpark(fresh: fresh) } }
    }
    for r in reports where r.isWriting && writing[r.id] == nil { writeUp(r.id) }
    for r in reports where r.goesOut { post(r.id) }
  }

  /// One of their computers logs it, as them. While none of them is awake it waits here.
  private func post(_ id: String) {
    guard report(id)?.goesOut == true, !posting.contains(id) else { return }
    posting.insert(id)
    finishing { [self] in
      defer { posting.remove(id) }
      guard !computers.isEmpty else { return byHand(id, "No computer is connected to log it for you.") }
      let up = await firstAwake(computers, within: 3)
      var why: FeedbackPost.Refused?
      for mac in up {
        // They may have taken it back meanwhile, or erased everything.
        guard let r = report(id), r.goesOut else { return }
        do {
          let done = try await mac.log(r)
          let waited = Date().timeIntervalSince(r.at) > 300
          change(id) { $0.posted(done.number, done.link) }
          glasses.log.notice("A report is on GitHub")
          if reportInView != id, waited || r.problem != nil {
            notifier.post(kind: "feedback", id: id, category: "done", title: done.number.map { "Logged as #\($0)" } ?? "Your report is on GitHub", body: r.title)
          } else { notifier.clear(kind: "feedback", id: id) }
          return
        } catch {
          // Another one may be able to. What can still work later goes before what can't.
          let e = error as? FeedbackPost.Refused ?? .later("Couldn't reach your computer.")
          if case .later? = why { continue }
          why = e
        }
      }
      switch why {
      case .byHand(let said)?: return byHand(id, said)
      case .later(let said)?: change(id) { $0.notPosted(said) }
      // They're all asleep. It goes out when one is back.
      case nil:
        change(id) { $0.notPosted(nil) }
        lookForMacs()
      }
      tryLater()
    }
  }

  /// None of them answers, whatever was known until now. Asking again finds out when one is back.
  private func lookForMacs() {
    guard Date().timeIntervalSince(lookedForMac) > 60 else { return }
    lookedForMac = Date()
    for t in macs {
      online[t.id] = false
      followAlerts(restart: t.id)
    }
  }

  /// Waiting won't help, so it's theirs to log.
  private func byHand(_ id: String, _ why: String) {
    let was = report(id)
    change(id) { $0.notPosted(why, byHand: true) }
    guard was?.goesOut == true, was?.byHand == false, reportInView != id else { return }
    notifier.post(kind: "feedback", id: id, category: "done", title: "Your report isn't on GitHub yet", subtitle: was?.title ?? "", body: "\(why) You can log it yourself in Claude.")
  }

  /// Their computer was asleep, or something had no internet, or too much to do. Less and less often, and only while this app is awake.
  private func tryLater() {
    guard postClock == nil else { return }
    postClock = Task { @MainActor [weak self] in
      let waits = [30, 120, 600, 1800, 3600]
      for n in 0... {
        try? await Task.sleep(for: .seconds(waits[min(n, waits.count - 1)]))
        guard let self, !Task.isCancelled, self.reports.contains(where: { $0.canGoOn || $0.isWriting || $0.goesOut && !$0.byHand }) else { break }
        self.reportsGoOn()
      }
      self?.postClock = nil
    }
  }

  /// GitHub's own page with the report on it is open on this iPhone. They press the button there.
  func openedOnGitHub(_ id: String) { change(id) { $0.openedOnGitHub() } }

  /// They say whether they logged it there.
  func loggedByHand(_ id: String, _ yes: Bool) {
    if yes { change(id) { $0.posted(nil, nil) } } else { change(id) { $0.notOpened() } }
  }

  /// They fixed what was wrong on their computer.
  func tryAgain(_ id: String) {
    change(id) { $0.unpark(fresh: true) }
    writeUp(id)
    post(id)
  }
}
