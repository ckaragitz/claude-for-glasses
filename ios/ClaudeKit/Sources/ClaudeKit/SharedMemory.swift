import Foundation

// Memory between the phone and Claude on the wearer's own computer. The phone sends a copy there when they turn that on.
// What Claude there wants to add waits on the computer until it's been kept or dropped here.

/// Something Claude on their computer sent, by its number there.
public struct OfferedFact: Sendable, Equatable, Identifiable {
  public let id: String
  public let entry: MemoryDelta.Entry
  /// The daily task sent it, which reads only the two memories. Everything else Claude does there can read files and
  /// pages others wrote, so what that sends always waits for a yes.
  public let sync: Bool
  /// They'd just asked Claude to remember it, so it's worth asking about even if they forgot it here once.
  public let asked: Bool
  /// When it came in there.
  public let at: Date
  public init(id: String, entry: MemoryDelta.Entry, sync: Bool = false, asked: Bool = false, at: Date = Date()) {
    self.id = id; self.entry = entry; self.sync = sync; self.asked = asked; self.at = at
  }
}

extension CodeServerClient {
  public struct MemoryState: Sendable, Equatable {
    /// Whether that computer has a copy.
    public var shared: Bool
    public var waiting: [OfferedFact]
    /// It can have the daily task set up. An older helper can't.
    public var daily = false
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
      return OfferedFact(id: id, entry: .init(kind: MemoryNode.Kind(rawValue: w["kind"]?.string ?? "") ?? .fact, name: name, note: w["note"]?.string ?? "", adds: w["adds"]?.bool == true), sync: w["sync"]?.bool == true, asked: w["asked"]?.bool == true,
                         at: Date(timeIntervalSince1970: (w["at"]?.double ?? 0) / 1000))
    }
    return MemoryState(shared: r["shared"]?.bool == true, waiting: waiting, daily: r["daily"]?.bool == true)
  }

  /// Sends the copy. The first time, it also connects the Claude app and Claude Code there, and says how that went.
  /// `saves` is whether this phone saves what the daily task sends without asking, so Claude can say what happens to it.
  /// `adds` tells the helper that this app adds a fact to what it has by that name. Older ones replace that.
  @discardableResult
  public func shareMemory(about: String, _ memory: MemoryGraph, saves: Bool = false) async throws -> MemoryLinked? {
    let r = try await send("PUT", "/v1/memory", body: .object(["about": .string(about), "facts": .array(memory.shared.map(JSON.string)), "saves": .bool(saves), "adds": .bool(true)]), timeout: 60)
    return r["code"]?.bool.map { MemoryLinked(claudeCode: $0, restart: r["restart"]?.bool == true) }
  }

  /// Deletes the copy there.
  public func unshareMemory() async throws { _ = try await send("DELETE", "/v1/memory", timeout: 10) }

  /// These were kept or dropped here, so they needn't wait any longer. Nil is all of them.
  public func settleMemory(_ ids: [String]?) async throws {
    _ = try await send("POST", "/v1/memory/settled", body: .object(ids.map { ["ids": .array($0.map(JSON.string))] } ?? [:]), timeout: 10)
  }

  /// Has the Claude app there send what it remembers about them. With `daily`, it makes a task that keeps the two in step.
  public func askForMemory(daily: Bool = false) async throws -> MemoryAsked {
    let r = try await send("POST", "/v1/memory/ask", body: .object(daily ? ["daily": .bool(true)] : [:]), timeout: 60)
    return MemoryAsked(rawValue: r["outcome"]?.string ?? "") ?? .notInFront
  }
}
