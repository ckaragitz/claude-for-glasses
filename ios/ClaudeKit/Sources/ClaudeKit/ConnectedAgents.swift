import Foundation

// Agents mode can hand work to any Claude Managed Agent in the wearer's own
// Anthropic account. The app lists what's deployed there, so connecting one is
// a tap: nothing to paste.

/// One of the wearer's own Managed Agents, connected to the glasses.
public struct ConnectedAgent: Sendable, Equatable, Codable, Identifiable {
  /// The agent's ID on Anthropic (`agent_…`).
  public let id: String
  /// What the wearer calls it out loud: "ask Research to…".
  public var name: String
  public var detail: String
  public var environmentId: String
  public var vaultIds: [String]

  public init(id: String, name: String, detail: String = "", environmentId: String, vaultIds: [String] = []) {
    self.id = id
    self.name = name
    self.detail = detail
    self.environmentId = environmentId
    self.vaultIds = vaultIds
  }
}

/// Something in the wearer's Anthropic account, as shown in a picker.
public struct AccountItem: Sendable, Equatable, Identifiable {
  public let id: String
  public let name: String
  public let detail: String
  /// The MCP servers an agent uses. They usually need a vault to sign in.
  public var servers: [String] = []
}

/// Reads what's deployed in the wearer's Anthropic account.
public struct AccountDirectory: Sendable {
  private let http: ClaudeHTTP
  public init(config: ClaudeConfig) { http = ClaudeHTTP(config: config) }

  public func agents() async throws -> [AccountItem] {
    try await list("/v1/agents").map { j, id in
      let servers = (j["mcp_servers"]?.array ?? []).compactMap { $0["name"]?.string }
      return AccountItem(id: id, name: j["name"]?.string ?? id, detail: j["description"]?.string ?? "", servers: servers)
    }
  }

  public func environments() async throws -> [AccountItem] {
    try await list("/v1/environments").map { j, id in
      AccountItem(id: id, name: j["name"]?.string ?? id, detail: j["description"]?.string ?? "")
    }
  }

  public func vaults() async throws -> [AccountItem] {
    try await list("/v1/vaults").map { j, id in AccountItem(id: id, name: j["display_name"]?.string ?? id, detail: "") }
  }

  private func list(_ path: String) async throws -> [(JSON, String)] {
    var out: [(JSON, String)] = []
    var page: String?
    repeat {
      let body = try await http.send("GET", path, betas: agentsBeta, query: page.map { [URLQueryItem(name: "page", value: $0)] } ?? [])
      for j in body["data"]?.array ?? [] {
        guard let id = j["id"]?.string, j["archived_at"]?.string == nil else { continue }
        out.append((j, id))
      }
      page = body["next_page"]?.string
    } while page != nil && out.count < 200
    return out
  }

  /// The environment and vaults an agent most likely belongs with: the ones deployed under the same name,
  /// or the only one there is. Nil or empty means the wearer should choose.
  public static func bestMatch(for agent: AccountItem, environments: [AccountItem], vaults: [AccountItem]) -> (environment: String?, vaults: [String]) {
    func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    let k = key(agent.name)
    let env = environments.first { key($0.name) == k } ?? (environments.count == 1 ? environments[0] : nil)
    let vault = agent.servers.isEmpty ? [] : vaults.filter { key($0.name) == k }.map(\.id)
    return (env?.id, vault)
  }
}

/// A tool that lets an agent ask the wearer something, with short answers to pick from.
/// Add it to your own agents and their questions show up on the glasses too.
public let askWearerTool: JSON = [
  "type": "custom",
  "name": "ask_wearer",
  "description": "Ask the wearer a question on their glasses when only they can decide. They pick an option or answer by voice. Use it sparingly.",
  "input_schema": [
    "type": "object",
    "properties": [
      "question": ["type": "string", "description": "One short sentence."],
      "options": ["type": "array", "items": ["type": "string"], "description": "Two or three answers of one to four words each."],
    ],
    "required": ["question"],
  ],
]
