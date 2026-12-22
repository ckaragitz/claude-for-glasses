import ClaudeKit
import Foundation

// Talking to Claude: "Claude, …" hands-free, the action button, or a tap.
extension AppModel {
  /// The microphone is on for "Claude, …" right now.
  var handsFreeOn: Bool { settings.handsFree && microphoneAllowed && glassesStatus == .connected }

  /// The one place that decides whether the microphone is on.
  func updateMicrophone() {
    let wanted = screen == .listening || handsFreeOn || assisting != nil && assistant?.checkingIn != true
    if wanted, microphoneAllowed || settings.simulatedGlasses { glasses.startListening() } else { glasses.stopListening() }
  }

  /// Turns voice on. It opens the Meta AI app the first time, so it has to follow a tap.
  func allowMicrophone() async -> Bool {
    if settings.simulatedGlasses { microphoneAllowed = true }
    if !microphoneAllowed { microphoneAllowed = await glasses.requestMicrophonePermission() }
    updateMicrophone()
    return microphoneAllowed
  }

  /// Start listening on the glasses for a spoken request.
  func listen(_ intent: ListenIntent) {
    if screen != .listening { before = screen }
    ringing = nil
    listenIntent = intent
    requestWhenAsked = requestInView
    partial = ""
    hint = nil
    if intent != .look { photo = nil }
    guard microphoneAllowed || settings.simulatedGlasses else {
      Task { @MainActor in
        if await allowMicrophone() { listen(intent) } else {
          hint = "Open the app on your iPhone and allow the microphone to talk to me."
          screen = .home
        }
      }
      return
    }
    screen = .listening
    updateMicrophone()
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
        self.cancelListening()
        self.screen = self.before
      }
    }
  }

  func heard(_ text: String, isFinal: Bool) {
    if let at = settledAt {
      if isFinal || Date().timeIntervalSince(at) > 4 { settledAt = nil }
      if Date().timeIntervalSince(at) <= 4 { return }
    }
    if screen == .listening {
      // They may say "Claude" out of habit after pressing the button.
      partial = VoiceRouter.addressed(text) ?? text
      if isFinal, !partial.isEmpty { finishListening(partial) } else { armListenDeadline(seconds: partial.isEmpty ? 8 : 3) }
    } else if let said = VoiceRouter.addressed(text) {
      // Show the words as they arrive, from the moment Claude is called.
      listen(.command)
      partial = said
      if isFinal, !said.isEmpty { finishListening(said) } else { armListenDeadline(seconds: said.isEmpty ? 8 : 3) }
    } else if let assisting, assistant?.checkingIn != true {
      lastHeard = Date()
      assistant?.hearing = text
      if isFinal { Task { await assisting.hear(text, toClaude: false) } }
    }
    // Everything else wasn't for Claude, so it's dropped right here.
  }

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
    c.assistantOn = assisting != nil
    c.draftOpen = draftId != nil
    c.codeReady = codeReady
    c.onCode = [.code, .destinations].contains(before)
    c.onAgents = before == .agents
    c.lookOn = settings.lookEnabled
    c.agents = settings.agents.map(\.name)
    c.targets = settings.code.targets.map(\.name)
    return c
  }

  /// Does what was asked, from anywhere.
  func command(_ text: String) {
    let run = runInView.flatMap { id in runs.first { $0.id == id } }
    switch VoiceRouter.route(text, voiceContext) {
    case .approve(let yes):
      guard let asked = requestWhenAsked else { return }
      if let run { decide(runId: run.id, approvalId: asked, allow: yes) } else { settleAlert(asked, allow: yes) }
    case .confirmByTap:
      let changed = requestInView != requestWhenAsked
      screen = before
      hint = !changed ? "Other people may be talking, so tap Allow to be sure."
        : requestInView == nil ? "That one was already settled." : "That request changed. Check it and tap Allow."
    case .readFirst:
      screen = before
      hint = "There's more to read. Say “Claude, next”, then allow it."
    case .answer(let a):
      if let run, let q = run.feed.question { answer(runId: run.id, questionId: q.id, with: a) }
    case .ask(let q):
      if let assisting { Task { await assisting.hear(q, toClaude: true) } }
      ask(q)
    case .look(let q): look(question: q)
    case .agent(let task, let name): startAgent(task, with: settings.agents.first { $0.name == name })
    case .code(let task, let cloud): say(task, cloud: cloud)
    case .followUp(let t):
      guard let id = run?.id ?? draftId else { return ask(t) }
      submit(t, intent: .followUp(runId: id))
    case .switchTo(let name):
      if let t = settings.code.targets.first(where: { $0.name == name }) { useTarget(t.id) }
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
        show(assisting != nil ? .assistant : answering && !chat.text.isEmpty ? .chat : .home)
      }
    case .home: show(assisting == nil ? .home : .assistant)
    case .next: screen = before; turnPage(1)
    case .back: screen = before; turnPage(-1)
    case .showAgents: show(.agents)
    case .showCode: show(.code)
    case .help: show(.help)
    case .showLast: showLast()
    case .textSize(let bigger):
      settings.largeText = bigger
      screen = before
      if before != .chat { tell(text, bigger ? "Bigger text is on. Say “smaller text” to go back." : "Back to regular text.") }
    case .lookIsOff: tell(text, "I can't see right now because Look is off. Turn it on in the app's Settings and ask me again.")
    case .keepGoing: keepGoing()
    case .remind(let what, let at): remind(text, what, at)
    case .cancelReminder: cancelReminder(text)
    case .remember(let fact): remember(text, fact)
    case .todo(let what): addTodo(text, what)
    case .forget(let what): forget(text, what)
    case .finished(let what): finished(text, what)
    case .undo: tell(text, undo?() ?? "There's nothing to undo."); undo = nil
    case .brief: ask("Brief me on my day: what's coming up, what I should know going in, and what's still open.")
    }
  }
}
