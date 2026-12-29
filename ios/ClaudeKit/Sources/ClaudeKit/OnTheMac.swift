import Foundation

// Where work goes: the wearer's own computer first, on their Claude plan, then their API key.
// When there's neither, it says so. Nothing made up ever stands in for an answer.

/// Why nobody can do it, in words for the wearer.
public enum Unavailable: Error, Sendable, Equatable, CustomStringConvertible {
  /// No computer is connected and there's no key.
  case notSetUp
  /// There's a computer, but it doesn't answer, and there's no key to use instead.
  case notConnected
  /// One of their own agents, which live in their Anthropic account.
  case needsKey(String)

  public var description: String {
    switch self {
    case .notSetUp: "Not set up yet. On your iPhone, open Claude, then Settings, and connect your Mac or add an API key."
    case .notConnected: "Not connected. Your computer isn't answering. It may be asleep or closed."
    case .needsKey(let name): "\(name) needs a Claude API key. Add one in the iPhone app's Settings."
    }
  }
}

/// Stands where an engine would when nothing is set up.
public struct NotSetUp: ChatAnswering, AgentStarting {
  public init() {}
  public func ask(_ text: String, photo: Data?, context: String?) -> AsyncStream<HudEvent> {
    AsyncStream { c in
      c.yield(.error(Unavailable.notSetUp.description, retryable: false))
      c.finish()
    }
  }
  public func describe(_ photo: Data, about: String) async throws -> (text: String, cost: Double) { throw Unavailable.notSetUp }
  public func reset() async {}
  public func start(_ task: String, with agent: ConnectedAgent?) async throws -> any AgentRunning { throw Unavailable.notSetUp }
}

/// Which of these computers are awake, asking them all at once.
public func firstAwake(_ computers: [CodeServerClient], within seconds: Double = 2) async -> [CodeServerClient] {
  let up = computers.map { c in Task { await c.awake(within: seconds) } }
  var out: [CodeServerClient] = []
  for (c, answer) in zip(computers, up) where await answer.value { out.append(c) }
  return out
}

/// Jobs for the Claude Code on the wearer's own computer. Their own agents live in their Anthropic account, so those need the key.
public struct MacAgents: AgentStarting {
  let computers: [CodeServerClient]
  let key: (any AgentStarting)?
  /// Whether the key may do the job when no computer can.
  let standIn: Bool
  let autoApprove: Bool

  public init(computers: [CodeServerClient], key: (any AgentStarting)?, standIn: Bool = true, autoApprove: Bool) {
    self.computers = computers
    self.key = key
    self.standIn = standIn
    self.autoApprove = autoApprove
  }

  /// For a job that has to run in the cloud, because they said so. Nil without a key.
  public var keyOnly: (any AgentStarting)? { key }
  private var other: (any AgentStarting)? { standIn ? key : nil }

  public func start(_ task: String, with agent: ConnectedAgent?) async throws -> any AgentRunning {
    if let agent {
      guard let key else { throw Unavailable.needsKey(agent.name) }
      return try await key.start(task, with: agent)
    }
    if let run = try await onComputer(task) { return run }
    return try await other.orThrow().start(task, with: nil)
  }

  public func make(_ task: String, rubric: String, brand: String?) async throws -> any AgentRunning {
    // Nobody else looks it over there, so it does that itself.
    let here = "\(task)\n\nBefore you say it's ready, check it against this and fix what doesn't fit:\n\n\(rubric)"
      .replacingOccurrences(of: " in /mnt/session/outputs/", with: " at the top of the folder you're in")
    if let run = try await onComputer(here, title: said(in: task)) { return run }
    return try await other.orThrow().make(task, rubric: rubric, brand: brand)
  }

  /// One that ran in their Anthropic account. Those on a computer are found through it.
  public func reopen(_ past: PastRun) -> (any AgentRunning)? { key?.reopen(past) }

  private func onComputer(_ task: String, title: String? = nil) async throws -> (any AgentRunning)? {
    var why: Error?
    for c in await firstAwake(computers) {
      do { return try await CodeServerEngine(client: c, autoApprove: autoApprove).startAtDesk(task, title: titleFor(title ?? task)) } catch { why = why ?? error }
    }
    // A computer that answered and said no has a better reason than "it may be asleep".
    if let why, other == nil { throw why }
    return nil
  }

  /// Their own words, out of everything an agent is told.
  private func said(in task: String) -> String? {
    guard let from = task.range(of: "They said: \""), let to = task.range(of: "\"", range: from.upperBound..<task.endIndex) else { return nil }
    return String(task[from.upperBound..<to.lowerBound])
  }
}

extension Optional where Wrapped == any AgentStarting {
  fileprivate func orThrow() throws -> any AgentStarting {
    guard let self else { throw Unavailable.notConnected }
    return self
  }
}

/// Which computer a job runs on. Nil for one in their Anthropic account.
public func computer(of run: any AgentRunning) -> String? { (run as? CodeServerRun)?.computer }
/// Whether it's on this one, also when it was started at its address from before.
public func isOn(_ run: any AgentRunning, _ t: CodeTarget, _ client: CodeServerClient) -> Bool { (run as? CodeServerRun)?.isOn(t, client) == true }
/// That computer has another address now. The job goes on.
public func move(_ run: any AgentRunning, to client: CodeServerClient) { (run as? CodeServerRun)?.move(to: client) }

// MARK: - Assistant

/// Who does the thinking for Assistant.
public protocol AssistantBrain: Sendable {
  func think(system: String, content: [JSON], schema: JSON, careful: Bool, timeout: Double) async throws -> Thought
}

public struct Thought: Sendable {
  /// JSON in the shape that was asked for.
  public var text: String
  public var stop: String?
  public var cost = 0.0
}

/// Claude's API, with the wearer's key.
struct KeyBrain: AssistantBrain {
  let http: ClaudeHTTP

  func think(system: String, content: [JSON], schema: JSON, careful: Bool, timeout: Double) async throws -> Thought {
    let model = careful ? http.config.workModel : http.config.model
    let body: JSON = [
      "model": .string(model),
      "max_tokens": .int(careful ? 16000 : 8000),
      "fallbacks": "default",
      "output_config": ["effort": .string(careful ? "medium" : "low"), "format": ["type": "json_schema", "schema": schema]],
      "system": .string(system),
      "messages": [["role": "user", "content": .array(content)]],
    ]
    let reply = try await http.send("POST", "/v1/messages", body: body, betas: ["server-side-fallback-2026-07-01"], timeout: timeout)
    return Thought(
      text: (reply["content"]?.array ?? []).compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(),
      stop: reply["stop_reason"]?.string, cost: Spend.cost(of: reply["usage"], model: reply["model"]?.string ?? model))
  }
}

/// The Claude Code on the wearer's own computer, on their plan. The key steps in when no computer can.
struct MacBrain: AssistantBrain {
  let computers: [CodeServerClient]
  let key: KeyBrain?

  func think(system: String, content: [JSON], schema: JSON, careful: Bool, timeout: Double) async throws -> Thought {
    let photos = content.compactMap { $0["source"]?["data"] }
    let words = content.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }.joined(separator: "\n\n")
    let ask: JSON = [
      "chat": .string(UUID().uuidString), "question": .string(words), "system": .string(system), "web": false, "once": true,
      "history": [], "schema": schema, "careful": .bool(careful), "photos": .array(photos),
    ]
    var why: ClaudeAPIError?
    for c in await firstAwake(computers) {
      do { return try await c.answer(ask, within: timeout) } catch let e as ClaudeAPIError { why = why ?? e }
      try Task.checkCancellation()
    }
    if let key { return try await key.think(system: system, content: content, schema: schema, careful: careful, timeout: timeout) }
    throw why ?? ClaudeAPIError(status: 503, type: "computer", message: Unavailable.notConnected.description)
  }
}

extension CodeServerClient {
  /// One whole answer, for something nobody watches being written.
  func answer(_ ask: JSON, within seconds: Double) async throws -> Thought {
    try await withThrowingTaskGroup(of: Thought.self) { group in
      group.addTask {
        func failed(_ why: String) -> ClaudeAPIError { ClaudeAPIError(status: 503, type: "computer", message: why) }
        var text = ""
        do {
          for try await e in try self.chat(ask) {
            switch e["type"]?.string {
            case "text": text += e["text"]?.string ?? ""
            case "failed": throw failed(e["message"]?.string ?? "Your computer couldn't do that.")
            case "done": return Thought(text: text, stop: e["stopReason"]?.string)
            default: break
            }
          }
        } catch let e as ClaudeAPIError {
          // The computer's own refusal, which has nothing to do with the API key.
          throw e.status == 401 ? failed("Your computer didn't accept the pairing. Scan its code again.") : e.status == 404 ? failed("Your computer needs the newer helper for this.") : e
        } catch is CancellationError { throw CancellationError() } catch {}
        throw failed("Your computer stopped answering.")
      }
      group.addTask {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        throw ClaudeAPIError(status: 503, type: "computer", message: "Your computer took too long.")
      }
      defer { group.cancelAll() }
      return try await group.next()!
    }
  }
}
