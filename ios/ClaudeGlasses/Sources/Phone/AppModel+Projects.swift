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
    return best.values.sorted { a, b in
      let x = !a.waiting.isEmpty, y = !b.waiting.isEmpty
      return x != y ? x : a.at != b.at ? a.at > b.at : a.id < b.id
    }
  }

  func board(_ id: String) -> ProjectBoard? { everyBoard.first { $0.id == id } }
  func thread(_ s: ProjectSpot) -> ProjectThread? { board(s.project)?.thread(s.thread) }

  /// The computer that heard from it last, which also passes on what they say.
  private func projectClient(_ project: String) -> CodeServerClient? {
    guard let b = board(project), let on = boardsOn.first(where: { $0.value.contains(b) })?.key else { return nil }
    return settings.code.targets.first { $0.id == on }.flatMap(client(for:))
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

  /// The project that's in front of them, on the iPhone or on the glasses. News from it needs no alert.
  private var lookingAt: String? {
    if UIApplication.shared.applicationState == .active, let open = projectOpen { return open }
    return screen.projectView?.spot?.project
  }

  var projectsPanel: ProjectsPanel? {
    let all = boards
    guard !all.isEmpty || screen.projectView != nil else { return nil }
    let servers = settings.code.targets.filter { $0.backend == .server }
    var p = ProjectsPanel(boards: all, told: toldProject, choices: projectChoices, merging: settings.mergeFromGlasses)
    p.offline = !servers.isEmpty && servers.allSatisfy { online[$0.id] == false }
    if codeReady, let on = settings.code.active { p.others = onCodeBoard.map { "\($0) on \(on.name)" } ?? "On \(on.name)" }
    return p
  }

  /// "2 running", without going through the glasses' own snapshot again.
  private var onCodeBoard: String? {
    let own = Set(everyBoard.flatMap { $0.threads.compactMap(\.session) }), n = codeSessions.filter { $0.inPlay && !own.contains($0.id) }.count
    return n == 0 ? nil : "\(n) open"
  }

  // MARK: News

  /// Asks a computer for everything, after it came back or when they open the list.
  @discardableResult func loadProjects(_ target: String? = nil) -> [Task<Void, Never>] {
    settings.code.targets.filter { $0.backend == .server && (target == nil || $0.id == target) }.compactMap { t in
      guard let client = client(for: t) else { return nil }
      return Task { @MainActor in
        // An older helper doesn't know about projects. That's no reason to say anything.
        guard let (all, setup) = try? await client.boards(), settings.code.targets.contains(where: { $0.id == t.id }) else { return }
        projectSetup[t.id] = setup
        take(all, from: t.id)
        if let to = setup.address { await move(t.id, to: to) }
      }
    }
  }

  /// One of them changed. A few changes in a row are one look.
  func projectChanged(_ project: String, on target: String) {
    projectLoads["\(target)/\(project)"]?.cancel()
    projectLoads["\(target)/\(project)"] = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(300))
      guard let self, !Task.isCancelled, let t = self.settings.code.targets.first(where: { $0.id == target }), let client = self.client(for: t) else { return }
      do {
        let b = try await client.board(project)
        guard !Task.isCancelled else { return }
        self.take((self.boardsOn[target] ?? []).filter { $0.id != project } + [b], from: target)
      } catch let e as CodeModeError where e.status == 404 {
        self.take((self.boardsOn[target] ?? []).filter { $0.id != project }, from: target)
      } catch {}
      // The first word from the cloud also ends the setup.
      if self.projectSetup[target]?.heard == nil { self.loadProjects(target) }
    }
  }

  private func take(_ all: [ProjectBoard], from target: String) {
    let old = boards, asked = askInView
    guard boardsOn[target] != all else { return }
    let seen = GlassesScreens.visible(screen, old), answer = toldProject?.answer
    boardsOn[target] = all
    let now = boards
    if var told = toldProject, let from = toldFrom, let b = now.first(where: { $0.id == told.spot.project }) {
      let new = ProjectAnswer(from: from, to: b, for: told.spot.thread)
      if new != told.answer, new.says != nil || new.headline != nil {
        let first = told.answer?.says == nil && new.says != nil
        told.answer = new
        toldProject = told
        if first, toldAloud, let says = new.says { sayAll(says) }
      }
    }
    // It was settled in the Claude app, or on the iPhone.
    if let asked, screen != .listening, screen.projectView.map({ if case .ask = $0 { true } else { false } }) == true, thread(asked.spot)?.ask?.id != asked.ask.id, thread(asked.spot)?.ask == nil {
      later(byItself: true)
      hint = "That one was settled."
    }
    // Only what they can see is a reason to draw: every new picture takes the focus away from what they're about to press.
    let answered = toldProject.map { screen == .projects(.told($0.spot)) && $0.answer != answer } ?? false
    if answered || GlassesScreens.visible(screen, now) != seen { scheduleRender() }
    projectNews()
  }

  /// Says what's new, once, and again when something has waited for ten minutes.
  func projectNews() {
    let all = boards, looking = lookingAt
    let news = projectWatch.take(all, looking: looking, wants: settings.projectAlerts)
    UserDefaults.standard.set(try? JSONEncoder().encode(projectWatch), forKey: "projectWatch")
    // What nobody waits for any more leaves the lock screen.
    let waits = Set(all.flatMap { b in b.waiting.map { "\(b.id)|\($0.id)" } })
    for id in projectRung where !waits.contains(id) { notifier.clear(kind: "project", id: id); projectRung.remove(id) }
    for n in news { say(n) }
    projectClock?.cancel()
    guard let next = projectWatch.next(all, looking: looking, wants: settings.projectAlerts) else { return }
    projectClock = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(max(5, next.timeIntervalSinceNow)))
      guard !Task.isCancelled else { return }
      self?.projectNews()
    }
  }

  private func say(_ n: ProjectNews) {
    let spot = ProjectSpot(n.project, n.thread), key = "\(n.project)|\(n.thread)", ask = thread(spot)?.ask
    let notice = n.kind == .approval ? approvalNotice(ask?.detail) : n.text
    let category = switch n.kind {
    // Allow isn't on it when there's more to read than fits.
    case .approval: ask?.late == true || missing(ask?.detail) != nil || notice.hasSuffix("read the rest.") ? "done" : "approval"
    case .question: ask?.late == true ? "done" : "question"
    default: "done"
    }
    if n.waits { projectRung.insert(key) }
    notifier.post(kind: "project", id: key, request: ask?.id ?? "", category: category, urgent: n.waits, title: n.headline, subtitle: spot.isLead ? "" : n.projectName, body: notice)
    let name = spot.isLead ? n.projectName : n.title
    switch n.kind {
    case .approval: announce(Spoken.needsOK(name)) { [weak self] in self?.thread(spot)?.ask?.id == ask?.id }
    case .question: announce(Spoken.question(name, n.text, choices: ask?.options.isEmpty == false)) { [weak self] in self?.thread(spot)?.ask?.id == ask?.id }
    case .stopped: announce(["\(name) stopped, and needs you."]) { [weak self] in self?.thread(spot)?.stopped != nil }
    case .review, .message, .turn: break
    }
    guard n.waits else { return }
    raised = nil
    approvalsRaised += 1
    Self.haptic(.warning)
    guard canInterrupt, screen != .quiet, screen != .chat || chat.done else { return }
    beforeCard = screen
    let up = GlassesScreen.projects(.moment(spot))
    screen = up
    // The picture first, then the words.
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
      if !byItself, from != .projects(.moment(spot)) { beforeCard = from }
      cardSince = .now
      show(.projects(.ask(spot)), byItself: byItself)
    } else { show(.projects(spot.isLead ? .one(spot.project) : .thread(spot)), byItself: byItself) }
  }

  func backInProjects(_ v: ProjectView) {
    switch v {
    case .all: show(.home)
    case .one, .catchUp, .which: show(.projects(.all))
    case .threads(let p), .ideas(let p): show(.projects(.one(p)))
    case .thread(let s): show(.projects(thread(s)?.ask != nil ? .one(s.project) : .threads(s.project)))
    case .merge(let s): show(.projects(.thread(s)))
    case .told(let s): show(.projects(s.isLead ? .one(s.project) : .thread(s)))
    case .ask, .moment: later()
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
    case .retry(let s): tellProject(s, "Try again, please.")
    case .merge(let s): mergeThread(s)
    case .start(let project, let idea): tellProject(ProjectSpot(project), "Start the thread you suggested: “\(idea)”.")
    case .startAll(let project): startAll(project)
    case .catchUp:
      show(.projects(boards.catchUp.isEmpty ? .all : .catchUp))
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
    guard let from = board(spot.project), thread(spot) != nil, let client = projectClient(spot.project) else {
      show(.projects(.all))
      hint = "That project isn't there anymore."
      return
    }
    let told = ToldPanel(spot: spot, text: said, needMe: needMe), mine = epoch
    projectProblem = nil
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
        replace(r.board)
        scheduleRender()
      } catch {
        guard epoch == mine else { return }
        let why = Self.why(error, "Your words didn't reach \(called(spot))")
        if toldProject?.at == told.at { toldProject = nil }
        // Nothing they said is lost.
        drafts["project/\(spot.project)/\(spot.thread)"] = said
        if screen == .projects(.told(spot)) { screen = .projects(spot.isLead ? .one(spot.project) : .thread(spot)) }
        projectProblem = why
        hint = why
        if quietly { lost(spot, why) }
        scheduleRender()
      }
    }
  }

  /// What the helper just sent back is newer than what's here.
  private func replace(_ b: ProjectBoard) {
    guard let on = boardsOn.first(where: { $0.value.contains { $0.id == b.id } })?.key else { return }
    take((boardsOn[on] ?? []).map { $0.id == b.id ? b : $0 }, from: on)
  }

  func answerThread(_ spot: ProjectSpot, ask: String, with text: String, quietly: Bool = false) {
    guard let now = thread(spot)?.ask else {
      if !quietly { show(.projects(spot.isLead ? .one(spot.project) : .thread(spot))); hint = "That one was already settled." }
      return
    }
    guard now.id == ask else {
      if !quietly { show(.projects(.ask(spot))) }
      hint = "That question changed. Have another look."
      return
    }
    notifier.clear(kind: "project", id: "\(spot.project)|\(spot.thread)")
    tellProject(spot, text, quietly: quietly)
  }

  /// Yes or no. Only ever to the one that was on the display.
  func decideThread(_ spot: ProjectSpot, ask: String, allow: Bool, quietly: Bool = false) {
    guard let client = projectClient(spot.project), let now = thread(spot)?.ask, now.id == ask, now.tool != nil else {
      if !quietly { openThread(spot, byItself: true) }
      hint = thread(spot)?.ask == nil ? "That one was already settled." : "That request changed. Check it and tap Allow."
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
        notifier.clear(kind: "project", id: "\(spot.project)|\(spot.thread)")
        let up = screen == .projects(.ask(spot)) || screen == .projects(.thread(spot))
        // Off the display before the news of it comes in.
        if up, !quietly || screen == .projects(.ask(spot)) {
          beforeCard = .home
          let next = b.waiting.first { $0.ask?.id != ask && $0.id != spot.thread }
          replace(b)
          if back == .chat { show(.chat) } else if let next { openThread(ProjectSpot(spot.project, next.id), byItself: true); beforeCard = back } else {
            show(.projects(.one(spot.project)))
            hint = allow ? "Allowed. \(called(spot)) goes on." : "Denied. \(called(spot)) knows."
          }
        } else { replace(b) }
      } catch {
        guard epoch == mine else { return }
        // Don't let it look settled when it wasn't.
        let why = Self.why(error, "That didn't reach \(called(spot))")
        projectProblem = why
        hint = why
        if quietly { lost(spot, why) }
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
    guard settings.mergeFromGlasses || quietly, let p = thread(spot)?.pull, p.state == .open else { return show(.projects(.thread(spot))) }
    tellProject(spot, "I've looked at pull request \(p.number), and it can go in. Merge it once all the checks have passed, please.", quietly: quietly)
  }

  // MARK: By voice

  func project(_ c: ProjectCommand) {
    screen = before
    switch c {
    case .list: show(.projects(.all)); loadProjects()
    case .threads: if let p = before.projectView?.spot?.project { show(.projects(.threads(p))) }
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

  /// Their iPhone's own way to the computer has another door now, because the first one is for Claude's threads. Only the same computer
  /// counts, and only once it answers there.
  private func move(_ target: String, to address: String) async {
    guard let t = settings.code.targets.first(where: { $0.id == target }), t.serverURL != address, let token = KeyStore.load(.codeServer(target)),
          let from = URL(string: t.serverURL), let to = URL(string: address), to.scheme == "https", to.host == from.host, to.user == nil,
          // Jobs that are going on keep their line until they're done.
          !runs.contains(where: { $0.place == .target(target) && $0.feed.isBusy }),
          let there = CodeServerClient(url: address, token: token), (try? await there.boards()) != nil,
          let i = settings.code.targets.firstIndex(where: { $0.id == target && $0.serverURL == t.serverURL }) else { return }
    glasses.log.notice("The computer has a new address")
    settings.code.targets[i].serverURL = address
    followAlerts(restart: target)
    runs.removeAll { $0.place == .target(target) }
    reopenRuns()
  }

  /// Whether anything in the cloud can report to a computer of theirs, and how to make it so.
  var projectHelp: ProjectSetup? { settings.code.targets.compactMap { projectSetup[$0.id] }.first { $0.open } ?? settings.code.targets.compactMap { projectSetup[$0.id] }.first }

  /// Off the glasses, its news is only on the iPhone.
  func onGlasses(_ id: String, _ on: Bool) {
    if on { settings.hiddenProjects.remove(id) } else { settings.hiddenProjects.insert(id) }
    if !on, screen.projectView?.spot?.project == id { show(.projects(.all)) }
    projectNews()
    scheduleRender()
  }

  func renameProject(_ id: String, to name: String) {
    guard let client = projectClient(id) else { return }
    Task { @MainActor in
      do { try await client.rename(id, to: name) } catch { projectProblem = Self.why(error, "Couldn't change the name") }
      loadProjects()
    }
  }

  func forgetProject(_ id: String) {
    guard let client = projectClient(id) else { return }
    Task { @MainActor in
      do {
        try await client.forget(id)
        for (t, all) in boardsOn { take(all.filter { $0.id != id }, from: t) }
        if screen.projectView?.spot?.project == id { show(.projects(.all)) }
      } catch { projectProblem = Self.why(error, "Couldn't take it off") }
    }
  }

  /// A tap on a notification, or an answer in it.
  func answerProject(_ id: String, _ request: String, _ reply: Notifier.Reply) async {
    let parts = id.split(separator: "|", maxSplits: 1).map(String.init)
    guard parts.count == 2 else { return }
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
      let why = "Your answer didn't reach it."
      projectProblem = why
      return lost(spot, why)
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

  /// They answered on the lock screen and put the iPhone away, so that's where they hear that it didn't work.
  private func lost(_ spot: ProjectSpot, _ why: String) {
    guard UIApplication.shared.applicationState != .active else { return }
    notifier.post(kind: "project", id: "\(spot.project)|\(spot.thread)", category: "done", urgent: true, title: "That didn't get through", body: "\(why)\(why.hasSuffix(".") ? "" : ".") Open the app to try again.")
  }

  func forgetProjects(on target: String? = nil) {
    if let target { boardsOn[target] = nil; projectSetup[target] = nil } else { boardsOn = [:]; projectSetup = [:]; projectWatch = ProjectWatch(); UserDefaults.standard.removeObject(forKey: "projectWatch") }
    if boardsOn.isEmpty { projectClock?.cancel(); toldProject = nil; projectChoices = [] }
    for id in projectRung { notifier.clear(kind: "project", id: id) }
    projectRung = []
    if let p = screen.projectView, p.spot.map({ board($0.project) == nil }) != false { show(.home) }
    scheduleRender()
  }
}
