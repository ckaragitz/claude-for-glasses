import ClaudeKit
import Foundation

// The everyday things: reminders, memory by voice, the calendar, what it all costs, and jobs that
// outlive the app.
extension AppModel {
  // MARK: What Claude knows

  /// What goes along with a question: the time and who's asking, anything remembered that bears on it, and
  /// the calendar when it's about the calendar.
  func context(for text: String) -> String {
    var parts = [settings.situation.text()]
    var topic = text
    if DayPlan.isAbout(text) {
      if settings.calendar {
        let items = calendar.upcoming()
        parts.append(DayPlan.text(items))
        // "Prep me for my next meeting" should bring up what's known about who's in it.
        if let next = DayPlan.next(items) { topic += " \(next.title) \(next.people.joined(separator: " "))" }
      } else { parts.append("Their calendar isn't connected. They can turn it on in this app's Settings, under About you.") }
    }
    if settings.memory, let known = library.memory.context(for: topic) { parts.append(known) }
    return parts.joined(separator: "\n\n")
  }

  /// The meeting they're walking into, so Assistant knows what it's sitting in on.
  var meetingNow: String? {
    guard settings.calendar, let m = DayPlan.now(calendar.upcoming()) else { return nil }
    return m.title + (m.people.isEmpty ? "" : ", with \(m.people.prefix(8).joined(separator: ", "))")
  }

  func setCalendar(_ on: Bool) async { settings.calendar = on ? await calendar.allow() : false }

  // MARK: Memory by voice

  private func needsMemory(_ said: String) -> Bool {
    if !settings.memory { tell(said, "Memory is off. Turn it on in the app's Settings and I'll keep things like that.") }
    return settings.memory
  }

  func remember(_ said: String, _ fact: String) {
    guard needsMemory(said) else { return }
    let n = library.memory.remember(fact)
    keep(said, "I'll remember: \(n.note)", undoing: { m in m.memory.forget(n.id); return "Forgotten." })
  }

  func addTodo(_ said: String, _ what: String) {
    guard needsMemory(said) else { return }
    let n = library.memory.remember(what, kind: .todo)
    keep(said, "On your list: \(n.note)", undoing: { m in m.memory.forget(n.id); return "Taken off your list." })
  }

  func forget(_ said: String, _ what: String) {
    let hit = what.isEmpty ? library.memory.nodes.max { $0.updated < $1.updated } : library.memory.find(what)
    guard let n = hit else { return tell(said, what.isEmpty ? "There's nothing to forget." : "I couldn't tell which one you mean. You can pick it in the app, under Memory.") }
    let ties = library.memory.links.filter { $0.from == n.id || $0.to == n.id }
    library.memory.forget(n.id)
    keep(said, "Forgotten: \(n.note.isEmpty ? n.name : n.note)\n\nSay “undo that” to put it back.", undoing: { m in m.memory.restore(n, ties); return "It's back." })
  }

  func finished(_ said: String, _ what: String) {
    guard let n = library.memory.find(what, kind: .todo) else { return tell(said, "I couldn't find that on your list.") }
    library.memory.setDone(n.id, true)
    let left = library.memory.openTodos.count
    keep(said, "Done: \(n.name)\n\n\(left == 0 ? "That's everything on your list." : "\(left) left on your list.")", undoing: { m in m.memory.setDone(n.id, false); return "Back on your list." })
  }

  func setDone(_ id: String, _ done: Bool) {
    library.memory.setDone(id, done)
    library.save()
  }

  private func keep(_ said: String, _ answer: String, undoing back: @escaping (inout Library) -> String) {
    let saved = library.save()
    tell(said, saved ? answer : "That couldn't be saved on this iPhone.")
    undo = { [weak self] in
      guard let self else { return "" }
      let told = back(&self.library)
      self.library.save()
      return told
    }
  }

  // MARK: Reminders and timers

  func remind(_ said: String, _ what: String, _ at: Date?) {
    guard let at else {
      return what.isEmpty ? tell(said, "For how long? Say something like “set a timer for ten minutes”.") : addTodo(said, what)
    }
    let r = Reminder(text: what, at: at)
    library.reminders.append(r)
    library.save()
    notifier.schedule(r)
    watchReminders()
    let when = r.when()
    tell(said, (what.isEmpty ? "Timer set. It goes off \(when)." : "I'll remind you \(when): \(what)")
      + (notificationsOn == false ? "\n\nNotifications are off on your iPhone, so keep Claude open to see it." : ""))
    undo = { [weak self] in
      self?.dropReminder(r.id)
      return "Canceled."
    }
  }

  func cancelReminder(_ said: String) {
    guard let r = library.reminders.last else { return tell(said, "There's nothing set.") }
    dropReminder(r.id)
    tell(said, "Canceled: \(r.text.isEmpty ? "your timer" : r.text)")
  }

  func dropReminder(_ id: String) {
    library.reminders.removeAll { $0.id == id }
    library.save()
    notifier.clear(kind: "reminder", id: id)
    if ringing?.id == id { ringing = nil }
    watchReminders()
  }

  /// Waits for the next one, then puts it on the glasses. iOS rings the phone itself, even with the app closed.
  func watchReminders() {
    reminderClock?.cancel()
    guard let next = library.reminders.min(by: { $0.at < $1.at }) else { return }
    reminderClock = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(max(0, next.at.timeIntervalSinceNow)))
      // Not over someone's sentence, or a card they're reading.
      while let self, !Task.isCancelled, self.screen == .listening || self.requestInView != nil || self.ringing != nil || self.screen == .chat && self.chat.isBusy {
        try? await Task.sleep(for: .seconds(1))
      }
      guard let self, !Task.isCancelled else { return }
      self.beforeReminder = self.screen
      self.ringing = next
      self.screen = .reminder
      Self.haptic(.warning)
    }
  }

  func settleReminder(again: Bool) {
    guard let r = ringing else { return show(.home) }
    let back = beforeReminder
    settle(r.id, again: again)
    show(back == .reminder ? .home : back)
  }

  func answerReminder(_ id: String, _ reply: Notifier.Reply) {
    switch reply {
    case .open: if let r = library.reminders.first(where: { $0.id == id }) { beforeReminder = .home; ringing = r; screen = .reminder }
    case .deny: settle(id, again: true)
    default: settle(id, again: false)
    }
    if case .open = reply { return }
    if screen == .reminder, ringing == nil { show(.home) }
  }

  private func settle(_ id: String, again: Bool) {
    guard let r = library.reminders.first(where: { $0.id == id }) else { ringing = nil; return }
    dropReminder(id)
    guard again else { return }
    let later = Reminder(text: r.text, at: Date().addingTimeInterval(600))
    library.reminders.append(later)
    library.save()
    notifier.schedule(later)
    watchReminders()
  }

  // MARK: Money

  func spent(_ dollars: Double) {
    guard dollars > 0 else { return }
    library.spend.add(dollars)
    library.save()
  }

  // MARK: Jobs that outlive the app

  /// Writes down enough to find a job again. Demo jobs and ones that haven't started have nothing to find.
  func record(_ m: RunModel) async {
    guard let place = m.place, let sid = await m.run.sessionId(), runs.contains(where: { $0 === m }) else { return }
    m.recorded = true
    let r = RunRecord(id: m.id, sessionId: sid, title: m.title, mode: m.mode.rawValue, place: place, started: m.started, finished: m.feed.done,
                      text: m.feed.text, files: m.files.map { .init(name: $0.name, saved: $0.url.lastPathComponent, driveId: $0.driveId, driveLink: $0.driveLink) }, spent: m.spent)
    if let i = library.runs.firstIndex(where: { $0.sessionId == sid }) { library.runs[i] = r } else { library.runs.insert(r, at: 0) }
    library.save()
  }

  /// Brings back every job from before. One that's still going catches up and carries on.
  func reopenRuns() {
    for r in library.runs where !runs.contains(where: { $0.id == r.id }) {
      let past = PastRun(id: r.id, sessionId: r.sessionId, title: r.title, finished: r.finished, started: r.started, spent: r.spent)
      let run: (any AgentRunning)? = switch r.place {
      case .agent: agentEngine.reopen(past)
      case .target(let id): settings.code.targets.first { $0.id == id }.flatMap(engine(for:))?.reopen(past)
      }
      guard let run else { continue }
      let m = RunModel(run: run, mode: Mode(rawValue: r.mode) ?? .agents, title: r.title, place: r.place, started: r.started)
      m.spent = r.spent
      m.recorded = true
      m.files = r.files.compactMap { f in
        guard let url = try? Self.folder().appendingPathComponent(f.saved), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return RunFile(name: f.name, url: url, driveId: f.driveId, driveLink: f.driveLink)
      }
      // Sessions on a computer replay themselves. Cloud ones come back from what was written down.
      let cloud = r.place == .agent || settings.code.targets.contains { r.place == .target($0.id) && $0.backend == .agent }
      m.resumed = cloud && !r.finished
      if cloud, r.finished {
        m.feed.apply(.text(r.text))
        m.feed.apply(.phase(.done, "Done"))
        m.feed.done = true
      }
      runs.append(m)
      follow(m)
    }
  }

  /// Puts a job away and deletes its copy. If that can't be done now, it's tried again later.
  func putAway(_ m: RunModel) {
    Task { @MainActor in
      // Dismissing deletes the agent's copy, so finish saving first.
      await m.saving?.value
      let sid = await m.run.sessionId()
      library.runs.removeAll { $0.sessionId == sid }
      let cloud = m.place == .agent || settings.code.targets.contains { m.place == .target($0.id) && $0.backend == .agent }
      let item = cloud && settings.deleteAgentSessions ? sid.map { RemoteItem(.session, $0) } : nil
      // Written down first, so closing the app halfway doesn't leave it behind.
      if let item { library.cleanup.append(item) }
      library.save()
      if await m.run.dismiss() {
        library.cleanup.removeAll { $0 == item }
        library.save()
      } else if item == nil { hint = "Couldn't close that session on your computer. It may be asleep, or already closed." }
    }
  }

  // MARK: Cleaning up

  var agentSetup: AgentSetup? {
    get { UserDefaults.standard.data(forKey: "agentSetup").flatMap { try? JSONDecoder().decode(AgentSetup.self, from: $0) } }
    set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "agentSetup") }
  }

  /// What this app made in the account for one place code runs. Never the wearer's own agent.
  func madeFor(target id: String) -> [RemoteItem] {
    guard settings.code.targets.first(where: { $0.id == id })?.ownAgent == nil,
          let s = UserDefaults.standard.data(forKey: Self.setupKey(id)).flatMap({ try? JSONDecoder().decode(CodeSetup.self, from: $0) }) else { return [] }
    return [RemoteItem(.agent, s.agentId), RemoteItem(.environment, s.environmentId)] + (s.vaultId.map { [RemoteItem(.vault, $0)] } ?? [])
  }

  func clean(_ items: [RemoteItem]) {
    guard !items.isEmpty else { return }
    library.cleanup += items.filter { !library.cleanup.contains($0) }
    library.save()
    Task { await tidy() }
  }

  /// Deletes what's still waiting to be deleted.
  func tidy() async {
    let items = library.cleanup
    guard !items.isEmpty, let key = KeyStore.load() else { return }
    let left = await AccountCleanup(config: ClaudeConfig(apiKey: key)).remove(items)
    library.cleanup.removeAll { items.contains($0) && !left.contains($0) }
    library.save()
  }

  /// Everything, everywhere this app put it. Returns what couldn't be deleted. The key stays until that's done,
  /// because it's what deleting takes.
  func eraseEverything() async -> [String] {
    if assisting != nil { discardAssistant() }
    var items = library.cleanup
    for m in runs {
      if let sid = await m.run.sessionId(), m.place == .agent || settings.code.targets.contains(where: { m.place == .target($0.id) && $0.backend == .agent }) {
        items.append(RemoteItem(.session, sid))
      }
      _ = await m.run.dismiss()
    }
    if let s = agentSetup {
      items += [RemoteItem(.agent, s.agentId), RemoteItem(.environment, s.environmentId)] + [s.studioId, s.brandId].compactMap { $0.map { RemoteItem(.skill, $0) } }
    }
    for t in settings.code.targets { items += madeFor(target: t.id) }
    items = Array(Set(items))
    let left = if let key = KeyStore.load() { await AccountCleanup(config: ClaudeConfig(apiKey: key)).remove(items) } else { items }
    disconnectDrive()

    // This iPhone.
    for t in alertTasks.values { t.cancel() }
    for t in settings.code.targets { KeyStore.delete(.codeServer(t.id)); UserDefaults.standard.removeObject(forKey: Self.setupKey(t.id)) }
    KeyStore.delete(.github)
    for r in library.reminders { notifier.clear(kind: "reminder", id: r.id) }
    try? removeWorkBrand()
    runs = []
    alerts = []
    newConversation()
    turns = []
    lastNote = nil
    undo = nil
    again = nil
    Library.erase()
    library = Library()
    library.cleanup = left
    agentSetup = nil
    settings = AppSettings()
    if left.isEmpty { removeKey() } else { library.save() }
    watchReminders()
    show(.home)
    return Array(Set(left.map(\.label))).sorted()
  }

  // MARK: Coming back to the app

  func becameActive() {
    if library.locked {
      library = Library.load()
      recoverDraft()
      reopenRuns()
      watchReminders()
    }
    glasses.reconnect()
    // It may have stopped trying over something that's been fixed since, like credit.
    if let assisting, assistant?.problem != nil, assistant?.checkingIn == false { Task { await assisting.pause(false) } }
    Task { @MainActor in
      notificationsOn = await notifier.allowed()
      await tidy()
    }
  }
}
