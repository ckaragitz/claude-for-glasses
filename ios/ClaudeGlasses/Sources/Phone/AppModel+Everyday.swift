import ClaudeKit
import UIKit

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
      if settings.calendar, let items = calendar.upcoming() {
        parts.append(DayPlan.text(items))
        // "Prep me for my next meeting" should bring up what's known about who's in it.
        if let next = DayPlan.next(items) { topic += " \(next.title) \(next.people.joined(separator: " "))" }
      } else if settings.calendar {
        parts.append("Their calendar can't be read right now, so you don't know what's on it. They can allow it in the iPhone's Settings, under Privacy, Calendars.")
      } else { parts.append("Their calendar isn't connected. They can turn it on in this app's Settings, under About you.") }
    }
    if !library.reminders.isEmpty, DayPlan.isAbout(text) || text.range(of: #"\b(remind|reminders?|timers?|alarms?|how (much|long)|time (is )?left)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
      parts.append("Set on this phone:\n" + library.reminders.sorted { $0.at < $1.at }.prefix(12).map { "- \($0.isTimer ? "Timer" + ($0.text.isEmpty ? "" : " (\($0.text))") : $0.text), \($0.when())" }.joined(separator: "\n"))
    }
    if settings.memory, let known = library.memory.context(for: topic, asking: true) { parts.append(known) }
    if canHandOver {
      parts.append(HandOver.context(projects: codeProjects, sessions: pointable))
    }
    return parts.joined(separator: "\n\n")
  }

  /// What a job for an agent gets to know about them: who and where they are, and what's remembered that bears on it.
  func aboutThem(for task: String) -> String {
    let who = settings.situation
    let known = [who == Situation() ? nil : who.text(), settings.memory ? library.memory.context(for: task, asking: true) : nil].compactMap { $0 }
    return known.isEmpty ? "" : "\n\n<context>\n\(known.joined(separator: "\n\n"))\n</context>"
  }

  /// The meeting they're walking into, so Assistant knows what it's sitting in on.
  var meetingNow: String? {
    guard settings.calendar, let m = DayPlan.now(calendar.upcoming() ?? []) else { return nil }
    return m.title + (m.people.isEmpty ? "" : ", with \(m.people.prefix(8).joined(separator: ", "))")
  }

  @discardableResult
  func setCalendar(_ on: Bool) async -> Bool {
    settings.calendar = on ? await calendar.allow() : false
    return settings.calendar == on
  }

  // MARK: Memory by voice

  private func needsMemory(_ said: String) -> Bool {
    if !settings.memory { tell(said, "Memory is off. Turn it on in the app's Settings and I'll keep things like that.") }
    return settings.memory
  }

  func remember(_ said: String, _ fact: String) {
    guard needsMemory(said) else { return }
    let had = Set(library.memory.nodes.map(\.id))
    let n = library.memory.remember(fact)
    keep(said, "I'll remember: \(n.note)", undoing: { m in if had.contains(n.id) { return "I knew that already, so I kept it." }; m.memory.forget(n.id); return "Forgotten." })
  }

  func addTodo(_ said: String, _ what: String, _ answer: String? = nil) {
    guard needsMemory(said) else { return }
    let had = Set(library.memory.nodes.map(\.id))
    let n = library.memory.remember(what, kind: .todo)
    keep(said, answer ?? "On your list: \(n.note)", undoing: { m in if had.contains(n.id) { return "It was already on your list, so I left it." }; m.memory.forget(n.id); return "Taken off your list." })
  }

  func forget(_ said: String, _ what: String) {
    let hit = what.isEmpty ? library.memory.nodes.max { $0.updated < $1.updated } : library.memory.find(what)
    guard let n = hit else { return tell(said, what.isEmpty ? "There's nothing to forget." : "I couldn't tell which one you mean. You can pick it in the app, under Memory.") }
    let ties = library.memory.links.filter { $0.from == n.id || $0.to == n.id }
    library.memory.forget(n.id)
    // This conversation may have heard it too.
    let engine = chatEngine
    Task { await engine.reset() }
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

  func remind(_ said: String, _ p: Reminder.Parsed) {
    var p = p
    // "Remind me in an hour", with one ringing, is about that one.
    if let r = ringing, screen == .reminder || before == .reminder, p.at != nil, ["", "again", "reminder"].contains(p.text.lowercased()) {
      p.text = r.text
      p.timer = r.isTimer
      settle(r.id, again: false)
    }
    guard let at = p.at else {
      if p.timer { return tell(said, "For how long? Say something like “set a timer for ten minutes”.") }
      if p.text.isEmpty { return tell(said, "What should I remind you about, and when? Try “remind me at five to call Sam”.") }
      let w = p.text.lowercased()
      if w.range(of: #"\bwhen (i|we|he|she|they)\b"#, options: .regularExpression) != nil {
        return addTodo(said, p.text, "I can't tell when that happens, so it's on your list instead: \(p.text)")
      }
      // It sounds like they said when, so don't let them think it will ring.
      if w.range(of: #"\d|\b(at|in|on|by|before|after|around|next|every|half|quarter|bedtime)\b"#, options: .regularExpression) != nil {
        return tell(said, "I didn't catch when. Try “remind me at five thirty to call Sam”.")
      }
      return addTodo(said, p.text, "On your list, with no alarm: \(p.text)\n\nSay a time if you want me to remind you.")
    }
    let r = Reminder(text: p.text, at: at, every: p.every, timer: p.timer)
    set(r)
    let when = r.when()
    tell(said, (r.isTimer ? "\(r.text.isEmpty ? "Timer" : "\(r.text.prefix(1).uppercased() + r.text.dropFirst()) timer") set. It goes off \(when)." : "I'll remind you \(when): \(r.text)")
      + (notificationsOn == false ? "\n\nNotifications are off on your iPhone, so keep Claude open to see it." : ""))
    undo = { [weak self] in
      self?.dropReminder(r.id)
      return "Canceled."
    }
  }

  func set(_ r: Reminder) {
    library.reminders.append(r)
    library.save()
    notifier.schedule(r)
    watchReminders()
  }

  /// "Cancel the timer" never takes a reminder, and "cancel the pasta timer" takes that one.
  func cancelReminder(_ said: String) {
    let t = said.lowercased(), timer = t.contains("timer")
    let kind = library.reminders.filter { $0.isTimer == timer }
    let named = kind.last { r in r.text.lowercased().split(separator: " ").contains { $0.count > 2 && t.contains($0) } }
    guard let r = named ?? kind.last else { return tell(said, timer ? "There's no timer set." : "There's no reminder set.") }
    dropReminder(r.id)
    tell(said, "Canceled: \(r.text.isEmpty ? "your timer" : r.isTimer ? "\(r.text) timer" : r.text)")
    undo = { [weak self] in
      guard let self, r.at > Date() || r.every != nil else { return "That time has already passed." }
      self.set(r)
      return "It's back on."
    }
  }

  func dropReminder(_ id: String) {
    library.reminders.removeAll { $0.id == id }
    library.save()
    notifier.clear(kind: "reminder", id: id)
    if ringing?.id == id { ringing = nil }
    rung[id] = nil
    watchReminders()
  }

  /// Waits for the next one, then puts it on the glasses. iOS rings the phone itself, even with the app closed.
  func watchReminders() {
    reminderClock?.cancel()
    // iOS rang these at the time. A timer from days ago is no use now.
    library.reminders.removeAll { $0.isTimer && $0.every == nil && $0.at < Date().addingTimeInterval(-3600) }
    guard let next = library.reminders.min(by: { $0.at < $1.at }) else { return }
    reminderClock = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(max(0, next.at.timeIntervalSinceNow)))
      // Not over someone's sentence, or a card they're reading.
      while let self, !Task.isCancelled, self.screen == .listening || self.requestInView != nil || self.ringing != nil && Date().timeIntervalSince(self.rangAt) < 90 || self.screen == .chat && self.chat.isBusy {
        try? await Task.sleep(for: .seconds(1))
      }
      guard let self, !Task.isCancelled else { return }
      if self.screen != .reminder { self.beforeReminder = self.screen }
      // Taken off the list as it rings, so one that's never answered doesn't hold up the rest.
      self.library.reminders.removeAll { $0.id == next.id }
      if var r = Optional(next), let at = r.next() { r.at = at; self.library.reminders.append(r) }
      self.library.save()
      self.rung[next.id] = next
      self.rangAt = Date()
      self.ringing = next
      self.screen = .reminder
      Self.haptic(.warning)
      self.announce(Spoken.reminder(next)) { [weak self] in self?.ringing?.id == next.id }
      self.watchReminders()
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
    case .open: if let r = rung[id] ?? library.reminders.first(where: { $0.id == id }) { beforeReminder = .home; ringing = r; screen = .reminder }
    case .deny: settle(id, again: true)
    default: settle(id, again: false)
    }
    if case .open = reply { return }
    if screen == .reminder, ringing == nil { show(.home) }
  }

  private func settle(_ id: String, again: Bool) {
    guard let r = rung[id] ?? library.reminders.first(where: { $0.id == id }) else { ringing = nil; return }
    // One that repeats stays on for the next time.
    if r.every == nil { dropReminder(id) } else {
      rung[id] = nil
      if ringing?.id == id { ringing = nil }
      notifier.seen(reminder: id)
    }
    if again { set(Reminder(text: r.text, at: Date().addingTimeInterval(600), timer: r.isTimer)) }
  }

  // MARK: Before you're asked

  /// The glasses went away: noted for "what did I miss?". If they don't come back soon, Assistant stops.
  func glassesLeft() {
    hush()
    library.awaySince = Date()
    library.save()
    disconnectClock?.cancel()
    guard assisting != nil, !isDemo else { return }
    assistant?.problem = "Your glasses disconnected, so I can't hear."
    Self.haptic(.warning)
    disconnectClock = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(20))
      guard let self, !Task.isCancelled, self.deaf else { return }
      self.checkIn(.glassesOff)
    }
  }

  func glassesBack() {
    disconnectClock?.cancel()
    if assistant?.problem?.hasPrefix("Your glasses") == true { assistant?.problem = nil }
    if assistant?.checkingIn == true, assistant?.pause == .glassesOff, let off = library.awaySince, Date().timeIntervalSince(off) < 600 { keepGoing(quietly: true) }
    greet()
    let n = news().count
    if n > 0, greeting == nil, screen == .home { hint = "\(n) thing\(n == 1 ? "" : "s") while you were away. Say “Claude, what did I miss?”" }
  }

  /// Once a morning: what's first, and what's due. Worked out here, and only titles, since others can see a screen.
  func greet(at now: Date = Date()) {
    let cal = Calendar.current, hour = cal.component(.hour, from: now)
    guard settings.headsUps, (5..<12).contains(hour), library.greeted.map({ cal.isDate($0, inSameDayAs: now) }) != true else { return }
    library.greeted = now
    library.save()
    let name = settings.situation.name.split(separator: " ").first.map { ", \($0)" } ?? ""
    greeting = ("Good morning\(name)", DayPlan.morning(settings.calendar ? calendar.upcoming() ?? [] : [], todos: library.memory.openTodos, reminders: library.reminders, at: now))
  }

  /// What's next today, for the phone's home, with what's open between them and whoever is coming.
  func nextUp(at now: Date = Date()) -> (item: CalendarItem, line: String)? {
    guard settings.calendar, let m = DayPlan.next(calendar.upcoming() ?? [], at: now), Calendar.current.isDate(m.start, inSameDayAs: now) else { return nil }
    let open = settings.memory ? DayPlan.headsUp([m], memory: library.memory, at: now, within: 86_400)?.lines.first : nil
    return (m, open ?? (m.people.isEmpty ? m.place : "With " + m.people.prefix(3).joined(separator: ", ")))
  }

  /// What happened since the glasses were last on.
  private func news() -> [String] {
    let since = library.awaySince ?? .distantPast
    var out = runs.filter(\.feed.needsYou).map { "**Needs you:** \($0.title)" }
    out += plans.filter(\.needsYou).map { "**\($0.stage == .asking ? "Has a question" : "Plan to look at"):** \($0.title)" }
    out += reports.filter(\.needsYou).map { "**\($0.stage == .ready ? "Report to read" : "Report to finish"):** \($0.title)" }
    out += boards.catchUp.map { "**\($0.thread.id == ProjectBoard.lead ? $0.board.name : $0.thread.title):** \($0.thread.why), in \($0.board.name)" }
    out += alerts.filter { $0.attention.kind != .finished }.map { "**\($0.attention.headline):** \($0.attention.title)" }
    out += runs.filter { ($0.ended ?? .distantPast) > since && !$0.feed.needsYou }.map { "**\(GlassesScreens.outcome($0.feed)):** \($0.title)" }
    out += rung.values.filter { $0.at > since }.sorted { $0.at < $1.at }.map { "**Went off:** \($0.title), \($0.at.formatted(date: .omitted, time: .shortened))" }
    return out
  }

  func missed(_ said: String) {
    let all = news()
    guard !all.isEmpty else { return tell(said, "Nothing. You're all caught up.") }
    tell(said, "**\(all.count == 1 ? "One thing" : "\(all.count) things").**\n" + all.prefix(6).map { "- \($0)" }.joined(separator: "\n"))
  }

  /// Watches for a meeting that's about to start with someone there's something open with. It all happens on
  /// the phone, and most meetings have nothing to say.
  func watchCalendar() {
    calendarClock?.cancel()
    calendar.onChange = nil
    guard settings.headsUps, settings.calendar, settings.memory else { return }
    calendar.onChange = { [weak self] in self?.watchCalendar() }
    calendarClock = Task { @MainActor [weak self] in
      while let self, !Task.isCancelled {
        let items = self.calendar.upcoming() ?? []
        self.checkAhead(items)
        let next = items.filter { !$0.allDay && $0.start.addingTimeInterval(-600) > Date() }.map { $0.start.timeIntervalSinceNow - 600 }.min() ?? 3600
        // Something's due but they were busy: look again soon.
        let waiting = DayPlan.headsUp(items, memory: self.library.memory).map { !self.library.toldAbout.contains($0.id) } == true
        try? await Task.sleep(for: .seconds(waiting ? 20 : min(3600, max(5, next + 1))))
      }
    }
  }

  func checkAhead(_ items: [CalendarItem], at now: Date = Date()) {
    guard let h = DayPlan.headsUp(items, memory: library.memory, at: now), !library.toldAbout.contains(h.id) else { return }
    // Never over anything else, or in the middle of another meeting.
    guard glassesStatus == .connected || settings.simulatedGlasses, !quiet, !onCall, assisting == nil, canInterrupt, screen != .chat || chat.done,
          !items.contains(where: { !$0.allDay && $0.start <= now && $0.end > now.addingTimeInterval(60) }) else { return }
    library.toldAbout = (library.toldAbout + [h.id]).suffix(40)
    library.save()
    beforeCard = screen
    headsUp = h
    offer = Offer(text: "Take notes?", yes: "Take notes")
    offered = { [weak self] in self?.startAssistant(about: "\(h.title), with \(h.with)") }
    screen = .headsUp
    announce(Spoken.headsUp(h)) { [weak self] in self?.headsUp == h }
    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(25))
      if let self, self.screen == .headsUp, self.headsUp == h { self.endHeadsUp(byItself: true) }
    }
  }

  func endHeadsUp(byItself: Bool = false) {
    headsUp = nil
    later(byItself: byItself)
  }

  func settleOffer(_ yes: Bool) {
    let act = offered, on = screen == .listening ? before : screen
    offer = nil
    offered = nil
    if screen == .listening { cancelListening() }
    if yes { act?() } else if on == .headsUp { endHeadsUp() }
  }

  /// "Claude, remember this": one photo, one sentence. The photo isn't kept.
  func rememberSeen(_ said: String, _ what: String) {
    guard needsMemory(said) else { return }
    guard settings.lookEnabled else { return tell(said, Self.lookIsOff) }
    let over = overToday
    if let over, !order(for: .look).contains(.local) { return tell(said, over) }
    tell(said, "")
    chat = Feed(phase: .thinking, phaseLabel: "Taking a photo")
    let engine = chatEngine
    chatTask = Task { @MainActor in
      do {
        let data = try await glasses.capturePhoto()
        guard !Task.isCancelled else { return }
        guard screen == .chat else { chat = Feed(); return }
        guard let image = UIImage(data: data), let jpeg = Self.jpeg(image) else { throw GlassesController.LookError.failed("Unreadable photo") }
        photo = image
        chat = Feed(phase: .thinking, phaseLabel: "Looking")
        await (engine as? MacChat)?.setPlanOnly(over != nil)
        let seen = try await engine.describe(jpeg, about: what)
        guard !Task.isCancelled else { return }
        spent(seen.cost)
        let n = library.memory.remember(seen.text)
        keep(said, "I'll remember: \(n.note)\n\nSay “undo that” if I got it wrong.", undoing: { m in m.memory.forget(n.id); return "Forgotten." })
        photo = image
      } catch {
        guard !Task.isCancelled else { return }
        guard screen == .chat else { chat = Feed(); return }
        failed(said, (error as? CodeModeError)?.description ?? "I couldn't make that out. Try again, or tell me what it is and I'll remember it.") { [weak self] in self?.rememberSeen(said, what) }
      }
    }
  }

  func saveAnswer(_ said: String) {
    guard !chat.text.isEmpty else { return tell(said, "There's no answer to save yet.") }
    let note = SavedNote(title: titleFor(prompt ?? "Answer"), text: chat.text)
    library.notes.insert(note, at: 0)
    let saved = library.save()
    tell(said, saved ? "Saved to your notes: \(note.title)" : "That couldn't be saved on this iPhone.")
    undo = { [weak self] in self?.deleteNote(note.id); return "Taken out of your notes." }
  }

  /// "I'm in Rome this week": the weather and opening hours come from there until they're home.
  func travel(_ said: String, _ place: String?) {
    let was = settings.situation.away
    guard place != nil || !was.isEmpty else { return ask(said) }
    settings.situation.away = place ?? ""
    tell(said, place.map { "Got it, you're in \($0). I'll look things up from there. Say “I'm home” when you're back, or “undo that” if I misheard." } ?? "Welcome home.")
    undo = { [weak self] in self?.settings.situation.away = was; return "Never mind, then." }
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
                      text: m.detailed ? m.feed.answer : m.feed.text, ours: m.ours, files: m.files.map { .init(name: $0.name, saved: $0.url.lastPathComponent, driveId: $0.driveId, driveLink: $0.driveLink) }, spent: m.spent,
                      fileIds: m.fileIds, ended: m.ended, reason: m.feed.stopReason, handed: m.handed, fresh: m.fresh)
    if let i = library.runs.firstIndex(where: { $0.sessionId == sid }) { library.runs[i] = r } else { library.runs.insert(r, at: 0) }
    library.save()
  }

  /// They've looked at what came out.
  func saw(_ id: String) {
    guard let r = runs.first(where: { $0.id == id }), r.fresh else { return }
    r.fresh = false
    Task { await record(r) }
  }

  /// Brings back every job from before. One that's still going catches up and carries on.
  func reopenRuns() {
    for r in library.runs where !runs.contains(where: { $0.id == r.id }) {
      let past = PastRun(id: r.id, sessionId: r.sessionId, title: r.title, finished: r.finished, started: r.started, spent: r.spent, files: r.fileIds ?? [])
      let run: (any AgentRunning)? = switch r.place {
      case .agent: agentEngine.reopen(past)
      case .target(let id): settings.code.targets.first { $0.id == id }.flatMap(engine(for:))?.reopen(past)
      }
      guard let run else { continue }
      let m = RunModel(run: run, mode: Mode(rawValue: r.mode) ?? .agents, title: r.title, place: r.place, started: r.started)
      m.spent = r.spent
      m.recorded = true
      m.fileIds = r.fileIds ?? []
      m.ended = r.ended
      m.ours = r.ours ?? true
      // One from an older version of this app, without the time it ended, isn't news again.
      m.reopened = !r.finished || r.ended != nil
      m.handed = r.handed ?? false
      m.fresh = r.fresh ?? false
      m.files = r.files.compactMap { f in
        guard let url = try? Self.folder().appendingPathComponent(f.saved), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return RunFile(name: f.name, url: url, driveId: f.driveId, driveLink: f.driveLink)
      }
      let cloud = r.place == .agent || settings.code.targets.contains { r.place == .target($0.id) && $0.backend == .agent }
      m.resumed = cloud && !r.finished
      // It comes back from what was written down. A computer then tells it again with every step, once it's awake.
      if r.finished {
        m.feed.apply(.text(r.text))
        m.feed.apply(.phase(.done, "Done"))
        m.feed.apply(.done(stopReason: r.reason ?? "end_turn", elapsedMs: 0))
        m.feed.phaseLabel = GlassesScreens.outcome(m.feed)
        m.fromNotes = !cloud
        m.notes = cloud ? "" : r.text
        m.reason = !cloud && GlassesScreens.stopped(m.feed) ? r.reason : nil
      }
      runs.append(m)
      follow(m)
    }
  }

  /// Puts a job away and deletes its copy. If that can't be done now, it's tried again later.
  func putAway(_ m: RunModel) {
    m.leaving = true
    Task { @MainActor in
      // Dismissing deletes the agent's copy, so finish saving first.
      await m.saving?.value
      if !m.missing.isEmpty { save(m.missing, from: m); await m.saving?.value }
      let sid = await m.run.sessionId()
      library.runs.removeAll { $0.sessionId == sid }
      let cloud = m.place == .agent || settings.code.targets.contains { m.place == .target($0.id) && $0.backend == .agent }
      // A file that never arrived is only in that session, so it isn't deleted.
      let lost = !m.missing.isEmpty
      let item = cloud && settings.deleteAgentSessions && !lost ? sid.map { RemoteItem(.session, $0) } : nil
      // Kept on purpose, but "Erase everything" still means everything.
      if cloud, item == nil, let sid { library.kept.append(RemoteItem(.session, sid)) }
      if lost { hint = "\(m.missing[0].name) never made it to your iPhone, so I left it in your Anthropic account." }
      // Written down first, so closing the app halfway doesn't leave it behind.
      if let item { library.cleanup.append(item) }
      library.save()
      if lost { return }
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
    // First, so nothing that's still under way brings any of it back.
    epoch += 1
    chatTask?.cancel()
    if assisting != nil { discardAssistant() }
    var items = library.cleanup + library.kept
    for m in runs {
      if let sid = await m.run.sessionId(), m.place == .agent || settings.code.targets.contains(where: { m.place == .target($0.id) && $0.backend == .agent }) {
        items.append(RemoteItem(.session, sid))
      }
      _ = await m.run.dismiss()
    }
    // Ones that aren't open right now, too.
    items += library.runs.filter { r in r.place == .agent || settings.code.targets.contains { r.place == .target($0.id) && $0.backend == .agent } }.map { RemoteItem(.session, $0.sessionId) }
    if let s = agentSetup {
      items += [RemoteItem(.agent, s.agentId), RemoteItem(.environment, s.environmentId)] + ([s.studioId].compactMap { $0 } + s.brandSkills.values.map(\.skillId)).map { RemoteItem(.skill, $0) }
    }
    for t in settings.code.targets { items += madeFor(target: t.id) }
    items = Array(Set(items))
    let left = if let key = KeyStore.load() { await AccountCleanup(config: ClaudeConfig(apiKey: key)).remove(items) } else { items }
    let driveLeft = await disconnectDrive() ? [] : ["Google Drive access (remove it at myaccount.google.com/permissions)"]
    let copiesLeft = await eraseMemoryCopies()

    // This iPhone.
    for t in alertTasks.values { t.cancel() }
    for t in settings.code.targets { KeyStore.delete(.codeServer(t.id)); UserDefaults.standard.removeObject(forKey: Self.setupKey(t.id)) }
    KeyStore.delete(.github)
    removeVoiceKey()
    notifier.clearAll()
    emptyWebCache()
    rung = [:]
    pendingReplies = [:]
    waitingQuestion = nil
    offer = nil
    offered = nil
    headsUp = nil
    greeting = nil
    quiet = false
    for b in settings.brands { try? removeBrand(b.id) }
    runs = []
    for p in plans { putAwayPlan(p.id) }
    held = nil
    for r in reports { removeReport(r.id) }
    trail = []
    lastHint = nil
    behind = []
    sending = nil
    alerts = []
    forgetProjects()
    memoryOffers = []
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
    return Array(Set(left.map(\.label))).sorted() + driveLeft + copiesLeft
  }

  // MARK: Coming back to the app

  /// Off the screen, or locked. From now on it only stays awake for a while without glasses.
  func leftFront() {
    guard inFront else { return }
    inFront = false
    stopNaming()
    updateAwake()
  }

  func becameActive() {
    inFront = true
    if library.locked {
      library = Library.load()
      // Nothing could be read before the first unlock, the key and settings included.
      if let s = Self.savedSettings() { settings = s }
      glasses.recall(unknown: false)
      rebuildEngines()
      followAlerts()
      recoverDraft()
      reopenRuns()
      reopenPlans()
      reopenReports()
      watchReminders()
    }
    if glassesStatus != .connected { glasses.reconnect() }
    // It can only start from here, if it couldn't while the phone was locked.
    updateAwake()
    // It may be another day, with its own limit for the key.
    thinkWithKey()
    reportsGoOn()
    watchCalendar()
    // It may have stopped trying over something that's been fixed since, like credit.
    if let assisting, assistant?.problem != nil, assistant?.checkingIn == false { Task { await assisting.pause(false) } }
    Task { @MainActor in
      notificationsOn = await notifier.allowed()
      await tidy()
    }
  }
}
