import ClaudeKit
import Foundation

/// Something Claude on one of their computers wants to add to memory, waiting for a yes.
struct MemoryOffer: Identifiable, Equatable {
  var target: String
  var fact: OfferedFact
  /// What it would replace.
  var was: String?
  /// Something else that's close to it: a repeat, or the opposite.
  var near: String?
  var id: String { "\(target) \(fact.id)" }
}

// Memory beyond this iPhone: bringing in what Claude knows elsewhere, and letting Claude on the wearer's own
// computer look things up. The iPhone's is the real one. Nothing is added to it without a yes, except what's plainly new
// from the daily task, once they've turned that on. That's listed, and can be taken back.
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
    return { [weak self] in
      self?.library.memory.undo(from: after, to: before)
      self?.library.save()
    }
  }

  func edit(_ id: String, name: String, note: String) {
    undo = nil // it could take away what they've just written
    library.memory.edit(id, name: name, note: note)
    library.save()
  }

  // MARK: What Claude on their computer sends

  /// Of the ones they were shown, keeps these and drops the rest, which then doesn't come again. Without a list it keeps all of them.
  func settleOffers(_ all: [MemoryOffer], keeping kept: Set<String>? = nil) {
    let before = library.memory, ids = Set(all.map(\.id))
    library.memory.decline(all.filter { kept?.contains($0.id) == false }.map(\.fact.entry))
    guard bringIn(all.filter { kept?.contains($0.id) != false }.map(\.fact.entry)) != nil else { library.memory = before; return }
    memoryOffers.removeAll { ids.contains($0.id) }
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

  private func take(_ sent: [OfferedFact], from t: CodeTarget, _ c: CodeServerClient) {
    // From before they deleted everything.
    let old = sent.filter { $0.at <= settings.memoryCleared }, waiting = sent.filter { $0.at > settings.memoryCleared }
    if !old.isEmpty { Task { try? await c.settleMemory(old.map(\.id)) } }
    guard settings.memory else { return }
    let had = Set(memoryOffers.map(\.id))
    var offers: [MemoryOffer] = [], new: [MemoryOffer] = [], done: [String] = []
    for (f, v) in zip(waiting, library.memory.verdicts(on: waiting)) {
      switch v {
      case .skip: done.append(f.id)
      case .save where settings.saveMemory: new.append(MemoryOffer(target: t.id, fact: f))
      case .save, .ask: offers.append(MemoryOffer(target: t.id, fact: f))
      }
    }
    if save(new, from: t) { done += new.map(\.fact.id) } else { offers += new }
    memoryOffers = compared(memoryOffers.filter { $0.target != t.id } + offers)
    if !done.isEmpty { Task { try? await c.settleMemory(done) } }
    if offers.contains(where: { !had.contains($0.id) }) {
      // Not what they are: others can see a lock screen.
      notifier.post(kind: "memory", id: t.id, category: "done", title: offers.count == 1 ? "One thing to remember" : "\(offers.count) things to remember",
                    body: "Claude on \(t.name) sent them. Tap to keep them.")
    }
  }

  /// The same ones, with what each would replace or is close to now.
  private func compared(_ offers: [MemoryOffer]) -> [MemoryOffer] {
    zip(offers, library.memory.compared(offers.map(\.fact.entry))).map { MemoryOffer(target: $0.target, fact: $0.fact, was: $1.was, near: $1.near) }
  }

  /// After everything was deleted: what was still waiting goes too, also on a computer that's off now.
  func dropMemoryOffers() {
    settings.memoryCleared = Date()
    notifier.clear(kind: "memory", id: "saved")
    for id in Set(memoryOffers.map(\.target)) { notifier.clear(kind: "memory", id: id) }
    memoryOffers = []
    for t in settings.code.targets { syncMemory(with: t.id) }
  }

  /// Saves these without asking. False when that didn't work, so they still wait for a yes.
  private func save(_ new: [MemoryOffer], from t: CodeTarget) -> Bool {
    guard !new.isEmpty else { return true }
    let before = library.memory
    library.memory.arrive(new.map(\.fact.entry))
    guard library.save() else { library.memory = before; return false }
    notifier.post(kind: "memory", id: "saved", category: "done", title: new.count == 1 ? "Claude added one thing to your memory" : "Claude added \(new.count) things to your memory",
                  body: "From what it remembers in the Claude app. Tap to see it, or to take it back.")
    return true
  }

  /// Takes back something that was saved without asking.
  func takeBack(_ ids: [String]) {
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

  /// Has the Claude app on their Mac send what it remembers, once, or set up the task that does it every day. Returns what to tell them.
  func askMacForMemory(daily: Bool = false) async -> String {
    var why = "Your Mac isn't answering. Wake it and try again."
    for (t, c) in memoryComputers {
      guard await c.awake(within: 4) else { continue }
      do {
        // Claude often ties the task to the computer itself, but not always, and only then does it reach the glasses' connector there.
        let tie = "It may ask you first: say yes, or click Schedule. Then open the task under Scheduled and check that Require this computer is on. If it asks about your glasses, choose Always allow."
        if daily, try await !c.memory().daily { why = Self.tooOld; continue }
        return switch try await c.askForMemory(daily: daily) {
        case .sent: daily ? "The Claude app on \(t.name) is making a task for every morning. If the message is still in its text field, press Return there. \(tie)"
          : "The Claude app on \(t.name) is going through what it remembers. It shows up here when it's done."
        case .locked: "\(t.name) is locked. Unlock it and try again."
        case .notInFront, .notAllowed: daily ? "Almost done. In the Claude app on \(t.name), press Return to send the message. \(tie)"
          : "The question is ready in the Claude app on \(t.name). Press Return there to send it."
        }
      } catch { why = Self.old(error) ?? (error as? CodeModeError)?.description ?? "That didn't work. Try again." }
    }
    return why
  }

  /// Keeping in step with what Claude itself remembers, every day. Returns what to tell them.
  func keepInStep(_ on: Bool) async -> String? {
    settings.saveMemory = on
    guard on else { return "What Claude sends waits for your yes again. " + Self.stopTask }
    // The task has to see what's here. One computer that's off doesn't stop another.
    let (restart, _) = await share()
    if let restart { return restart + " Then tap Set it up again." }
    return await askMacForMemory(daily: true)
  }

  private static let tooOld = "The helper on your Mac is too old for this. Update it first."
  private static func old(_ error: Error) -> String? { (error as? CodeModeError)?.status == 404 ? tooOld : nil }

  // MARK: What Claude on their computer may look up

  static let stopTask = "To stop the task too, delete “Glasses memory” under Scheduled in the Claude app."

  /// Turns it on or off. Returns what to tell them, if there's anything.
  func shareMemory(_ on: Bool) async -> String? {
    if on {
      let (restart, problem) = await share()
      return restart ?? problem
    }
    let stop = settings.saveMemory ? Self.stopTask : nil // the two can't be compared without it
    settings.saveMemory = false
    memorySync?.cancel()
    settings.shareMemory = false
    var problem: String?
    for (t, c) in memoryComputers {
      do { try await c.unshareMemory() } catch { problem = Self.old(error) ?? "\(t.name) isn't answering. Its copy is deleted when it's back." }
    }
    let all = [problem, stop].compactMap { $0 }
    return all.isEmpty ? nil : all.joined(separator: " ")
  }

  /// Gives every computer a copy. Returns whether the Claude app has to be opened again, and what didn't work.
  private func share() async -> (restart: String?, problem: String?) {
    memorySync?.cancel()
    settings.shareMemory = true
    var restart: String?, problem: String?
    for (t, c) in memoryComputers {
      do {
        if try await share(with: c)?.restart == true { restart = "Quit the Claude app on \(t.name) and open it again, once. Then it can use this too." }
      } catch { problem = Self.old(error) ?? "\(t.name) isn't answering. It gets the copy when it's back." }
    }
    return (restart, problem)
  }

  /// A moment after the last change: looks again at what's waiting, and sends the newest copy.
  func memoryChanged() {
    offersCheck?.cancel()
    if !memoryOffers.isEmpty {
      offersCheck = Task { @MainActor [weak self] in
        try? await Task.sleep(for: .milliseconds(300))
        guard let self, !Task.isCancelled else { return }
        self.memoryOffers = self.compared(self.memoryOffers)
      }
    }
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
