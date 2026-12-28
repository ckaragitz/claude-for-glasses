import ClaudeKit
import UIKit

// Assistant: it listens along, keeps a board, and turns it into something useful at the end.
extension AppModel {
  func startAssistant(about: String? = nil) {
    guard assisting == nil else { show(.assistant); return }
    guard isSetUp || isDemo else { return tell(nil, Unavailable.notSetUp.description) }
    guard !deaf else {
      hint = "Put your glasses on first. Assistant listens through them."
      screen = .home
      return
    }
    let macs = workers(for: .assistant)
    if macs.isEmpty, let over = overToday { return tell(nil, over) }
    guard microphoneAllowed || settings.simulatedGlasses else {
      Task { @MainActor in
        if await allowMicrophone() { startAssistant(about: about) } else {
          hint = "I need the microphone. Turn on voice in the app's Settings."
          screen = .home
        }
      }
      return
    }
    let demo = isDemo
    // Their computer does the thinking when it's awake. The key steps in only if they allow it, and has money left.
    let key = overToday == nil && order(for: .assistant).contains(.remote) ? KeyStore.load() : nil
    let engine: any Assisting = demo ? DemoAssistant(about: about)
      : AssistantEngine(config: key.map { ClaudeConfig(apiKey: $0) }, computers: macs, about: about ?? meetingNow, memory: settings.memory ? library.memory : MemoryGraph(),
                        who: settings.situation, budget: key == nil ? nil : assistantBudget)
    lastHeard = Date()
    checkInAt = 60
    hush()
    assisting = engine
    assistant = AssistantPanel(board: AssistantBoard(title: about ?? ""))
    screen = .assistant
    updateMicrophone()
    Task { @MainActor [weak self] in
      for await u in engine.updates {
        guard let self, self.assisting === engine else { return }
        switch u {
        case .board(let b):
          // A new thing worth saying gets a light tap on the phone.
          if !b.suggestion.isEmpty, b.suggestion != self.assistant?.board.suggestion { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
          self.assistant?.board = b
          self.assistant?.problem = nil
          // Saved as it goes: only the board, never what was said.
          if !b.markdown.isEmpty, !demo {
            self.library.draft = SavedNote(id: self.library.draft?.id ?? UUID(), title: b.title.isEmpty ? "Notes" : b.title, text: b.markdown)
            self.library.save()
          }
        case .thinking(let on): self.assistant?.thinking = on
        case .behind(let why): self.assistant?.problem = why
        case .spent(let d): self.spent(d)
        }
      }
    }
    // With no key to fall back on, say right away when there's nobody there, instead of listening for nothing.
    if !demo, key == nil {
      Task { @MainActor [weak self] in
        guard await firstAwake(macs).isEmpty, let self, self.assisting === engine else { return }
        self.discardAssistant()
        self.failed("Assistant", Unavailable.notConnected.description) { [weak self] in self?.startAssistant(about: about) }
      }
    }
    assistantClock = Task { @MainActor [weak self] in
      let script = ["Sam says testing needs two more weeks", "Okay, let's go with October fourteenth. Priya, can you book the venue?"]
      var seconds = 0
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(5))
        guard let self, !Task.isCancelled else { return }
        seconds += 5
        if seconds % 60 == 0 { self.assistant?.minutes = seconds / 60 }
        // Never in the middle of someone's sentence.
        let still = Date().timeIntervalSince(self.lastHeard)
        if !demo, seconds >= self.checkInAt * 60 && still > 120 || still > 15 * 60 { self.checkIn(.unsure) }
        if demo, seconds / 5 <= script.count {
          self.assistant?.hearing = script[seconds / 5 - 1]
          await engine.hear(script[seconds / 5 - 1], toClaude: false)
        }
      }
    }
  }

  /// What this session may still spend: the most for one job, or what's left of today.
  private var assistantBudget: Double? {
    let job = settings.budgetCents > 0 ? Double(settings.budgetCents) / 100 : nil
    let day = settings.dailyCents > 0 ? max(0, Double(settings.dailyCents) / 100 - library.spend.today()) : nil
    return [job, day].compactMap { $0 }.min()
  }

  /// They asked it to stop listening for a bit.
  func pauseAssistant() {
    checkIn(.asked)
    screen = .assistant
  }

  /// It never runs on unnoticed: after an hour, or a quiet quarter of an hour, it stops and asks.
  /// It also stops for a phone call, or when the glasses come off.
  func checkIn(_ why: AssistantPanel.Pause) {
    guard let assisting, assistant?.checkingIn == false, assistant?.writing != true else { return }
    flushUnfinished()
    assistant?.pause = why
    assistant?.confirmingWrap = false
    assistant?.checkingIn = true
    assistant?.hearing = ""
    updateMicrophone()
    Task { await assisting.pause(true) }
    if screen != .listening, !chat.isBusy, requestInView == nil { screen = .assistant }
    switch why {
    case .unsure: notifier.post(kind: "assistant", id: "checkin", category: "done", title: "Still going?", body: "Assistant stopped listening. Your notes are safe. Open Claude to carry on or wrap up.")
    case .glassesOff: notifier.post(kind: "assistant", id: "checkin", category: "done", title: "Your glasses disconnected", body: "Your notes up to now are safe. Put them back on to keep going, or wrap up in Claude.")
    case .asked, .call: break
    }
  }

  /// `quietly` carries on without taking the display.
  func keepGoing(quietly: Bool = false) {
    guard let assisting else { return }
    assistant?.confirmingWrap = false
    guard assistant?.checkingIn == true else { return }
    assistant?.checkingIn = false
    assistant?.problem = nil
    lastHeard = Date()
    checkInAt = (assistant?.minutes ?? 0) + 60
    notifier.clear(kind: "assistant", id: "checkin")
    Task { await assisting.pause(false) }
    updateMicrophone()
    if !quietly { show(.assistant) }
  }

  /// A session the app never got to finish still leaves its notes.
  func recoverDraft() {
    // Samples from the demo aren't anyone's notes.
    let samples = DemoAssistant.boards.map(\.markdown)
    if let d = library.draft, samples.contains(d.text) { library.draft = nil }
    library.notes.removeAll { samples.contains($0.text) }
    guard var d = library.draft else { return }
    d.title += " (unfinished)"
    library.notes.insert(d, at: 0)
    library.draft = nil
    library.save()
  }

  /// Adds what the wearer is looking at (a whiteboard, a slide) to the board.
  func capture() {
    guard let assisting else { return look() }
    guard settings.lookEnabled else { assistant?.problem = "Look is off. Turn it on in the app's Settings to add photos."; return }
    guard assistant?.checkingIn != true else { return }
    show(.assistant)
    assistant?.hearing = "Taking a photo…"
    Task { @MainActor in
      do {
        let data = try await glasses.capturePhoto()
        guard let jpeg = UIImage(data: data).flatMap(Self.jpeg) else { throw GlassesController.LookError.failed("Unreadable photo") }
        assistant?.hearing = "Photo added"
        await assisting.see(jpeg)
      } catch {
        guard self.assisting === assisting else { return }
        assistant?.hearing = ""
        assistant?.problem = "Couldn't take the photo."
      }
    }
  }

  /// Writes up the notes and, if asked, sends them somewhere.
  func wrapUp(_ handoff: Handoff? = nil) {
    // Already written: this is the "what next?" choice.
    if assistant?.result != nil || assisting == nil {
      if let handoff, let note = lastNote { make(handoff, defaultRequest(handoff, note.title), from: note) }
      return
    }
    guard let assisting, assistant?.writing != true else { return }
    page = 0
    // The end of the last sentence may not have been settled yet.
    let last = assistant?.checkingIn == true ? "" : unfinished
    unfinished = ""
    assistant?.writing = true
    assistant?.checkingIn = false
    assistant?.confirmingWrap = false
    assistant?.problem = nil
    screen = .wrapUp
    notifier.clear(kind: "assistant", id: "checkin")
    let demo = assisting is DemoAssistant
    finishing { [self] in
      do {
        if !last.isEmpty { await assisting.hear(last, toClaude: false) }
        let r = try await assisting.finish()
        // Discarded, or everything was erased, while it was writing.
        guard self.assisting === assisting else { return }
        self.assisting = nil
        assistantClock?.cancel()
        updateMicrophone()
        library.draft = nil
        guard !r.notes.isEmpty else { library.save(); assistant = nil; show(.home); return }
        let note = SavedNote(title: (r.title.isEmpty ? "Notes" : r.title) + (demo ? " (demo)" : ""), text: r.notes)
        library.notes.insert(note, at: 0)
        let earlier = library.memory
        if settings.memory, !demo { library.memory.merge(r.memory) }
        let saved = library.save()
        if settings.memory, !demo, !r.memory.entries.isEmpty {
          assistant?.remembered = r.memory.entries.count
          undo = { [weak self] in
            self?.library.memory = earlier
            self?.library.save()
            return "Forgotten. The notes are still there."
          }
        }
        lastNote = note
        assistant?.board.title = note.title
        assistant?.result = r.notes
        if screen == .assistant { screen = .wrapUp }
        assistant?.writing = false
        assistant?.handoffs = [.slides, .document]
        if !saved { assistant?.problem = "The notes couldn't be saved on this iPhone. Copy them from the app." }
        Self.haptic(.success)
        if let handoff { make(handoff, defaultRequest(handoff, note.title), from: note) } else if settings.headsUps, !demo { offerReminder(for: r.memory) }
      } catch {
        guard self.assisting === assisting else { return }
        // Nothing is lost: it keeps what was said, and "Try again" picks up from here.
        assistant?.writing = false
        assistant?.problem = "Couldn't write it up yet. \((error as? ClaudeAPIError)?.description ?? "Check your connection.")"
      }
    }
  }

  /// Something they said they'd do, with a day on it: one offer to remind them, for the soonest.
  func offerReminder(for made: MemoryDelta, at now: Date = Date()) {
    let promises = made.entries.compactMap { e -> (String, String, Date)? in
      guard e.kind == .todo, !e.done, (e.owner ?? "").lowercased() == "me", let due = e.due, let at = Reminder.date(in: due, now: now), at > now else { return nil }
      return (e.name, due, at)
    }
    guard let (what, _, at) = promises.min(by: { $0.2 < $1.2 }) else { return }
    let r = Reminder(text: what, at: at)
    offer = Offer(text: "You said you'd \(what.prefix(1).lowercased() + what.dropFirst()). Remind you \(r.when(from: now))?", yes: "Remind me")
    offered = { [weak self] in
      guard let self else { return }
      self.set(r)
      self.undo = { [weak self] in self?.dropReminder(r.id); return "Canceled." }
      self.screen = .wrapUp
      self.hint = "I'll remind you \(r.when())."
    }
  }

  /// Keeps the board as the notes, for when they can't be written up right now.
  func saveAsIs() {
    guard let engine = assisting, let board = assistant?.board else { return show(.home) }
    let note = SavedNote(title: board.title.isEmpty ? "Notes" : board.title, text: board.markdown)
    if !board.markdown.isEmpty { library.notes.insert(note, at: 0); lastNote = note }
    library.draft = nil
    let saved = library.save()
    assisting = nil
    assistantClock?.cancel()
    assistant = nil
    Task { await engine.discard() }
    updateMicrophone()
    show(.home)
    hint = board.markdown.isEmpty ? nil : saved ? "Saved to your notes: \(note.title)" : "The notes couldn't be saved on this iPhone."
  }

  /// Stops and forgets everything that was said.
  func discardAssistant() {
    let engine = assisting
    assisting = nil
    assistantClock?.cancel()
    assistant = nil
    library.draft = nil
    library.save()
    unfinished = ""
    disconnectClock?.cancel()
    notifier.clear(kind: "assistant", id: "checkin")
    Task { await engine?.discard() }
    updateMicrophone()
    show(.home)
  }

  private func defaultRequest(_ h: Handoff, _ title: String) -> String {
    switch h {
    case .slides: "Make a presentation from these notes: \(title)"
    case .document: "Write this up as a document: \(title)"
    case .design: "Make a one-page flyer from these notes: \(title)"
    case .agent: "Take care of the to-dos in these notes: \(title)"
    case .cowork: "Help me work on this: \(title)"
    }
  }

  // MARK: Making things together

  /// Slides, documents, flyers and anything "in Cowork" open a Cowork session in the Claude app on the wearer's
  /// Mac, and stay open for changes. An agent does the rest, and stands in when
  /// the Mac is asleep, locked or not connected.
  func make(_ kind: Handoff, _ request: String, from note: SavedNote? = nil) {
    let live = assisting
    if workers(for: .files).isEmpty, let over = overToday { return tell(request, over) }
    // The last meeting's notes only go along when that's what they mean.
    let meant = request.range(of: #"\b(this|these|that|those|it|notes?|meeting|we (said|talked|discussed))\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    let source = note ?? lastNote.flatMap { meant && Date().timeIntervalSince($0.date) < 900 ? $0 : nil }
    let title = titleFor(request)
    let agents = workEngine, mine = epoch
    if assistant?.result != nil { assistant = nil }
    offer = nil
    offered = nil
    let mark = Sending(title: title, mode: kind == .agent ? .agents : .assistant, remote: kind != .cowork && workers(for: .files).isEmpty)
    if live == nil { sending = mark; screen = .starting; hint = nil } else { screen = .assistant }
    finishing { [self] in
      let notes: String?
      // Only the notes leave a session, never what people said.
      if let source { notes = source.text } else { notes = await live?.notesSoFar() }
      do {
        let brands = settings.brands
        let making = [.slides, .document, .design].contains(kind)
        let choice = BrandChoice(request, from: brands)
        let run: any AgentRunning
        var note: String?
        var place: RunRecord.Place?
        // The place isn't known until they've answered, and by then the card is on screen.
        let card = Card()
        if making, !brands.isEmpty, choice == .unclear {
          let q = BrandChoice.question(for: brands)
          run = AskFirstRun(title: title, ask: q.text, options: q.options) { [weak self] answer in
            guard let self else { throw CancellationError() }
            let (brand, also) = BrandChoice.answer(answer, from: brands)
            let b = try await self.begin(kind, also.map { "\(request) (\($0))" } ?? request, notes: notes, brand: brand, personal: brand == nil, with: agents)
            await MainActor.run { card.model?.place = b.place }
            return (b.run, b.note)
          }
        } else {
          var brand: Brand?
          if case .use(let b) = choice, kind != .agent { brand = b }
          (run, note, place) = try await begin(kind, request, notes: notes, brand: brand, personal: choice == .none, with: agents)
        }
        guard epoch == mine else { _ = await run.dismiss(); return }
        let m = RunModel(run: run, mode: kind == .agent ? .agents : .assistant, title: title, place: place)
        card.model = m
        if let note { m.feed.apply(.note(note)) }
        m.asked = title
        m.sent = mark.since
        runs.insert(m, at: 0)
        if kind != .agent { draftId = m.id }
        if sending?.since == mark.since {
          let stop = sending?.stop == true
          sending = nil
          if stop { await run.interrupt() }
        }
        if live == nil, screen == .starting { screen = .run(m.id) }
        follow(m)
      } catch {
        guard epoch == mine else { return }
        if sending?.since == mark.since { sending = nil }
        couldnt(request, Self.why(error, "Couldn't start on that"), askedFrom: live == nil ? .starting : .home) { [weak self] in
          self?.make(kind, request, from: source)
        }
      }
    }
  }

  @MainActor private final class Card { weak var model: RunModel? }

  /// Starts the work in Cowork, or with an agent. The note says why it isn't in Cowork.
  private func begin(_ kind: Handoff, _ request: String, notes: String?, brand: Brand?, personal: Bool,
                     with agents: any AgentStarting) async throws -> (run: any AgentRunning, note: String?, place: RunRecord.Place) {
    var why: String?
    // Asking for Cowork by name is asking for their Mac.
    if kind == .cowork || !workers(for: .files).isEmpty {
      switch await startCowork(makePrompt(kind, request: request, notes: notes, inCowork: true, brand: brand, personal: personal)) {
      case .started(let r, let target): return (r, nil, .target(target))
      case .unavailable(let reason): why = reason
      }
    }
    if kind == .cowork {
      throw CodeModeError(why.map { "\($0), so Cowork can't open. Ask for slides, a document or a flyer and I'll make it another way." } ?? "Cowork needs your Mac. Connect it in Settings, My Mac.")
    }
    let task = makePrompt(kind, request: request, notes: notes, inCowork: false, brand: brand, personal: personal) + aboutThem(for: request)
    let run = if let rubric = makeRubric(kind, brand: brand) { try await agents.make(task, rubric: rubric, brand: brand?.id) } else { try await agents.start(task) }
    let note = why.map { "\($0), so \(computer(of: run) == nil ? "an agent" : "Claude Code") is doing this" }
    return (run, note, place(of: run))
  }

  func forget(_ id: String) {
    undo = nil // it could bring this back
    library.memory.forget(id)
    library.save()
  }

  func deleteNote(_ id: UUID) {
    library.notes.removeAll { $0.id == id }
    if lastNote?.id == id { lastNote = nil }
    library.save()
  }

  func forgetEverything() {
    library.notes = []
    library.memory = MemoryGraph()
    library.draft = nil
    lastNote = nil
    undo = nil
    library.save()
  }
}
