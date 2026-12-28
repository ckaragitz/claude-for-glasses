import Foundation

// Memory between the phone and Claude on the wearer's own computer. The phone sends a copy there when they turn that on.
// What Claude there wants to add waits on the computer until they've kept or dropped it here.

/// Something Claude on their computer sent, by its number there.
public struct OfferedFact: Sendable, Equatable, Identifiable {
  public let id: String
  public let entry: MemoryDelta.Entry
  public init(id: String, entry: MemoryDelta.Entry) { self.id = id; self.entry = entry }
}

extension CodeServerClient {
  public struct MemoryState: Sendable, Equatable {
    /// Whether that computer has a copy.
    public var shared: Bool
    public var waiting: [OfferedFact]
  }

  /// What turning it on did there.
  public struct MemoryLinked: Sendable, Equatable {
    public var claudeCode: Bool
    /// The Claude app has to be quit and opened again before it can use it.
    public var restart: Bool
  }

  public enum MemoryAsked: String, Sendable { case sent, locked, notInFront = "not-in-front", notAllowed = "not-allowed" }

  public func memory() async throws -> MemoryState {
    let r = try await send("GET", "/v1/memory", timeout: 10)
    let waiting = (r["waiting"]?.array ?? []).compactMap { w -> OfferedFact? in
      guard let id = w["id"]?.string, let name = w["name"]?.string, !name.isEmpty else { return nil }
      return OfferedFact(id: id, entry: .init(kind: MemoryNode.Kind(rawValue: w["kind"]?.string ?? "") ?? .fact, name: name, note: w["note"]?.string ?? ""))
    }
    return MemoryState(shared: r["shared"]?.bool == true, waiting: waiting)
  }

  /// Sends the copy. The first time, it also connects the Claude app and Claude Code there, and says how that went.
  @discardableResult
  public func shareMemory(about: String, _ memory: MemoryGraph) async throws -> MemoryLinked? {
    let r = try await send("PUT", "/v1/memory", body: .object(["about": .string(about), "facts": .array(memory.shared.map(JSON.string))]), timeout: 60)
    return r["code"]?.bool.map { MemoryLinked(claudeCode: $0, restart: r["restart"]?.bool == true) }
  }

  /// Deletes the copy there.
  public func unshareMemory() async throws { _ = try await send("DELETE", "/v1/memory", timeout: 10) }

  /// These were kept or dropped here, so they needn't wait any longer. Nil is all of them.
  public func settleMemory(_ ids: [String]?) async throws {
    _ = try await send("POST", "/v1/memory/settled", body: .object(ids.map { ["ids": .array($0.map(JSON.string))] } ?? [:]), timeout: 10)
  }

  /// Has the Claude app there send what it remembers about them.
  public func askForMemory() async throws -> MemoryAsked {
    let r = try await send("POST", "/v1/memory/ask", body: .object([:]), timeout: 60)
    return MemoryAsked(rawValue: r["outcome"]?.string ?? "") ?? .notInFront
  }
}
