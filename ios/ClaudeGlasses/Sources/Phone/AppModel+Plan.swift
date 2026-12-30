import ClaudeKit
import Foundation
import OSLog

// A task is worked out before it runs: Claude asks a couple of questions, writes a plan, and changes it until they say yes.
// `PlannedTask` keeps where each one stands. This asks Claude, puts it on the display, and starts it after that yes.

/// What goes on around a task while Claude thinks about it. Nothing here is worth keeping when the app closes.
struct Mind {
  var since = Date()
  /// What it's reading.
  var doing: String?
  var work: Task<Void, Never>?
}

/// The computer didn't answer when it was time to start.
private struct Asleep: Error {
  var target: String
  var name: String
}

/// The session a task was planned for isn't there any more.
private struct SessionGone: Error {}

/// It was sent, and nothing came back.
private struct NoAnswer: Error {}

extension AppModel {
  func task(_ id: String) -> PlannedTask? { plans.first { $0.id == id } }

  // MARK: A new one

  /// The one way in for anything that's more than a question. `place` is where they said it should run, and `on` where the session is.
  func plan(_ words: String, as kind: PlannedTask.Kind, project: String? = nil, session: String? = nil, on: String? = nil, place: Place? = nil, notes: String? = nil, titled: String? = nil) {
    // It may have been looking for the right project until now.
    let mark = starting.first { $0.title == titled ?? Self.brief(words) }, was = settle(mark), given = handing || mark?.handed == true
    handing = false
    if was.stop { hint = "Stopped before it began."; return }
    guard isSetUp else { return tell(words, Unavailable.notSetUp.description) }
    // With only a key, and nothing left to spend today, nobody can even write the plan.
    if computers.isEmpty, let over = overToday { return tell(words, over) }
    var t = PlannedTask(words, kind: kind, title: titled, project: project, session: session, on: on ?? settings.code.active?.id, place: place ?? VoiceRouter.place(in: words))
    if kind == .code, project == nil { t.project = VoiceRouter.project(in: words, codeProjects.map(\.name)) }
    t.handed = given && kind == .code
    t.notes = notes
    plans.insert(t, at: 0)
    beforeCard = .home
    if assisting != nil {
      show(.assistant)
      hint = "I'll plan that. It comes up on your list."
    } else if mark == nil || was.inView { show(.plan(t.id)) }
    think(t.id)
  }

  /// Brings back what was being planned, or waiting, when the app closed.
  func reopenPlans() {
    let back = library.planned.filter { old in !plans.contains { $0.id == old.id } }
    guard !back.isEmpty else { return }
    plans += back.map { var t = $0; t.reopened(); return t }
    for t in back { think(t.id) }
  }

  @discardableResult
  private func change(_ id: String, _ how: (inout PlannedTask) -> Void) -> PlannedTask? {
    guard let i = plans.firstIndex(where: { $0.id == id }) else { return nil }
    var t = plans[i]
    how(&t)
    let news = t.turn != plans[i].turn
    if t != plans[i] { plans[i] = t }
    // Something else to read, and to pinch.
    if news, (screen == .listening ? before : screen) == .plan(id) {
      page = 0
      cardSince = .now
      hint = nil
    }
    return t
  }

  /// It's running now, or they don't want it.
  func putAwayPlan(_ id: String) {
    minds.removeValue(forKey: id)?.work?.cancel()
    plans.removeAll { $0.id == id }
    notifier.clear(kind: "plan", id: id)
  }

  // MARK: Where it can run

  /// Where its session is, or else where code goes now.
  private func home(of t: PlannedTask) -> CodeTarget? { settings.code.targets.first { t.session(on: $0.id) != nil } ?? settings.code.active }

  /// Everything there is to run it on right now.
  private func around(_ t: PlannedTask) -> Around {
    let all = settings.code.targets, at = home(of: t)
    let first = all.filter { $0.id == at?.id } + all.filter { $0.id != at?.id }
    let macs = first.filter { $0.backend == .server && $0.serverURL != "demo" }.map { Around.Computer(id: $0.id, name: $0.name, awake: online[$0.id] != false) }
    let coders = first.filter { $0.backend == .agent && ($0.ownAgent != nil || !$0.repos.isEmpty) }.map { Around.Coder(id: $0.id, name: $0.name, repos: $0.repos) }
    // Code goes where they've set it up. Everything else goes by Local and Remote.
    let away = t.kind == .code ? at?.backend == .agent : order(for: .files).first == .remote
    return Around(computers: macs, coders: coders, key: hasKey && overToday == nil, remoteFirst: away)
  }

  func spots(for t: PlannedTask) -> [Spot] { around(t).spots(for: t) }

  func panel(for t: PlannedTask) -> PlanPanel {
    let a = around(t)
    return PlanPanel(task: t, spots: a.spots(for: t), only: a.onlyThere(t), doing: minds[t.id]?.doing, since: minds[t.id]?.since,
                     waitsFor: t.waitsFor.flatMap { id in settings.code.targets.first { $0.id == id }?.name })
  }

  /// It doesn't answer, whatever was known until now. Asking again right away finds out when it's back.
  private func asleep(_ target: String) {
    online[target] = false
    followAlerts(restart: target)
  }

  // MARK: Claude's turn

  /// Works out the questions or the plan, if that's what it's waiting for.
  func think(_ id: String) {
    minds[id]?.work?.cancel()
    guard let t = task(id), t.isThinking else { minds[id] = nil; return }
    let work = Task { @MainActor [weak self] in
      guard let self else { return }
      if t.stage == .thinking { await workOutQuestions(t) } else { await writePlan(t) }
    }
    minds[id] = Mind(work: work)
    finishing { await work.value }
  }

  /// Whoever can think: their computer, on their plan, or their key. The key also steps in when everything's Local and
  /// the computer is off. Without that there'd be nothing to offer them but waiting. Nil when nobody can.
  private func planner(for t: PlannedTask) async -> TaskPlanner? {
    let up = await firstAwake(computers), key = overToday == nil ? KeyStore.load().map { ClaudeConfig(apiKey: $0) } : nil
    guard !up.isEmpty || key != nil else { return nil }
    // The projects are the ones on the computer that's in use, or where its session is.
    let mine = home(of: t).flatMap(client(for:))
    let reader = up.first { $0.identity == mine?.identity }
    return TaskPlanner(computers: up, key: key, remoteFirst: order(for: .chat).first == .remote, reader: reader, away: mine != nil && reader == nil)
  }

  /// Who and where they are, and what's remembered that bears on it.
  private func known(for t: PlannedTask) -> String? {
    let who = settings.situation
    let all = [who == Situation() ? nil : who.text(), t.session.flatMap { whatHappened(in: $0) }, settings.memory ? library.memory.context(for: t.words, asking: true) : nil].compactMap { $0 }
    return all.isEmpty ? nil : all.joined(separator: "\n\n")
  }

  /// What the session it goes to did until now. "Make it blue too" says nothing without that.
  private func whatHappened(in session: String) -> String? {
    let run = runs.first { $0.id == session }, listed = codeSessions.first { $0.id == session }
    guard let title = listed?.title ?? run?.title else { return nil }
    let said = run?.feed.answer.isEmpty == false ? run?.feed.answer : listed?.note
    return "This goes on in a session that worked on “\(title)”." + (said.map { " What it said last: \($0.prefix(600))" } ?? "")
  }

  /// Still the same task, at the same point, once Claude is done thinking.
  private func still(_ t: PlannedTask) -> Bool { !Task.isCancelled && task(t.id)?.turn == t.turn }

  private func workOutQuestions(_ t: PlannedTask) async {
    guard let planner = await planner(for: t) else { return wait(t) }
    let found = await planner.look(at: t, known: known(for: t))
    guard still(t) else { return }
    if let found { spent(found.cost) }
    let look = found?.look ?? FirstLook()
    // Its job may be here without being on the list of where code goes now.
    let session = codeSessions.first { $0.id == t.session }, job = session == nil ? runs.first { $0.id == t.session } : nil
    let hears = job.map { !$0.feed.needsYou && !(overToday != nil && usesKey($0)) } ?? true
    // They only want to be told something, and there's a computer to tell them.
    if t.kind == .code, look.onlyAsking, !VoiceRouter.changes(t.words), t.place != .remote, hears, home(of: t).map({ online[$0.id] != false }) == true {
      let inView = screen == .plan(t.id)
      putAwayPlan(t.id)
      if let job {
        send(t.words, to: job, titled: t.title)
        if inView { screen = .run(job.id) }
        return
      }
      handing = t.handed
      return startNow(t.words, project: t.project, session: session, titled: t.title, quietly: !inView)
    }
    var ask = look.questions
    // Which look it gets is something the app knows to ask.
    if case .job(let kind) = t.kind, [.slides, .document, .design].contains(kind), !settings.brands.isEmpty, BrandChoice(t.words, from: settings.brands) == .unclear {
      let q = BrandChoice.question(for: settings.brands)
      ask = [Asked(q.text, options: q.options, aboutBrand: true)] + ask.prefix(1)
    }
    change(t.id) {
      if let title = look.title, $0.title == titleFor($0.words) { $0.title = title }
      if $0.place == nil { $0.place = look.place }
      $0.ask(ask, for: t.turn)
    }
    goOn(t.id)
  }

  private func writePlan(_ t: PlannedTask) async {
    guard let planner = await planner(for: t) else { return wait(t) }
    do {
      let made = try await planner.plan(t, known: known(for: t)) { [weak self] now in Task { @MainActor in self?.reading(t, now) } }
      guard still(t) else { return }
      spent(made.cost)
      change(t.id) { $0.planned(made.plan, for: t.turn) }
    } catch {
      guard still(t) else { return }
      // It fell asleep halfway, and there's nobody else.
      if await self.planner(for: t) == nil { return wait(t) }
      guard still(t) else { return }
      change(t.id) { $0.couldntPlan(Self.why(error, "Couldn't write a plan"), for: t.turn) }
    }
    goOn(t.id)
  }

  /// What it's looking at. Every new picture takes the focus back to the first button, so not every file gets one.
  private func reading(_ t: PlannedTask, _ now: String) {
    guard task(t.id)?.turn == t.turn, minds[t.id] != nil else { return }
    minds[t.id]?.doing = now
    guard screen == .plan(t.id), ContinuousClock.now - newsDrawn > .seconds(4) else { return }
    newsDrawn = .now
    scheduleRender()
  }

  /// Nobody can think about it until their computer is back.
  private func wait(_ t: PlannedTask) {
    guard still(t) else { return }
    minds[t.id] = nil
    guard let mac = around(t).computers.first else {
      change(t.id) {
        $0.skip()
        $0.couldntPlan(overToday ?? Unavailable.notConnected.description, for: $0.turn)
      }
      return goOn(t.id)
    }
    change(t.id) { $0.park(until: mac.id, for: t.turn) }
    asleep(mac.id)
  }

  /// On to whoever's turn it is.
  private func goOn(_ id: String) {
    guard let t = task(id) else { return }
    if t.isThinking { return think(id) }
    minds[id] = nil
    if t.needsYou { bringUp(t) }
  }

  /// That was its last question. From the bell, Claude writes the plan while they go on to the next one.
  private func answered(_ id: String) {
    if round != nil, screen == .plan(id), task(id)?.isThinking == true { goOnFromBell("Answered.") }
  }

  /// A question or a plan that's waiting for them.
  private func bringUp(_ t: PlannedTask) {
    raised = t.id
    approvalsRaised += 1
    Self.haptic(.warning)
    let shown = (screen == .listening ? before : screen) == .plan(t.id), free = shown || self.free
    if free, !shown { beforeCard = screen; screen = .plan(t.id) }
    if free { cardSince = .now }
    let q = t.question?.asked, name = t.project ?? t.title
    if !free || glassesStatus != .connected {
      let steps = t.plan.map { $0.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n") }
      notifier.post(kind: "plan", id: t.id, request: String(t.turn), category: "question", banner: unseen || deaf && !free, title: q != nil ? "Claude has a question" : t.plan == nil || t.problem != nil ? "This needs a look" : "The plan is ready",
                    subtitle: t.title, body: q?.text ?? t.problem ?? steps ?? t.words)
    }
    announce(q.map { Spoken.question(name, $0.text, choices: !$0.options.isEmpty) } ?? Spoken.plan(name, t.plan, settings.speech)) { [weak self] in self?.task(t.id)?.turn == t.turn }
  }

  // MARK: Their turn

  func press(_ id: String, _ p: PlanPress) {
    guard let t = task(id) else { return show(.home) }
    // The pinch was for what was there before.
    let early = screen == .plan(id) && ContinuousClock.now - cardSince < .seconds(1)
    switch p {
    case .answer(let text, let question):
      guard !early else { return }
      change(id) { $0.answer(text, to: question) }
      goOn(id)
      answered(id)
    case .skip:
      change(id) { $0.skip() }
      goOn(id)
      answered(id)
    case .go(let spot, let turn):
      guard !early else { return }
      approve(t, spot, turn: turn)
    case .say: listen(.plan(id))
    case .retry:
      change(id) { $0.replan() }
      goOn(id)
    case .later: later()
    case .drop: drop(id)
    }
  }

  /// What they said about it.
  func follow(_ c: PlanCommand, _ id: String) {
    guard let t = task(id) else { return show(.home) }
    // An answer or a yes only counts for what was up when they started talking.
    let asked = planWhenAsked
    planWhenAsked = nil
    let same = asked.map { $0.id == id && $0.turn == t.turn } ?? true
    screen = .plan(id)
    switch c {
    case .answer(let text):
      guard same, let q = t.question?.asked else { hint = "That changed while you were talking. Have a look."; return }
      change(id) { $0.answer(text, to: q.text) }
      goOn(id)
      answered(id)
    case .skip(let all):
      guard same || all else { hint = "That changed while you were talking. Have a look."; return }
      change(id) { if !all, let q = $0.question?.asked { $0.answer("", to: q.text) } else { $0.skip() } }
      goOn(id)
      answered(id)
    case .change where t.stage == .thinking: hint = "One moment. You can tell me with the first question."
    case .change(let text):
      change(id) { $0.change(text) }
      goOn(id)
    case .move(let place):
      var moved = t
      moved.move(to: place)
      let there = spots(for: moved).pick(place == .remote ? .cloud : .computer)
      // It only leaves the queue for somewhere it can go now.
      if t.stage == .queued, place == .local || there.spot == nil {
        hint = place == .local ? "That's what it's waiting for." : there.hint
        return
      }
      change(id) { $0.move(to: place) }
      cardSince = .now
      hint = there.hint ?? "Say “go ahead” when it's right."
    case .askWhat where t.stage == .ready && t.plan == nil: press(id, .retry)
    case .askWhat: listen(.plan(id))
    case .later: later()
    case .drop: drop(id)
    case .go(let where_):
      if t.question != nil { hint = "Answer this first, or say “skip”."; return }
      guard t.stage == .ready || t.stage == .queued else { hint = "The plan isn't ready yet."; return }
      guard same else { hint = "The plan changed. Have a look first."; return }
      if assisting != nil { hint = "Other people may be talking, so tap it to be sure."; return }
      if page < pageCount(of: screen) - 1 { hint = "There's more to read. Say “Claude, next”, then go ahead."; return }
      if t.plan == nil, where_ == nil { hint = "There's no plan yet. Say “try again”, or tap Start anyway."; return }
      if t.stage == .queued, where_ == nil || where_ == .queue { hint = "It's in the queue already."; return }
      let (spot, why) = spots(for: t).pick(where_)
      guard let spot else { hint = why; return }
      approve(t, spot, turn: t.turn)
    }
  }

  /// The same, typed under its card on the iPhone. The glasses stay where they are, and only the buttons there start anything.
  /// An answer is only for the question it was given to. False when that's not the one it asks now.
  @discardableResult
  func typed(_ text: String, about t: PlannedTask, to question: String? = nil) -> Bool {
    guard question == nil || task(t.id)?.question?.asked.text == question else { return false }
    change(t.id) { if let q = $0.question?.asked { $0.answer(text, to: q.text) } else { $0.change(text) } }
    goOn(t.id)
    answered(t.id)
    return true
  }

  /// Their yes. Nothing runs before this.
  func approve(_ t: PlannedTask, _ spot: Spot, turn: Int) {
    // Their computer may have gone to sleep, or come back, since this was drawn.
    guard spots(for: t).contains(where: { $0.id == spot.id }) else {
      cardSince = .now
      hint = spot.kind == .computer ? "\(spot.name) just went offline." : spot.kind == .queue ? "\(spot.name) is back, so it can start now." : "\(spot.name) isn't available right now."
      return
    }
    var yes = false
    change(t.id) { yes = $0.approve(turn: turn, spot) }
    guard yes else { hint = "The plan changed. Have a look first."; return }
    glasses.log.notice("They said yes to a plan. Where: \(spot.kind.rawValue, privacy: .public)")
    notifier.clear(kind: "plan", id: t.id)
    // From the bell, the job starts by itself while they go on to the next one.
    let goesOn = round != nil && screen == .plan(t.id)
    if spot.kind == .queue, let target = spot.target {
      Self.haptic(.success)
      updateAwake()
      followAlerts(restart: target)
    } else { start(t.id, spot, quietly: goesOn) }
    if goesOn { goOnFromBell(spot.kind == .queue ? "It's in the queue." : "It's starting.") }
  }

  /// Taken off the list. They can still change their mind.
  func drop(_ id: String) {
    guard let t = task(id) else { return }
    let inView = (screen == .listening ? before : screen) == .plan(id)
    putAwayPlan(id)
    undo = { [weak self] in
      guard let self else { return "" }
      self.plans.insert(t, at: 0)
      self.think(id)
      // What it was waiting for may have happened in the meantime.
      if let mac = t.waitsFor {
        if !self.settings.code.targets.contains(where: { $0.id == mac }) { self.stopWaiting(for: mac) }
        else if self.online[mac] == true { self.woke(mac) }
        else { self.updateAwake(); self.followAlerts(restart: mac) }
      }
      return "It's back: \(t.title)"
    }
    guard inView else { return }
    if round != nil { return goOnFromBell("Dropped.") }
    show(assisting == nil ? .home : .assistant)
    hint = "Dropped. Say “undo that” to get it back."
  }

  // MARK: After their yes

  /// Their computer is back. What nobody could think about goes on, on any of them, and what they'd said yes to starts.
  func woke(_ target: String) {
    let name = settings.code.targets.first { $0.id == target }?.name ?? "Your Mac"
    unpark()
    for t in plans where t.stage == .queued && t.waitsFor == target {
      var go = false
      change(t.id) { go = $0.release() }
      guard go else { continue }
      notifier.post(kind: "plan", id: "\(t.id)-started", category: "done", title: "\(name) is back", subtitle: t.title, body: "I've started on it.")
      // It doesn't take the display, unless they're looking at it.
      start(t.id, Spot(.computer, target: target, name: name, detail: ""), quietly: screen != .plan(t.id))
    }
  }

  /// There's someone to think again: a computer that's back, or a key that's new or may be used again today.
  private func unpark() {
    for t in plans where t.isParked {
      change(t.id) { $0.unpark() }
      think(t.id)
    }
  }

  /// Nothing has to wait for a computer to be thought about while there's a key that may be used.
  func thinkWithKey() {
    if hasKey, !isDemo, overToday == nil { unpark(); reportsGoOn(fresh: true) }
  }

  /// That computer isn't connected any more, so nothing can wait for it.
  func stopWaiting(for target: String) {
    for t in plans where t.waitsFor == target {
      change(t.id) { if $0.isParked { $0.unpark() } else { $0.replan() } }
      think(t.id)
    }
  }

  /// Starts what they said yes to. It leaves the list once it's really running.
  private func start(_ id: String, _ spot: Spot, quietly: Bool = false) {
    guard let t = task(id), t.stage == .starting else { return }
    let quietly = quietly || assisting != nil
    if assisting != nil { show(.assistant) }
    let target = spot.target.flatMap { id in settings.code.targets.first { $0.id == id } }
    switch t.kind {
    case .job(let kind): startJob(t, kind, on: spot.kind == .computer ? target : nil, quietly: quietly)
    // It needs nothing of theirs, so any agent will do.
    case .code where spot.target == nil: startJob(t, .agent, on: nil, quietly: quietly)
    case .code:
      guard let target, let engine = engine(for: target) else { return didntStart(id, CodeModeError("\(spot.name) isn't set up any more."), inView: !quietly) }
      // A coding agent has no list to find the session in. It's told through the job that's here.
      if target.backend == .agent, let session = t.session(on: target.id) {
        guard let r = runs.first(where: { $0.id == session }) else { return didntStart(id, SessionGone(), inView: !quietly) }
        guard !r.feed.needsYou else { return didntStart(id, CodeModeError("That job is waiting for you. Answer it first."), inView: !quietly) }
        return tell(r, t, quietly: quietly)
      }
      // Only their own words can name the project. The plan has other names in it.
      let mac = client(for: target), told = t.told, words = t.words, project = spot.repo ?? t.project, title = t.title
      let inCloud = spot.kind == .cloud && target.backend == .server
      let session = inCloud ? nil : t.session(on: target.id)
      open(told, on: target.id, sending: Sending(title: title, project: t.project, handed: t.handed), plan: id, quietly: quietly) {
        if let mac, !(await mac.awake(within: 3)) { throw Asleep(target: target.id, name: target.name) }
        if inCloud { return try await engine.start(told, at: .cloud, project: project, said: words) }
        if let session {
          // The computer knows it by its id. The lists don't have every session: here it's empty after the app was closed, and there it has an end.
          let there = CodeSession(id: session, title: title, project: project ?? "", lastModified: Date(), origin: .glasses, busy: false)
          do { return try await engine.resume(there, with: told) } catch let e as CodeModeError where e.status == 404 { throw SessionGone() }
        }
        return try await engine.start(told, project: project, title: title, said: words)
      }
    }
  }

  /// The job stays as it is until this got there.
  private func tell(_ r: RunModel, _ t: PlannedTask, quietly: Bool) {
    let mark = Sending(title: t.title, project: t.project, remote: true, handed: t.handed), mine = epoch
    if quietly { behind.append(mark) } else {
      sending = mark
      screen = .starting
      hint = nil
    }
    finishing { [self] in
      do { try await r.run.tell(t.told) } catch {
        guard epoch == mine else { return }
        let was = settle(mark), unknown = (error as? ClaudeAPIError)?.status ?? 0 == 0
        return didntStart(t.id, unknown ? NoAnswer() : error, inView: was.inView, stopped: was.stop)
      }
      guard epoch == mine else { return }
      putAwayPlan(t.id)
      // It may have said something already.
      if !r.feed.isBusy { r.feed = Feed(phase: .thinking, phaseLabel: "Sending") }
      given(r, t.title)
      r.words = t.told
      r.handed = r.handed || t.handed
      let was = settle(mark)
      if was.stop { await r.run.interrupt() }
      if was.inView { screen = .run(r.id) }
      await record(r)
    }
  }

  /// Slides, a document or research: on their computer, or with an agent on their key.
  private func startJob(_ t: PlannedTask, _ kind: Handoff, on target: CodeTarget?, quietly: Bool) {
    let mark = Sending(title: t.title, mode: kind == .agent ? .agents : .assistant, remote: target == nil), mine = epoch
    if quietly { behind.append(mark) } else {
      sending = mark
      screen = .starting
      hint = nil
    }
    let mac = target.flatMap(client(for:)), choice = BrandChoice(t.words, from: settings.brands)
    var brand: Brand?, personal = choice == .none
    if case .use(let b) = choice, kind != .agent { brand = b }
    var words = t.told
    if let look = t.brandAnswer {
      let (b, also) = BrandChoice.answer(look, from: settings.brands)
      brand = b
      personal = b == nil
      if let also { words += "\n\nAbout the look, I said: \(also)" }
    }
    let agents: any AgentStarting = mac.map { MacAgents(computers: [$0], key: nil, autoApprove: settings.autoApproveComputer) } ?? (agentEngine as? MacAgents)?.keyOnly ?? agentEngine
    finishing { [self, brand, personal, words] in
      do {
        if let mac, let target, !(await mac.awake(within: 3)) { throw Asleep(target: target.id, name: target.name) }
        let (run, note, place) = try await begin(kind, words, about: t.words, notes: t.notes, brand: brand, personal: personal, inCowork: mac != nil, with: agents)
        guard epoch == mine else { _ = await run.dismiss(); return }
        let m = RunModel(run: run, mode: mark.mode, title: t.title, place: place)
        if let note { m.feed.apply(.note(note)) }
        m.asked = t.title
        m.sent = mark.since
        putAwayPlan(t.id)
        runs.insert(m, at: 0)
        if kind != .agent { draftId = m.id }
        let was = settle(mark)
        if was.stop { await run.interrupt() }
        if was.inView { screen = .run(m.id) }
        follow(m)
      } catch {
        guard epoch == mine else { return }
        let was = settle(mark)
        didntStart(t.id, error, inView: was.inView, stopped: was.stop)
      }
    }
  }

  /// Back to the plan, with the reason. One that was in the queue stays there when the computer only fell asleep again.
  /// One they stopped doesn't start later by itself either.
  func didntStart(_ id: String, _ error: Error, inView: Bool, stopped: Bool = false) {
    let off = error as? Asleep, gone = error is SessionGone, unknown = error is NoAnswer
    if gone { change(id) { $0.loseSession() } }
    let why = unknown ? "There was no answer, so this may have started. Look at the job before you start it again." : stopped ? "You stopped this before it began." : gone ? "The session this was for is gone. It can start in a new one." : off.map { "\($0.name) fell asleep before this could start." } ?? Self.why(error, "Couldn't start")
    change(id) { $0.couldntStart(why, wait: off != nil && !stopped) }
    if let off { asleep(off.target) }
    if inView { screen = .plan(id) }
    if let t = task(id), t.needsYou { bringUp(t) }
  }
}
