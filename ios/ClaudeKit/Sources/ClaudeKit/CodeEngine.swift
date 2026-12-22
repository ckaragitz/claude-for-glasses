import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

// Code mode: optional, set up once on the phone. Two ways to run it:
//  - `.agent` (the default "easy button"): a Claude Managed Agent set up as a
//    developer, with the wearer's GitHub repos mounted and GitHub's MCP server
//    for pull requests. Needs only the Claude API key and a GitHub token.
//  - `.server`: the wearer's own Claude Code, through `code-server/` running on
//    their Mac (to reach the sessions they left at the keyboard) or an
//    always-on VM.

public enum CodeBackend: String, Sendable, Codable, CaseIterable {
  case agent, server
}

public struct CodeSettings: Sendable, Equatable, Codable {
  public var enabled: Bool
  public var backend: CodeBackend
  /// GitHub repos the coding agent may work in, as `owner/name`. The first is the default.
  public var repos: [String]
  /// The Claude Code server's address, e.g. `https://my-mac.tailnet.ts.net`.
  public var serverURL: String
  /// Lets the coding agent open pull requests through GitHub's MCP server.
  public var pullRequests: Bool

  public init(enabled: Bool = false, backend: CodeBackend = .agent, repos: [String] = [], serverURL: String = "", pullRequests: Bool = true) {
    self.enabled = enabled
    self.backend = backend
    self.repos = repos
    self.serverURL = serverURL
    self.pullRequests = pullRequests
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
    backend = try c.decodeIfPresent(CodeBackend.self, forKey: .backend) ?? .agent
    repos = try c.decodeIfPresent([String].self, forKey: .repos) ?? []
    serverURL = try c.decodeIfPresent(String.self, forKey: .serverURL) ?? ""
    pullRequests = try c.decodeIfPresent(Bool.self, forKey: .pullRequests) ?? true
  }
}

/// A Claude Code session the wearer can pick up.
public struct CodeSession: Sendable, Equatable, Identifiable {
  public enum Origin: String, Sendable { case glasses, keyboard }
  public let id: String
  public let title: String
  public let project: String
  public let lastModified: Date
  public let origin: Origin
  public let busy: Bool
  public init(id: String, title: String, project: String, lastModified: Date, origin: Origin, busy: Bool) {
    self.id = id
    self.title = title
    self.project = project
    self.lastModified = lastModified
    self.origin = origin
    self.busy = busy
  }
}

public protocol CodeStarting: Sendable {
  /// Starts a coding task. `project` is a repo or project name; nil picks one named in the task, or the default.
  func start(_ task: String, project: String?) async throws -> any AgentRunning
  /// Recent sessions that can be picked up (only the Claude Code server has these).
  func sessions() async throws -> [CodeSession]
  /// Sends a message to an existing session and follows it.
  func resume(_ session: CodeSession, with text: String) async throws -> any AgentRunning
}

public struct CodeModeError: Error, Sendable, CustomStringConvertible {
  public let description: String
  public init(_ d: String) { description = d }
}

/// Picks the project a task is about: an exact `project`, a project whose name
/// appears in the task (longest match), or the first one.
public func pickProject(_ task: String, from projects: [String], explicit: String? = nil) -> String? {
  if let explicit, let hit = projects.first(where: { $0.caseInsensitiveCompare(explicit) == .orderedSame || shortName($0).caseInsensitiveCompare(explicit) == .orderedSame }) {
    return hit
  }
  let t = task.lowercased()
  let spoken = t.replacingOccurrences(of: " ", with: "")
  let named = projects.filter {
    let n = shortName($0).lowercased()
    return n.count > 2 && (t.contains(n) || spoken.contains(n.replacingOccurrences(of: "-", with: "")) || t.contains(n.replacingOccurrences(of: "-", with: " ")))
  }
  return named.max { shortName($0).count < shortName($1).count } ?? projects.first
}

public func shortName(_ repo: String) -> String { repo.split(separator: "/").last.map(String.init) ?? repo }

// MARK: - The coding agent (Managed Agents)

public let glassesCodeAgentPrompt = """
  You are a senior software engineer working for the wearer, who kicked this off from their Meta Ray-Ban Display glasses.
  Their GitHub repositories are cloned under /workspace. You can read, edit, run, test, commit and push.
  - Work autonomously. Explore the code, make the change, and run the tests or build before you call it done.
  - Never push to the default branch. Create a branch named claude/<short-topic>, commit there, and push it.
  - When the work is ready for review, open a pull request with the GitHub tools (if available) and include its URL.
  - Your final message is read on a tiny heads-up display: lead with the outcome in 1-3 short sentences,
    then at most 3 short "-" bullets (what changed, tests, the PR or branch). **Bold** the key fact.
  """

public let githubMCPURL = "https://api.githubcopilot.com/mcp/"

/// The coding agent's account setup, created once and reused.
public struct CodeSetup: Sendable, Equatable, Codable {
  public var agentId: String
  public var environmentId: String
  public var vaultId: String?
  public var model: String
  public var webAccess: Bool
  public var pullRequests: Bool
  /// A one-way fingerprint of the GitHub token, to notice when it changes.
  public var tokenPrint: String
  public init(agentId: String, environmentId: String, vaultId: String?, model: String, webAccess: Bool, pullRequests: Bool, tokenPrint: String) {
    self.agentId = agentId
    self.environmentId = environmentId
    self.vaultId = vaultId
    self.model = model
    self.webAccess = webAccess
    self.pullRequests = pullRequests
    self.tokenPrint = tokenPrint
  }
}

func fingerprint(_ s: String) -> String {
  var h: UInt64 = 0xcbf2_9ce4_8422_2325
  for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
  return String(h, radix: 36)
}

/// Code mode's default: a Managed Agent set up as a developer, with GitHub access.
public actor CodeAgentEngine: CodeStarting {
  private let http: ClaudeHTTP
  private var settings: AgentSettings
  private var code: CodeSettings
  private let githubToken: String
  private var setup: CodeSetup?
  private let saveSetup: @Sendable (CodeSetup) -> Void

  public init(config: ClaudeConfig, settings: AgentSettings, code: CodeSettings, githubToken: String, setup: CodeSetup?,
              saveSetup: @escaping @Sendable (CodeSetup) -> Void) {
    self.http = ClaudeHTTP(config: config)
    self.settings = settings
    self.code = code
    self.githubToken = githubToken
    self.setup = setup
    self.saveSetup = saveSetup
  }

  /// Creates the environment, the agent and the GitHub vault the first time, or when something they depend on changes.
  public func prepare() async throws -> CodeSetup {
    let model = http.config.model
    let print = fingerprint(githubToken)
    let prs = code.pullRequests
    let web = settings.webAccess
    if let s = setup, s.model == model, s.webAccess == web, s.pullRequests == prs, s.tokenPrint == print { return s }

    let networking: JSON = web
      ? ["type": "unrestricted"]
      : ["type": "limited", "allow_package_managers": true, "allow_mcp_servers": .bool(prs)]
    let env = try await http.send(
      "POST", "/v1/environments",
      body: ["name": .string("claude-for-glasses-code-\(web ? "web" : "offline")"), "config": ["type": "cloud", "networking": networking]],
      betas: agentsBeta)

    var tools: [JSON] = [[
      "type": "agent_toolset_20260401",
      "default_config": ["enabled": true, "permission_policy": ["type": "auto"]],
      "configs": [["name": "web_fetch", "enabled": .bool(web)], ["name": "web_search", "enabled": .bool(web)]],
    ]]
    var agentBody: [String: JSON] = [
      "name": "Glasses Developer",
      "description": "Coding agent launched from Meta Ray-Ban Display glasses",
      "model": .string(model),
      "system": .string(glassesCodeAgentPrompt),
    ]
    if prs {
      agentBody["mcp_servers"] = [["type": "url", "name": "github", "url": .string(githubMCPURL)]]
      tools.append(["type": "mcp_toolset", "mcp_server_name": "github", "default_config": ["permission_policy": ["type": "auto"]]])
    }
    agentBody["tools"] = .array(tools)
    let agent = try await http.send("POST", "/v1/agents", body: .object(agentBody), betas: agentsBeta)

    var vaultId: String?
    if prs {
      if let old = setup?.vaultId { _ = try? await http.send("DELETE", "/v1/vaults/\(old)", betas: agentsBeta) }
      let vault = try await http.send("POST", "/v1/vaults", body: ["display_name": "Claude for Glasses: GitHub"], betas: agentsBeta)
      vaultId = vault["id"]?.string
      if let vid = vaultId {
        // Anthropic injects this token into GitHub MCP calls; it never enters the sandbox.
        try await http.send(
          "POST", "/v1/vaults/\(vid)/credentials",
          body: ["display_name": "GitHub", "auth": ["type": "static_bearer", "mcp_server_url": .string(githubMCPURL), "token": .string(githubToken)]],
          betas: agentsBeta)
      }
    }
    guard let envId = env["id"]?.string, let agentId = agent["id"]?.string else {
      throw ClaudeAPIError(status: 0, type: "bad_response", message: "Code mode setup returned no ids")
    }
    let s = CodeSetup(agentId: agentId, environmentId: envId, vaultId: vaultId, model: model, webAccess: web, pullRequests: prs, tokenPrint: print)
    setup = s
    saveSetup(s)
    return s
  }

  public func start(_ task: String, project: String?) async throws -> any AgentRunning {
    guard let repo = pickProject(task, from: code.repos, explicit: project) else {
      throw CodeModeError("Add a GitHub repo in Settings → Code mode first.")
    }
    let s = try await prepare()
    let name = shortName(repo)
    var extras: [String: JSON] = [
      "resources": [[
        "type": "github_repository",
        "url": .string("https://github.com/\(repo)"),
        // Used by Anthropic's git proxy for clone and push; never placed in the sandbox.
        "authorization_token": .string(githubToken),
        "mount_path": .string("/workspace/\(name)"),
      ]],
    ]
    if let vid = s.vaultId { extras["vault_ids"] = [.string(vid)] }
    let run = AgentRun(http: http, title: "\(name): \(titleFor(task))", settings: settings, sessionExtras: extras)
    try await run.begin("Repository: \(repo), cloned at /workspace/\(name).\n\nTask: \(task)", setup: AgentSetup(
      agentId: s.agentId, environmentId: s.environmentId, webAccess: s.webAccess, model: s.model))
    return run
  }

  public func sessions() async throws -> [CodeSession] { [] }

  public func resume(_ session: CodeSession, with text: String) async throws -> any AgentRunning {
    throw CodeModeError("Picking up existing sessions needs your own Claude Code server.")
  }
}

// MARK: - The wearer's own Claude Code (code-server/)

/// Talks to `code-server/` on the wearer's Mac or VM, with its pairing token.
public struct CodeServerClient: Sendable {
  public let baseURL: URL
  let token: String

  public init?(url: String, token: String) {
    var u = url.trimmingCharacters(in: .whitespacesAndNewlines)
    if !u.contains("://") { u = "https://" + u }
    guard let parsed = URL(string: u), parsed.host != nil, !token.isEmpty else { return nil }
    baseURL = parsed
    self.token = token
  }

  func request(_ method: String, _ path: String, body: JSON? = nil, query: [URLQueryItem] = []) throws -> URLRequest {
    var c = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
    if !query.isEmpty { c.queryItems = query }
    var req = URLRequest(url: c.url!)
    req.httpMethod = method
    req.timeoutInterval = 60
    req.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
    if let body {
      req.setValue("application/json", forHTTPHeaderField: "content-type")
      req.httpBody = try body.encoded()
    }
    return req
  }

  @discardableResult
  public func send(_ method: String, _ path: String, body: JSON? = nil) async throws -> JSON {
    let req = try request(method, path, body: body)
    let (data, status): (Data, Int) = try await withCheckedThrowingContinuation { cont in
      URLSession.shared.dataTask(with: req) { data, response, error in
        if let error { cont.resume(throwing: CodeModeError("Can't reach your Claude Code server: \(error.localizedDescription)")); return }
        cont.resume(returning: (data ?? Data(), (response as? HTTPURLResponse)?.statusCode ?? 0))
      }.resume()
    }
    let json = data.isEmpty ? JSON.null : ((try? JSON.parse(data)) ?? .null)
    guard (200..<300).contains(status) else {
      if status == 401 { throw CodeModeError("Your Claude Code server didn't accept the pairing token.") }
      throw CodeModeError(json["error"]?.string ?? "Your Claude Code server returned an error (\(status)).")
    }
    return json
  }

  /// The live event stream for one session, resuming after sequence number `after`.
  public func stream(_ id: String, after: Int) throws -> AsyncThrowingStream<JSON, Error> {
    var req = try request("GET", "/v1/sessions/\(id)/stream", query: [URLQueryItem(name: "after", value: String(after))])
    req.timeoutInterval = 3600
    req.setValue("text/event-stream", forHTTPHeaderField: "accept")
    let request = req
    return AsyncThrowingStream { continuation in
      let delegate = SSEDelegate(continuation: continuation)
      let queue = OperationQueue()
      queue.maxConcurrentOperationCount = 1
      let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: queue)
      let task = session.dataTask(with: request)
      continuation.onTermination = { _ in
        task.cancel()
        session.invalidateAndCancel()
      }
      task.resume()
    }
  }

  public func health() async -> Bool {
    (try? await send("GET", "/v1/sessions")) != nil
  }
}

public actor CodeServerEngine: CodeStarting {
  private let client: CodeServerClient
  private var autoApprove: Bool

  public init(client: CodeServerClient, autoApprove: Bool) {
    self.client = client
    self.autoApprove = autoApprove
  }

  public func start(_ task: String, project: String?) async throws -> any AgentRunning {
    var body: [String: JSON] = ["prompt": .string(task), "auto": .bool(autoApprove)]
    if let project { body["project"] = .string(project) }
    let s = try await client.send("POST", "/v1/sessions", body: .object(body))
    return try run(for: s)
  }

  public func sessions() async throws -> [CodeSession] {
    let list = try await client.send("GET", "/v1/sessions")
    return (list["data"]?.array ?? []).compactMap(codeSession)
  }

  public func resume(_ session: CodeSession, with text: String) async throws -> any AgentRunning {
    let s = try await client.send("POST", "/v1/sessions/\(session.id)/messages", body: ["text": .string(text), "auto": .bool(autoApprove)])
    return try run(for: s, opening: .phase(.thinking, "Picking up where you left off"))
  }

  private func run(for summary: JSON, opening: HudEvent? = nil) throws -> CodeServerRun {
    guard let id = summary["id"]?.string else { throw CodeModeError("Your Claude Code server returned no session.") }
    let project = summary["project"]?.string ?? ""
    let title = summary["title"]?.string ?? "Claude Code"
    let run = CodeServerRun(client: client, id: id, title: project.isEmpty ? title : "\(project): \(title)", autoApprove: autoApprove)
    if let opening { run.emit(opening) }
    run.follow()
    return run
  }
}

func codeSession(_ j: JSON) -> CodeSession? {
  guard let id = j["id"]?.string else { return nil }
  let ms = j["lastModified"]?.double ?? 0
  return CodeSession(
    id: id, title: j["title"]?.string ?? "Claude Code session", project: j["project"]?.string ?? "",
    lastModified: Date(timeIntervalSince1970: ms / 1000),
    origin: j["origin"]?.string == "glasses" ? .glasses : .keyboard,
    busy: j["status"]?.string != "idle")
}

/// Maps one of the server's events to a HUD event.
func hudEvent(fromServer e: JSON) -> HudEvent? {
  switch e["type"]?.string ?? "" {
  case "phase":
    guard let p = Phase(rawValue: e["phase"]?.string ?? "") else { return nil }
    return .phase(p, e["label"]?.string ?? "")
  case "text":
    return e["text"]?.string.map { .text($0) }
  case "step":
    let status: StepStatus = switch e["status"]?.string { case "end": .end; case "error": .error; default: .start }
    return .step(id: e["id"]?.string ?? UUID().uuidString, status: status, icon: StepIcon(rawValue: e["icon"]?.string ?? "") ?? .sparkle,
                 label: e["label"]?.string ?? "", detail: e["detail"]?.string)
  case "approval":
    guard let id = e["id"]?.string else { return nil }
    return .approval(Approval(id: id, tool: e["tool"]?.string ?? "", summary: e["summary"]?.string ?? "",
                              action: e["action"]?.string ?? "Allow this step", code: e["code"]?.string))
  case "note":
    return e["text"]?.string.map { .note($0) }
  case "error":
    return .error(e["message"]?.string ?? "Claude Code hit an error.", retryable: e["retryable"]?.bool ?? true)
  case "done":
    return .done(stopReason: e["stopReason"]?.string ?? "end_turn", elapsedMs: e["elapsedMs"]?.int ?? 0)
  default:
    return nil
  }
}

/// Follows one session on the Claude Code server, reconnecting from the last event it saw.
public final class CodeServerRun: AgentRunning, @unchecked Sendable {
  public let id: String
  public let title: String
  public let events: AsyncStream<HudEvent>
  private let continuation: AsyncStream<HudEvent>.Continuation
  private let client: CodeServerClient
  private let autoApprove: Bool
  private let lock = NSLock()
  private var lastSeq = 0
  private var task: Task<Void, Never>?

  init(client: CodeServerClient, id: String, title: String, autoApprove: Bool) {
    self.client = client
    self.id = id
    self.title = title
    self.autoApprove = autoApprove
    (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
  }

  func emit(_ e: HudEvent) { continuation.yield(e) }

  func follow() {
    task = Task { [weak self] in
      var delay: UInt64 = 1_000_000_000
      while !Task.isCancelled, let self {
        do {
          let after = self.lock.withLock { self.lastSeq }
          for try await e in try self.client.stream(self.id, after: after) {
            delay = 1_000_000_000
            if let seq = e["seq"]?.int { self.lock.withLock { self.lastSeq = max(self.lastSeq, seq) } }
            if let h = hudEvent(fromServer: e) { self.emit(h) }
          }
        } catch is CancellationError {
          return
        } catch let error as ClaudeAPIError where error.status == 404 || error.status == 401 {
          self.emit(.error(error.status == 401 ? "Your Claude Code server didn't accept the pairing token." : "This session isn't running on your server anymore.", retryable: false))
          return
        } catch {
          // Dropped connection (phone slept, network changed): reconnect and catch up.
        }
        try? await Task.sleep(nanoseconds: delay)
        delay = min(delay * 2, 30_000_000_000)
      }
    }
  }

  public func decide(_ approvalId: String, allow: Bool) async {
    _ = try? await client.send("POST", "/v1/sessions/\(id)/decisions", body: ["approvalId": .string(approvalId), "allow": .bool(allow)])
  }

  public func interrupt() async {
    _ = try? await client.send("POST", "/v1/sessions/\(id)/interrupt")
  }

  public func send(_ text: String) async {
    do {
      try await client.send("POST", "/v1/sessions/\(id)/messages", body: ["text": .string(text), "auto": .bool(autoApprove)])
    } catch {
      emit(.error(String(describing: error), retryable: true))
    }
  }

  public func dismiss() async {
    task?.cancel()
    continuation.finish()
    _ = try? await client.send("DELETE", "/v1/sessions/\(id)")
  }
}

// MARK: - Demo

public struct DemoCode: CodeStarting {
  public var speed: Double
  public var autoApprove: Bool
  public var backend: CodeBackend
  public init(speed: Double = 1, autoApprove: Bool = false, backend: CodeBackend = .agent) {
    self.speed = speed
    self.autoApprove = autoApprove
    self.backend = backend
  }

  public func start(_ task: String, project: String?) async throws -> any AgentRunning {
    let repo = project ?? pickProject(task, from: ["claude-for-glasses", "family-photos"]) ?? "claude-for-glasses"
    let run = DemoAgentRun(title: "\(shortName(repo)): \(titleFor(task))", speed: speed, autoApprove: autoApprove, code: true)
    run.go(task)
    return run
  }

  public func sessions() async throws -> [CodeSession] {
    guard backend == .server else { return [] }
    return [
      CodeSession(id: "demo-1", title: "Add motion to the glasses app", project: "claude-for-glasses", lastModified: Date().addingTimeInterval(-360), origin: .keyboard, busy: false),
      CodeSession(id: "demo-2", title: "Speed up the photo upload", project: "family-photos", lastModified: Date().addingTimeInterval(-3 * 3600), origin: .keyboard, busy: false),
    ]
  }

  public func resume(_ session: CodeSession, with text: String) async throws -> any AgentRunning {
    let run = DemoAgentRun(title: "\(session.project): \(titleFor(text))", speed: speed, autoApprove: autoApprove, code: true)
    run.go(text)
    return run
  }
}
