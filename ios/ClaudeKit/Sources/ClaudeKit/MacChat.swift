import Foundation

/// Chat answered by the Claude Code on the wearer's own computer, on their Claude plan (`code-server/`), or with their key.
/// The conversation is kept here and goes with each question, so it carries on whoever answers next.
public actor MacChat: ChatAnswering {
  private let computers: [CodeServerClient]
  private let key: (any ChatAnswering)?
  private let web: Bool
  private let idleReset: TimeInterval
  private let patience: Double
  private let probe: Double

  private struct Said { let q: String, a: String, mail: Bool }
  private var said: [Said] = []
  /// How many of those the key's engine was part of, or has been told about.
  private var keyKnows = 0
  /// The last question is part of the conversation.
  private var counted = false
  /// How much the key's engine knew before it was asked that question. Nil when it wasn't.
  private var keyKnew: Int?
  private var keyAsked = Date.distantPast
  private var lastAsk = Date.distantPast
  private var chat = UUID().uuidString
  private var planOnly = false
  /// Where each kind of question goes, first choice first.
  private var routes: [Work: [Place]] = [:]
  private func route(_ w: Work) -> [Place] { routes[w] ?? [.local, .remote] }
  /// The computer that answered last goes first, so one that's asleep doesn't slow every question.
  private var lastGood = 0
  private static let asleep = Unavailable.notConnected.description

  /// `key` answers when no computer does, unless `setRoutes` says otherwise. `patience` is how long to wait for a first sign of an answer.
  public init(computers: [CodeServerClient], key: (any ChatAnswering)?, web: Bool = true, idleReset: TimeInterval = 15 * 60, patience: Double = 15, probe: Double = 1.5) {
    self.computers = computers
    self.key = key
    self.web = web
    self.idleReset = idleReset
    self.patience = patience
    self.probe = probe
  }

  /// When the day's spending limit is reached, the plan can still answer but the key can't.
  public func setPlanOnly(_ on: Bool) { planOnly = on }

  /// Switching places keeps the conversation.
  public func setRoutes(_ to: [Work: [Place]]) { routes = to }

  public func takeOwed() async -> Double { await key?.takeOwed() ?? 0 }

  public func reset() async {
    forget()
    await key?.reset()
  }

  public func takeBack() async {
    if counted { said.removeLast() }
    counted = false
    // Its engine may have been done with it already. It also goes back to before it was told what the computer had answered.
    guard let knew = keyKnew else { return }
    (keyKnows, keyKnew) = (knew, nil)
    await key?.takeBack()
  }

  private func forget() {
    said = []
    keyKnows = 0
    (counted, keyKnew) = (false, nil)
    chat = UUID().uuidString
  }

  /// They've started talking, so Claude Code can start too. By the time they've finished, it's ready.
  public func prepare() async {
    if Date().timeIntervalSince(lastAsk) > idleReset { forget() }
    guard computers.indices.contains(lastGood), route(.chat).first == .local || route(.web).first == .local else { return }
    lastAsk = Date()
    let body: JSON = ["chat": .string(chat), "system": .string(glassesSystemPrompt), "web": .bool(web),
                      "history": Self.history(said)]
    _ = try? await computers[lastGood].send("POST", "/v1/chat/warm", body: body, timeout: 5)
  }

  public nonisolated func ask(_ text: String, photo: Data?, context: String?) -> AsyncStream<HudEvent> { ask(text, photo: photo, context: context, early: nil, sure: { true }) }

  public nonisolated func ask(_ text: String, photo: Data?, context: String?, sure: @escaping @Sendable () async -> Bool) -> AsyncStream<HudEvent> {
    ask(text, photo: photo, context: context, early: UUID().uuidString, sure: sure)
  }

  /// `early` is what their computer knows it by while it may still be taken back.
  private nonisolated func ask(_ text: String, photo: Data?, context: String?, early: String?, sure: @escaping @Sendable () async -> Bool) -> AsyncStream<HudEvent> {
    AsyncStream { c in
      let task = Task {
        await self.run(text, photo: photo, context: context, early: early, sure: sure) { c.yield($0) }
        c.finish()
      }
      c.onTermination = { _ in task.cancel() }
    }
  }

  private enum Outcome: Sendable {
    /// `mail` when it came from their email.
    case answered(String, stop: String, mail: Bool)
    /// Nothing was shown, so someone else can still answer.
    case unanswered(String)
    /// It broke off after the wearer saw part of it.
    case cutOff
    case cancelled
  }

  private func run(_ text: String, photo: Data?, context: String?, early: String?, sure: @escaping @Sendable () async -> Bool, emit: @escaping @Sendable (HudEvent) -> Void) async {
    let started = Date()
    if Date().timeIntervalSince(lastAsk) > idleReset { forget() }
    lastAsk = Date()
    (counted, keyKnew) = (false, nil)
    let mine = chat
    emit(.phase(.thinking, photo == nil ? "Thinking" : "Looking"))

    var why: String?, capped = false
    var places = route(Work.of(text, photo: photo != nil, web: web))
    // Only their computer can read their email, so that goes first even when the other is quicker. "What else did it say" goes there too.
    if Work.isMail(text) || said.last?.mail == true, let at = places.firstIndex(of: .local) { places.insert(places.remove(at: at), at: 0) }
    for (n, place) in places.enumerated() {
      if Task.isCancelled { return }
      switch place {
      case .local:
        guard let reason = await askComputers(text, photo: photo, context: context, chat: mine, started: started, early: early, sure: sure, emit: emit) else { return }
        why = why ?? reason
      case .remote:
        guard let key else { continue }
        if planOnly { capped = true; continue }
        let next = places.dropFirst(n + 1).contains(.local) && !computers.isEmpty
        guard let reason = await askKey(key, text, photo: photo, context: context, chat: mine, elseTry: next, sure: sure, emit: emit) else { return }
        why = why ?? reason
      }
    }
    if Task.isCancelled { return }
    if capped { why = "\(why.map { "\($0) You've also" } ?? "You've") reached the most you set for a day, so your key won't be used." }
    emit(.error(why ?? Self.asleep, retryable: true))
  }

  /// Nil when it was answered, or there's nothing more to do. Otherwise why no computer could, with nothing shown yet.
  private func askComputers(_ text: String, photo: Data?, context: String?, chat mine: String, started: Date, early: String?, sure: @escaping @Sendable () async -> Bool, emit: @escaping @Sendable (HudEvent) -> Void) async -> String? {
    var why: String?
    let up = probes()
    for i in order where await up[i].value {
      if Task.isCancelled { return nil }
      let mac = computers[i]
      let body = question(text, photo: photo, context: context, system: glassesSystemPrompt, history: said, chat: chat, once: false, early: early)
      // Claude Code there holds its web searches until it hears this.
      let counts = Task {
        guard let early, await sure(), !Task.isCancelled else { return }
        _ = try? await mac.send("POST", "/v1/chat/counts", body: ["early": .string(early)], timeout: 5)
      }
      defer { counts.cancel() }
      switch await stream(mac, body, photo: photo, emit: emit) {
      case .answered(let a, let stop, let mail):
        lastGood = i
        // A declined question stays out of the conversation, as it does with the key.
        if stop != "refusal", await sure(), !Task.isCancelled, mine == chat {
          said.append(Said(q: text, a: a, mail: mail))
          counted = true
        }
        emit(.note("Answered on your Claude plan"))
        emit(.phase(.done, "Done"))
        emit(.done(stopReason: stop, elapsedMs: Int(Date().timeIntervalSince(started) * 1000)))
        return nil
      case .unanswered(let reason): why = why ?? reason
      case .cutOff:
        emit(.error("The connection to your computer dropped. Try again.", retryable: true))
        return nil
      case .cancelled: return nil
      }
    }
    return why ?? Self.asleep
  }

  /// The same with their key. `elseTry` when a computer can still answer, so a failure isn't shown.
  private func askKey(_ key: any ChatAnswering, _ text: String, photo: Data?, context: String?, chat mine: String, elseTry: Bool, sure: @escaping @Sendable () async -> Bool, emit: @escaping @Sendable (HudEvent) -> Void) async -> String? {
    // The key's engine forgets after a pause too, counted from the last thing it was asked.
    if Date().timeIntervalSince(keyAsked) >= idleReset - 5 { keyKnows = 0 }
    // It searches the web, so it isn't told what an email said.
    let missed = said.dropFirst(keyKnows).map { "Wearer: \($0.q)\nYou: \($0.mail ? "(answered from their email, which you can't see)" : $0.a)" }
    let earlier = missed.isEmpty ? nil : "Said since then in this conversation, answered by you:\n\n" + missed.joined(separator: "\n\n")
    let all = [earlier, context].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    keyAsked = Date()
    keyKnew = keyKnows
    var answer = ""
    for await e in key.ask(text, photo: photo, context: all.isEmpty ? nil : all, sure: sure) {
      if elseTry, answer.isEmpty, case .error(let why, _) = e { return why }
      emit(e)
      if case .text(let t) = e { answer += t }
      if case .done(let stop, _) = e, stop != "refusal", await sure(), !Task.isCancelled, mine == chat {
        said.append(Said(q: text, a: answer, mail: false))
        keyKnows = said.count
        counted = true
      }
    }
    return nil
  }

  public func describe(_ photo: Data, about: String) async throws -> (text: String, cost: Double) {
    var why: Error?
    for place in route(.look) {
      do {
        switch place {
        case .local: return (try await describeOnComputer(photo, about: about), 0)
        case .remote:
          guard let key, !planOnly else { continue }
          return try await key.describe(photo, about: about)
        }
      } catch is Declined {
        throw CodeModeError("Claude can't help with that one.")
      } catch {
        try Task.checkCancellation()
        why = why ?? error
      }
    }
    throw why ?? CodeModeError(Self.asleep)
  }

  /// Claude said no, so nobody else is asked.
  private struct Declined: Error {}

  private func describeOnComputer(_ photo: Data, about: String) async throws -> String {
    var why: String?
    let up = probes()
    for i in order where await up[i].value {
      let body = question("Remember \(about.isEmpty ? "this" : about).", photo: photo, context: nil, system: describePrompt, history: [], chat: UUID().uuidString, once: true)
      switch await stream(computers[i], body, photo: photo, emit: { _ in }) {
      case .answered(_, stop: "refusal", _): throw Declined()
      case .answered(let a, _, _):
        lastGood = i
        return a.trimmingCharacters(in: .whitespacesAndNewlines)
      case .unanswered(let reason): why = why ?? reason
      case .cutOff, .cancelled: break
      }
    }
    try Task.checkCancellation()
    throw CodeModeError(why ?? Self.asleep)
  }

  private func question(_ text: String, photo: Data?, context: String?, system: String, history: [Said], chat: String, once: Bool, early: String? = nil) -> JSON {
    var b: [String: JSON] = [
      "chat": .string(chat), "question": .string(text), "system": .string(system), "web": .bool(web && !once), "once": .bool(once),
      "history": Self.history(history),
    ]
    if let context, !context.isEmpty { b["context"] = .string(context) }
    if let photo { b["photo"] = .string(photo.base64EncodedString()) }
    if let early { b["early"] = .string(early) }
    return .object(b)
  }

  private static func history(_ all: [Said]) -> JSON {
    .array(all.map { $0.mail ? ["q": .string($0.q), "a": .string($0.a), "mail": true] : ["q": .string($0.q), "a": .string($0.a)] })
  }

  private var order: [Int] { computers.indices.sorted { ($0 == lastGood ? -1 : $0) < ($1 == lastGood ? -1 : $1) } }

  /// Asks every computer at once whether it's awake.
  private func probes() -> [Task<Bool, Never>] {
    let wait = probe
    return computers.map { c in Task { await c.awake(within: wait) } }
  }

  /// Passes one answer along as it arrives. Gives up when nothing has come for a while.
  private func stream(_ mac: CodeServerClient, _ body: JSON, photo: Data?, emit: @escaping @Sendable (HudEvent) -> Void) async -> Outcome {
    let pulse = Pulse()
    let pump = Task { () -> Outcome in
      var answer = "", failure: String?, running: [String: StepIcon] = [:]
      do {
        for try await e in try mac.chat(body) {
          switch e["type"]?.string {
          case "failed": failure = e["message"]?.string ?? "Your computer couldn't answer that."
          case "done": return .answered(answer, stop: e["stopReason"]?.string ?? "end_turn", mail: e["mail"]?.bool == true)
          default:
            guard let hud = hudEvent(fromServer: e) else { continue }
            // The first word is only that the question arrived.
            pulse.beat()
            if case .text(let t) = hud { answer += t }
            if case .step(let id, let status, let icon, _, _) = hud { running[id] = status == .start ? icon : nil }
            emit(hud)
          }
        }
      } catch let e as ClaudeAPIError where e.status == 404 {
        failure = "Your computer needs the newer helper for this. Update it and run the installer again."
      } catch let e as ClaudeAPIError where e.status == 401 {
        failure = "Your computer didn't accept the pairing. Scan its code again."
      } catch {}
      if !answer.isEmpty { return .cutOff }
      for (id, icon) in running { emit(.step(id: id, status: .error, icon: icon, label: "Stopped", detail: nil)) }
      return .unanswered(failure ?? "Your computer stopped answering.")
    }
    let patience = patience
    // A photo takes a while to send on a slow signal.
    let upload = Double(photo?.count ?? 0) / 50_000
    let watch = Task {
      while !Task.isCancelled {
        try await Task.sleep(nanoseconds: 100_000_000)
        // Once it's under way, a search can keep it quiet for a while.
        if pulse.quiet > (pulse.beats > 1 ? patience * 3 : pulse.beats == 1 ? patience : patience + upload) { pump.cancel(); return }
      }
    }
    defer { watch.cancel() }
    let outcome = await withTaskCancellationHandler { await pump.value } onCancel: { pump.cancel() }
    return Task.isCancelled ? .cancelled : outcome
  }
}

/// When something was last heard.
private final class Pulse: @unchecked Sendable {
  private let lock = NSLock()
  private var last = Date()
  private var count = 0
  func beat() { lock.withLock { last = Date(); count += 1 } }
  var quiet: Double { lock.withLock { Date().timeIntervalSince(last) } }
  var beats: Int { lock.withLock { count } }
}
