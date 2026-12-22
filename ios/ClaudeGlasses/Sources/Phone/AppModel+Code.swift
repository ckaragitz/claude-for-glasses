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
      guard let key = KeyStore.load() else { return DemoCode(autoApprove: settings.autoApprove, backend: .agent) }
      let github = KeyStore.load(.github)
      guard t.ownAgent != nil || github != nil && !t.repos.isEmpty else { return nil }
      let saved = UserDefaults.standard.data(forKey: Self.setupKey(t.id)).flatMap { try? JSONDecoder().decode(CodeSetup.self, from: $0) }
      let setupKey = Self.setupKey(t.id)
      return CodeAgentEngine(config: ClaudeConfig(apiKey: key), settings: agentSettings, code: t, githubToken: github ?? "", setup: saved) { setup in
        UserDefaults.standard.set(try? JSONEncoder().encode(setup), forKey: setupKey)
      }
    case .server:
      // Your own Claude Code: runs on your Claude plan, no API key needed here.
      if t.serverURL == "demo" { return DemoCode(autoApprove: settings.autoApproveComputer, backend: .server) }
      return client(for: t).map { CodeServerEngine(client: $0, autoApprove: settings.autoApproveComputer) }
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
    return CodeServerClient(url: t.serverURL, token: token)
  }

  /// A computer of the wearer's own that's awake: the active one if it is, else any other.
  private var computer: CodeTarget? {
    let own = settings.code.targets.filter { $0.backend == .server && online[$0.id] != false }
    return own.first { $0.id == settings.code.active?.id } ?? own.first
  }

  /// Whether one of the wearer's computers could open Cowork sessions.
  var hasComputer: Bool { settings.code.targets.contains { $0.backend == .server } }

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
      if let c = client(for: t), !(await c.awake()) { why = "Your Mac is asleep"; continue }
      do { return .started(try await e.start(message, at: .cowork), target: t.id) } catch {
        let said = (error as? CodeModeError)?.description ?? ""
        // A cloud VM has no Claude app. That's not a problem with the Mac.
        if !said.hasPrefix("Cowork needs") { why = said.contains("locked") ? "Your Mac is locked" : "Your Mac isn't answering" }
      }
    }
    return .unavailable(why)
  }

  var codePanel: CodePanel? {
    guard codeReady, let active = settings.code.active else { return nil }
    return CodePanel(
      label: active.name,
      pickUp: codeSessions.filter { !$0.busy }.map { s in
        CodeRow(id: s.id, title: s.title,
                detail: [s.project, s.origin == .terminal ? "open in your terminal" : Self.ago(s.lastModified)].filter { !$0.isEmpty }.joined(separator: " · "),
                live: s.origin == .terminal)
      },
      targets: settings.code.targets.map { t in
        TargetRow(id: t.id, name: t.name, detail: detail(of: t), active: t.id == active.id, kind: Self.kind(of: t))
      },
      offline: online[active.id] == false)
  }

  func detail(of t: CodeTarget) -> String {
    switch t.backend {
    case .agent: t.ownAgent.map { "Your agent: \($0.name)" } ?? t.repos.prefix(3).map { shortName($0) }.joined(separator: ", ")
    case .server: online[t.id] == false ? "Not answering. It may be asleep" : online[t.id] == true ? "Your Claude Code, online" : "Your Claude Code"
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
    KeyStore.delete(.codeServer(id))
    // What this app made for it in the account goes too: the agent, its workspace, and the vault with the GitHub token.
    clean(madeFor(target: id))
    UserDefaults.standard.removeObject(forKey: Self.setupKey(id))
    settings.code.remove(id)
    if !settings.code.targets.contains(where: { $0.backend == .agent }) { KeyStore.delete(.github) }
    alerts.removeAll { $0.targetId == id }
    online[id] = nil
    codeSessions = []
    refreshCodeSessions()
    if !codeReady, screen == .code || screen == .destinations { screen = .home }
  }

  var hasGitHubToken: Bool { KeyStore.load(.github) != nil }
  func hasServerToken(_ id: String) -> Bool { KeyStore.load(.codeServer(id)) != nil }

  /// Checks a Claude Code server before saving. Returns nil on success, or what went wrong.
  func testCodeServer(_ t: CodeTarget, token: String) async -> String? {
    guard let token = token.isEmpty ? KeyStore.load(.codeServer(t.id)) : token,
          let client = CodeServerClient(url: t.serverURL, token: token) else { return "Enter the server address and pairing token." }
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
    let known = settings.code.targets.first { $0.backend == .server && $0.serverURL == link.url }
    let t = CodeTarget(id: known?.id ?? UUID().uuidString, name: link.name, backend: .server, serverURL: link.url)
    if let problem = await testCodeServer(t, token: link.token) { return problem }
    saveTarget(t, serverToken: link.token)
    pairing = nil
    return nil
  }

  /// Switches where code goes. It stays there until the next switch.
  func useTarget(_ id: String) {
    settings.code.activeId = id
    codeSessions = []
    Self.haptic(.success)
    show(.code)
    if let task = waitingTask {
      waitingTask = nil
      startCode(task)
    }
  }

  func refreshCodeSessions() {
    guard let engine = codeEngine else { codeSessions = []; return }
    let target = settings.code.active?.id
    Task { @MainActor in
      let list = (try? await engine.sessions()) ?? []
      if settings.code.active?.id == target { codeSessions = list }
    }
  }

  // MARK: Running

  /// Something said out loud goes to the terminal they left open, if there is one. Otherwise it's a new session.
  func say(_ task: String, cloud: Bool) {
    guard !cloud, settings.code.active?.backend == .server, let engine = codeEngine, online[settings.code.active?.id ?? ""] != false else {
      return startCode(task, cloud: cloud)
    }
    screen = .code
    Task { @MainActor in
      if let list = try? await engine.sessions() { codeSessions = list }
      if let s = openTerminal(for: task, in: codeSessions) { pickUp(s, with: task) } else { startCode(task) }
    }
  }

  func startCode(_ task: String, cloud: Bool = false) {
    // "In the cloud": a Claude Code cloud session through the wearer's computer, or the coding agent.
    let target = cloud ? computer ?? settings.code.targets.first { $0.backend == .agent } : settings.code.active
    guard let target, let engine = engine(for: target) else {
      return failed(task, "Set up Code mode in the app first.", again: nil)
    }
    if online[target.id] == false {
      // Don't lose the request: it goes out as soon as they pick somewhere else.
      waitingTask = task
      show(settings.code.targets.count > 1 ? .destinations : .code)
      return
    }
    let viaComputer = cloud && target.backend == .server
    open(task, on: target.id) { viaComputer ? try await engine.start(task, at: .cloud) : try await engine.start(task, project: nil) }
  }

  /// Sends a message into one of your existing Claude Code sessions, like the terminal you left open.
  func pickUp(_ session: CodeSession, with text: String) {
    guard let engine = codeEngine, let target = settings.code.active?.id else { return }
    open(text, on: target) { try await engine.resume(session, with: text) }
  }

  private func open(_ task: String, on target: String, _ start: @escaping @Sendable () async throws -> any AgentRunning) {
    screen = .code
    Task { @MainActor in
      do {
        let run = try await start()
        // Talking to a session that's already on screen continues it.
        if let i = runs.firstIndex(where: { $0.id == run.id }) { runs.remove(at: i) }
        let m = RunModel(run: run, mode: .code, place: .target(target))
        runs.insert(m, at: 0)
        alerts.removeAll { $0.attention.sessionId == run.id }
        screen = .run(m.id)
        follow(m)
        refreshCodeSessions()
      } catch {
        failed(task, "Couldn't start Claude Code: \((error as? ClaudeAPIError)?.description ?? String(describing: error))") { [weak self] in self?.open(task, on: target, start) }
      }
    }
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
      if on { refreshCodeSessions() }
    case .cleared(let id):
      guard alerts.contains(where: { $0.id == id }) else { return }
      let shown = screen == .alert && alerts.first?.id == id
      alerts.removeAll { $0.id == id }
      notifier.clear(kind: "alert", id: id)
      if shown { show(alerts.isEmpty ? .home : .alert) }
    case .needsYou(let x):
      // A session that's open here already shows its own cards.
      guard !runs.contains(where: { $0.id == x.sessionId }), !alerts.contains(where: { $0.id == x.id }) else { return }
      let item = AlertItem(targetId: target, attention: x)
      // Things that block come before things that are finished.
      let urgent = x.kind == .approval || x.kind == .question
      // One that's being read keeps its place, so an answer never lands on a newer one.
      let reading = screen == .alert || screen == .listening && before == .alert
      urgent ? alerts.insert(item, at: reading ? min(1, alerts.count) : 0) : alerts.append(item)
      approvalsRaised += 1
      Self.haptic(urgent ? .warning : .success)
      notifier.post(kind: "alert", id: x.id, request: x.requestId ?? "", category: x.kind == .approval ? "approval" : urgent ? "question" : "done",
                    title: x.headline, subtitle: [x.project, x.title].filter { !$0.isEmpty }.joined(separator: ": "), body: x.text)
      if canInterrupt, alerts.first?.id == x.id { screen = .alert }
    }
  }

  /// Allow or Deny on the spot, or open its session to talk to it. Only ever the one that was on the display.
  func settleAlert(_ id: String, allow: Bool?) {
    if let a = alerts.first(where: { $0.id == id }) { return settle(a, allow: allow) }
    show(alerts.isEmpty ? (assisting == nil ? .home : .assistant) : .alert)
    hint = "That one was already settled."
  }

  func settle(_ item: AlertItem, allow: Bool?, saying text: String? = nil) {
    let a = item.attention
    guard let t = settings.code.targets.first(where: { $0.id == item.targetId }), let engine = engine(for: t) else { return }
    alerts.removeAll { $0.id == item.id }
    notifier.clear(kind: "alert", id: a.id)
    Task { @MainActor in
      guard let run = try? await engine.follow(a.sessionId, title: a.title) else {
        // Don't let it look answered when it wasn't.
        if !alerts.contains(where: { $0.id == item.id }) { alerts.insert(item, at: 0) }
        hint = "\(t.name) isn't answering. Try again."
        return
      }
      let m = RunModel(run: run, mode: .code, title: a.project.isEmpty ? a.title : "\(a.project): \(a.title)", place: .target(t.id))
      if !runs.contains(where: { $0.id == m.id }) {
        runs.insert(m, at: 0)
        follow(m)
      }
      if a.kind == .approval, let allow, let request = a.requestId { await run.decide(request, allow: allow) }
      else if let text, let request = a.requestId { await run.answer(request, with: text) }
      else if let text { await run.send(text) }
      guard assisting == nil else { return show(.assistant) }
      // Questions arrive with the session's events and open their own card.
      if allow == nil, text == nil, a.requestId == nil { screen = .run(m.id); listen(.followUp(runId: m.id)) } else if screen != .question(m.id) { screen = .run(m.id) }
    }
  }

  func wireNotifications() {
    notifier.start()
    notifier.onReply = { [weak self] kind, id, request, reply in
      guard let self else { return }
      if kind == "reminder" { return self.answerReminder(id, reply) }
      if kind == "assistant" { return self.show(.assistant) }
      if kind == "alert" {
        guard let item = self.alerts.first(where: { $0.id == id }) else { return }
        switch reply {
        case .open: self.show(.alert)
        case .allow: self.settle(item, allow: true)
        case .deny: self.settle(item, allow: false)
        case .say(let t): self.settle(item, allow: nil, saying: t)
        }
      } else if let run = self.runs.first(where: { $0.id == id }) {
        switch reply {
        case .open: self.show(run.feed.approval != nil ? .approval(id) : run.feed.question != nil ? .question(id) : .run(id))
        // Only the request in the notification, in case a newer one has taken its place.
        case .allow: if run.feed.approval?.id == request { self.decide(runId: id, approvalId: request, allow: true) }
        case .deny: if run.feed.approval?.id == request { self.decide(runId: id, approvalId: request, allow: false) }
        case .say(let t): if run.feed.question?.id == request { self.answer(runId: id, questionId: request, with: t) }
        }
      }
    }
  }
}
