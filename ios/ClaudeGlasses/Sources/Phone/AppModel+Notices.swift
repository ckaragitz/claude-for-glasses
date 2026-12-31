import ClaudeKit
import UIKit

// The bell: one list of everything that needs them and of what's new, and what may come up on the glasses by itself.
// `NoticeBook` keeps where each one stands. This tells it what's going on, and does what they want done about it.

/// They opened something from the bell, and may be going from one to the next.
struct Round: Equatable {
  /// What they've had of the ones that need them, with the one that's up as the last.
  var had: [String] = []
  /// They pressed Catch up, so "Later" goes on to the next one too, and not back to the list.
  var all = false
  /// Where the one that's up comes from.
  var source: Notice.Source
}

/// A job that never began, after they'd gone on to something else.
struct Unstarted {
  var said: String
  var why: String
  var mode: Mode
  /// It only runs with the key.
  var paid = false
  var at = Date()
  /// Starts it once more. `quietly` leaves the display alone.
  var again: ((_ quietly: Bool) -> Void)?
}

extension AppModel {
  // MARK: What's on it

  /// Everything that needs them now, and what just ended.
  private var goingOn: [Notice] {
    var all = runs.compactMap { notice(of: $0) }
    for (id, u) in unstarted { all.append(Notice("unstarted/\(id)", .failed, from: .unstarted(id), title: titleFor(u.said), line: "Didn't start", at: u.at)) }
    for a in alerts { all.append(notice(of: a)) }
    for b in boards { all += Notice.from(b, wants: settings.projectAlerts) }
    for t in plans { if let n = Notice(t) { all.append(n) } }
    for r in reports where !r.isEmpty { if let n = Notice(r) { all.append(n) } }
    for r in rung.values { all.append(Notice(r)) }
    return all
  }

  func notice(of a: AlertItem) -> Notice { Notice(a.attention, on: a.targetId) }

  /// What a job wants, or how it ended. One they only watched, or that was started on the computer, is no news when it's over.
  private func notice(of r: RunModel) -> Notice? {
    let from = Notice.Source.run(r.id), title = titleFor(splitTitle(r.title).title)
    // Only once it has really asked: opening an older session tells everything again that was settled long ago.
    if let asked = r.feed.approval?.id ?? r.feed.question?.id {
      return asked == r.asking ? Notice("run/\(r.id)/\(asked)", r.feed.approval != nil ? .approval : .question, from: from, title: title) : nil
    }
    guard r.feed.done, let at = r.ended, Date().timeIntervalSince(at) < 86400, r.ours || r.handed else { return nil }
    if GlassesScreens.failed(r.feed) { return Notice(notices.ending("run/\(r.id)/failed", at: at), .failed, from: from, title: title, at: at) }
    guard r.fresh else { return nil }
    let files = r.files.isEmpty ? nil : r.files.count == 1 ? "1 file" : "\(r.files.count) files"
    return Notice(notices.ending("run/\(r.id)/done", at: at), .done, from: from, title: title, line: [GlassesScreens.outcome(r.feed), files].compactMap { $0 }.joined(separator: ", "), at: at)
  }

  /// Every change to the bell. It's only drawn again when they can see the difference: a new picture takes the focus away from what they're about to press.
  func onBell(_ change: (inout NoticeBook) -> Void) {
    var b = notices
    change(&b)
    guard b != notices else { return }
    let seen = GlassesScreens.visible(screen, notices, page: page)
    notices = b
    library.notices = b.onDisk
    library.save()
    if GlassesScreens.visible(screen, b, page: page) != seen || screen.failedId.map({ b[$0]?.kind != .failed }) == true { scheduleRender() }
    bringUpHeld()
  }

  /// Looks at what's going on now. `new` is for what's only news and isn't kept anywhere else.
  func updateNotices(new: [Notice] = []) {
    let now = goingOn + new, on = screen == .listening ? before : screen
    // Without glasses, the screen only stays where it was last.
    let shown = !deaf || inFront, open = inFront ? projectOpen : nil
    onBell { b in
      b.take(now)
      if shown { b.show { isUp($0, on: on) } }
      if shown, screen == .notices {
        let pages = b.pages, at = min(page, max(pages.count - 1, 0))
        if pages.indices.contains(at) { b.list((pages[at].needs + pages[at].news).map(\.id)) }
      }
      // They have that project open on the iPhone, with all of this on it.
      if let open { b.open { if case .thread(let s) = $0.source { s.project == open } else { false } } }
    }
  }

  /// The job that's up as one that didn't finish goes on, or was dealt with somewhere else.
  func leaveSettled() {
    guard let id = screen.failedId, notices[id]?.kind != .failed else { return }
    later(byItself: true)
    if hint == nil { hint = "That one was settled." }
  }

  /// Whether a screen is about it.
  func isUp(_ n: Notice, on s: GlassesScreen) -> Bool {
    if case .failed(let id) = s { return n.id == id }
    return belongs(s, to: n.source)
  }

  /// Whether a screen is about what comes from there.
  private func belongs(_ s: GlassesScreen, to from: Notice.Source) -> Bool {
    if case .failed(let id) = s { return notices[id]?.source == from }
    switch from {
    case .run(let id): return s.runId == id
    case .alert(let id, let session, _): return s == .alert && alerts.first?.id == id || s.runId == session
    case .thread(let spot): return s.projectView?.spot == spot
    case .plan(let id): return s.planId == id
    case .report(let id): return s.feedbackId == id
    case .reminder(let id): return s == .reminder && ringing?.id == id
    case .unstarted: return false
    }
  }

  /// The card from the bell that's up belongs to this job.
  func isUp(inRound run: String) -> Bool { round.map { belongs(.run(run), to: $0.source) } == true }

  /// They opened what this screen is about, or did something there.
  func opened(on s: GlassesScreen) { onBell { $0.open { isUp($0, on: s) } } }

  /// They've dealt with what was there. It stays on the list, with what they did about it.
  func settled(_ from: Notice.Source, _ words: String, dismissed: Bool = false) {
    let these = notices.needs.filter { $0.source == from }.map(\.id)
    guard !these.isEmpty else { return }
    for id in these { stuck[id] = nil }
    onBell { b in for id in these { b.settle(id, words, dismissed: dismissed) } }
  }

  /// It didn't get there, so it needs them again. `why` is for the list on the iPhone.
  func unsettled(_ from: Notice.Source, _ why: String) {
    onBell { $0.reopen { $0.source == from } }
    updateNotices()
    for n in notices.needs where n.source == from { stuck[n.id] = why }
  }

  /// In few words, for the list.
  static func youSaid(_ text: String) -> String { "You said “\(GlassesScreens.head(text.replacingOccurrences(of: "\n", with: " "), 60))”" }

  // MARK: What comes up by itself

  /// A card may come up now. While they're reading something, or are in the middle of anything, it waits on the bell.
  var free: Bool { canInterrupt && !readingNow && screen != .quiet }

  /// Nobody reads one page for two minutes. After that, an answer that's still up is only what they had last.
  var readingNow: Bool { reading && ContinuousClock.now - max(screenSince, touched) < .seconds(120) }

  /// Brings up what had to wait, once they're done with what they were doing. One at a time, the one that has waited longest first.
  func bringUpHeld() {
    guard heldClock == nil, heldBack != nil else { return }
    heldClock = Task { @MainActor [weak self] in
      while !Task.isCancelled, let self, let next = self.heldBack {
        // Not in the same moment as something else, and the first look of the day comes first.
        let calm: Duration = self.greeting == nil ? .seconds(1.5) : .seconds(8)
        if self.free, ContinuousClock.now - self.screenSince > calm { self.bringUp(next) }
        try? await Task.sleep(for: .seconds(1.5))
      }
      self?.heldClock = nil
    }
  }

  /// A report waits for its turn by itself, because it goes back to what they were doing.
  private var heldBack: Notice? {
    guard !deaf else { return nil }
    let threads = settings.projectAlerts.needs
    return notices.held { n in
      switch n.source {
      case .report: true
      // They'd rather look for those themselves.
      case .thread: !threads
      default: false
      }
    }
  }

  private func bringUp(_ n: Notice) {
    switch n.source {
    case .run(let id):
      guard let r = runs.first(where: { $0.id == id }) else { return }
      up(n.kind == .failed ? .failed(n.id) : r.feed.approval != nil ? .approval(id) : .question(id))
    case .unstarted: up(.failed(n.id))
    case .alert(let id, _, _): if toFront(id) { up(.alert) }
    case .thread(let spot): moment(spot)
    case .plan(let id): up(.plan(id))
    case .report, .reminder: return
    }
    glasses.log.notice("Brought up what had to wait")
  }

  private func up(_ s: GlassesScreen) {
    beforeCard = screen
    cardSince = .now
    hint = nil
    screen = s
  }

  /// The first alert is the one that's on the display.
  private func toFront(_ id: String) -> Bool {
    guard let i = alerts.firstIndex(where: { $0.id == id }) else { return false }
    if i > 0 { alerts.insert(alerts.remove(at: i), at: 0) }
    return true
  }

  /// A job ended before it was done. It's on the bell, and comes up as soon as they're free.
  func didntFinish(_ r: RunModel) {
    raised = r.id
    approvalsRaised += 1
    Self.haptic(.warning)
    let watched = screen == .run(r.id) && !deaf
    notifier.post(kind: "run", id: r.id, category: "done", urgent: true, banner: !watched && (unseen || deaf), title: "It didn't finish", subtitle: r.title, body: whyItFailed(r.feed))
    announce(Spoken.failed(spokenName(r))) { GlassesScreens.failed(r.feed) }
  }

  // MARK: What they press

  func press(notice p: NoticePress) {
    // The pinch was for what was there before.
    let early = ContinuousClock.now - cardSince < .seconds(1)
    switch p {
    case .catchUp: catchUp()
    case .open(let id): openNotice(id, elsewhere: screen == .home)
    case .retry(let id): if !early { retry(notice: id) }
    case .say(let id): if case .run(let r)? = notices[id]?.source { listen(.followUp(runId: r)) }
    case .job(let id): if case .run(let r)? = notices[id]?.source { show(.run(r)) }
    case .dismiss(let id): if !early { dismiss(notice: id) }
    }
  }

  /// Everything that needs them, one after the other.
  func catchUp() {
    if let first = notices.next(after: []) { return openNotice(first.id, all: true) }
    show(.notices)
    hint = "Nothing needs you right now."
  }

  /// Opens one of them, wherever it's from. The way back leads to the list. `elsewhere` when they picked it on Home, or on the iPhone.
  func openNotice(_ id: String, all: Bool = false, after had: [String] = [], elsewhere: Bool = false) {
    guard let n = notices[id] else {
      if !elsewhere { show(.notices) }
      hint = "That one was settled."
      return
    }
    if screen == .listening { cancelListening() }
    // A report goes back to what was there before it, and that's the list.
    if case .report = n.source, !elsewhere { screen = .notices }
    let from: GlassesScreen = elsewhere ? .home : .notices
    round = elsewhere ? nil : Round(had: n.needsYou ? had + [id] : [], all: all, source: n.source)
    onBell { $0.open { $0.id == id } }
    switch n.source {
    case .run(let r):
      guard let job = runs.first(where: { $0.id == r }) else { return nothingThere(elsewhere) }
      show(n.kind == .failed ? .failed(id) : GlassesScreens.screen(for: summary(of: job)))
      suggest(job)
    case .alert(let a, let session, let on):
      if !n.needsYou { notifier.clear(kind: "alert", id: a) }
      if toFront(a) { show(.alert) } else { look(into: session, on: on, title: n.title, elsewhere: elsewhere) }
    case .thread(let spot):
      guard thread(spot) != nil else { return nothingThere(elsewhere) }
      openThread(spot)
    case .plan(let p):
      guard task(p) != nil else { return nothingThere(elsewhere) }
      show(.plan(p))
    case .report(let r):
      guard report(r) != nil else { return nothingThere(elsewhere) }
      showOnGlasses(r)
    case .reminder(let r):
      guard let rang = rung[r] else { return nothingThere(elsewhere) }
      beforeReminder = from
      ringing = rang
      screen = .reminder
    case .unstarted(let u):
      guard unstarted[u] != nil else { return nothingThere(elsewhere) }
      show(.failed(id))
    }
    beforeCard = from
    openedCard = screen
    // The pinch that opened it isn't a yes to what's there.
    cardSince = .now
  }

  /// The same from the list on the iPhone. What has a page of its own there opens on it, and the rest comes up on both.
  func openOnPhone(_ id: String) {
    guard let n = notices[id] else { return }
    switch n.source {
    case .thread(let spot): projectGo = spot
    case .report: feedbackOpen = true
    // The list has already said why it didn't finish, so this is the job itself.
    case .run(let r) where n.kind == .failed: show(.run(r))
    default: return openNotice(id, elsewhere: true)
    }
    onBell { $0.open { $0.id == id } }
  }

  /// There's still something behind it.
  func canOpen(_ n: Notice) -> Bool {
    switch n.source {
    case .run(let id): runs.contains { $0.id == id }
    case .alert(_, let session, let on): runs.contains { $0.id == session } || settings.code.targets.contains { $0.id == on }
    case .thread(let spot): thread(spot) != nil
    case .plan(let id): task(id) != nil
    case .report(let id): report(id) != nil
    case .reminder(let id): rung[id] != nil
    case .unstarted: false
    }
  }

  private func nothingThere(_ elsewhere: Bool) {
    round = nil
    if !elsewhere { show(.notices) }
    hint = "There's nothing more to that one."
  }

  /// A session on their computer that isn't open here.
  private func look(into session: String, on target: String, title: String, elsewhere: Bool) {
    if let r = runs.first(where: { $0.id == session }) {
      show(GlassesScreens.screen(for: summary(of: r)))
      return suggest(r)
    }
    guard let t = settings.code.targets.first(where: { $0.id == target }), let engine = engine(for: t) else { return nothingThere(elsewhere) }
    show(.code)
    open(title, on: target) { try await engine.follow(session, title: title) }
  }

  /// They've dealt with this one, or left it for later. On to the next, or back to the list when that was the last.
  func goOnFromBell(_ said: String? = nil) {
    guard let r = round else { return }
    // What they just did may have settled more than the one that was up.
    updateNotices()
    guard let next = notices.next(after: r.had) else {
      show(.notices)
      hint = said
      return
    }
    // What was said about the last one isn't about this one.
    hint = nil
    openNotice(next.id, all: true, after: r.had)
    if hasRoom(next) { hint = said.map { "\($0) This is the next one." } }
  }

  /// Its screen can say what just happened as well. On the others that would take the place of what they're about.
  private func hasRoom(_ n: Notice) -> Bool {
    switch n.source {
    case .plan, .report: false
    case .thread(let spot): !spot.isLead || thread(spot)?.ask != nil
    case .run, .alert, .reminder, .unstarted: true
    }
  }

  /// "Later", on something from the bell.
  func laterFromBell(byItself: Bool) {
    guard let r = round else { return }
    if byItself { return goOnFromBell("That one was settled.") }
    guard r.all else { return show(.notices) }
    round?.had = notices.passed(r.had, r.source)
    goOnFromBell()
  }

  /// Does it again: the job's own words when they never got there, or else it picks up where it stopped.
  /// Says why when it can't, for the list on the iPhone.
  @discardableResult
  func retry(notice id: String, quietly: Bool = false) -> String? {
    guard let n = notices[id], n.kind == .failed else { return nil }
    // From the bell they go on to the next one. From the list on the iPhone the glasses stay where they are, unless this is what's up there.
    let up = screen == .failed(id), goesOn = up && round != nil
    switch n.source {
    case .run(let r):
      guard let job = runs.first(where: { $0.id == r }) else { return nil }
      if let over = overToday, usesKey(job) {
        if !quietly { tell(n.title, over) }
        return over
      }
      settled(n.source, "Trying again")
      send(job.feed.stopReason == "not_sent" ? job.words ?? Self.pickUpAgain : Self.pickUpAgain, to: job, titled: job.asked ?? job.title)
      if goesOn { goOnFromBell("Trying again.") } else if up || !quietly { show(.run(r)) }
    case .unstarted(let u):
      guard let job = unstarted[u], let again = job.again else { return nil }
      if job.paid, let over = overToday {
        if !quietly { tell(n.title, over) }
        return over
      }
      unstarted[u] = nil
      settled(n.source, "Trying again")
      again(goesOn || quietly && !up)
      if goesOn { goOnFromBell("Trying again.") }
    case .thread(let spot): tellProject(spot, "Try again, please.", quietly: quietly)
    default: break
    }
    return nil
  }

  static let pickUpAgain = "That didn't finish. Please try again from where you stopped."

  /// They know, and nothing has to happen.
  func dismiss(notice id: String) {
    guard let n = notices[id], n.kind == .failed else { return }
    let shown = screen == .failed(id)
    settled(n.source, "You dismissed it", dismissed: true)
    if case .unstarted(let u) = n.source { unstarted[u] = nil }
    guard shown else { return }
    if round != nil { goOnFromBell() } else { later(byItself: true) }
  }

  /// A session that waits at the computer, or asks something there, and that they'd rather see to there.
  func dismiss(alert item: AlertItem) {
    settled(notice(of: item).source, "You dismissed it", dismissed: true)
    let shown = screen == .alert && alerts.first?.id == item.id
    alerts.removeAll { $0.id == item.id }
    notifier.clear(kind: "alert", id: item.id)
    if shown { later(byItself: true) }
  }

  /// A job that didn't finish, as both screens show it.
  func failedJob(_ id: String) -> FailedJob? {
    guard let n = notices[id], n.kind == .failed else { return nil }
    switch n.source {
    case .run(let r):
      guard let job = runs.first(where: { $0.id == r }) else { return nil }
      // One whose session is gone can't go on, and words that aren't here any more can't go out again.
      let hears = job.feed.error != CodeServerRun.gone && job.feed.stopReason != "terminated", sendable = job.feed.stopReason != "not_sent" || job.words != nil
      return FailedJob(id: id, title: n.title, from: splitTitle(job.title).project ?? name(of: job.mode), mode: job.mode, why: whyItFailed(job.feed), at: n.at, canRetry: hears && sendable, hears: hears)
    case .unstarted(let u):
      return unstarted[u].map { FailedJob(id: id, title: n.title, from: name(of: $0.mode), mode: $0.mode, why: $0.why, at: n.at, canRetry: $0.again != nil, hasJob: false) }
    default: return nil
    }
  }

  /// Whose it is, for the list on the iPhone: its project, or the part of the app it's in.
  func whose(_ n: Notice) -> String {
    switch n.source {
    case .run(let id):
      guard let r = runs.first(where: { $0.id == id }) else { return "" }
      return splitTitle(r.title).project ?? name(of: r.mode)
    case .alert(let id, _, _):
      let project = alerts.first { $0.id == id }?.attention.project ?? ""
      return project.isEmpty ? name(of: .code) : project
    case .thread(let spot): return board(spot.project)?.name ?? ""
    case .plan(let id): return task(id).map { $0.project ?? name(of: $0.kind == .code ? .code : .agents) } ?? ""
    case .report: return "About this app"
    case .reminder: return ""
    case .unstarted(let id): return unstarted[id].map { name(of: $0.mode) } ?? ""
    }
  }

  private func name(of m: Mode) -> String {
    switch m {
    case .chat: "Chat"
    case .assistant: "Assistant"
    case .agents: "Agents"
    case .code: "Claude Code"
    }
  }

  /// They're somewhere else by now, so what they opened from the bell is behind them.
  func leftTheBell() {
    guard let r = round, ![.listening, .check].contains(screen), !belongs(screen, to: r.source) else { return }
    // A session from their computer is on its way, by way of the board.
    if case .alert = r.source, screen == .code { return }
    round = nil
  }
}
