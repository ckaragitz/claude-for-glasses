import ClaudeKit
import Foundation
import OSLog
import UIKit

// Talking to Claude: "Claude, …" hands-free, the action button, or a tap.
extension AppModel {
  /// The microphone is on for "Claude, …" right now.
  var handsFreeOn: Bool { settings.handsFree && microphoneAllowed && glassesStatus == .connected && !quiet && !onCall }

  /// Nothing can be heard: the glasses are off, asleep or out of range.
  var deaf: Bool { !settings.simulatedGlasses && glassesStatus != .connected }

  /// Why the microphone is off, for the log. Nil when it should be on.
  private var microphoneOff: String? {
    if !microphoneAllowed, !settings.simulatedGlasses { return "not allowed" }
    if onCall { return "on a call" }
    if micTest != nil || Sound.changing { return "trying out another one" }
    if glasses.takingPhoto { return "taking a photo" }
    if [.listening, .check].contains(screen) || mayGoOn != nil || handsFreeOn || nameTries != nil || assisting != nil && assistant?.checkingIn != true { return nil }
    return quiet ? "quiet" : settings.handsFree ? "not connected" : "hands-free is off"
  }
  private var microphoneWanted: Bool { microphoneOff == nil }

  /// The one place that decides whether the microphone is on.
  func updateMicrophone() {
    let off = microphoneOff
    if off != whyOff {
      whyOff = off
      glasses.log.notice("Microphone: \(off.map { "off, \($0)" } ?? "on", privacy: .public)")
    }
    if off == nil { glasses.startListening() } else { glasses.stopListening() }
  }

  /// Looks every two seconds whether they're heard, for as long as the glasses are connected. Whatever made it stop, and also when nothing
  /// says that it has, it starts again. The display only asks for "Claude, …" while it works.
  func watchHearing() {
    hearingClock?.cancel()
    micWorks = true
    hearingClock = Task { @MainActor [weak self] in
      var hearing = HearingWatch()
      while true {
        try? await Task.sleep(for: .seconds(2))
        guard let self, !Task.isCancelled, self.glassesStatus == .connected else { return }
        let step = hearing.look(self.glasses.speechNow, wanted: self.microphoneWanted, at: ProcessInfo.processInfo.systemUptime)
        if self.micWorks != hearing.works {
          self.micWorks = hearing.works
          self.glasses.log.notice("The microphone \(hearing.works ? "works again" : "should be on, and hears nothing", privacy: .public)")
          self.scheduleRender()
        }
        switch step {
        case .nothing: break
        case .start: self.microphoneStopped()
        case .replace:
          self.sentenceBroke()
          self.glasses.replaceSpeech()
        }
      }
    }
  }

  /// The recognizer stops now and then, sometimes for good reason. Back at once the first time, then
  /// less and less often, so it never fights for the microphone.
  func microphoneStopped() {
    sentenceBroke()
    guard micRetry == nil else { return }
    micRetry = Task { @MainActor [weak self] in
      for wait in [0.1, 1, 2, 5, 10] + Array(repeating: 30.0, count: 100) {
        try? await Task.sleep(for: .seconds(wait))
        guard let self, !Task.isCancelled, self.microphoneWanted, self.glassesStatus == .connected else { break }
        self.updateMicrophone()
        try? await Task.sleep(for: .milliseconds(700))
        if self.glasses.isListening { break }
      }
      self?.micRetry = nil
    }
  }

  /// The recognizer stopped, so no more of this sentence is coming.
  private func sentenceBroke() {
    flushUnfinished()
    // When it was only the name, the next sentence is the request, and doesn't need the name.
    if screen == .listening, calledByName, partial.isEmpty { if namePause.alone || onlyCalled { calledByName = false } else { cancelListening() } }
    sentence = nil
    settledAt = nil
    onlyCalled = false
    namePause = NamePause()
    nameClock?.cancel()
    nameClock = nil
  }

  /// What was being said when the recognizer stopped still counts.
  func flushUnfinished() {
    // Starting to listen again wipes the words since the last pause. In a longer message they count.
    if draft != nil, screen == .listening, !partial.isEmpty {
      draft?.words = Self.joined(draft?.words, partial)
      partial = ""
    }
    guard !unfinished.isEmpty else { return }
    let last = unfinished
    unfinished = ""
    if let assisting, assistant?.checkingIn != true { Task { await assisting.hear(last, toClaude: false) } }
  }

  /// "Claude, be quiet": the microphone goes off and the display clears until they press the button.
  func goQuiet() {
    hush()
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
      stopMicTest()
      hush()
      // A longer message is kept, to look over after the call.
      if screen == .listening, draft != nil { gather() }
      if screen == .listening { draft?.words.isEmpty == false ? checkDraft() : cancelListening() }
      checkIn(.call)
      updateMicrophone()
      // What's up may still ask them to say "Claude".
      scheduleRender()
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
    // The button, while Claude waits to hear what went wrong.
    if intent == .command, !already, let r = screen.feedbackId.flatMap(report), r.stage == .telling { return listen(.feedback(r.id, asks: r.opening)) }
    glasses.log.notice("Talk. Connected: \(!self.deaf), microphone allowed: \(self.microphoneAllowed), on: \(self.glasses.isListening), quiet: \(self.quiet)")
    stopMicTest()
    if quiet { quiet = false; screen = .home }
    // Nothing would hear them, so say so instead of looking like it's listening.
    guard !deaf else {
      hint = "Your glasses aren't connected. You can type to me here."
      screen = .home
      return
    }
    if ![.listening, .check].contains(screen) { before = screen }
    // Claude lets them talk. "Stop" is about its voice then, not about the work that's going on.
    let over = speaker.speaking, heardItself = speaker.echo != nil
    cutOff = over && already
    hush()
    if talks { voice?.getReady() }
    mayGoOn = nil
    earlyStarts.newQuestion()
    calledByName = false
    sendClock?.cancel()
    sendClock = nil
    bringBack = nil
    greeting = nil
    listenIntent = intent
    // To Claude Code, people say longer things. So it waits until they send it.
    draft = Self.takesLong(intent, runs) ? Draft(intent: intent) : nil
    requestWhenAsked = requestInView
    reportWhenAsked = before.feedbackId.flatMap(report).map { (id: $0.id, turn: $0.turn) }
    told = ""
    planWhenAsked = if case .plan(let id) = before { task(id).map { (id: id, turn: $0.turn) } } else { nil }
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
    if !already {
      speaker.forgetEcho(soon: true)
      // What it's in the middle of hearing may still have Claude's own words in it, or be what they've just closed or sent.
      let ending = settledAt.map { Date().timeIntervalSince($0) < 4 } == true
      glasses.listenAfresh(now: over || heardItself || ending)
    }
    if draft != nil { armDraftDeadline() } else { armListenDeadline(seconds: 12) }
  }

  /// `head` is when Claude starts on it, if it's a question for Chat.
  func armListenDeadline(seconds: Double, head: Double? = nil) {
    listenDeadline?.cancel()
    listenDeadline = Task { @MainActor [weak self] in
      if let head {
        try? await Task.sleep(for: .seconds(head))
        guard !Task.isCancelled else { return }
        self?.startAhead()
      }
      try? await Task.sleep(for: .seconds(seconds - (head ?? 0)))
      guard let self, !Task.isCancelled, self.screen == .listening else { return }
      if !self.partial.isEmpty || self.listenIntent == .look {
        // Sooner than they'd be sure to be done, so until then it can be taken back.
        self.countsNow(unless: (self.sentence?.changed ?? .now) + .seconds(Turn.open.wait), pressed: false)
      } else {
        self.glasses.log.notice("Heard nothing. Microphone on: \(self.glasses.isListening)")
        self.cancelListening()
        self.screen = self.before
      }
    }
  }

  func heard(_ text: String, isFinal: Bool) {
    var text = text
    // All of a sentence at once says nothing about when it began.
    let whole = sentence == nil && isFinal
    if sentence == nil { sentence = (text, .now, .now, nil, nil) } else if sentence?.text != text { sentence?.text = text; sentence?.changed = .now }
    defer {
      if isFinal {
        sentence = nil
        namePause = NamePause()
      }
      if !namePause.alone { nameClock?.cancel(); nameClock = nil }
    }
    // What was sent or closed is done, also when the glasses go on with the same sentence.
    let recent = settledAt.map { Date().timeIntervalSince($0) <= 4 } == true
    if settledAt != nil, isFinal || !recent { settledAt = nil }
    if let sent = sentence?.sent {
      text = Spoken.more(text, after: sent)
      if text != sentence?.text, goOn(with: text, isFinal: isFinal) { return }
      // Just after that, it may also be all of it once more, written in another way.
      if recent, text == sentence?.text {
        if isFinal { speaker.forgetEcho() }
        return
      }
      if text.isEmpty {
        // There was more for a moment, and the glasses took it back.
        if calledByName, screen == .listening { cancelListening() }
        namePause = NamePause()
        onlyCalled = false
        unfinished = ""
        if isFinal {
          glasses.log.notice("Nothing more in that sentence")
          logTimes()
          speaker.forgetEcho()
        }
        return
      }
    }
    // The microphone is only still on for the rest of their question.
    if mayGoOn != nil, !handsFreeOn, assisting == nil { return }
    let all = text
    // What they say a while after Claude is theirs, also when it's in Claude's words: "Say “Claude, take notes”."
    if !whole, let s = sentence, speaker.wasSilent(by: s.began) { speaker.forgetEcho() }
    // The microphone hears Claude too. Only what they said over it counts.
    if let own = speaker.echo {
      // Once their request has gone out, the same sentence can go on with Claude's answer to it.
      let after = calledByName && screen == .listening && !speaker.speaking ? sentence?.theirs : nil
      let mine = after.flatMap { Spoken.wearer(text, after: $0, over: own, projects: projectNames, learned: settings.learnedNames) }
        ?? Spoken.wearer(text, over: own, projects: projectNames, learned: settings.learnedNames, afterwards: speaker.silentAgain)
      if isFinal { speaker.forgetEcho() }
      guard let mine else {
        if isFinal { glasses.log.notice("Heard Claude's own voice. Words: \(text.split(separator: " ").count)") }
        return
      }
      text = mine
    }
    // They're trying out the name on the iPhone, so only a whole request is one. Unless they've pressed Talk, or Assistant listens to everyone.
    if let tries = nameTries, assisting == nil, ![.listening, .check].contains(screen) {
      guard isFinal else { return }
      nameTries = Array(([NameAttempt(heard: text)] + tries).prefix(8))
      let asks = VoiceRouter.asksSomething(text, learned: settings.learnedNames, projects: projectNames)
      glasses.log.notice("Trying the name. Words: \(text.split(separator: " ").count), a request: \(asks)")
      guard asks else { return }
    }
    // The recognizer may write just the name as a word like it. That only counts once it's sure nothing follows.
    let named = VoiceRouter.withName(text, settings.learnedNames)
    var called = addressed(text, isFinal: isFinal) ?? (isFinal && VoiceRouter.soundsLikeName(named) ? "" : nil)
    namePause.hear(text, learned: settings.learnedNames, at: ProcessInfo.processInfo.systemUptime)
    // They said the name, saw that it was heard, and went on.
    if called == nil, calledByName, screen == .listening { called = namePause.alone ? "" : namePause.request(text, projects: projectNames) }
    onlyCalled = called == ""
    if isFinal {
      glasses.log.notice("Heard speech. Words: \(text.split(separator: " ").count), listening: \(self.screen == .listening), for Claude: \(called != nil), name: \(VoiceRouter.name(in: named).rawValue, privacy: .public)")
      logTimes()
    }
    // Right behind what was sent, only the next "Claude" counts. Anything else may still be the end of it, and a new sentence the same words again.
    if recent, sentence?.sent == nil || called == nil && !calledByName && !namePause.alone { return }
    if screen == .check {
      // Only what belongs to the list. Anything else wasn't for Claude.
      if isFinal, let c = VoiceRouter.draft(text), c.message.isEmpty { draftCommand(c.does) } else if isFinal { _ = aside(text) }
      return
    }
    if screen == .listening, draft != nil {
      if isFinal, aside(text) { return }
      return dictated(text, isFinal: isFinal)
    }
    if screen == .listening, let r = listenIntent.feedback.flatMap(report), r.stage == .telling { return telling(text, isFinal: isFinal) }
    if screen == .listening {
      // Whatever was put aside is gone once there's a request.
      if !calledByName || called?.isEmpty == false { bringBack = nil }
      if calledByName, called == nil, !isFinal, partial.isEmpty, namePause.undecided(text) { return }
      // They may be starting over. So far it's only the name, also when the glasses write "cloud".
      if !told.isEmpty, namePause.alone, !isFinal || !VoiceRouter.isCommand(text) {
        partial = told
        // The glasses called that over too, so what comes next is something new. What they'd begun only counts when nothing comes.
        if isFinal { told = "" }
        return armListenDeadline(seconds: Turn.rest)
      }
      // They may say "Claude" out of habit after pressing the button.
      let before = partial
      // "Close" is a command here, also when it's how the glasses write their "Claude". After pressing the button nobody needs the name.
      let said = called == "" && !calledByName && named != text && VoiceRouter.isCommand(text) ? text : called ?? addressed(text) ?? text
      // The rest of what the glasses called over in the middle. With the name again, it's something new.
      partial = told.isEmpty || called?.isEmpty == false ? said : Turn.whole(told, then: said, voiceContext)
      if calledByName {
        if isFinal { calledByName = false }
        // "Claude said he'd send it" starts like a request. It was about Claude, not to Claude.
        if called == nil {
          cancelListening()
          // They didn't close it themselves, so the name still counts if that's what it turns out to be.
          namePause.count(false)
          if let assisting, isFinal, assistant?.checkingIn != true { Task { await assisting.hear(text, toClaude: false) } }
          return
        }
      }
      // It's turning into a longer one for Claude Code, so a pause doesn't send it any more.
      if listenIntent == .command, partial.split(separator: " ").count > Self.long, isForCode(partial) {
        draft = Draft(intent: .command)
        calledByName = false
        cutOff = false
        if isFinal { draft?.words = partial; partial = "" } else if partial != said { draft?.words = told; partial = said }
        return armDraftDeadline()
      }
      // Hearing the same words again doesn't mean they're still talking.
      if isFinal || partial != before { weigh(isFinal: isFinal) }
    } else if let said = called {
      // They've closed the listening screen, and it's still the same "Claude".
      if said.isEmpty, namePause.counted { return }
      // Show the words as they arrive, from the moment Claude is called.
      nameCounts(isFinal ? "at the end" : "with words")
      // Claude is silent from here on.
      sentence?.theirs = Spoken.cameIn(text, in: all)
      calledByName = !isFinal
      partial = said
      weigh(isFinal: isFinal)
    } else if let assisting, assistant?.checkingIn != true {
      lastHeard = Date()
      assistant?.hearing = text
      unfinished = isFinal ? "" : text
      if isFinal { Task { await assisting.hear(text, toClaude: false) } }
    } else if namePause.alone, !namePause.counted, nameClock == nil {
      let came = Spoken.cameIn(text, in: all)
      nameClock = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .seconds(NamePause.sign))
        // Not when they've pressed Talk meanwhile, or gone on. And an answer that's being given isn't stopped for what may be another word.
        guard let self, !Task.isCancelled, self.namePause.alone, self.assisting == nil, self.nameTries == nil, ![.listening, .check].contains(self.screen),
              !self.speaker.speaking, self.answerVoice == nil, !self.chat.isBusy else { return }
        let was = (photo: self.photo, greeting: self.greeting, hint: self.hint)
        self.nameCounts("after a pause")
        self.calledByName = true
        // The rest of this sentence isn't Claude's own voice, also when it's about what Claude just said.
        self.sentence?.theirs = came
        // Unless something newer came up meanwhile.
        self.bringBack = { [weak self] in
          guard let self else { return }
          if self.photo == nil { self.photo = was.photo }
          if self.greeting == nil { self.greeting = was.greeting }
          if self.hint == nil { self.hint = was.hint }
        }
        self.waitForMore("")
      }
    }
    // Everything else wasn't for Claude, so it's dropped right here.
  }

  private func logTimes() {
    if let s = sentence { glasses.log.notice("It took \(GlassesController.seconds(since: s.began), format: .fixed(precision: 2)) s, and the last new word came \(GlassesController.seconds(since: s.changed), format: .fixed(precision: 2)) s ago") }
  }

  /// What they've said so far is sent or closed before the recognizer calls it final, so none of it may run again.
  func settled() {
    settledAt = Date()
    let all = sentence?.text
    sentence?.sent = all
    sentence?.theirs = nil
    namePause = NamePause()
  }

  /// They've pressed the button to send it. The glasses write a little later than people speak, so the last words may still be on their way.
  /// It goes once no new word has come for a moment, and after a second and a half at the latest. Pressing again sends it right away.
  func sendOnceWritten(by last: ContinuousClock.Instant? = nil) {
    let latest = last ?? .now + .seconds(1.5)
    guard sendClock == nil else { return sendNow(unless: .now) }
    guard writtenBy(latest) > .now else { return sendNow(unless: latest) }
    // If that was all, the answer is on its way already.
    startAhead()
    sendClock = Task { @MainActor [weak self] in
      while let at = self?.writtenBy(latest), at > .now {
        try? await Task.sleep(until: at, clock: .continuous)
        if Task.isCancelled { return }
      }
      guard let self else { return }
      self.sendClock = nil
      guard self.screen == .listening else { return }
      self.wentOut = .now
      self.sendNow(unless: latest)
    }
  }

  /// It may have turned into a longer message since they pressed, or ended with "start over".
  private func sendNow(unless until: ContinuousClock.Instant) {
    if draft != nil {
      guard let c = VoiceRouter.draft(partial), c.does != .more else { return draftCommand(.send) }
      settled()
      return settle(c)
    }
    countsNow(unless: until, pressed: true)
  }

  /// What they've said is their request. It may be sooner than it's sure that they're done. When more of it comes in after all, before
  /// `until`, its answer is taken back. That's only for a question for Chat, because nothing else can be.
  private func countsNow(unless until: ContinuousClock.Instant, pressed: Bool) {
    let may = sentence.flatMap { s in
      until > .now && isForChat(partial)
        ? MayGoOn(until: until, pressed: pressed, intent: listenIntent, before: before, byName: calledByName, cutOff: cutOff, sent: s.sent, theirs: s.theirs, told: told, namePause: namePause, spoken: speaker.trace,
                  prompt: prompt, photo: photo, chat: chat, turns: turns, again: again)
        : nil
    }
    // The recognizer may still be in the middle of it, and its final version must not run again.
    if sentence != nil, !partial.isEmpty { settled() }
    // Already now, so that the microphone stays on for the rest.
    mayGoOn = may
    finishListening(partial)
    guard let may else { return }
    // It went somewhere else after all.
    guard screen == .chat, chat.isBusy else { mayGoOn = nil; return updateMicrophone() }
    Task { @MainActor [weak self] in
      await self?.surelyDone()
      guard let self, self.mayGoOn?.at == may.at else { return }
      self.mayGoOn = nil
      self.updateMicrophone()
    }
  }

  /// A question that counted before it was sure that they were done, and how things were until then.
  struct MayGoOn {
    let at = ContinuousClock.now
    var until: ContinuousClock.Instant
    /// They sent it themselves, and only their last words are still missing.
    let pressed: Bool
    let intent: ListenIntent
    let before: GlassesScreen
    let byName: Bool
    let cutOff: Bool
    let sent: String?
    let theirs: Int?
    let told: String
    let namePause: NamePause
    let spoken: (spoken: [(text: String, until: ContinuousClock.Instant)], stoppedAt: ContinuousClock.Instant)
    let prompt: String?
    let photo: UIImage?
    let chat: Feed
    let turns: [ChatTurn]
    let again: (() -> Void)?
  }

  /// They did go on: "what's the weather in Lisbon", and then "on Friday". It listens again as if the question had never counted.
  private func goOn(with more: String, isFinal: Bool) -> Bool {
    guard let q = mayGoOn, q.until > .now, screen == .chat, let s = sentence else { return false }
    // Once Claude has been saying the answer for a moment, it may be Claude.
    if let since = speaker.audible, since > q.at, ContinuousClock.now - since > .seconds(0.5) { return false }
    let belongs = Turn.isMore(more)
    // The next word decides, so it gets the time to come in.
    if belongs == nil { mayGoOn?.until = max(q.until, s.changed + .seconds(0.8)) }
    guard belongs == true else { return false }
    glasses.log.notice("They went on after it counted, so that answer is taken back")
    chatTask?.cancel()
    // It may have been answered already. The next question waits for this.
    let engine = chatEngine
    takingBack = Task { await engine.takeBack() }
    waitingQuestion = nil
    (prompt, photo, chat, turns, again) = (q.prompt, q.photo, q.chat, q.turns, q.again)
    listen(q.intent, already: true)
    guard screen == .listening else { return true }
    before = q.before
    calledByName = q.byName
    cutOff = q.cutOff
    told = q.told
    namePause = q.namePause
    speaker.trace = q.spoken
    settledAt = nil
    sentence?.sent = q.sent
    sentence?.theirs = q.theirs
    heard(s.text, isFinal: isFinal)
    if q.pressed, screen == .listening { sendOnceWritten(by: q.until) }
    return true
  }

  /// Until they can't go on any more. What does something waits for that.
  func surelyDone() async {
    while let until = mayGoOn?.until, until > .now, !Task.isCancelled { try? await Task.sleep(until: until, clock: .continuous) }
  }

  /// It went out by itself just now, so this press was still meant to send it, and not for what came up instead.
  func pressedTooLate() -> Bool {
    defer { wentOut = nil }
    return wentOut.map { ContinuousClock.now - $0 < .seconds(0.7) } == true
  }

  /// When their last word is surely there. One that stops in the middle gets longer: "What's the weather in".
  private func writtenBy(_ latest: ContinuousClock.Instant) -> ContinuousClock.Instant {
    guard let s = sentence else { return .now }
    return min(latest, s.changed + .seconds(turn(partial).tail))
  }

  /// They're talking to Claude, so the listening screen comes up.
  private func nameCounts(_ how: String) {
    if let s = sentence { glasses.log.notice("The name counts \(how, privacy: .public), \(GlassesController.seconds(since: s.began), format: .fixed(precision: 2)) s after the first word") }
    listen(.command, already: true)
    namePause.count()
    unfinished = ""
  }

  /// The words after "Claude", also when the glasses write this wearer's name for it their own way.
  private func addressed(_ text: String, isFinal: Bool = true) -> String? {
    VoiceRouter.addressed(VoiceRouter.withName(text, settings.learnedNames), projects: projectNames, isFinal: isFinal)
  }

  // MARK: Trying out the name

  func startNaming() {
    guard nameTries == nil else { return }
    hush()
    nameTries = []
    updateMicrophone()
  }

  func stopNaming() {
    guard nameTries != nil else { return }
    nameTries = nil
    updateMicrophone()
  }

  func learnName(_ name: String) {
    guard !settings.learnedNames.contains(name) else { return }
    settings.learnedNames.append(name)
    glasses.log.notice("Learned another word for the name. Words: \(self.settings.learnedNames.count)")
    Self.haptic(.success)
  }

  /// Their folders and their Claude Projects.
  private var projectNames: [String] { codeProjects.map(\.name) + boards.map(\.name) }

  /// Whether they sound done. Only a question for Chat gets the short wait, because its answer can still be taken back.
  private func turn(_ said: String) -> Turn {
    let t = Turn.of(said)
    return t == .done && (draft != nil || !isForChat(said)) ? .open : t
  }

  /// What they've said goes out once the glasses call it over. They also do that in a longer pause, and then the rest comes as a sentence of its own.
  private func weigh(isFinal: Bool) {
    guard isFinal, !partial.isEmpty else { return waitForMore(partial) }
    // In a meeting the next sentence may be anyone's. And where Claude gave them choices, each may be all they say: "Plan A".
    guard assisting == nil, choosing == nil, before.planId == nil, before.feedbackId == nil, VoiceRouter.stopsShort(partial, voiceContext) else { return finishListening(partial) }
    glasses.log.notice("It stops in the middle, so the rest gets \(Turn.rest, format: .fixed(precision: 1)) s. Words: \(self.partial.split(separator: " ").count)")
    told = partial
    armListenDeadline(seconds: Turn.rest)
  }

  /// They've said this much. It counts when nothing more comes.
  private func waitForMore(_ said: String) {
    let t = turn(said)
    armListenDeadline(seconds: t.wait, head: t.head)
  }

  func cancelListening() {
    listenDeadline?.cancel()
    sendClock?.cancel()
    sendClock = nil
    cutOff = false
    calledByName = false
    bringBack?()
    bringBack = nil
    if screen == .listening { screen = before }
    updateMicrophone()
  }

  func finishListening(_ text: String) {
    let intent = listenIntent, over = cutOff
    lastWord = sentence?.changed
    if sendClock != nil || !text.isEmpty { wentOut = .now }
    if !text.isEmpty { bringBack = nil }
    // Closing the listening screen drops it, and this is what it was for.
    let head = ahead
    ahead = nil
    cancelListening()
    cutOff = over
    ahead = head
    asSpoken(true) { submit(text, intent: intent) }
    // It wasn't a question for Chat after all.
    dropAhead()
    cutOff = false
  }

  // MARK: A head start

  /// A question that has gone out before it's sure that they're done, and what it was told about the sessions on their computer.
  struct Ahead {
    let start: HeadStart
    let at: ContinuousClock.Instant
    /// Which engine is answering it.
    let madeWith: String
    let listed: [CodeSession]
    let mayPass: Bool
  }

  /// They've been quiet for a moment. A question for Chat goes out already, and nothing on the glasses changes until it's sure that they're done.
  private func startAhead() {
    guard screen == .listening, ahead == nil, draft == nil, isForChat(partial) else { return }
    guard earlyStarts.start(at: ProcessInfo.processInfo.systemUptime) else { return }
    let engine = chatEngine, question = partial, known = context(for: partial), takingBack = takingBack
    ahead = Ahead(
      start: HeadStart(question, spent: { [weak self] d in Task { @MainActor [weak self] in self?.spent(d) } }) { sure in
        await takingBack?.value
        await (engine as? MacChat)?.setPlanOnly(false)
        return engine.ask(question, photo: nil, context: known.isEmpty ? nil : known, sure: sure)
      },
      at: .now, madeWith: chatMadeWith, listed: pointable, mayPass: canHandOver)
  }

  /// Only a question, because dropping one does no harm. Everything the app does by itself waits until they're done.
  private func isForChat(_ said: String) -> Bool {
    guard isSetUp, !said.isEmpty, !VoiceRouter.unfinished(said), assisting == nil, !chat.isBusy, waitingQuestion == nil, overToday == nil,
      choosing == nil, before.planId == nil, before.feedbackId == nil, before.failedId == nil else { return false }
    if listenIntent == .ask { return true }
    guard listenIntent == .command, case .ask = VoiceRouter.route(said, voiceContext) else { return false }
    return true
  }

  /// The answer that's on its way to this, if there is one.
  func takeAhead(_ text: String) -> Ahead? {
    guard let a = ahead, a.start.fits(text), a.madeWith == chatMadeWith else { return nil }
    ahead = nil
    a.start.take()
    return a
  }

  func dropAhead() {
    guard let a = ahead else { return }
    ahead = nil
    a.start.drop()
    glasses.log.notice("A head start was dropped after \(GlassesController.seconds(since: a.at), format: .fixed(precision: 1)) s. Still listening: \(self.screen == .listening)")
    let engine = chatEngine, more = screen == .listening
    Task {
      // Once it has really stopped. What it used until then counts for the day, and Claude Code on their computer gets ready for the rest.
      try? await Task.sleep(for: .milliseconds(300))
      spent(await engine.takeOwed())
      if more { await (engine as? MacChat)?.prepare() }
    }
  }

  /// What went wrong takes more than one breath, so it ends once they've been quiet for a moment.
  private func telling(_ text: String, isFinal: Bool) {
    let said = told.isEmpty ? addressed(text) ?? text : text
    // The end of what they'd said before Claude asked.
    if told.isEmpty {
      if case .feedback(_, nil, _) = VoiceRouter.route(said, voiceContext) { return }
      if let r = listenIntent.feedback.flatMap(report), let first = r.said.first, VoiceRouter.isStart(said, of: first) { return }
    }
    let now = Self.joined(told, said)
    if isFinal { told = now } else if now == partial { return }
    partial = now
    guard !now.isEmpty else { return }
    listenDeadline?.cancel()
    listenDeadline = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(VoiceRouter.unfinished(now) ? 6 : 3))
      guard let self, !Task.isCancelled, self.screen == .listening else { return }
      // Its final version must not run again.
      if self.told != self.partial { self.settled() }
      self.finishListening(self.partial)
    }
  }

  /// "Claude, I found a bug", in the middle of a longer message. They also talk about bugs of their own there, so it has to be all
  /// they say, or clearly be about this app.
  private func aside(_ text: String) -> Bool {
    // As if the work it's for were up: then only what can't be about that is sure.
    var c = voiceContext
    c.runUp = true
    guard let words = addressed(text), case .feedback(let kind, let said, true) = VoiceRouter.route(words, c) else { return false }
    partial = ""
    asSpoken(true) { startFeedback(kind, said: said, sure: true, words: words) }
    return true
  }

  // MARK: A longer message

  /// From this many words, a request for Claude Code is a longer one.
  static let long = 25
  /// Up to this many, there's nothing to check.
  private static let short = 15

  private static func takesLong(_ intent: ListenIntent, _ runs: [RunModel]) -> Bool {
    switch intent {
    case .codeTask, .codePickup, .project: true
    case .followUp(let id): runs.first { $0.id == id }?.isCode == true
    default: false
    }
  }

  static func joined(_ a: String?, _ b: String) -> String { [a ?? "", b].filter { !$0.isEmpty }.joined(separator: " ") }

  /// Whether what they're saying goes to Claude Code.
  private func isForCode(_ said: String) -> Bool {
    guard codeReady else { return false }
    var c = voiceContext
    // "There's a bug, when I press save…", said to a job. In a longer message they see where it goes before it does.
    if before.feedbackId == nil, case .feedback(_, _, false) = VoiceRouter.route(said, c) { c.notFeedback = true }
    switch VoiceRouter.route(said, c) {
    case .tellSession, .project(.tell): return true
    // With a plan or a report up it's a change to that, however long it is.
    case _ where before.planId != nil || before.feedbackId != nil: return false
    case .code: return true
    case .followUp: return runInView.map { id in runs.first { $0.id == id }?.isCode == true } ?? false
    default: return false
    }
  }

  /// More of a longer message. Only "send it", the button, or a very long silence ends it.
  private func dictated(_ text: String, isFinal: Bool) {
    // "Claude, …" out of habit, at the very start.
    let said = draft?.words.isEmpty == true ? addressed(text) ?? text : text
    if let c = VoiceRouter.draft(said) {
      partial = said
      if isFinal { return settle(c) }
      // Said clearly and then nothing more: no need to wait for the recognizer to be sure.
      listenDeadline?.cancel()
      listenDeadline = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .seconds(1.2))
        guard let self, !Task.isCancelled, self.screen == .listening, self.draft != nil, self.partial == said else { return }
        self.settled()
        self.settle(c)
      }
      return
    }
    if isFinal {
      draft?.words = Self.joined(draft?.words, said)
      partial = ""
    } else if partial != said { partial = said } else { return }
    armDraftDeadline()
  }

  private func settle(_ c: (message: String, does: DraftCommand)) {
    partial = ""
    if !c.message.isEmpty { draft?.words = Self.joined(draft?.words, c.message) }
    draftCommand(c.does)
  }

  private func armDraftDeadline() {
    listenDeadline?.cancel()
    let nothing = draft?.words.isEmpty != false && partial.isEmpty
    listenDeadline = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(nothing ? 30 : 90))
      guard let self, !Task.isCancelled, self.screen == .listening, self.draft != nil else { return }
      if nothing { self.draftCommand(.cancel) } else { self.gather(); self.checkDraft() }
    }
  }

  /// The words since the last pause belong to it too.
  private func gather() {
    draft?.words = Self.joined(draft?.words, partial)
    if !partial.isEmpty { settled() }
    partial = ""
  }

  /// Send, start over, add more or cancel: by voice or with a button.
  func draftCommand(_ c: DraftCommand) {
    guard let d = draft else { return }
    if sendClock != nil { wentOut = .now }
    sendClock?.cancel()
    sendClock = nil
    switch c {
    case .cancel:
      listenDeadline?.cancel()
      draft = nil
      partial = ""
      screen = before == .check || before == .listening ? .home : before
      updateMicrophone()
    case .startOver:
      partial = ""
      settledAt = nil
      draft = Draft(intent: d.intent)
      armDraftDeadline()
    case .more:
      guard screen == .check else { return }
      settledAt = nil
      var again = Draft(intent: d.intent)
      again.words = d.words
      listenIntent = d.intent
      partial = ""
      hint = nil
      draft = again
      screen = .listening
      updateMicrophone()
      glasses.listenAfresh()
      armDraftDeadline()
    case .send where screen == .check: sendDraft()
    case .send:
      gather()
      guard let words = draft?.words, !words.isEmpty else { return draftCommand(.cancel) }
      if words.split(separator: " ").count <= Self.short { sendDraft() } else { checkDraft() }
    }
  }

  /// What it came down to, to look over before it goes. Their own words are there until the list is.
  func checkDraft() {
    guard var d = draft, !d.words.isEmpty else { return }
    listenDeadline?.cancel()
    let reader = settings.code.active.flatMap(client(for:))
    d.reading = reader != nil
    draft = d
    screen = .check
    updateMicrophone()
    guard let reader else { return }
    Task { @MainActor in
      let list = await reader.outline(d.words)
      guard draft?.words == d.words, draft?.reading == true else { return }
      draft?.reading = false
      guard let list else { return }
      draft?.title = list.title
      draft?.steps = list.steps
      draft?.project = list.project
    }
  }

  private func sendDraft() {
    guard let d = draft else { return }
    listenDeadline?.cancel()
    draft = nil
    // Their exact words, and the list they said yes to.
    let list = d.steps.count > 1 ? "\n\nIn short, and checked by me:\n" + d.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n") : ""
    let text = d.words + list
    bySpeech = true
    defer { bySpeech = false }
    glasses.log.notice("Sending a longer message. Words: \(d.words.split(separator: " ").count), with a list: \(!list.isEmpty)")
    screen = before == .check || before == .listening ? .home : before
    updateMicrophone()
    if d.intent == .command {
      switch VoiceRouter.route(d.words, voiceContext) {
      case .code(_, let cloud): cloud ? say(text, cloud: true, titled: d.title) : sendTask(text, project: d.project, titled: d.title)
      case .tellSession(let id, _): tellSession(id, text, titled: d.title)
      case .project(.tell(let spot, _)): tellProject(spot, text)
      case .followUp:
        if let id = runInView { submit(text, intent: .followUp(runId: id), titled: d.title) } else { sendTask(text, project: d.project, titled: d.title) }
      default: command(d.words)
      }
    } else if d.intent == .codeTask {
      sendTask(text, project: d.project, titled: d.title)
    } else {
      submit(text, intent: d.intent, titled: d.title)
    }
  }

  // MARK: What "Claude, …" means

  /// The run a follow-up goes to: the one on the display, or the draft being worked on.
  private var runInView: String? {
    if let id = before.failedId, case .run(let r)? = notices[id]?.source { return r }
    return before.runId
  }

  private static func project(of id: String, in sessions: [CodeSession]) -> String { sessions.first { $0.id == id }?.project ?? "" }

  private var spokenSessions: [SpokenSession] {
    onBoard.map { row in
      let session = codeSessions.first { $0.id == row.id }
      return SpokenSession(id: row.id, title: row.title, project: project(of: row.id, titled: row.title), open: session.map { $0.inPlay && ![.open, .background].contains($0.origin) } ?? (row.state != .earlier),
                           finished: row.state == .done)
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
    let asked = before.projectView == nil ? nil : askInView
    c.options = run?.feed.question?.options ?? asked.flatMap { $0.ask.tool == nil && !$0.ask.late ? $0.ask.options : nil }
    c.boards = boards
    c.onlyFolders = onlyFolders
    c.projectUp = before.projectView?.spot
    if let v = before.projectView {
      if case .ideas = v { c.ideasUp = true; c.ideasAsked = true }
      if case .one(let p) = v { c.ideasUp = board(p)?.ideas.isEmpty == false }
      if case .merge = v { c.mergeAsked = true }
      c.mergeUp = settings.mergeFromGlasses && v.spot.flatMap(thread)?.pull?.canMerge == true && v.spot.flatMap(thread)?.state == .review
    }
    c.runUp = run != nil
    c.planUp = before.planId != nil
    c.notFeedback = notFeedback
    c.reminderUp = before == .reminder && ringing != nil
    c.offerUp = offer != nil && [.wrapUp, .headsUp].contains(before)
    c.answerUp = [.chat, .full(nil)].contains(before) && chat.done && !chat.text.isEmpty
    c.ideaUp = run?.feed.ideas.isEmpty == false && c.runDone
    c.assistantOn = assisting != nil
    c.draftOpen = draftId != nil
    c.codeReady = codeReady
    c.onCode = [.code, .destinations].contains(before)
    c.onAgents = before == .agents
    c.lookOn = settings.lookEnabled
    c.talks = talks
    c.agents = settings.agents.map(\.name)
    c.targets = settings.code.targets.map(\.name)
    if codeReady {
      c.sessions = spokenSessions
      c.projects = codeProjects.map(\.name)
      c.runProject = run.flatMap { r in r.isCode ? project(of: r.id, titled: r.title) : codeSessions.first { $0.id == r.id }?.project }.flatMap { $0.isEmpty ? nil : $0 }
    }
    return c
  }

  /// Does what was asked, from anywhere.
  func command(_ text: String) {
    let run = runInView.flatMap { id in runs.first { $0.id == id } }
    if let c = choosing, let id = VoiceRouter.choose(text, from: spokenSessions.filter { c.ids.contains($0.id) }) { return openSession(id) }
    // With a plan or its question up, what they say is about that. Except "set a timer", and things like that.
    // What they type in Chat is for Chat: a plan has a field of its own on the iPhone.
    if bySpeech, case .plan(let id) = screen, let t = task(id) {
      let options = t.question?.asked.options, picked = options.flatMap { VoiceRouter.picked(text, from: $0) } != nil
      // Claude was reading it out, so this is about the voice. The task stays.
      if cutOff, !picked, VoiceRouter.onlyHushes(text) { hint = "It's still here. Say “Claude, drop it” if you don't want it."; return }
      if let c = VoiceRouter.plan(text, question: options), picked || !VoiceRouter.means(VoiceRouter.route(text, voiceContext), ratherThan: c, said: text) { return follow(c, id) }
    }
    // With a job up that didn't finish, "try again" is about that. Anything else for it is a follow-up.
    if bySpeech, let id = screen.failedId, let c = VoiceRouter.failed(text) {
      switch c {
      case .retry:
        retry(notice: id)
        return
      case .later: return later()
      case .dismiss: return dismiss(notice: id)
      }
    }
    // The same for a report. While Chat's field asks something about it, what's typed there counts too.
    if case .feedback(let id) = screen, let r = report(id), bySpeech || reportAsks != nil {
      if cutOff, VoiceRouter.onlyHushes(text) { hint = "It's still here. Say “Claude, drop it” if you don't want it."; return }
      let route = VoiceRouter.route(text, voiceContext)
      // One of its options is the answer, whatever else it could mean. "There's a bug in the timer" is what's wrong, or an answer. Once
      // it's written, it's another one.
      var more = r.stage == .asking && r.question.flatMap { VoiceRouter.picked(text, from: $0.options) } != nil
      if case .feedback(_, let said, _) = route { more = more || [.sorting, .asking].contains(r.stage) || r.stage == .telling && said != nil }
      if let c = VoiceRouter.feedback(text, at: r), more || !VoiceRouter.means(route, ratherThan: c, said: text) { return follow(c, report: id) }
    }
    let route = VoiceRouter.route(text, voiceContext)
    didStep(route.step)
    switch route {
    case .feedback(let kind, let said, let sure): startFeedback(kind, said: said, sure: sure, words: text)
    case .approve(let yes):
      guard let asked = requestWhenAsked else { return }
      if let run { decide(runId: run.id, approvalId: asked, allow: yes) }
      else if let spot = before.projectView?.spot { screen = before; decideThread(spot, ask: asked, allow: yes) }
      else { settleAlert(asked, allow: yes) }
    case .confirmByTap:
      let changed = requestInView != requestWhenAsked
      screen = before
      let choosing = (run?.feed.question != nil || askInView != nil) && requestInView == nil
      hint = choosing ? "Other people may be talking, so tap your answer."
        : !changed ? (assisting == nil ? "Say “allow it”, or tap Allow." : "Other people may be talking, so tap Allow to be sure.")
        : requestInView == nil ? "That one was already settled." : "That request changed. Check it and tap Allow."
    case .readFirst:
      screen = before
      hint = "There's more to read. Say “Claude, next”, then allow it."
    case .answer(let a):
      if let run, let q = run.feed.question { answer(runId: run.id, questionId: q.id, with: a) }
      else if let asked = askInView { screen = before; answerThread(asked.spot, ask: asked.ask.id, with: a) }
    case .ask(let q):
      if let assisting, assistant?.checkingIn != true { Task { await assisting.hear(q, toClaude: true) } }
      ask(q)
    case .look(let q): look(question: q)
    case .agent(let task, let name): startAgent(task, with: settings.agents.first { $0.name == name })
    case .code(let task, let cloud): say(task, cloud: cloud, seeing: run?.id)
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
    case .stop where cutOff:
      if run?.feed.isBusy == true { hint = "Say “Claude, stop” again to stop the job." }
    case .stop where before.projectView?.spot.map { !$0.isLead && thread($0)?.state == .working } == true:
      if let spot = before.projectView?.spot { screen = before; stopThread(spot) }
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
    case .dictate: listen(.codeTask)
    case .view(let v): view(v, of: run)
    case .nextSession: nextSession()
    case .openSession(let id): openSession(id)
    case .tellSession(let id, let what): tellSession(id, what)
    case .stopSession(let id): stopSession(id)
    case .whichSession(let name, let ids, let task):
      show(.code)
      choosing = (ids, task)
      let words = name.split(separator: " ").filter { !["the", "my", "one", "session"].contains($0) }.joined(separator: " ")
      hint = "A few match “\(words)”. Say which, or tap it."
    case .project(let c): project(c)
    case .help: show(.help)
    case .showLast:
      if showLast(), chat.done, bySpeech { sayAll(chat.text) }
    case .readAloud: readAloud(text)
    case .voice(let on): switchVoice(text, on)
    case .textSize(let bigger):
      settings.largeText = bigger
      screen = before
      // Its pages are others now, and a yes needs all of them read.
      if before.feedbackId != nil { page = 0; cardSince = .now }
      else if before != .chat { tell(text, bigger ? "Bigger text is on. Say “smaller text” to go back." : "Back to regular text.") }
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

  /// Another way to look at what's up, or what they want done about it.
  private func view(_ v: ProgressView, of run: RunModel?) {
    screen = before
    guard let run, run.detailed else {
      // An answer in Chat, or an agent's report, which has its pages right there.
      if v == .full { run == nil ? show(.full(nil)) : turnPage(1) } else if v == .short, run == nil { show(.chat) }
      return
    }
    switch v {
    case .desktop: show(run.feed.isBusy ? .desktop(run.id) : .run(run.id))
    case .steps, .short: show(.run(run.id))
    case .full: show(run.feed.done && !run.feed.answer.isEmpty ? .full(run.id) : .run(run.id))
    case .ideas: show(.ideas(run.id))
    case .doIt: if let idea = run.feed.ideas.first { doIdea(run.id, idea, spoken: true) }
    case .keepWaiting: keepWaiting(run.id)
    }
  }
}
