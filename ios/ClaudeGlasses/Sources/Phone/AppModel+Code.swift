import ClaudeKit
import Foundation

// Code mode: several places code can run, one active, and alerts from the computers among them.
extension AppModel {
  /// A desk or a data center? Only the wearer's own name for it says which, and it only picks the picture.
  static func kind(of t: CodeTarget) -> TargetRow.Kind {
    if t.backend == .agent { return .agent }
    let words = t.name.lowercased().split { !$0.isLetter }
    return words.contains { ["cloud", "vm", "server", "box", "remote"].contains($0) } ? .cloud : .computer
  }

  static func setupKey(_ id: String) -> String { id == CodeTarget.firstId ? "codeSetup" : "codeSetup.\(id)" }

  /// Whether Code mode is on and has what it needs.
  var codeReady: Bool { codeEngine != nil }
  var codeLabel: String { settings.code.active?.name ?? "Code" }

  func engine(for t: CodeTarget) -> (any CodeStarting)? {
    switch t.backend {
    case .agent:
      guard let key = KeyStore.load() else { return isDemo ? DemoCode(autoApprove: settings.autoApprove, backend: .agent) : nil }
      let github = KeyStore.load(.github)
      guard t.ownAgent != nil || github != nil && !t.repos.isEmpty else { return nil }
      let saved = UserDefaults.standard.data(forKey: Self.setupKey(t.id)).flatMap { try? JSONDecoder().decode(CodeSetup.self, from: $0) }
      let setupKey = Self.setupKey(t.id)
      return CodeAgentEngine(config: ClaudeConfig(apiKey: key), settings: agentSettings, code: t, githubToken: github ?? "", setup: saved, discard: { [weak self] items in
        Task { @MainActor in self?.clean(items) }
      }, saveSetup: { setup in
        UserDefaults.standard.set(try? JSONEncoder().encode(setup), forKey: setupKey)
      })
    case .server:
      // Your own Claude Code: runs on your Claude plan, no API key needed here.
      if t.serverURL == "demo" { return DemoCode(autoApprove: settings.autoApproveComputer, backend: .server) }
      let who = settings.situation, memory = settings.memory ? library.memory : MemoryGraph()
      return client(for: t).map { c in
        CodeServerEngine(client: c, autoApprove: settings.autoApproveComputer) { task in [who.text(), memory.context(for: task)].compactMap { $0 }.joined(separator: "\n\n") }
      }
    }
  }

  /// The agents this app created in the account for its own use.
  var ownAgentIds: Set<String> {
    let d = UserDefaults.standard
    var ids = Set(settings.code.targets.compactMap { t in d.data(forKey: Self.setupKey(t.id)).flatMap { try? JSONDecoder().decode(CodeSetup.self, from: $0) }?.agentId })
    if let a = d.data(forKey: "agentSetup").flatMap({ try? JSONDecoder().decode(AgentSetup.self, from: $0) }) { ids.insert(a.agentId) }
    return ids
  }

  func client(for t: CodeTarget) -> CodeServerClient? {
    guard t.backend == .server, t.serverURL != "demo", let token = KeyStore.load(.codeServer(t.id)) else { return nil }
    return CodeServerClient(url: t.serverURL, token: token, tunnel: t.tunnel)
  }

  /// Whether one of the wearer's computers could open Cowork sessions.
  var hasComputer: Bool { settings.code.targets.contains { $0.backend == .server } }

  /// Where a job went, to find it again after the app closes.
  func place(of run: any AgentRunning) -> RunRecord.Place {
    guard let t = settings.code.targets.first(where: { t in client(for: t).map { isOn(run, t, $0) } == true }) else { return .agent }
    return .target(t.id)
  }

  enum Cowork {
    case started(any AgentRunning, target: String)
    /// Why not, in words for the wearer. Nil when they have no Mac connected.
    case unavailable(String?)
  }

  /// Opens a Cowork session on the first of their computers that can right now.
  func startCowork(_ message: String) async -> Cowork {
    let own = settings.code.targets.filter { $0.backend == .server }
    var why: String?
    for t in own.filter({ $0.id == settings.code.active?.id }) + own.filter({ $0.id != settings.code.active?.id }) {
      guard let e = engine(for: t) else { continue }
      if let c = client(for: t), !(await c.awake(within: 2)) { why = "Your Mac is asleep"; continue }
      do { return .started(try await e.start(message, at: .cowork), target: t.id) } catch {
        let e = error as? CodeModeError, said = e?.description ?? ""
        // A cloud VM has no Claude app. That's not a problem with the Mac.
        if !said.hasPrefix("Cowork needs") { why = e?.status == 409 ? said : "Your Mac isn't answering" }
      }
    }
    return .unavailable(why)
  }

  var codePanel: CodePanel? {
    guard codeReady, let active = settings.code.active else { return nil }
    return CodePanel(
      label: active.name,
      sessions: codeSessions.map { CodeRow(id: $0.id, title: $0.title, detail: Self.detail(of: $0), state: $0.state, answerThere: $0.state == .needs && [.open, .background].contains($0.origin), watchOnly: $0.origin == .open, cut: $0.cut) },
      only: choosing?.ids,
      targets: settings.code.targets.map { t in
        TargetRow(id: t.id, name: t.name, detail: detail(of: t), active: t.id == active.id, kind: Self.kind(of: t))
      },
      offline: online[active.id] == false)
  }

  /// "shop-api · Running the tests"
  static func detail(of s: CodeSession) -> String {
    [s.project, s.note ?? (s.state == .working ? "Working" : s.state == .done && s.origin == .terminal ? "Open in your terminal" : s.state == .done && s.origin == .project ? "Finished in its Project" : ago(s.lastModified))]
      .filter { !$0.isEmpty }.joined(separator: " · ")
  }

  func detail(of t: CodeTarget) -> String {
    switch t.backend {
    case .agent: t.ownAgent.map { "Your agent: \($0.name)" } ?? t.repos.prefix(3).map { shortName($0) }.joined(separator: ", ")
    case .server: online[t.id] == false ? (t.needsTailscale ? "Not answering. Is it awake, and is Tailscale on?" : "Not answering. It may be asleep") : online[t.id] == true ? "Your Claude Code, online" : "Your Claude Code"
    }
  }

  // MARK: Setup

  /// Saves a destination and makes it the active one. Tokens go to the Keychain; empty leaves a saved one as it is.
  func saveTarget(_ t: CodeTarget, githubToken: String = "", serverToken: String = "") {
    let gh = githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
    let st = serverToken.trimmingCharacters(in: .whitespacesAndNewlines)
    if !gh.isEmpty { KeyStore.save(gh, .github) }
    if !st.isEmpty { KeyStore.save(st, .codeServer(t.id)) }
    settings.code.save(t)
    settings.code.activeId = t.id
    // The token may have changed even when nothing else did.
    rebuildEngines()
    followAlerts(restart: t.id)
    refreshCodeSessions()
    scheduleRender()
  }

  func removeTarget(_ id: String) {
    dropMemoryCopy(on: id)
    KeyStore.delete(.codeServer(id))
    // What this app made for it in the account goes too: the agent, its workspace, and the vault with the GitHub token.
    clean(madeFor(target: id))
    UserDefaults.standard.removeObject(forKey: Self.setupKey(id))
    settings.code.remove(id)
    if !settings.code.targets.contains(where: { $0.backend == .agent }) { KeyStore.delete(.github) }
    alerts.removeAll { $0.targetId == id }
    onBell { $0.forget { if case .alert(_, _, let on) = $0.source { on == id } else { false } } }
    forgetProjects(on: id)
    online[id] = nil
    stopWaiting(for: id)
    reportsGoOn()
    codeSessions = []
    refreshCodeSessions()
    if !codeReady, screen == .code || screen == .destinations { screen = .home }
  }

  var hasGitHubToken: Bool { KeyStore.load(.github) != nil }
  func hasServerToken(_ id: String) -> Bool { KeyStore.load(.codeServer(id)) != nil }

  /// Checks a Claude Code server before saving. Returns nil on success, or what went wrong.
  func testCodeServer(_ t: CodeTarget, token: String) async -> String? {
    guard let token = token.isEmpty ? KeyStore.load(.codeServer(t.id)) : token,
          let client = CodeServerClient(url: t.serverURL, token: token, tunnel: t.tunnel) else { return "Enter the server address and pairing token." }
    do {
      _ = try await CodeServerEngine(client: client, autoApprove: false).sessions()
      return nil
    } catch {
      return String(describing: error)
    }
  }

  /// Connects the computer from a scanned QR code, after the wearer said yes. Returns what went wrong, if anything.
  func acceptPairing(_ link: PairingLink) async -> String? {
    // Pairing the same computer again updates it.
    let macs = settings.code.targets.filter { $0.backend == .server }, known = macs.first { $0.serverURL == link.url } ?? macs.first { $0.isAt(link.url) }
    let t = CodeTarget(id: known?.id ?? UUID().uuidString, name: link.name, backend: .server, serverURL: link.url, tunnel: link.tunnel)
    if let problem = await testCodeServer(t, token: link.token) { return problem }
    saveTarget(t, serverToken: link.token)
    for r in runs where r.place == .target(t.id) { findComputer(r) }
    pairing = nil
    return nil
  }

  /// Switches where code goes. It stays there until the next switch.
  func useTarget(_ id: String) {
    settings.code.activeId = id
    codeSessions = []
    Self.haptic(.success)
    show(.code)
  }

  func refreshCodeSessions() {
    guard let engine = codeEngine else { codeSessions = []; return }
    let target = settings.code.active?.id
    // A sleeping computer won't answer, and requests that wait for it would keep the check whether it's back from getting out.
    if let target, online[target] == false { return }
    Task { @MainActor in
      // A dropped connection isn't an empty board.
      guard let list = try? await engine.sessions(), settings.code.active?.id == target, codeSessions != list else { return }
      codeSessions = list
    }
    guard let active = settings.code.active, active.backend == .server, let client = client(for: active) else { codeProjects = []; return }
    Task { @MainActor in
      if let names = try? await client.projects(), settings.code.active?.id == target, codeProjects != names { codeProjects = names }
    }
  }

  /// Keeps the board true for as long as it's on the glasses.
  func watchBoard() {
    guard boardWatch == nil else { return }
    boardWatch = Task { @MainActor [weak self] in
      while let self, self.screen == .code || self.screen == .listening && self.before == .code {
        self.refreshCodeSessions()
        try? await Task.sleep(for: .seconds(5))
        if Task.isCancelled { break }
      }
      self?.boardWatch = nil
    }
  }

  // MARK: Many at once

  /// Opens a session from the board, to read what it said and talk to it.
  func openSession(_ id: String) {
    // It was only just sent, so what there is to see is that it's on its way.
    if let new = starting.first(where: { $0.id == id }) {
      behind.removeAll { $0.id == id }
      sending = new
      return show(.starting)
    }
    if task(id) != nil { return show(.plan(id)) }
    // They were asked which one, so what they said goes there.
    if let c = choosing {
      choosing = nil
      if let task = c.task { return tellSession(id, task) }
    }
    if let r = runs.first(where: { $0.id == id }) {
      show(GlassesScreens.screen(for: summary(of: r)))
      return suggest(r)
    }
    guard let s = codeSessions.first(where: { $0.id == id }), let engine = codeEngine, let target = settings.code.active?.id else { return }
    let title = s.project.isEmpty ? s.title : "\(s.project): \(s.title)"
    screen = .code
    open(title, on: target) { try await engine.follow(id, title: title) }
  }

  /// The next one that needs them, after the one they're on.
  func nextSession() {
    let on = screen == .listening ? before : screen, spot = on.projectView?.spot
    let sessions = GlassesScreens.board(snapshot).filter { $0.state == .needs }.map(\.id)
    // A Project's thread that works on this computer can be both.
    let threads = boards.flatMap { b in b.waiting.filter { t in t.session.map { !sessions.contains($0) } ?? true }.map { ProjectSpot(b.id, $0.id) } }
    let needing: [(id: String, spot: ProjectSpot?)] = sessions.map { ($0, nil) } + threads.map { ("\($0.project)/\($0.thread)", $0) }
    let here = on.runId ?? on.planId ?? spot.map { "\($0.project)/\($0.thread)" }, after = needing.firstIndex { $0.id == here }.map { $0 + 1 } ?? 0
    if let next = (needing[after...] + needing[..<after]).first(where: { $0.id != here }) {
      if let s = next.spot { openThread(s) } else { openSession(next.id) }
      return
    }
    show(spot.map { .projects(.one($0.project)) } ?? .code)
    hint = needing.isEmpty ? "Nothing needs you right now." : "That's the only one that needs you."
  }

  /// Says something to one session, by name.
  func tellSession(_ id: String, _ text: String, titled: String? = nil) {
    // It isn't running yet, so this is about its plan.
    if task(id) != nil {
      show(.plan(id))
      return follow(.change(text), id)
    }
    let run = runs.first { $0.id == id }, listed = codeSessions.first { $0.id == id }
    // It has finished, so this is a new task. That's planned first, and then goes on in the same session.
    if !isDemo, let row = onBoard.first(where: { $0.id == id }), [.done, .earlier].contains(row.state) {
      // One in Cowork that began here can still be told something. Any other says that it goes on in the Claude app.
      if let s = listed, s.takesTasks || s.origin == .cowork && run != nil { return startCode(text, project: s.project.isEmpty ? nil : s.project, session: s, titled: titled) }
      // It's somewhere else than where code goes now, or its place has no list.
      if listed == nil, let run, case .target(let on)? = run.place, !VoiceRouter.onlyAsks(text) {
        if let over = overToday, usesKey(run) { return tell(text, over) }
        let project = self.project(of: id, titled: run.title)
        return plan(text, as: .code, project: project.isEmpty ? nil : project, session: id, on: on, titled: titled)
      }
    }
    if let r = run {
      if handing { r.handed = true; handing = false }
      return submit(text, intent: .followUp(runId: id), titled: titled)
    }
    if let listed { pickUp(listed, with: text, titled: titled) }
  }

  /// Every session on the board, also while the glasses show only the few they were asked about.
  var onBoard: [CodeRow] {
    var s = snapshot
    s.code?.only = nil
    return GlassesScreens.board(s)
  }

  /// The project a session is in. For one that's somewhere else than where code goes now, only its title says: "shop-api: Speed up search".
  func project(of id: String, titled title: String) -> String {
    codeSessions.first { $0.id == id }?.project ?? splitTitle(title).project ?? ""
  }

  func stopSession(_ id: String) {
    if task(id) != nil { show(.plan(id)); return drop(id) }
    if runs.contains(where: { $0.id == id }) { stop(runId: id); return show(.run(id)) }
    guard let s = codeSessions.first(where: { $0.id == id }), let engine = codeEngine, let target = settings.code.active?.id else { return }
    guard s.busy else { show(.code); hint = "“\(titleFor(s.title))” isn't working on anything."; return }
    open(s.title, on: target) {
      let run = try await engine.follow(id, title: s.title)
      await run.interrupt()
      return run
    }
  }

  // MARK: Running

  /// The open sessions Chat can point at, the ones used last first.
  var pointable: [CodeSession] {
    Array(codeSessions.filter { $0.inPlay && ![.cloud, .cowork].contains($0.origin) }.sorted { $0.lastModified > $1.lastModified }.prefix(12))
  }

  /// Something said out loud goes to the terminal that's open in the project they named, or starts a new session there.
  /// When they didn't name one, Chat works out where it belongs, unless it's `choosing` no more. `seeing` is the job on the display.
  func say(_ task: String, cloud: Bool, project given: String? = nil, choosing: Bool = true, seeing: String? = nil, titled: String? = nil) {
    guard !cloud, canHandOver, let engine = codeEngine else { return startCode(task, cloud: cloud, titled: titled) }
    let names = codeProjects.map(\.name), project = given ?? VoiceRouter.project(in: task, names)
    if project == nil, choosing, !names.isEmpty { return ask(task, forCode: true, seeing: seeing, titled: titled) }
    sending = Sending(title: titled ?? Self.brief(task), project: project, handed: handing)
    screen = .starting
    hint = nil
    Task { @MainActor in
      if let list = try? await engine.sessions() { codeSessions = list }
      let open = project.map { p in openTerminal(for: "in the \(p) project, \(task)", in: codeSessions, projects: [p] + names) } ?? openTerminal(for: task, in: codeSessions, projects: names)
      // One that's working hears it right away. For one that's finished it's a new task.
      if let open, open.state == .working || open.state == .needs { return pickUp(open, with: task, titled: titled) }
      startCode(task, project: project, session: open, titled: titled)
    }
  }

  /// Chat found where it goes.
  func passOn(_ r: HandOver.Request, said: String, listed: [CodeSession], titled: String? = nil) {
    // A longer one goes word for word.
    let task = r.task.isEmpty || titled != nil || said.split(separator: " ").count > Self.long ? said : r.task
    switch r.place {
    // One that's working hears it right away. For one that's finished it's a new task.
    case .session(let n) where listed.indices.contains(n - 1) && listed[n - 1].origin != .open:
      let s = listed[n - 1]
      if s.state == .done || s.state == .earlier { startCode(task, project: s.project.isEmpty ? nil : s.project, session: s, titled: titled) } else { tellSession(s.id, task, titled: titled) }
    // One that's open on the computer can only be watched, and its screen says so.
    case .session(let n) where listed.indices.contains(n - 1), .show(let n) where listed.indices.contains(n - 1): openSession(listed[n - 1].id)
    case .project(let name):
      let names = codeProjects.map(\.name)
      say(task, cloud: false, project: names.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? VoiceRouter.nearest(name, names), choosing: false, titled: titled)
    case .session, .show, .anywhere: startCode(task, titled: titled)
    }
  }

  /// A task for Claude Code. It's planned first, unless they're only asking something, like what's left to do.
  func startCode(_ task: String, cloud: Bool = false, project: String? = nil, session: CodeSession? = nil, titled: String? = nil) {
    guard codeReady || !cloud && !settings.code.targets.isEmpty else {
      settle(starting.first { $0.title == titled ?? Self.brief(task) })
      return failed(task, "Set up Code mode in the app first.", again: nil)
    }
    if isDemo || !cloud && VoiceRouter.onlyAsks(task) && codeReady && online[settings.code.active?.id ?? ""] != false {
      return startNow(task, project: project, session: session, titled: titled)
    }
    let known = project ?? session.flatMap { $0.project.isEmpty ? nil : $0.project }
    plan(task, as: .code, project: known, session: session?.id, place: cloud ? .remote : nil, titled: titled)
  }

  /// Right away, where code runs now.
  func startNow(_ task: String, project: String? = nil, session: CodeSession? = nil, titled: String? = nil, quietly: Bool = false) {
    if let session { return pickUp(session, with: task, titled: titled, quietly: quietly) }
    guard let target = settings.code.active, let engine = codeEngine else { return }
    if target.backend == .agent, let over = overToday { settle(starting.first { $0.title == titled ?? Self.brief(task) }); return tell(task, over) }
    open(task, on: target.id, sending: Sending(title: titled ?? Self.brief(task), project: project), quietly: quietly) { try await engine.start(task, project: project, title: titled) }
  }

  /// Sends a message into one of your existing Claude Code sessions, like the terminal you left open.
  func pickUp(_ session: CodeSession, with text: String, titled: String? = nil, quietly: Bool = false) {
    guard let engine = codeEngine, let target = settings.code.active?.id else { return }
    open(text, on: target, sending: Sending(title: titled ?? Self.brief(text), project: session.project.isEmpty ? nil : session.project), quietly: quietly) { try await engine.resume(session, with: text) }
  }

  /// Brings up a session. `sent` is what it was just told; without that, it's only being looked at.
  /// `plan` is the task they said yes to, which goes back to its plan if this doesn't work. `quietly` leaves the display alone.
  func open(_ task: String, on target: String, sending sent: Sending? = nil, plan: String? = nil, quietly: Bool = false, _ start: @escaping @Sendable () async throws -> any AgentRunning) {
    let on: GlassesScreen = sent == nil ? .code : .starting
    var mark = sent
    if let sent, let already = starting.first(where: { $0.title == sent.title }) {
      // They pressed Stop, or went on to something else, while it was looking for the right place.
      if already.stop {
        let inView = settle(already).inView
        if let plan { return didntStart(plan, CancellationError(), inView: inView, stopped: true) }
        hint = "Stopped before it began."
        return
      }
      mark?.since = already.since
      mark?.handed = already.handed || handing
      if sending?.since == already.since { sending = mark } else if let mark, let i = behind.firstIndex(where: { $0.since == mark.since }) { behind[i] = mark }
    } else {
      mark?.handed = sent?.handed == true || handing
      if quietly { behind += mark.map { [$0] } ?? [] } else {
        screen = on
        hint = nil
        if let mark { sending = mark }
      }
    }
    if sent != nil { handing = false }
    let mine = epoch, handed = mark?.handed == true
    finishing { [self] in
      do {
        let run = try await start()
        guard epoch == mine else { return }
        // Talking to a session that's already on screen continues it.
        let old = runs.firstIndex(where: { $0.id == run.id }).map { runs.remove(at: $0) }
        let m = RunModel(run: run, mode: .code, place: .target(target))
        // An agent's job stays on the list under Agents.
        m.handed = old.map { $0.handed || !$0.isCode } == true || handed
        m.feed.contact = Date()
        m.ours = sent != nil
        m.asked = sent?.title
        m.sent = mark?.since
        if sent == nil { m.feed.phaseLabel = "Opening it" }
        if let plan { putAwayPlan(plan) }
        runs.insert(m, at: 0)
        let was = settle(mark)
        if was.stop { await run.interrupt() }
        // What it needs comes up as its own card now.
        let had = alerts.filter { $0.attention.sessionId == run.id }
        if sent == nil { m.told = Set(had.compactMap(\.attention.requestId)) }
        alerts.removeAll { $0.attention.sessionId == run.id }
        for a in had { notifier.clear(kind: "alert", id: a.id) }
        if mark == nil ? screen == on : was.inView { screen = .run(m.id) }
        follow(m)
        refreshCodeSessions()
      } catch {
        guard epoch == mine else { return }
        let was = settle(mark), inView = was.inView
        if let plan { return didntStart(plan, error, inView: inView, stopped: was.stop) }
        let why = "Couldn't start Claude Code: \((error as? ClaudeAPIError)?.description ?? String(describing: error))"
        // They only wanted to look at it, and that was a while ago.
        if sent == nil, screen != on { hint = why; return }
        let paid = settings.code.targets.contains { $0.id == target && $0.backend == .agent }
        couldnt(task, why, askedFrom: mark == nil || inView ? on : nil, mode: .code, paid: paid) { [weak self] in self?.open(task, on: target, sending: sent.map { Sending(title: $0.title, project: $0.project, handed: handed) }, quietly: $0, start) }
      }
    }
  }

  // MARK: While it works

  /// What they asked for, as it stands above its steps.
  static func brief(_ said: String) -> String {
    let s = GlassesScreens.head(said.replacingOccurrences(of: "\n", with: " "), 90)
    return s.prefix(1).uppercased() + s.dropFirst()
  }

  func summary(of r: RunModel) -> RunSummary {
    var s = RunSummary(id: r.id, title: r.title, feed: r.feed, mode: r.mode, onComputer: r.detailed && !r.isCode, asked: r.asked, sent: r.sent, patient: r.patient,
                       handed: r.handed, fresh: r.fresh, ended: r.ended, files: r.files.map(\.name))
    // The other line to that computer broke too, and nothing has come over this one for a bit.
    if case .target(let id)? = r.place, online[id] == false, r.feed.contact.map({ Date().timeIntervalSince($0) > 15 }) == true { s.unreachable = true }
    return s
  }

  /// Draws what's new about a job, when it's worth a new picture. Words that keep coming in aren't.
  func draw(_ e: HudEvent, of model: RunModel) {
    guard shows(e, of: model) else { return }
    guard holdsStill else { return scheduleRender() }
    guard screen.runId == model.id, let lag = model.feed.lag else { return drawNews() }
    let most = max(model.mostLag ?? lag, lag), first = justOpened(model) && !(model.feed.steps.isEmpty && model.feed.plan.isEmpty)
    model.mostLag = most
    if !first { drawNews() }
    // A session that's opened, or back after a break, tells all of its past at once: more than a few seconds of it since the last picture. The first
    // of that may be up now, so where it is today has to follow.
    guard first || most - lag > 5 else { return }
    // On a page that was just opened, what's up next is right behind, and longer so while it's still in its past. It's never later than other news.
    let left = Duration.seconds(1.5) - (ContinuousClock.now - newsDrawn), quiet = Duration.milliseconds(first && model.feed.isCurrent ? 200 : 500)
    pastWaiting?.cancel()
    pastWaiting = Task { @MainActor [weak self] in
      try? await Task.sleep(for: first ? max(.zero, min(quiet, left)) : quiet)
      guard let self, !Task.isCancelled else { return }
      guard first, justOpened(model) else { return drawSoon() }
      pageOpened = nil
      scheduleRender()
    }
  }

  /// Its session is only being told, so there's nothing to read on its page yet, and no light they've moved. What it's doing comes up as soon as
  /// that's in, once. Not for one they just gave something to do: its first steps are quick, and share a picture.
  private func justOpened(_ model: RunModel) -> Bool {
    guard pageOpened == model.id, screen == .run(model.id), model.sent == nil, let followed = model.followed else { return false }
    return ContinuousClock.now - screenSince < .seconds(3) && Date().timeIntervalSince(followed) < 3
  }

  /// News that comes in quick succession shares a picture, like a first step that's over right away.
  func drawSoon() {
    let left = .seconds(1.5) - (ContinuousClock.now - newsDrawn)
    guard left > .zero else { return scheduleRender() }
    guard newsWaiting == nil else { return }
    newsWaiting = Task { @MainActor [weak self] in
      try? await Task.sleep(for: left)
      if !Task.isCancelled { self?.scheduleRender() }
    }
  }

  /// There's news here all the time, and a button they want to get to.
  var holdsStill: Bool { GlassesScreens.isList(screen) || GlassesScreens.atWork(snapshot) != nil }

  private func shows(_ e: HudEvent, of model: RunModel) -> Bool {
    guard model.detailed else { return true }
    let on = screen.runId == model.id, listed = GlassesScreens.isList(screen)
    switch e {
    case .approval, .question, .resolved: return true
    case .text, .thinking, .heard, .said, .spent:
      if case .said = e, screen == .desktop(model.id) { return true }
      return (on || listed) && model.drawn != summary(of: model).state(at: Date())
    case .next: return on && model.feed.done
    default: return on || listed
    }
  }

  /// The clocks move every ten seconds on a job's own screen, and its steps with them, and every minute on Home. More often would get in the way
  /// of the buttons.
  func updateClock() {
    let every: Double? = switch screen {
    case .run(let id), .desktop(let id): runs.first { $0.id == id }.flatMap { $0.detailed && $0.feed.isBusy && !$0.feed.needsYou ? 10 : nil }
    case .starting: 10
    case .plan(let id): task(id)?.isThinking == true ? 10 : nil
    case .home, .agents: runs.contains { $0.detailed && $0.feed.isBusy && !$0.feed.needsYou } ? 60 : nil
    default: nil
    }
    guard every != clockEvery else { return }
    clock?.cancel()
    clockEvery = every
    guard let every else { return }
    clock = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        // Any other picture has the time and the steps right too, so it counts from the last one.
        guard let drawn = self?.newsDrawn else { return }
        let left = .seconds(every) - (ContinuousClock.now - drawn)
        try? await Task.sleep(for: max(left, .seconds(1)))
        guard let self, !Task.isCancelled else { return }
        if ContinuousClock.now - self.newsDrawn >= .seconds(every) { self.scheduleRender() }
      }
    }
  }

  func keepWaiting(_ id: String) {
    runs.first { $0.id == id }?.patient = true
    scheduleRender()
  }

  /// Tries the computer again now, instead of when its turn comes.
  func reach(_ id: String) {
    guard let r = runs.first(where: { $0.id == id }) else { return }
    glasses.log.notice("Pressed Try again")
    hint = "Trying again…"
    if case .target(let t)? = r.place { followAlerts(restart: t) }
    Task { @MainActor in
      await r.run.reconnect()
      try? await Task.sleep(for: .seconds(6))
      if hint == "Trying again…" { hint = "Still no answer. I'll keep trying." }
    }
  }

  /// The same, from the list on the iPhone.
  func stopStarting(_ s: Sending) {
    if sending?.since == s.since { sending?.stop = true } else if let i = behind.firstIndex(where: { $0.since == s.since }) { behind[i].stop = true }
  }

  /// Stop, before there was anything to stop.
  func stopSending() {
    glasses.log.notice("Pressed Stop while it was starting")
    sending?.stop = true
    show(.home)
    hint = Self.stopping
  }

  // MARK: What next?

  /// A finished job on the display that didn't say what could come next: Claude thinks of a few things.
  func suggest(_ r: RunModel) {
    guard r.detailed, r.feed.done, r.feed.error == nil, r.feed.ideas.isEmpty, r.feed.stopReason != "interrupted" else { return }
    let ended = r.feed.ended
    Task { @MainActor in
      // Claude Code's own suggestion comes a few seconds after the result.
      try? await Task.sleep(for: .seconds(r.ours ? 5 : 0.7))
      guard screen == .run(r.id), r.feed.done, r.feed.ideas.isEmpty, r.feed.ended == ended, GlassesScreens.can(summary(of: r), snapshot) else { return }
      let ideas = await r.run.suggestions()
      guard !ideas.isEmpty, r.feed.done, r.feed.ideas.isEmpty, r.feed.ended == ended else { return }
      r.feed.apply(.next(ideas))
      r.ideasAt = .now
      if screen.runId == r.id { scheduleRender() }
    }
  }

  /// Sends the suggestion that was on the display, word for word.
  func doIdea(_ id: String, _ idea: String, spoken: Bool = false) {
    guard let r = runs.first(where: { $0.id == id }), r.feed.done, r.feed.ideas.contains(idea) else { return }
    // It had only just appeared, so the pinch was for what was there before it.
    let since = max(r.ideasAt, screenSince)
    guard spoken || ContinuousClock.now - since > .seconds(1) else { return glasses.log.notice("A pinch came too soon for a suggestion") }
    glasses.log.notice("Doing a suggestion")
    submit(idea, intent: .followUp(runId: id))
  }

  /// A task for Claude Code that was said on its own: to the project it names, or Chat finds the right one.
  func sendTask(_ task: String, project: String? = nil, titled: String? = nil) {
    let names = codeProjects.map(\.name)
    let named = project.flatMap { p in names.first { $0.caseInsensitiveCompare(p) == .orderedSame } } ?? VoiceRouter.project(in: task, names)
    guard named == nil, canHandOver, !names.isEmpty else { return startCode(task, project: named, titled: titled) }
    ask(task, forCode: true, titled: titled)
  }

  // MARK: Alerts

  /// Listens to every connected computer, so a terminal left open can reach the wearer.
  func followAlerts(restart: String? = nil) {
    let servers = settings.code.targets.filter { $0.backend == .server }
    for (id, task) in alertTasks where id == restart || !servers.contains(where: { $0.id == id }) {
      task.cancel()
      alertTasks[id] = nil
    }
    for t in servers where alertTasks[t.id] == nil {
      guard let client = client(for: t) else { continue }
      let id = t.id
      alertTasks[id] = Task { @MainActor [weak self] in
        for await a in client.alerts() {
          guard let self, !Task.isCancelled else { return }
          self.received(a, from: id)
        }
      }
    }
  }

  private func received(_ a: CodeAlert, from target: String) {
    switch a {
    case .online(let on):
      if online[target] != on { online[target] = on }
      if on { loadProjects(target); refreshCodeSessions(); syncMemory(with: target); woke(target); reportsGoOn(fresh: true) }
    case .memory: syncMemory(with: target)
    case .board(let id): projectChanged(id, on: target)
    case .boards: loadProjects(target)
    case .cleared(let id):
      refreshCodeSessions()
      // They've looked at it there.
      onBell { $0.open { if case .alert(id, _, _) = $0.source { !$0.needsYou } else { false } } }
      notifier.clear(kind: "alert", id: id)
      guard alerts.contains(where: { $0.id == id }) else { return }
      let shown = screen == .alert && alerts.first?.id == id
      alerts.removeAll { $0.id == id }
      // Any other comes up by itself, unless they've put it off.
      if shown {
        let wasRound = round != nil
        later(byItself: true)
        if !wasRound { hint = "That one was settled." }
      }
    case .needsYou(let x):
      refreshCodeSessions()
      // A session that's open here already shows its own cards.
      // One that belongs to a project says what it's done there, next to its threads.
      if x.kind == .finished || x.kind == .waiting, everyBoard.contains(where: { $0.threads.contains { $0.session == x.sessionId } }) { return }
      guard !runs.contains(where: { $0.id == x.sessionId }), !alerts.contains(where: { $0.id == x.id }) else { return }
      let item = AlertItem(targetId: target, attention: x)
      // Its computer tells it again whenever the app connects.
      let known = self.notice(of: item).id
      if x.kind == .finished && notices[known] != nil || notices.isDismissed(known) { return }
      // Things that block come before one that only waits. One that's finished is news, and only on the bell.
      let urgent = x.kind == .approval || x.kind == .question, news = x.kind == .finished
      // One that's being read keeps its place, so an answer never lands on a newer one.
      let reading = screen == .alert || screen == .listening && before == .alert
      if urgent { alerts.insert(item, at: reading ? min(1, alerts.count) : 0) } else if !news { alerts.append(item) }
      // It asks the same again, so what they said didn't get there.
      onBell { $0.reopen { $0.source == self.notice(of: item).source } }
      let free = self.free && alerts.first?.id == x.id
      raised = nil
      approvalsRaised += 1
      Self.haptic(urgent ? .warning : .success)
      if !news, let early = pendingReplies.removeValue(forKey: x.id), Date().timeIntervalSince(early.at) < 120 { return reply(early.reply, to: item) }
      let notice = x.kind == .approval ? approvalNotice(x.text) : x.text
      notifier.post(kind: "alert", id: x.id, request: x.requestId ?? "", category: x.kind == .approval ? "approval" : urgent ? "question" : "done", banner: !news && (unseen || deaf && !free),
                    title: x.headline, subtitle: [x.project, x.title].filter { !$0.isEmpty }.joined(separator: ": "), body: notice)
      // One that only finished was started somewhere else, so it's shown and not said.
      let name = x.project.isEmpty ? x.title : x.project
      let words: [String] = switch x.kind {
      case .approval: Spoken.needsOK(name, approvalAction((x.tool ?? "bash").lowercased()))
      case .question: Spoken.question(name, x.text, choices: false)
      case .waiting: Spoken.waiting(name)
      case .finished: []
      }
      announce(words) { [weak self] in self?.alerts.contains { $0.id == x.id } == true }
      if free { cardComes(); screen = .alert }
      updateNotices(new: news ? [self.notice(of: item)] : [])
      // They tapped its notification before it had loaded.
      if news, let early = pendingReplies.removeValue(forKey: x.id), Date().timeIntervalSince(early.at) < 120 { openNotice(self.notice(of: item).id, elsewhere: true) }
    }
  }

  /// Allow or Deny on the spot, or open its session to talk to it. Only ever the one that was on the display.
  func settleAlert(_ id: String, allow: Bool?) {
    if let a = alerts.first(where: { $0.id == id }) { return settle(a, allow: allow) }
    later(byItself: true)
    hint = "That one was already settled."
  }

  /// `quietly` from the list on the iPhone: the glasses stay where they are.
  func settle(_ item: AlertItem, allow: Bool?, saying text: String? = nil, quietly: Bool = false) {
    let a = item.attention, source = self.notice(of: item).source
    guard let t = settings.code.targets.first(where: { $0.id == item.targetId }), let engine = engine(for: t) else { return }
    let up = screen == .alert && alerts.first?.id == item.id
    settled(source, allow.map { $0 ? "You allowed it" : "You said no" } ?? text.map(Self.youSaid) ?? "You opened it")
    alerts.removeAll { $0.id == item.id }
    notifier.clear(kind: "alert", id: a.id)
    // From the bell, a yes, a no or an answer goes on to the next one right away.
    let goesOn = allow != nil || text != nil, moved = goesOn && round != nil || quietly
    if goesOn, up, round != nil { goOnFromBell(allow.map { $0 ? "Allowed." : "Denied." } ?? "Answered.") } else if quietly, up { later(byItself: true) }
    let from = screen
    finishing { [self] in
      guard let run = try? await engine.follow(a.sessionId, title: a.title) else {
        // Don't let it look answered when it wasn't.
        if !alerts.contains(where: { $0.id == item.id }) { alerts.insert(item, at: screen == .alert ? min(1, alerts.count) : 0) }
        let why = "\(t.name) isn't answering. Try again."
        unsettled(source, why)
        hint = why
        return
      }
      let m = RunModel(run: run, mode: .code, title: a.project.isEmpty ? a.title : "\(a.project): \(a.title)", place: .target(t.id))
      m.feed.contact = Date()
      m.ours = text != nil
      m.asked = text.map(Self.brief)
      m.words = text
      m.sent = text == nil ? nil : Date()
      if allow == nil, text == nil { m.told = Set(([item] + alerts.filter { $0.attention.sessionId == a.sessionId }).compactMap(\.attention.requestId)) }
      m.feed.phaseLabel = "Opening it"
      if !runs.contains(where: { $0.id == m.id }) {
        runs.insert(m, at: 0)
        follow(m)
      }
      if a.kind == .approval, let allow, let request = a.requestId { await run.decide(request, allow: allow) }
      else if let text, let request = a.requestId { await run.answer(request, with: text) }
      else if let text { await run.send(text) }
      // They've gone on to something else while it was being sent.
      guard !moved, screen == from || screen == .home || screen == .alert else { return }
      guard assisting == nil else { return show(.assistant) }
      if allow != nil, beforeCard == .chat { return later(byItself: true) }
      // Questions arrive with the session's events and open their own card.
      if allow == nil, text == nil, a.requestId == nil {
        screen = .run(m.id)
        // One that's waiting at the computer has something to read, not to hear.
        if a.kind != .waiting { listen(.followUp(runId: m.id)) }
      } else if screen != .question(m.id) { screen = .run(m.id) }
    }
  }

  func wireNotifications() {
    notifier.start()
    notifier.onReply = { [weak self] kind, id, request, reply in
      guard let self else { return }
      switch kind {
      case "reminder": self.answerReminder(id, reply)
      case "assistant": self.show(self.assisting == nil ? .home : .assistant)
      case "answer": self.showLast()
      case "memory": self.memoryOpen = true
      case "project": await self.answerProject(id, request, reply)
      case "feedback":
        guard case .say(let text) = reply, !text.isEmpty else { self.feedbackOpen = true; return }
        // Only for the question that was in the notification.
        if let r = self.report(id), r.stage == .asking, String(r.turn) == request { self.typed(text, about: r) } else { self.feedbackOpen = true }
      case "plan":
        guard let t = self.task(id) else { return self.show(.agents) }
        self.show(.plan(id))
        // Only for what the notification was about.
        self.planWhenAsked = Int(request).map { (id: id, turn: $0) }
        guard case .say(let text) = reply else { return }
        if String(t.turn) == request { self.submit(text, intent: .plan(id)) } else { self.hint = "That changed since you were asked, so I didn't use your answer. Have a look." }
      case "alert":
        if let item = self.alerts.first(where: { $0.id == id }) { self.reply(reply, to: item) }
        // One that finished is only on the bell.
        else if let n = self.notices.all.first(where: { $0.id == "alert/\(id)" }), !n.needsYou { self.openNotice(n.id, elsewhere: true) }
        else { await self.hold(reply, for: id) }
      case "run":
        guard let run = self.runs.first(where: { $0.id == id }) else { return }
        // iOS may have closed the app since. The job is coming back, but what it asked for isn't here yet.
        if !request.isEmpty, !run.feed.needsYou, !run.feed.done { await self.hold(reply, for: request) } else { self.reply(reply, to: run, request: request) }
      default: break
      }
    }
  }

  /// Waits for what it's about to come back. iOS may pause the app as soon as this returns.
  private func hold(_ reply: Notifier.Reply, for key: String) async {
    pendingReplies[key] = (reply, Date())
    for _ in 0..<50 where pendingReplies[key] != nil { try? await Task.sleep(for: .milliseconds(500)) }
  }

  private func reply(_ r: Notifier.Reply, to item: AlertItem) {
    switch r {
    case .open: show(.alert)
    case .allow: settle(item, allow: true)
    case .deny: settle(item, allow: false)
    case .say(let t): settle(item, allow: nil, saying: t)
    }
  }
}
