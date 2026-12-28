import ClaudeKit
import Foundation
import OSLog

// Talking to Claude: "Claude, …" hands-free, the action button, or a tap.
extension AppModel {
  /// The microphone is on for "Claude, …" right now.
  var handsFreeOn: Bool { settings.handsFree && microphoneAllowed && glassesStatus == .connected && !quiet && !onCall }

  /// Nothing can be heard: the glasses are off, asleep or out of range.
  var deaf: Bool { !settings.simulatedGlasses && glassesStatus != .connected }

  private var microphoneWanted: Bool {
    guard microphoneAllowed || settings.simulatedGlasses, !onCall, !glasses.takingPhoto else { return false }
    return screen == .listening || handsFreeOn || assisting != nil && assistant?.checkingIn != true
  }

  /// The one place that decides whether the microphone is on.
  func updateMicrophone() {
    if microphoneWanted { glasses.startListening() } else { glasses.stopListening() }
  }

  /// The recognizer stops now and then, sometimes for good reason. Back at once the first time, then
  /// less and less often, so it never fights for the microphone.
  func microphoneStopped() {
    flushUnfinished()
    guard micRetry == nil else { return }
    micRetry = Task { @MainActor [weak self] in
      for wait in [0.1, 1, 2, 5, 10] + Array(repeating: 30.0, count: 100) {
        try? await Task.sleep(for: .seconds(wait))
        guard let self, !Task.isCancelled, self.microphoneWanted, self.glassesStatus == .connected else { break }
        self.updateMicrophone()
        try? await Task.sleep(for: .milliseconds(700))
        if self.glasses.isListening { break }
        if wait >= 2, self.micWorks { self.micWorks = false; self.scheduleRender() }
      }
      self?.micRetry = nil
      if let self, !self.micWorks { self.micWorks = true; self.scheduleRender() }
    }
  }

  /// What was being said when the recognizer stopped still counts.
  func flushUnfinished() {
    guard !unfinished.isEmpty else { return }
    let last = unfinished
    unfinished = ""
    if let assisting, assistant?.checkingIn != true { Task { await assisting.hear(last, toClaude: false) } }
  }

  /// "Claude, be quiet": the microphone goes off and the display clears until they press the button.
  func goQuiet() {
    stopChat()
    if assisting != nil { return pauseAssistant() }
    quiet = true
    show(.home)
    updateMicrophone()
  }

  func wake() {
    quiet = false
    screen = .home
    updateMicrophone()
  }

  func callChanged(_ on: Bool) {
    callEnding?.cancel()
    if on {
      guard !onCall else { return }
      onCall = true
      if screen == .listening { cancelListening() }
      checkIn(.call)
      updateMicrophone()
    } else if onCall {
      callEnding = Task { @MainActor in
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled else { return }
        onCall = false
        if assistant?.checkingIn == true, assistant?.pause == .call { keepGoing(quietly: true) }
        updateMicrophone()
        scheduleRender()
      }
    }
  }

  /// Turns voice on. It opens the Meta AI app the first time, so it has to follow a tap.
  func allowMicrophone() async -> Bool {
    if settings.simulatedGlasses { microphoneAllowed = true }
    if !microphoneAllowed { microphoneAllowed = await glasses.requestMicrophonePermission() }
    updateMicrophone()
    return microphoneAllowed
  }

  /// Start listening on the glasses for a spoken request. `already` when they're in the middle of saying it.
  func listen(_ intent: ListenIntent, already: Bool = false) {
    glasses.log.notice("Talk. Connected: \(!self.deaf), microphone allowed: \(self.microphoneAllowed), on: \(self.glasses.isListening), quiet: \(self.quiet)")
    if quiet { quiet = false; screen = .home }
    // Nothing would hear them, so say so instead of looking like it's listening.
    guard !deaf else {
      hint = "Your glasses aren't connected. You can type to me here."
      screen = .home
      return
    }
    if screen != .listening { before = screen }
    calledByName = false
    greeting = nil
    listenIntent = intent
    requestWhenAsked = requestInView
    partial = ""
    hint = nil
    if intent != .look { photo = nil }
    guard microphoneAllowed || settings.simulatedGlasses else {
      Task { @MainActor in
        if await allowMicrophone() { listen(intent) } else {
          hint = "I need the microphone. Turn on voice in the app's Settings."
          screen = .home
        }
      }
      return
    }
    screen = .listening
    // So a session they started a minute ago has a name by the time they've said it.
    if codeReady { refreshCodeSessions() }
    if let macChat { Task { await macChat.prepare() } }
    updateMicrophone()
    if !already { glasses.listenAfresh() }
    armListenDeadline(seconds: 12)
  }

  func armListenDeadline(seconds: Double) {
    listenDeadline?.cancel()
    listenDeadline = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(seconds))
      guard let self, !Task.isCancelled, self.screen == .listening else { return }
      if !self.partial.isEmpty || self.listenIntent == .look {
        // Taken before the recognizer called it final, so its final version must not run again.
        self.settledAt = Date()
        self.finishListening(self.partial)
      } else {
        self.glasses.log.notice("Heard nothing. Microphone on: \(self.glasses.isListening)")
        self.cancelListening()
        self.screen = self.before
      }
    }
  }

  func heard(_ text: String, isFinal: Bool) {
    // The recognizer may write just the name as a word like it. That only counts once it's sure nothing follows.
    let called = VoiceRouter.addressed(text) ?? (isFinal && VoiceRouter.soundsLikeName(text) ? "" : nil)
    if isFinal { glasses.log.notice("Heard speech. Words: \(text.split(separator: " ").count), listening: \(self.screen == .listening), for Claude: \(called != nil)") }
    if let at = settledAt {
      if isFinal || Date().timeIntervalSince(at) > 4 { settledAt = nil }
      if Date().timeIntervalSince(at) <= 4 { return }
    }
    if screen == .listening {
      // They may say "Claude" out of habit after pressing the button.
      let before = partial
      partial = called ?? text
      if calledByName {
        if isFinal { calledByName = false }
        // "Claude said he'd send it" starts like a request. It was about Claude, not to Claude.
        if called == nil {
          calledByName = false
          cancelListening()
          if let assisting, isFinal, assistant?.checkingIn != true { Task { await assisting.hear(text, toClaude: false) } }
          return
        }
      }
      // Hearing the same words again doesn't mean they're still talking.
      if isFinal, !partial.isEmpty { finishListening(partial) } else if isFinal || partial != before { armListenDeadline(seconds: Self.patience(partial)) }
    } else if let said = called {
      // Show the words as they arrive, from the moment Claude is called.
      listen(.command, already: true)
      calledByName = !isFinal
      unfinished = ""
      partial = said
      if isFinal, !said.isEmpty { finishListening(said) } else { armListenDeadline(seconds: Self.patience(said)) }
    } else if let assisting, assistant?.checkingIn != true {
      lastHeard = Date()
      assistant?.hearing = text
      unfinished = isFinal ? "" : text
      if isFinal { Task { await assisting.hear(text, toClaude: false) } }
    }
    // Everything else wasn't for Claude, so it's dropped right here.
  }

  /// Longer when they've stopped in the middle: "remind me to…"
  private static func patience(_ said: String) -> Double { said.isEmpty || VoiceRouter.unfinished(said) ? 8 : 2 }

  func cancelListening() {
    listenDeadline?.cancel()
    if screen == .listening { screen = before }
    updateMicrophone()
  }

  func finishListening(_ text: String) {
    let intent = listenIntent
    cancelListening()
    submit(text, intent: intent)
  }

  // MARK: What "Claude, …" means

  /// The run a follow-up goes to: the one on the display, or the draft being worked on.
  private var runInView: String? {
    switch before {
    case .run(let id), .approval(let id), .question(let id): id
    default: nil
    }
  }

  private static func project(of id: String, in sessions: [CodeSession]) -> String { sessions.first { $0.id == id }?.project ?? "" }

  private var spokenSessions: [SpokenSession] {
    var s = snapshot
    s.code?.only = nil
    return GlassesScreens.board(s).map { row in
      let session = codeSessions.first { $0.id == row.id }
      return SpokenSession(id: row.id, title: row.title, project: session?.project ?? "", open: session.map { $0.inPlay && ![.open, .background].contains($0.origin) } ?? (row.state != .earlier))
    }
  }

  private var voiceContext: VoiceContext {
    var c = VoiceContext()
    let run = runInView.flatMap { id in runs.first { $0.id == id } }
    let now = requestInView
    c.approvalUp = now != nil && now == requestWhenAsked
    c.approvalChanged = now != requestWhenAsked
    c.approvalUnread = now != nil && page < pageCount(of: before) - 1
    c.runDone = run?.feed.isBusy == false && run?.feed.needsYou == false
    c.checkingIn = assistant?.checkingIn == true
    c.options = run?.feed.question?.options
    c.runUp = run != nil
    c.reminderUp = before == .reminder && ringing != nil
    c.offerUp = offer != nil && [.wrapUp, .headsUp].contains(before)
    c.answerUp = before == .chat && chat.done && !chat.text.isEmpty
    c.assistantOn = assisting != nil
    c.draftOpen = draftId != nil
    c.codeReady = codeReady
    c.onCode = [.code, .destinations].contains(before)
    c.onAgents = before == .agents
    c.lookOn = settings.lookEnabled
    c.agents = settings.agents.map(\.name)
    c.targets = settings.code.targets.map(\.name)
    if codeReady {
      c.sessions = spokenSessions
      c.projects = codeProjects.map(\.name)
      c.runProject = run.flatMap { r in codeSessions.first { $0.id == r.id }?.project }
    }
    return c
  }

  /// Does what was asked, from anywhere.
  func command(_ text: String) {
    let run = runInView.flatMap { id in runs.first { $0.id == id } }
    if let c = choosing, let id = VoiceRouter.choose(text, from: spokenSessions.filter { c.ids.contains($0.id) }) { return openSession(id) }
    switch VoiceRouter.route(text, voiceContext) {
    case .approve(let yes):
      guard let asked = requestWhenAsked else { return }
      if let run { decide(runId: run.id, approvalId: asked, allow: yes) } else { settleAlert(asked, allow: yes) }
    case .confirmByTap:
      let changed = requestInView != requestWhenAsked
      screen = before
      let choosing = run?.feed.question != nil && requestInView == nil
      hint = choosing ? "Other people may be talking, so tap your answer."
        : !changed ? (assisting == nil ? "Say “allow it”, or tap Allow." : "Other people may be talking, so tap Allow to be sure.")
        : requestInView == nil ? "That one was already settled." : "That request changed. Check it and tap Allow."
    case .readFirst:
      screen = before
      hint = "There's more to read. Say “Claude, next”, then allow it."
    case .answer(let a):
      if let run, let q = run.feed.question { answer(runId: run.id, questionId: q.id, with: a) }
    case .ask(let q):
      if let assisting, assistant?.checkingIn != true { Task { await assisting.hear(q, toClaude: true) } }
      ask(q)
    case .look(let q): look(question: q)
    case .agent(let task, let name): startAgent(task, with: settings.agents.first { $0.name == name })
    case .code(let task, let cloud): say(task, cloud: cloud)
    case .followUp(let t):
      guard let id = run?.id ?? draftId else { return ask(t) }
      submit(t, intent: .followUp(runId: id))
    case .switchTo(let name):
      if let t = settings.code.targets.first(where: { $0.name == name }) { useTarget(t.id) }
    case .switchPlace(let place): switchPlace(place)
    case .assistant(let about): startAssistant(about: about)
    case .wrapUp(let h): wrapUp(h)
    case .capture: capture()
    case .nudge:
      show(.assistant)
      if let assisting {
        Task {
          await assisting.pause(false)
          await assisting.hear("What should I say or ask next?", toClaude: true)
          await assisting.refresh()
        }
      }
    case .make(let kind, let request): make(kind, request)
    case .stop:
      if let run, run.feed.isBusy { stop(runId: run.id); show(.run(run.id)) } else {
        let answering = chat.isBusy
        stopChat()
        // With nothing else to stop, it's the listening they mean.
        if !answering, assisting != nil, assistant?.checkingIn == false { return pauseAssistant() }
        show(assisting != nil ? .assistant : answering && !chat.text.isEmpty ? .chat : .home)
      }
    case .home: show(assisting == nil ? .home : .assistant)
    case .next: screen = before; turnPage(1)
    case .back:
      screen = before
      if page > 0 { turnPage(-1) } else { goBack() }
    case .showAgents: show(.agents)
    case .showCode: show(.code)
    case .nextSession: nextSession()
    case .openSession(let id): openSession(id)
    case .tellSession(let id, let what): tellSession(id, what)
    case .stopSession(let id): stopSession(id)
    case .whichSession(let name, let ids, let task):
      show(.code)
      choosing = (ids, task)
      let words = name.split(separator: " ").filter { !["the", "my", "one", "session"].contains($0) }.joined(separator: " ")
      hint = "A few match “\(words)”. Say which, or tap it."
    case .help: show(.help)
    case .showLast: showLast()
    case .textSize(let bigger):
      settings.largeText = bigger
      screen = before
      if before != .chat { tell(text, bigger ? "Bigger text is on. Say “smaller text” to go back." : "Back to regular text.") }
    case .lookIsOff: tell(text, Self.lookIsOff)
    case .keepGoing: keepGoing()
    case .remind(let r): remind(text, r)
    case .cancelReminder: cancelReminder(text)
    case .reminderDone: settleReminder(again: false)
    case .reminderAgain: settleReminder(again: true)
    case .offer(let yes): settleOffer(yes)
    case .quiet: goQuiet()
    case .saveAnswer: saveAnswer(text)
    case .newChat:
      newConversation()
      hint = "New conversation. What's on your mind?"
    case .missed: missed(text)
    case .rememberSeen(let what): rememberSeen(text, what)
    case .away(let place): travel(text, place)
    case .remember(let fact): remember(text, fact)
    case .todo(let what): addTodo(text, what)
    case .forget(let what): forget(text, what)
    case .finished(let what): finished(text, what)
    case .undo: tell(text, undo?() ?? "There's nothing to undo."); undo = nil
    case .brief: ask("Brief me on my day: what's coming up, what I should know going in, and what's still open.")
    }
  }
}
