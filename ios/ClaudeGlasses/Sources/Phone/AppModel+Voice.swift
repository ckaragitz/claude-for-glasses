import ClaudeKit
import Foundation

// Talking to Claude: "Claude, …" hands-free, the action button, or a tap.
extension AppModel {
  /// The microphone is on for "Claude, …" right now.
  var handsFreeOn: Bool { settings.handsFree && microphoneAllowed && glassesStatus == .connected }

  /// The one place that decides whether the microphone is on.
  func updateMicrophone() {
    let wanted = screen == .listening || handsFreeOn || assisting != nil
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
    listenIntent = intent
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
    } else if let assisting {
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
    c.approvalUp = run?.feed.approval != nil || before == .alert && alerts.first?.attention.kind == .approval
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
      if let run, let a = run.feed.approval { decide(runId: run.id, approvalId: a.id, allow: yes) } else { settleAlert(allow: yes) }
    case .confirmByTap:
      screen = before
      hint = "Other people may be talking, so tap Allow to be sure."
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
          await assisting.hear("What should I say or ask next?", toClaude: true)
          await assisting.refresh()
        }
      }
    case .make(let kind, let request): make(kind, request)
    case .stop:
      if let run, run.feed.isBusy { stop(runId: run.id); show(.run(run.id)) } else { chatTask?.cancel(); show(assisting == nil ? .home : .assistant) }
    case .home: show(assisting == nil ? .home : .assistant)
    case .next: screen = before; turnPage(1)
    case .back: screen = before; turnPage(-1)
    case .showAgents: show(.agents)
    case .showCode: show(.code)
    }
  }
}
