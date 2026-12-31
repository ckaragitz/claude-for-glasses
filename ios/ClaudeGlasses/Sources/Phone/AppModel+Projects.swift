import ClaudeKit
import UIKit

// Claude Projects: what their threads report, by way of the helper on their computer, and what they say back.
extension AppModel {
  // MARK: What's known

  /// Every project, what needs them first. One that reported to two computers is taken from the one that heard last.
  var everyBoard: [ProjectBoard] { Self.merged(boardsOn) }
  /// The ones they want on their glasses.
  var boards: [ProjectBoard] { everyBoard.filter { !settings.hiddenProjects.contains($0.id) } }

  private static func merged(_ all: [String: [ProjectBoard]]) -> [ProjectBoard] {
    var best: [String: ProjectBoard] = [:]
    for b in all.values.joined() where best[b.id].map({ $0.at < b.at }) != false { best[b.id] = b }
    return ProjectBoard.inOrder(Array(best.values))
  }

  /// Every computer has said that no Claude Projects are connected, and Claude can tell which folders there are. Until then they may only be late.
  var onlyFolders: Bool {
    canHandOver && !codeProjects.isEmpty && everyBoard.isEmpty && settings.code.targets.allSatisfy { t in
      t.backend != .server || projectSetup[t.id].map { !$0.open && $0.heard == nil } == true
    }
  }

  func board(_ id: String) -> ProjectBoard? { everyBoard.first { $0.id == id } }
  func thread(_ s: ProjectSpot) -> ProjectThread? { board(s.project)?.thread(s.thread) }

  /// The computer that heard from it last, which also passes on what they say.
  private func projectClient(_ project: String) -> (client: CodeServerClient, on: String)? {
    guard let b = board(project), let on = boardsOn.first(where: { $0.value.contains(b) })?.key else { return nil }
    return settings.code.targets.first { $0.id == on }.flatMap(client(for:)).map { ($0, on) }
  }

  /// "Photo Book" for the orchestrator, or the thread's own title.
  func called(_ s: ProjectSpot) -> String { s.isLead ? board(s.project)?.name ?? "the project" : thread(s)?.title ?? "the thread" }

  /// The question or the request on the display. While listening, it's the one underneath.
  var askInView: (spot: ProjectSpot, ask: ProjectThread.Ask)? {
    guard let v = (screen == .listening ? before : screen).projectView, let spot = v.spot else { return nil }
    switch v {
    case .ask, .thread: return thread(spot)?.ask.map { (spot, $0) }
    default: return nil
    }
  }

  /// The project that's open on their iPhone. News from it needs no alert.
  private var lookingAt: String? { UIApplication.shared.applicationState == .active ? projectOpen : nil }
  /// The one that's up on the glasses. Without glasses, the screen only stays where it was last.
  private var wearing: String? { deaf ? nil : screen.projectView?.spot?.project }

  var projectsPanel: ProjectsPanel? {
    let all = boards
    guard !all.isEmpty || screen.projectView != nil else { return nil }
    let servers = settings.code.targets.filter { $0.backend == .server }
    var p = ProjectsPanel(boards: all, told: toldProject, choices: projectChoices, merging: settings.mergeFromGlasses)
    p.offline = !servers.isEmpty && servers.allSatisfy { online[$0.id] == false }
    return p
  }

  /// Something changed that may be on the display. Every new picture takes the focus back to the first button, so there's only one when they
  /// can see the difference, and what everything is doing right now is drawn three times a minute at most. On a thread's own page it's six
  /// times: that's what they're there for.
  func drawNews() {
    let here = snapshot
    if GlassesScreens.hasNews(here, since: visibleDrawn) { return GlassesScreens.atWork(here) == nil ? scheduleRender() : drawSoon() }
    guard stepsWaiting == nil, GlassesScreens.steps(here) != stepsDrawn else { return }
    let wait: Duration = switch screen { case .projects(.thread), .projects(.told): .seconds(10); default: .seconds(20) }
    stepsWaiting = Task { @MainActor [weak self] in
      try? await Task.sleep(for: wait)
      // Another picture had them already.
      guard let self, !Task.isCancelled else { return }
      self.stepsWaiting = nil
      if GlassesScreens.steps(self.snapshot) != self.stepsDrawn { self.scheduleRender() }
    }
  }

  // MARK: News

  /// Asks a computer for everything, after it came back or when they open the list.
  @discardableResult func loadProjects(_ target: String? = nil) -> [Task<Void, Never>] {
    if target == nil { projectsAsked = .now }
    return settings.code.targets.filter { $0.backend == .server && (target == nil || $0.id == target) }.compactMap { t in
      guard let client = client(for: t) else { return nil }
      let asked = nextLook()
      return Task { @MainActor in
        // An older helper doesn't know about projects. That's no reason to say anything.
        guard let (all, setup) = try? await client.boards(), settings.code.targets.contains(where: { $0.id == t.id }) else { return }
        // One that was asked later came in first.
        guard asked > projectsLooked[t.id] ?? 0 else { return }
        projectsLooked[t.id] = asked
        projectSetup[t.id] = setup
        // What they answered meanwhile is newer than this.
        let newer = Set((projectLooked[t.id] ?? [:]).filter { $0.value > asked }.keys)
        take(ProjectBoard.latest(all, keeping: newer, of: boardsOn[t.id] ?? []), from: t.id)
        // An answer from a notification waits for the projects, and not for this.
        if setup.address != nil || setup.tunnel != nil { Task { await move(t.id, to: setup.address ?? t.serverURL, through: setup.tunnel ?? t.tunnel) } }
      }
    }
  }

  /// One of them changed. A few changes in a row are one look.
  func projectChanged(_ project: String, on target: String) {
    projectLoads["\(target)/\(project)"]?.cancel()
    projectLoads["\(target)/\(project)"] = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(300))
      guard let self, !Task.isCancelled, let t = self.settings.code.targets.first(where: { $0.id == target }), let client = self.client(for: t) else { return }
      let asked = self.nextLook()
      do {
        let b = try await client.board(project)
        guard !Task.isCancelled else { return }
        self.looked(at: project, on: target, asked)
        self.take((self.boardsOn[target] ?? []).filter { $0.id != project } + [b], from: target)
      } catch let e as CodeModeError where e.status == 404 {
        self.looked(at: project, on: target, asked)
        self.take((self.boardsOn[target] ?? []).filter { $0.id != project }, from: target)
      } catch {}
      // The first word from the cloud also ends the setup.
      if self.projectSetup[target]?.heard == nil { self.loadProjects(target) }
    }
  }

  /// Answers can come in another order than they were asked for, so each look at a computer's projects has a number.
  private func nextLook() -> Int {
    projectLooks += 1
    return projectLooks
  }

  private func looked(at project: String, on target: String, _ look: Int) {
    projectLooked[target, default: [:]][project] = max(look, projectLooked[target]?[project] ?? 0)
  }

  private func take(_ all: [ProjectBoard], from target: String) {
    let asked = askInView
    var says: (spot: ProjectSpot, text: String)?
    guard boardsOn[target] != all else { return }
    boardsOn[target] = all
    let now = boards
    if var told = toldProject, let from = toldFrom, let b = now.first(where: { $0.id == told.spot.project }) {
      // It has stopped since, so it has what they said, also when it said nothing new.
      if told.later, let t = b.thread(told.spot.thread), [.idle, .review, .finished, .landing, .done].contains(t.state) { told.later = false; toldProject = told }
      let new = ProjectAnswer(from: from, to: b, for: told.spot.thread)
      if new != told.answer, new.says != nil || new.headline != nil {
        let first = told.answer?.says == nil && new.says != nil
        told.answer = new
        toldProject = told
        if first, toldAloud { says = new.says.map { (told.spot, $0) } }
      }
    }
    // It was settled in the Claude app, or on the iPhone.
    if let asked, screen != .listening, screen.projectView.map({ if case .ask = $0 { true } else { false } }) == true, thread(asked.spot)?.ask?.id != asked.ask.id, thread(asked.spot)?.ask == nil {
      let wasRound = round != nil
      later(byItself: true)
      if !wasRound { hint = "That one was settled." }
    }
    drawNews()
    projectNews(answer: says)
    updateNotices()
  }

  /// Says what's new, once, and again when something has waited for ten minutes. `answer` is what a thread says to the words they just
  /// spoke, so it's read out. When that's a question, it's read once: by the news of it, or here when they want to hear all of it.
  func projectNews(answer: (spot: ProjectSpot, text: String)? = nil) {
    let all = boards, looking = lookingAt
    let news = projectWatch.take(all, looking: looking, wearing: wearing, wants: settings.projectAlerts)
    UserDefaults.standard.set(try? JSONEncoder().encode(projectWatch), forKey: "projectWatch")
    // What nobody waits for any more leaves the lock screen.
    let waits = Set(all.flatMap { b in b.waiting.map { "\(b.id)|\($0.id)" } })
    for id in projectRung where !waits.contains(id) { notifier.clear(kind: "project", id: id); projectRung.remove(id) }
    let same = answer.flatMap { a in news.first { $0.kind == .question && ProjectSpot($0.project, $0.thread) == a.spot && plainInline(a.text).hasPrefix($0.text.prefix(80)) } }
    let whole = same == nil || settings.speech == .everything
    if let a = answer, whole { sayAll(a.text) }
    for n in news { say(n, aloud: !whole || n != same) }
    projectClock?.cancel()
    guard let next = projectWatch.next(all, looking: looking, wants: settings.projectAlerts) else { return }
    projectClock = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(max(5, next.timeIntervalSinceNow)))
      guard !Task.isCancelled else { return }
      self?.projectNews()
    }
  }

  private func say(_ n: ProjectNews, aloud: Bool = true) {
    let spot = ProjectSpot(n.project, n.thread), key = "\(n.project)|\(n.thread)", ask = thread(spot)?.ask
    // What it's about comes first, and then exactly what it would do. A banner holds 400 letters, and the end of that must never be cut off.
    let notice = n.kind == .approval ? "\(GlassesScreens.head(n.text, 150))\n\(approvalNotice(ask?.detail))" : n.text
    let category = switch n.kind {
    // Allow isn't on it when there's more to read than fits.
    case .approval: ask?.late == true || missing(ask?.detail) != nil || notice.hasSuffix("read the rest.") ? "done" : "approval"
    case .question: ask?.late == true ? "done" : "question"
    default: "done"
    }
    if n.waits || n.kind == .elsewhere { projectRung.insert(key) }
    if notices.isDismissed(n.id) { return }
    // Still waiting after ten minutes, so an answer never got there.
    if n.again { onBell { $0.reopen { $0.id == n.id } } }
    // What can't come up now needs its banner in the open app too, or only a number on the bell changes. Without glasses that's everything:
    // the iPhone stays where it is while they type, and on another project's page.
    let free = self.free(for: n)
    notifier.post(kind: "project", id: key, request: ask?.id ?? "", category: category, urgent: n.waits, banner: n.waits && (deaf || !free), title: n.headline, subtitle: spot.isLead ? "" : n.projectName, body: notice)
    let name = spot.isLead ? n.projectName : n.title
    switch n.kind {
    case .approval: announce(Spoken.asksOK(name, n.text, there: ask?.late == true)) { [weak self] in self?.thread(spot)?.ask?.id == ask?.id }
    case .question where !aloud: break
    case .question: announce(Spoken.question(name, n.text, choices: ask?.options.isEmpty == false)) { [weak self] in self?.thread(spot)?.ask?.id == ask?.id }
    case .stopped: announce(["\(name) stopped, and needs you."]) { [weak self] in self?.thread(spot)?.stopped != nil }
    case .elsewhere, .review, .finished, .message, .turn: break
    }
    guard n.waits else { return }
    raised = nil
    approvalsRaised += 1
    Self.haptic(.warning)
    if free { moment(spot) }
  }

  /// One that had its turn, and was put off, stays on the bell.
  private func free(for n: ProjectNews) -> Bool { free && notices[n.id]?.came != true }

  /// A thread that needs them comes up: the picture first, then the words.
  func moment(_ spot: ProjectSpot) {
    cardComes()
    hint = nil
    let up = GlassesScreen.projects(.moment(spot))
    screen = up
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(2.4))
      guard let self, self.screen == up else { return }
      self.openThread(spot, byItself: true)
    }
  }

  // MARK: Going around

  /// A thread, or the card with what it needs. The orchestrator is the project itself.
  func openThread(_ spot: ProjectSpot, byItself: Bool = false) {
    guard let t = thread(spot) else { return show(.projects(.all)) }
    if t.ask != nil {
      // Where Later goes. A card that came up by itself has that already.
      let from = screen == .listening ? before : screen
      let came = from == .projects(.moment(spot)) && cardCame
      if !byItself, !came { beforeCard = from }
      cardSince = .now
      show(.projects(.ask(spot)), byItself: byItself)
      if came { cardCame = true }
    } else { show(.projects(spot.isLead ? .one(spot.project) : .thread(spot)), byItself: byItself) }
  }

  func backInProjects(_ v: ProjectView) {
    switch v {
    case .ask, .moment: later()
    default: goBack(to: GlassesScreens.above(v, snapshot))
    }
  }

  func press(_ p: ProjectPress) {
    let tooSoon = ContinuousClock.now - cardSince < .seconds(1)
    switch p {
    case .open(let s): openThread(s)
    case .say(let s): speakTo(s)
    case .answer(let s, let ask, let text): if !tooSoon { answerThread(s, ask: ask, with: text) }
    case .decide(let s, let ask, let allow): if !(allow && tooSoon) { decideThread(s, ask: ask, allow: allow) }
    case .needMe(let s): needMe(s)
    case .stop(let s): stopThread(s)
    case .retry(let s):
      if tooSoon { return }
      let goesOn = round != nil
      tellProject(s, "Try again, please.", quietly: goesOn)
      if goesOn { goOnFromBell("Trying again.") }
    case .merge(let s): mergeThread(s)
    case .start(let project, let idea): tellProject(ProjectSpot(project), "Start the thread you suggested: “\(idea)”.")
    case .startAll(let project): startAll(project)
    case .catchUp:
      show(boards.catchUp.isEmpty ? .home : .projects(.catchUp))
      if boards.catchUp.isEmpty { hint = "Nothing needs you right now." }
    }
  }

  /// What they say next is for this one. An answer to a question is short, so a pause ends it.
  func speakTo(_ s: ProjectSpot) {
    if let a = thread(s)?.ask, a.tool == nil, !a.late { listen(.answerThread(s, name: called(s), ask: a.id, asks: a.text)) } else { listen(.project(s, name: called(s))) }
  }

  // MARK: What they say

  /// To the orchestrator, or to one thread. `quietly` leaves the glasses as they are, for something from the iPhone.
  func tellProject(_ spot: ProjectSpot, _ text: String, needMe: Bool = false, quietly: Bool = false) {
    let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !said.isEmpty else { return }
    guard let from = board(spot.project), thread(spot) != nil, let (client, on) = projectClient(spot.project) else {
      if quietly { return unsent(spot, said, "That project isn't there anymore, so nothing was sent.") }
      show(.projects(.all))
      hint = "That project isn't there anymore."
      return
    }
    let told = ToldPanel(spot: spot, text: said, needMe: needMe, answers: !needMe && thread(spot)?.ask.map { $0.tool == nil } == true), mine = epoch
    // An answer, or a word to one that stopped, is what they did about it.
    let stopped = !needMe && thread(spot)?.stopped != nil && thread(spot)?.ask == nil
    if told.answers || stopped { settled(.thread(spot), stopped && VoiceRouter.failed(said) == .retry ? "Trying again" : Self.youSaid(said)) }
    // One of its choices is still on its card, so it needn't come back as words.
    let picked = thread(spot)?.ask?.options.contains(said) == true
    projectProblem = nil
    for n in notices.needs where n.source == .thread(spot) { stuck[n.id] = nil }
    gotThrough(spot)
    toldProject = told
    toldFrom = from
    toldAloud = bySpeech && talks && !quietly
    if !quietly { show(.projects(.told(spot))) }
    finishing { [self] in
      do {
        let r = try await client.tell(spot.project, spot.thread, said)
        guard epoch == mine else { return }
        if toldProject?.at == told.at {
          toldProject?.sending = false
          toldProject?.later = !r.now
        }
        replace(r.board, on: on)
        scheduleRender()
      } catch {
        guard epoch == mine else { return }
        let why = Self.why(error, "Your words didn't reach \(called(spot))")
        if told.answers || stopped { unsettled(.thread(spot), why) }
        if toldProject?.at == told.at { toldProject = nil }
        if screen == .projects(.told(spot)) { screen = .projects(spot.isLead ? .one(spot.project) : .thread(spot)) }
        unsent(spot, picked ? nil : said, why, away: quietly)
        scheduleRender()
      }
    }
  }

  /// What the helper just sent back is newer than what's here.
  private func replace(_ b: ProjectBoard, on target: String) {
    looked(at: b.id, on: target, nextLook())
    take((boardsOn[target] ?? []).map { $0.id == b.id ? b : $0 }, from: target)
  }

  /// Nothing they said is lost: it's back in the field, with the reason. `away` when they may not be looking at the app or the glasses,
  /// like after an answer on the lock screen.
  private func unsent(_ spot: ProjectSpot, _ words: String?, _ why: String, away: Bool = true) {
    if let words {
      // In the order they said it: what they've typed since comes after it, and what came back before it comes first.
      let key = "project/\(spot.project)/\(spot.thread)", typed = drafts[key]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let all = typed.isEmpty || typed == words ? words : typed == putBack[key] ? "\(typed)\n\(words)" : "\(words)\n\(typed)"
      drafts[key] = all
      putBack[key] = all
    }
    projectProblem = (spot, why)
    for n in notices.needs where n.source == .thread(spot) { stuck[n.id] = why }
    hint = why
    guard away, UIApplication.shared.applicationState != .active else { return }
    // Beside what the thread wants, which may be on the lock screen too.
    notifier.post(kind: "project", id: "\(spot.project)|\(spot.thread)|late", category: "done", urgent: true, title: "That didn't get through", body: words == nil ? why : "\(why)\(why.hasSuffix(".") ? "" : ".") Your words are still in the app.")
  }

  /// Then the last one that didn't isn't worth a notification anymore.
  private func gotThrough(_ spot: ProjectSpot) {
    notifier.clear(kind: "project", id: "\(spot.project)|\(spot.thread)|late")
  }

  func answerThread(_ spot: ProjectSpot, ask: String, with text: String, quietly: Bool = false) {
    guard let now = thread(spot)?.ask else {
      if quietly { return unsent(spot, text, "That one was already settled, so nothing was sent.") }
      show(.projects(spot.isLead ? .one(spot.project) : .thread(spot)))
      hint = "That one was already settled."
      return
    }
    guard now.id == ask else {
      if quietly { return unsent(spot, text, "That question changed, so nothing was sent.") }
      show(.projects(.ask(spot)))
      hint = "That question changed. Have another look."
      return
    }
    notifier.clear(kind: "project", id: "\(spot.project)|\(spot.thread)")
    // From the bell it goes on to the next one, while this one is on its way.
    let goesOn = round != nil && !quietly
    tellProject(spot, text, quietly: quietly || goesOn)
    if goesOn { goOnFromBell("Answered.") } else if quietly, screen == .projects(.ask(spot)) { later(byItself: true) }
  }

  /// Yes or no. Only ever to the one that was on the display.
  func decideThread(_ spot: ProjectSpot, ask: String, allow: Bool, quietly: Bool = false) {
    guard let (client, on) = projectClient(spot.project), let now = thread(spot)?.ask, now.id == ask, now.tool != nil else {
      let gone = thread(spot)?.ask == nil
      if quietly { return unsent(spot, nil, gone ? "That one was already settled, so nothing was sent." : "That request changed, so nothing was sent. Open the app to check it.") }
      openThread(spot, byItself: true)
      hint = gone ? "That one was already settled." : "That request changed. Check it and tap Allow."
      return
    }
    if deciding.contains(ask) { return }
    deciding.insert(ask)
    let back = beforeCard, mine = epoch
    finishing { [self] in
      defer { deciding.remove(ask) }
      do {
        let b = try await client.decide(spot.project, spot.thread, ask: ask, allow: allow)
        guard epoch == mine else { return }
        if projectProblem?.spot == spot { projectProblem = nil }
        notifier.clear(kind: "project", id: "\(spot.project)|\(spot.thread)")
        gotThrough(spot)
        settled(.thread(spot), allow ? "You allowed it" : "You said no")
        let up = screen == .projects(.ask(spot)) || screen == .projects(.thread(spot))
        // Off the display before the news of it comes in.
        if up, round != nil {
          goOnFromBell(allow ? "Allowed." : "Denied.")
          replace(b, on: on)
        } else if up, !quietly || screen == .projects(.ask(spot)) {
          beforeCard = .home
          // Not one they've put off.
          let off = Set(notices.needs.filter(\.came).map(\.source)), next = b.waiting.first { $0.ask?.id != ask && $0.id != spot.thread && !off.contains(.thread(ProjectSpot(spot.project, $0.id))) }
          replace(b, on: on)
          if back == .chat { show(.chat) } else if let next {
            openThread(ProjectSpot(spot.project, next.id), byItself: true)
            beforeCard = back
            hint = allow ? "Allowed. This is the next one." : "Denied. This is the next one."
          } else {
            show(.projects(.one(spot.project)))
            hint = allow ? "Allowed. \(called(spot)) goes on." : "Denied. \(called(spot)) knows."
          }
        } else { replace(b, on: on) }
      } catch {
        guard epoch == mine else { return }
        // Don't let it look settled when it wasn't.
        let why = Self.why(error, "That didn't reach \(called(spot))")
        unsettled(.thread(spot), why)
        unsent(spot, nil, why, away: quietly)
        loadProjects()
      }
      scheduleRender()
    }
  }

  /// What's known shows at once, and the thread's own words come after it.
  func needMe(_ spot: ProjectSpot) {
    if spot.isLead {
      if let first = board(spot.project)?.waiting.first { return openThread(ProjectSpot(spot.project, first.id)) }
      show(.projects(.one(spot.project)))
      hint = "Nothing needs you right now."
      return
    }
    if thread(spot)?.state == .needs { return openThread(spot) }
    tellProject(spot, "Do you need anything from me?", needMe: true)
  }

  /// There's no way to end a thread's turn from outside, so it's asked to stop. It hears that between two steps.
  func stopThread(_ spot: ProjectSpot, quietly: Bool = false) {
    tellProject(spot, spot.isLead ? "Stop all the threads for now, please. Tell me where each of them is." : "Stop here, please. Tell me where you are.", quietly: quietly)
  }

  func startAll(_ project: String) {
    guard board(project)?.ideas.isEmpty == false else { return show(.projects(.one(project))) }
    tellProject(ProjectSpot(project), "Start all the threads you suggested.")
  }

  /// Their own setting allows it, and they were asked twice.
  func mergeThread(_ spot: ProjectSpot, quietly: Bool = false) {
    guard settings.mergeFromGlasses || quietly, let p = thread(spot)?.pull, p.canMerge else {
      let why = thread(spot)?.pull?.checks == .failed ? "A check failed, so nothing was sent." : "It can't be merged now, so nothing was sent."
      if quietly { return unsent(spot, nil, why) }
      show(.projects(.thread(spot)))
      hint = why
      return
    }
    tellProject(spot, "I've looked at pull request \(p.number), and it can go in. Merge it once all the checks have passed, please.", quietly: quietly)
  }

  // MARK: By voice

  func project(_ c: ProjectCommand) {
    screen = before
    switch c {
    case .list: show(.projects(.all)); loadProjects()
    case .threads: if let p = before.projectView?.spot?.project { show(.projects(.one(p))) }
    case .open(let s): openThread(s)
    case .tell(let s, let text): tellProject(s, text)
    case .stop(let s): stopThread(s)
    case .needMe(let s): needMe(s)
    case .catchUp: press(.catchUp)
    case .startAll: if let p = before.projectView?.spot?.project { startAll(p) }
    case .merge:
      guard let s = before.projectView?.spot else { return }
      if case .projects(.merge) = before { mergeThread(s) } else { show(.projects(.merge(s))) }
    case .which(let name, let spots):
      projectChoices = spots
      show(.projects(.which))
      hint = "A few match “\(name)”."
    }
  }

  // MARK: Setup

  /// Their iPhone's own way to the computer is another one now, because the first door is for Claude's threads. Only the same computer
  /// counts, and only once it answers there.
  private func move(_ target: String, to address: String, through tunnel: String?) async {
    guard let t = settings.code.targets.first(where: { $0.id == target }), t.serverURL != address || t.tunnel != tunnel, t.isAt(address), let token = KeyStore.load(.codeServer(target)),
          // One that's only starting doesn't know its place yet. The computer says it again in a moment. This comes before the first word
          // to the new address, because that's when the computer lets go of the old one.
          starting.isEmpty, moving.insert(target).inserted else { return }
    defer { moving.remove(target) }
    // Without the tunnel, the address alone is better than nothing.
    var way = tunnel, found = await CodeServerClient(url: address, token: token, tunnel: tunnel)?.works() == true
    if !found, tunnel != nil, address != t.serverURL { (way, found) = (nil, await CodeServerClient(url: address, token: token)?.works() == true) }
    guard found, let i = settings.code.targets.firstIndex(where: { $0.id == target && $0.serverURL == t.serverURL && $0.tunnel == t.tunnel }) else { return }
    glasses.log.notice("There's a new way to the computer")
    // Both at once, because everything that talks to it starts over when it changes.
    var moved = settings.code.targets[i]
    moved.serverURL = address
    moved.tunnel = way
    settings.code.targets[i] = moved
    for r in runs where r.place == .target(target) { findComputer(r) }
    followAlerts(restart: target)
  }

  /// A job goes on as it is, and finds its computer where it is now.
  func findComputer(_ r: RunModel) {
    guard case .target(let id) = r.place, let there = settings.code.targets.first(where: { $0.id == id }).flatMap(client(for:)) else { return }
    ClaudeKit.move(r.run, to: there)
  }

  /// Whether anything in the cloud can report to a computer of theirs, and how to make it so.
  var projectHelp: ProjectSetup? { settings.code.targets.compactMap { projectSetup[$0.id] }.first { $0.open } ?? settings.code.targets.compactMap { projectSetup[$0.id] }.first }

  /// Off the glasses, its news is only on the iPhone.
  func onGlasses(_ id: String, _ on: Bool) {
    if on { settings.hiddenProjects.remove(id) } else { settings.hiddenProjects.insert(id) }
    if !on {
      if screen.projectView?.spot?.project == id { show(.projects(.all)) }
      forgetNews(of: id)
    }
    projectNews()
    scheduleRender()
  }

  func renameProject(_ id: String, to name: String) {
    guard let (client, _) = projectClient(id) else { return }
    projectProblem = nil
    Task { @MainActor in
      do { try await client.rename(id, to: name) } catch { projectProblem = (ProjectSpot(id), Self.why(error, "Couldn't change the name")) }
      loadProjects()
    }
  }

  func forgetProject(_ id: String) {
    guard let (client, _) = projectClient(id) else { return }
    projectProblem = nil
    Task { @MainActor in
      do {
        try await client.forget(id)
        for (t, all) in boardsOn {
          looked(at: id, on: t, nextLook())
          take(all.filter { $0.id != id }, from: t)
        }
        forgetNews(of: id)
        if screen.projectView?.spot?.project == id { show(.projects(.all)) }
      } catch { projectProblem = (ProjectSpot(id), Self.why(error, "Couldn't take it off")) }
    }
  }

  /// It's off the glasses, or off the list.
  private func forgetNews(of project: String) {
    onBell { $0.forget { if case .thread(let s) = $0.source { s.project == project } else { false } } }
  }

  /// A tap on a notification, or an answer in it.
  func answerProject(_ id: String, _ request: String, _ reply: Notifier.Reply) async {
    // A third part is only there to keep two of them apart.
    let parts = id.split(separator: "|").map(String.init)
    guard parts.count >= 2 else { return }
    let spot = ProjectSpot(parts[0], parts[1])
    var here: Bool { if case .open = reply { thread(spot) != nil } else { thread(spot)?.ask?.id == request } }
    // iOS may have closed the app since, so the projects come first. It pauses the app again as soon as this returns.
    var heard = false
    for i in 0..<6 where !here && !heard {
      if i > 0 { try? await Task.sleep(for: .seconds(2)) }
      for t in loadProjects() { await t.value }
      heard = thread(spot) != nil
    }
    if thread(spot) == nil, !here {
      if case .open = reply { return show(.projects(.all)) }
      let words: String? = if case .say(let t) = reply { t } else { nil }
      return unsent(spot, words, "Your answer didn't reach it. Open the app to try again.")
    }
    switch reply {
    case .open:
      projectOpen = spot.project
      projectGo = spot
      openThread(spot)
    case .allow: decideThread(spot, ask: request, allow: true, quietly: true)
    case .deny: decideThread(spot, ask: request, allow: false, quietly: true)
    case .say(let t): answerThread(spot, ask: request, with: t, quietly: true)
    }
  }

  func forgetProjects(on target: String? = nil) {
    let had = everyBoard.map(\.id)
    for b in everyBoard { for t in [b.lead] + b.threads { gotThrough(ProjectSpot(b.id, t.id)) } }
    if let target { boardsOn[target] = nil; projectSetup[target] = nil } else { boardsOn = [:]; projectSetup = [:]; projectWatch = ProjectWatch(); UserDefaults.standard.removeObject(forKey: "projectWatch") }
    if boardsOn.isEmpty { projectClock?.cancel(); toldProject = nil; projectChoices = [] }
    for id in had where board(id) == nil { forgetNews(of: id) }
    for id in projectRung { notifier.clear(kind: "project", id: id) }
    projectRung = []
    if let p = screen.projectView, p.spot.map({ board($0.project) == nil }) != false { show(.home) }
    scheduleRender()
  }
}
