import ClaudeKit
import UIKit

// Assistant: it listens along, keeps a board, and turns it into something useful at the end.
extension AppModel {
  func startAssistant(about: String? = nil) {
    guard assisting == nil else { show(.assistant); return }
    guard microphoneAllowed || settings.simulatedGlasses || isDemo else {
      Task { @MainActor in
        if await allowMicrophone() { startAssistant(about: about) } else {
          hint = "Open the app on your iPhone and allow the microphone first."
          screen = .home
        }
      }
      return
    }
    let engine: any Assisting = if let key = KeyStore.load() {
      AssistantEngine(config: ClaudeConfig(apiKey: key), about: about ?? meetingNow, memory: settings.memory ? library.memory : MemoryGraph(), who: settings.situation)
    } else { DemoAssistant(about: about) }
    lastHeard = Date()
    checkInAt = 60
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
          if !b.markdown.isEmpty {
            self.library.draft = SavedNote(id: self.library.draft?.id ?? UUID(), title: b.title.isEmpty ? "Notes" : b.title, text: b.markdown)
            self.library.save()
          }
        case .thinking(let on): self.assistant?.thinking = on
        case .behind(let why): self.assistant?.problem = why
        case .spent(let d): self.spent(d)
        }
      }
    }
    let demo = isDemo
    assistantClock = Task { @MainActor [weak self] in
      let script = ["Sam says testing needs two more weeks", "Okay, let's go with October fourteenth. Priya, can you book the venue?"]
      var seconds = 0
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(5))
        guard let self, !Task.isCancelled else { return }
        seconds += 5
        if seconds % 60 == 0 { self.assistant?.minutes = seconds / 60 }
        if !demo, seconds >= self.checkInAt * 60 || Date().timeIntervalSince(self.lastHeard) > 15 * 60 { self.checkIn() }
        if demo, seconds / 5 <= script.count {
          self.assistant?.hearing = script[seconds / 5 - 1]
          await engine.hear(script[seconds / 5 - 1], toClaude: false)
        }
      }
    }
  }

  /// It never runs on unnoticed: after an hour, or a quiet quarter of an hour, it stops and asks.
  func checkIn() {
    guard let assisting, assistant?.checkingIn == false, assistant?.writing != true else { return }
    assistant?.checkingIn = true
    assistant?.hearing = ""
    updateMicrophone()
    Task { await assisting.pause(true) }
    if screen != .listening, !chat.isBusy { screen = .assistant }
    notifier.post(kind: "assistant", id: "checkin", category: "done", title: "Still going?", body: "Assistant stopped listening. Your notes are safe. Open Claude to carry on or wrap up.")
  }

  func keepGoing() {
    guard let assisting else { return }
    assistant?.checkingIn = false
    assistant?.problem = nil
    lastHeard = Date()
    checkInAt = (assistant?.minutes ?? 0) + 60
    notifier.clear(kind: "assistant", id: "checkin")
    Task { await assisting.pause(false) }
    updateMicrophone()
    show(.assistant)
  }

  /// A session the app never got to finish still leaves its notes.
  func recoverDraft() {
    guard var d = library.draft else { return }
    d.title += " (unfinished)"
    library.notes.insert(d, at: 0)
    library.draft = nil
    library.save()
  }

  /// Adds what the wearer is looking at (a whiteboard, a slide) to the board.
  func capture() {
    guard let assisting else { return look() }
    guard settings.lookEnabled else { hint = "Turn on Look in the app to use the camera"; return }
    show(.assistant)
    assistant?.hearing = "Taking a photo…"
    Task { @MainActor in
      do {
        let data = try await glasses.capturePhoto()
        guard let jpeg = UIImage(data: data).flatMap(Self.jpeg) else { throw GlassesController.LookError.failed("Unreadable photo") }
        assistant?.hearing = "Photo added"
        await assisting.see(jpeg)
      } catch {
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
    assistant?.writing = true
    assistant?.checkingIn = false
    assistant?.problem = nil
    screen = .wrapUp
    Task { @MainActor in
      do {
        let r = try await assisting.finish()
        self.assisting = nil
        assistantClock?.cancel()
        updateMicrophone()
        library.draft = nil
        guard !r.notes.isEmpty else { library.save(); assistant = nil; show(.home); return }
        let note = SavedNote(title: r.title.isEmpty ? "Notes" : r.title, text: r.notes)
        library.notes.insert(note, at: 0)
        if settings.memory { library.memory.merge(r.memory) }
        let saved = library.save()
        lastNote = note
        assistant?.board.title = note.title
        assistant?.result = r.notes
        assistant?.writing = false
        assistant?.handoffs = [.slides, .document]
        if !saved { assistant?.problem = "The notes couldn't be saved on this iPhone. Copy them from the app." }
        celebrations += 1
        Self.haptic(.success)
        if let handoff { make(handoff, defaultRequest(handoff, note.title), from: note) }
      } catch {
        // Nothing is lost: it keeps what was said, and "Try again" picks up from here.
        assistant?.writing = false
        assistant?.problem = "Couldn't write it up yet. \((error as? ClaudeAPIError)?.description ?? "Check your connection.")"
      }
    }
  }

  /// Stops and forgets everything that was said.
  func discardAssistant() {
    let engine = assisting
    assisting = nil
    assistantClock?.cancel()
    assistant = nil
    library.draft = nil
    library.save()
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
    let source = note ?? lastNote.flatMap { Date().timeIntervalSince($0.date) < 900 ? $0 : nil }
    let title = titleFor(request)
    let agents = agentEngine
    if assistant?.result != nil { assistant = nil }
    screen = assisting == nil ? .home : .assistant
    Task { @MainActor in
      let notes: String?
      if let source { notes = source.text } else { notes = await live?.context() }
      do {
        let brand = settings.workBrand
        let work = brand?.isWork(request)
        let run: any AgentRunning
        var note: String?
        var place: RunRecord.Place?
        // The place isn't known until they've answered, and by then the card is on screen.
        let card = Card()
        if let brand, work == nil, [.slides, .document, .design].contains(kind) {
          run = AskFirstRun(title: title, ask: "Is this for work or personal?", options: ["Work", "Personal"]) { [weak self] answer in
            guard let self else { throw CancellationError() }
            let isWork = answer.lowercased().contains("work") && brand.isWork(answer) != false
            // Anything more than the two choices ("for school") is worth passing on.
            let said = ["work", "personal"].contains(answer.lowercased()) ? request : "\(request) (\(answer))"
            let b = try await self.begin(kind, said, notes: notes, brand: isWork ? brand : nil, personal: !isWork, with: agents)
            await MainActor.run { card.model?.place = b.place }
            return (b.run, b.note)
          }
        } else {
          (run, note, place) = try await begin(kind, request, notes: notes, brand: work == true ? brand : nil, personal: work == false, with: agents)
        }
        let m = RunModel(run: run, mode: kind == .agent ? .agents : .assistant, title: title, place: place)
        card.model = m
        if let note { m.feed.apply(.note(note)) }
        runs.insert(m, at: 0)
        if kind != .agent { draftId = m.id }
        if live == nil { screen = .run(m.id) }
        follow(m)
      } catch {
        failed(request, "Couldn't start on that: \((error as? ClaudeAPIError)?.description ?? (error as? CodeModeError)?.description ?? error.localizedDescription)") { [weak self] in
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
    if kind != .agent {
      switch await startCowork(makePrompt(kind, request: request, notes: notes, inCowork: true, brand: brand, personal: personal)) {
      case .started(let r, let target): return (r, nil, .target(target))
      case .unavailable(let reason): why = reason
      }
    }
    if kind == .cowork {
      throw CodeModeError(why.map { "\($0), so Cowork can't open. Ask for slides, a document or a flyer and an agent will make it now." } ?? "Cowork needs your Mac. Connect it in Settings, My Mac.")
    }
    let task = makePrompt(kind, request: request, notes: notes, inCowork: false, brand: brand, personal: personal)
    let note = why.map { "\($0), so an agent is making this" }
    guard let rubric = makeRubric(kind, brand: brand) else { return (try await agents.start(task), note, .agent) }
    return (try await agents.make(task, rubric: rubric, work: brand != nil), note, .agent)
  }

  func forget(_ id: String) {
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
