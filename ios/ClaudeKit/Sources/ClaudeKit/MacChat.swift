import Foundation

/// Who answers chat.
public enum ChatRoute: String, Sendable, Codable, CaseIterable {
  /// Claude's API, with the wearer's key.
  case key
  /// Their own computer when it's awake, and the key when it isn't.
  case auto
  /// Only their own computer.
  case mac
}

/// Chat answered by the Claude Code on the wearer's own computer, on their Claude plan (`code-server/`).
/// The conversation is kept here and goes with each question, so it carries on whoever answers next.
public actor MacChat: ChatAnswering {
  private let computers: [CodeServerClient]
  private let key: (any ChatAnswering)?
  private let web: Bool
  private let idleReset: TimeInterval
  private let patience: Double
  private let probe: Double

  private var said: [(q: String, a: String)] = []
  /// How many of those the key's engine was part of, or has been told about.
  private var keyKnows = 0
  private var keyAsked = Date.distantPast
  private var lastAsk = Date.distantPast
  private var chat = UUID().uuidString
  private var planOnly = false
  /// The computer that answered last goes first, so one that's asleep doesn't slow every question.
  private var lastGood = 0
  private static let asleep = "Your computer isn't answering. It may be asleep."

  /// `key` answers when no computer does. `patience` is how long to wait for a first sign of an answer.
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

  public func reset() async {
    forget()
    await key?.reset()
  }

  private func forget() {
    said = []
    keyKnows = 0
    chat = UUID().uuidString
  }

  public nonisolated func ask(_ text: String, photo: Data?, context: String?) -> AsyncStream<HudEvent> {
    AsyncStream { c in
      let task = Task {
        await self.run(text, photo: photo, context: context) { c.yield($0) }
        c.finish()
      }
      c.onTermination = { _ in task.cancel() }
    }
  }

  private enum Outcome: Sendable {
    case answered(String, stop: String)
    /// Nothing was shown, so someone else can still answer.
    case unanswered(String)
    /// It broke off after the wearer saw part of it.
    case cutOff
    case cancelled
  }

  private func run(_ text: String, photo: Data?, context: String?, emit: @escaping @Sendable (HudEvent) -> Void) async {
    let started = Date()
    if Date().timeIntervalSince(lastAsk) > idleReset { forget() }
    lastAsk = Date()
    let mine = chat
    emit(.phase(.thinking, photo == nil ? "Thinking" : "Looking"))

    var why: String?
    let up = probes()
    for i in order where await up[i].value {
      if Task.isCancelled { return }
      let mac = computers[i]
      let body = question(text, photo: photo, context: context, system: glassesSystemPrompt, history: said, chat: chat, once: false)
      switch await stream(mac, body, photo: photo, emit: emit) {
      case .answered(let a, let stop):
        lastGood = i
        // A declined question stays out of the conversation, as it does with the key.
        if stop != "refusal", mine == chat { said.append((text, a)) }
        emit(.note("Answered on your Claude plan"))
        emit(.phase(.done, "Done"))
        emit(.done(stopReason: stop, elapsedMs: Int(Date().timeIntervalSince(started) * 1000)))
        return
      case .unanswered(let reason): why = why ?? reason
      case .cutOff: return emit(.error("The connection to your computer dropped. Try again.", retryable: true))
      case .cancelled: return
      }
    }
    if Task.isCancelled { return }
    guard let key, !planOnly else {
      let why = why ?? Self.asleep
      return emit(.error(planOnly ? "\(why) You've also reached the most you set for a day, so your key won't be used." : why, retryable: true))
    }

    // The key's engine forgets after a pause too, counted from the last thing it was asked.
    if Date().timeIntervalSince(keyAsked) >= idleReset - 5 { keyKnows = 0 }
    let missed = said.dropFirst(keyKnows).map { "Wearer: \($0.q)\nYou: \($0.a)" }
    let earlier = missed.isEmpty ? nil : "Said since then in this conversation, answered by you:\n\n" + missed.joined(separator: "\n\n")
    let all = [earlier, context].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    keyAsked = Date()
    var answer = ""
    for await e in key.ask(text, photo: photo, context: all.isEmpty ? nil : all) {
      emit(e)
      if case .text(let t) = e { answer += t }
      if case .done(let stop, _) = e, stop != "refusal", mine == chat {
        said.append((text, answer))
        keyKnows = said.count
      }
    }
  }

  public func describe(_ photo: Data, about: String) async throws -> (text: String, cost: Double) {
    var why: String?
    let up = probes()
    for i in order where await up[i].value {
      let body = question("Remember \(about.isEmpty ? "this" : about).", photo: photo, context: nil, system: describePrompt, history: [], chat: UUID().uuidString, once: true)
      switch await stream(computers[i], body, photo: photo, emit: { _ in }) {
      case .answered(_, stop: "refusal"): throw CodeModeError("Claude can't help with that one.")
      case .answered(let a, _):
        lastGood = i
        return (a.trimmingCharacters(in: .whitespacesAndNewlines), 0)
      case .unanswered(let reason): why = why ?? reason
      case .cutOff, .cancelled: break
      }
    }
    try Task.checkCancellation()
    guard let key, !planOnly else { throw CodeModeError(why ?? Self.asleep) }
    return try await key.describe(photo, about: about)
  }

  private func question(_ text: String, photo: Data?, context: String?, system: String, history: [(q: String, a: String)], chat: String, once: Bool) -> JSON {
    var b: [String: JSON] = [
      "chat": .string(chat), "question": .string(text), "system": .string(system), "web": .bool(web && !once), "once": .bool(once),
      "history": .array(history.map { ["q": .string($0.q), "a": .string($0.a)] }),
    ]
    if let context, !context.isEmpty { b["context"] = .string(context) }
    if let photo { b["photo"] = .string(photo.base64EncodedString()) }
    return .object(b)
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
          case "done": return .answered(answer, stop: e["stopReason"]?.string ?? "end_turn")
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
