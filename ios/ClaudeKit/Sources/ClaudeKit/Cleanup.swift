import Foundation

/// Something this app made in the wearer's Anthropic account.
public struct RemoteItem: Codable, Sendable, Hashable {
  public enum Kind: String, Codable, Sendable { case session, skill, vault, agent, environment }
  public var kind: Kind
  public var id: String
  public init(_ kind: Kind, _ id: String) { self.kind = kind; self.id = id }

  /// For telling the wearer what's left.
  public var label: String {
    switch kind {
    case .session: "a job's history"
    case .skill: "the design files"
    case .vault: "the GitHub token"
    case .agent: "an agent"
    case .environment: "an agent's workspace"
    }
  }
}

/// Removes things from the account, and says which ones it couldn't, so they can be tried again.
public struct AccountCleanup: Sendable {
  private let http: ClaudeHTTP
  private let pause: UInt64
  init(http: ClaudeHTTP, pause: Double = 1) { self.http = http; self.pause = UInt64(pause * 1_000_000_000) }
  public init(config: ClaudeConfig, pause: Double = 1) { self.init(http: ClaudeHTTP(config: config), pause: pause) }

  /// Returns what's still there.
  public func remove(_ items: [RemoteItem]) async -> [RemoteItem] {
    var left: [RemoteItem] = []
    let order: [RemoteItem.Kind] = [.session, .vault, .skill, .agent, .environment]
    for i in items.sorted(by: { order.firstIndex(of: $0.kind)! < order.firstIndex(of: $1.kind)! }) where !(await remove(i)) { left.append(i) }
    return left
  }

  private func remove(_ i: RemoteItem) async -> Bool {
    switch i.kind {
    case .session: return await session(i.id)
    case .vault: return await gone("DELETE", "/v1/vaults/\(i.id)")
    // Agents can only be archived. That's for good, and nothing can use them again.
    case .agent: return await gone("POST", "/v1/agents/\(i.id)/archive")
    case .environment:
      if await gone("DELETE", "/v1/environments/\(i.id)") { return true }
      return await gone("POST", "/v1/environments/\(i.id)/archive")
    case .skill:
      if await gone("DELETE", "/v1/skills/\(i.id)") { return true }
      // Some accounts need a skill's versions deleted first.
      for v in (try? await http.send("GET", "/v1/skills/\(i.id)/versions"))?["data"]?.array ?? [] {
        if let id = v["id"]?.string ?? v["version"]?.string { _ = await gone("DELETE", "/v1/skills/\(i.id)/versions/\(id)") }
      }
      return await gone("DELETE", "/v1/skills/\(i.id)")
    }
  }

  /// True when it worked, or it's already gone.
  private func gone(_ method: String, _ path: String) async -> Bool {
    do {
      try await http.send(method, path, betas: path.hasPrefix("/v1/skills") || path.hasPrefix("/v1/files") ? [] : agentsBeta, timeout: 30)
      return true
    } catch let e as ClaudeAPIError { return e.status == 404 } catch { return false }
  }

  /// A session has to stop before it can be deleted, and stopping takes a moment.
  private func session(_ sid: String) async -> Bool {
    _ = try? await http.send("POST", "/v1/sessions/\(sid)/events", body: ["events": [["type": "user.interrupt"]]], betas: agentsBeta, timeout: 30)
    // Its files first. Once the session is gone they can't be found from here.
    do {
      let made = try await http.send("GET", "/v1/files", betas: agentsBeta, query: [URLQueryItem(name: "scope_id", value: sid)], timeout: 30)
      for f in made["data"]?.array ?? [] where f["downloadable"]?.bool == true {
        if let id = f["id"]?.string, !(await gone("DELETE", "/v1/files/\(id)")) { return false }
      }
    } catch let e as ClaudeAPIError where e.status == 404 {} catch { return false }
    for n in 0..<12 {
      if await gone("DELETE", "/v1/sessions/\(sid)") { return true }
      if n < 11 { try? await Task.sleep(nanoseconds: pause * UInt64(min(n + 1, 4))) }
    }
    return false
  }
}
