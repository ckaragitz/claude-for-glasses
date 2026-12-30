import ClaudeKit
import Foundation

/// Something Claude on one of their computers wants to add to memory, waiting for a yes.
struct MemoryOffer: Identifiable, Equatable {
  var target: String
  var fact: OfferedFact
  /// What it would replace.
  var was: String?
  var id: String { "\(target) \(fact.id)" }
}

// Memory beyond this iPhone: bringing in what Claude knows elsewhere, and letting Claude on the wearer's own
// computer look things up. The iPhone's is the real one. Nothing is added to it without a yes, except what the Claude
// app sends once they've turned that on. That's listed, and can be taken back.
extension AppModel {
  private var memoryComputers: [(target: CodeTarget, client: CodeServerClient)] {
    settings.code.targets.compactMap { t in client(for: t).map { (t, $0) } }
  }

  private var sharesMemory: Bool { settings.memory && settings.shareMemory }

  // MARK: Changing it here

  /// Adds things and returns how to take that back. Nil when it couldn't be saved.
  func bringIn(_ entries: [MemoryDelta.Entry]) -> (() -> Void)? {
    let before = library.memory
    library.memory.add(entries)
    guard library.save() else { library.memory = before; return nil }
    let after = library.memory
    undo = nil // what it would bring back is older than this
    return { [weak self] in
      // Not when something else has changed since.
      guard let self, self.library.memory == after else { return }
      self.library.memory = before
      self.library.save()
    }
  }

  func edit(_ id: String, name: String, note: String) {
    undo = nil
    library.memory.edit(id, name: name, note: note)
    library.save()
  }

  // MARK: What Claude on their computer sends

  /// Keeps these and drops the rest, which then doesn't come again. Without a list it keeps all of them.
  func settleOffers(keeping kept: Set<String>? = nil) {
    let all = memoryOffers, before = library.memory
    library.memory.decline(all.filter { kept?.contains($0.id) == false }.map(\.fact.entry))
    guard bringIn(all.filter { kept?.contains($0.id) != false }.map(\.fact.entry)) != nil else { library.memory = before; return }
    memoryOffers = []
    for (target, offers) in Dictionary(grouping: all, by: \.target) {
      notifier.clear(kind: "memory", id: target)
      guard let c = memoryComputers.first(where: { $0.target.id == target })?.client else { continue }
      Task { try? await c.settleMemory(offers.map(\.fact.id)) }
    }
  }

  /// Gets what's waiting on a computer, and brings its copy up to date.
  func syncMemory(with id: String) {
    // Before the first unlock nothing can be read, and an empty memory isn't one to send.
    guard !library.locked, let (t, c) = memoryComputers.first(where: { $0.target.id == id }) else { return }
    Task { @MainActor in
      // One with an older helper doesn't know about this.
      guard let there = try? await c.memory() else { return }
      take(there.waiting, from: t, c)
      if sharesMemory { _ = try? await share(with: c) }
      else if there.shared { try? await c.unshareMemory() }
    }
  }

  @discardableResult
  private func share(with c: CodeServerClient) async throws -> CodeServerClient.MemoryLinked? {
    try await c.shareMemory(about: settings.situation.known, library.memory, saves: settings.memory && settings.saveMemory)
  }

  private func take(_ waiting: [OfferedFact], from t: CodeTarget, _ c: CodeServerClient) {
    guard settings.memory else { return }
    func key(_ e: MemoryDelta.Entry) -> String { "\(e.kind.rawValue) \(e.name)" }
    let news = Dictionary(library.memory.fresh(in: waiting.map(\.entry)).map { (key($0.entry), $0) }, uniquingKeysWith: { a, _ in a })
    let had = Set(memoryOffers.map(\.id))
    var offers = waiting.compactMap { f in news[key(f.entry)].map { MemoryOffer(target: t.id, fact: f, was: $0.was) } }
    // What's known here already, or was taken back before, needn't be asked about.
    var done = waiting.filter { news[key($0.entry)] == nil }.map(\.id)
    if settings.saveMemory {
      let own = offers.filter { !$0.fact.fromCode }
      if save(own, from: t) {
        done += own.map(\.fact.id)
        offers.removeAll { !$0.fact.fromCode }
      }
    }
    memoryOffers = memoryOffers.filter { $0.target != t.id } + offers
    if !done.isEmpty { Task { try? await c.settleMemory(done) } }
    if offers.contains(where: { !had.contains($0.id) }) {
      // Not what they are: others can see a lock screen.
      notifier.post(kind: "memory", id: t.id, category: "done", title: offers.count == 1 ? "One thing to remember" : "\(offers.count) things to remember",
                    body: "Claude on \(t.name) sent them. Tap to keep them.")
    }
  }

  /// Saves these without asking. False when that didn't work, so they still wait for a yes.
  private func save(_ own: [MemoryOffer], from t: CodeTarget) -> Bool {
    guard !own.isEmpty else { return true }
    let before = library.memory
    library.memory.arrive(own.map(\.fact.entry))
    guard library.save() else { library.memory = before; return false }
    undo = nil // what it would bring back is older than this
    notifier.post(kind: "memory", id: "saved", category: "done", title: own.count == 1 ? "Claude added one thing to your memory" : "Claude added \(own.count) things to your memory",
                  body: "From the Claude app on \(t.name). Tap to see what, or to take it back.")
    return true
  }

  /// Saving what the Claude app sends without asking, from now on and for what's waiting already.
  func saveMemory(_ on: Bool) {
    settings.saveMemory = on
    if on { for (t, _) in memoryComputers { syncMemory(with: t.id) } }
  }

  /// Takes back something that was saved without asking.
  func takeBack(_ ids: [String]) {
    undo = nil
    for id in ids { library.memory.takeBack(id) }
    library.save()
    if library.memory.arrived.isEmpty { notifier.clear(kind: "memory", id: "saved") }
  }

  /// They've seen what was added.
  func lookedAtMemory() {
    library.memory.looked()
    library.save()
    notifier.clear(kind: "memory", id: "saved")
  }

  /// Has the Claude app on their Mac send what it remembers. Returns what to tell them.
  func askMacForMemory() async -> String {
    var why = "Your Mac isn't answering. Wake it and try again."
    for (t, c) in memoryComputers {
      guard await c.awake(within: 4) else { continue }
      do {
        return switch try await c.askForMemory() {
        case .sent: "The Claude app on \(t.name) is going through what it remembers. It shows up here when it's done."
        case .locked: "\(t.name) is locked. Unlock it and try again."
        case .notInFront, .notAllowed: "The question is ready in the Claude app on \(t.name). Press Return there to send it."
        }
      } catch { why = Self.old(error) ?? (error as? CodeModeError)?.description ?? "That didn't work. Try again." }
    }
    return why
  }

  private static func old(_ error: Error) -> String? {
    (error as? CodeModeError)?.status == 404 ? "The helper on your Mac is too old for this. Update it first." : nil
  }

  // MARK: What Claude on their computer may look up

  /// Turns it on or off. Returns what to tell them, if there's anything.
  func shareMemory(_ on: Bool) async -> String? {
    memorySync?.cancel()
    settings.shareMemory = on
    var said: String?
    for (t, c) in memoryComputers {
      do {
        if on {
          if try await share(with: c)?.restart == true {
            said = "Quit the Claude app on \(t.name) and open it again, once. Then it can use this too."
          }
        } else { try await c.unshareMemory() }
      } catch {
        said = Self.old(error) ?? (on ? "\(t.name) isn't answering. It gets the copy when it's back." : "\(t.name) isn't answering. Its copy is deleted when it's back.")
      }
    }
    return said
  }

  /// Sends the newest copy, a moment after the last change.
  func memoryChanged() {
    guard settings.shareMemory, !library.locked else { return }
    memorySync?.cancel()
    memorySync = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(2))
      guard let self, !Task.isCancelled else { return }
      for (t, c) in self.memoryComputers where self.online[t.id] != false {
        // Remembering is off, so there's nothing to share either.
        if self.sharesMemory { _ = try? await self.share(with: c) } else { try? await c.unshareMemory() }
      }
    }
  }

  /// Before a computer is disconnected.
  func dropMemoryCopy(on id: String) {
    memoryOffers.removeAll { $0.target == id }
    guard let c = memoryComputers.first(where: { $0.target.id == id })?.client else { return }
    Task { try? await c.unshareMemory(); try? await c.settleMemory(nil) }
  }

  /// Deletes every copy, and names the computers that couldn't be reached.
  func eraseMemoryCopies() async -> [String] {
    memorySync?.cancel()
    var left: [String] = []
    for (t, c) in memoryComputers {
      if await c.awake(within: 3), (try? await c.unshareMemory()) != nil, (try? await c.settleMemory(nil)) != nil { continue }
      if settings.shareMemory { left.append("The copy of your memory on \(t.name) (delete .claude-glasses-memory.json in your home folder there)") }
    }
    return left
  }
}
