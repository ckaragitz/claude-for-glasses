import Foundation

// "Tell Photo Book to add a back cover", "open the print preview thread", "do you need me?"
// Only names that are really there count. Everything else goes on to the rest of VoiceRouter.

/// A project, or one of its threads.
public struct ProjectSpot: Codable, Sendable, Equatable, Hashable {
  public var project: String
  /// `ProjectBoard.lead` is the orchestrator, and so the project itself.
  public var thread: String
  public init(_ project: String, _ thread: String = ProjectBoard.lead) { self.project = project; self.thread = thread }
  public var isLead: Bool { thread == ProjectBoard.lead }
}

public enum ProjectCommand: Sendable, Equatable {
  /// All projects, or the threads of the one that's up.
  case list, threads
  case open(ProjectSpot)
  case tell(ProjectSpot, String)
  case stop(ProjectSpot)
  /// Whether it needs anything from them.
  case needMe(ProjectSpot)
  /// Everything that waits for them, one after the other.
  case catchUp
  /// Starts the threads the orchestrator suggested.
  case startAll
  case merge
  /// More than one goes by that name.
  case which(String, [ProjectSpot])
}

extension VoiceRouter {
  /// "Show me my projects."
  private static func meansAllProjects(_ t: String) -> Bool {
    t.wholeMatch(of: /((show|show me|open|how are) )?(all )?((my|the|all) )?((claude|claud|cloud|clod|clawed) (code )?)?projects( doing| going)?/) != nil
  }

  /// The same words from someone without Claude Projects are about the folders on their computer, which Claude knows. Unless they say
  /// Claude's name with it, which the recognizer may write as "cloud".
  static func asksForFolders(_ t: String, _ ctx: VoiceContext) -> Bool {
    ctx.onlyFolders && meansAllProjects(t) && !t.contains(/(claude|claud|cloud|clod|clawed) (code )?projects/)
  }

  /// With a plan or a report up: whether this is about their projects, and not a change to what's up, or an answer to its question.
  static func projectsInstead(_ said: String, _ route: VoiceCommand, answers: Bool) -> Bool {
    let t = normalize(said)
    func begins(_ p: String) -> Bool { t.range(of: "^(\(p)) ", options: .regularExpression) != nil }
    // "Projects" can be the answer to "Which screen was it?"
    if meansAllProjects(t) { return !answers || begins("show|open|how") }
    // "In Photo Book, make it blue" can be about the plan. "Tell Photo Book to…" can't.
    guard case .project(let c) = route, !begins("in|for|on|have|get") else { return false }
    // "Go through them" can be about anything a plan asks.
    if c == .catchUp { return t.contains("project") || t.contains("thread") }
    // "Tell Photo Book to add a page did nothing" is what's wrong, so in an answer only going there counts.
    if answers { if case .open(let spot) = c, spot.isLead { return begins("show|open|go to|pull up|check on|take me to") } else { return false } }
    // "Show the page numbers" is a change, also when a thread is called "Page numbers".
    if begins("show|open|go to|pull up|check on|take me to") {
      if case .open(let spot) = c, spot.isLead { return true }
      return t.hasSuffix(" thread") || t.hasSuffix(" project")
    }
    return true
  }

  static func aboutProjects(_ t: String, _ text: String, _ ctx: VoiceContext) -> ProjectCommand? {
    if meansAllProjects(t) { return ctx.boards.isEmpty && !ctx.codeReady ? nil : .list }
    guard !ctx.boards.isEmpty else { return nil }
    if ["what do my projects need", "what do my threads need", "do my projects need me", "do my projects need anything", "do my threads need me", "do any threads need me", "catch me up on my projects", "catch me up on my threads",
        "what's new in my projects", "go through my projects", "go through them", "catch up"].contains(t) { return .catchUp }
    if let here = ctx.projectUp {
      if ["threads", "the threads", "show threads", "show the threads", "show me the threads", "show all threads", "all threads", "show me all the threads", "list the threads"].contains(t) { return .threads }
      if ["do you need me", "need me", "do you need anything", "do you need anything from me", "does it need me", "does it need anything", "does it need anything from me", "are you waiting for me", "are you waiting on me"].contains(t) { return .needMe(here) }
      if ctx.ideasUp, ["start all", "start them all", "start all of them", "start them", "start both", "yes start all", "yes start them", "yes start them all", "do them all"].contains(t) { return .startAll }
      if ctx.ideasAsked, ["yes", "yes please", "yep", "sure", "go ahead", "do it"].contains(t) { return .startAll }
      if ctx.mergeUp, ["merge", "merge it", "merge that", "merge this", "yes merge", "yes merge it", "merge the pull request", "go ahead and merge", "go ahead and merge it", "ship it", "land it"].contains(t) { return .merge }
      if ctx.mergeAsked, ["yes", "yes please", "yep", "sure", "go ahead", "do it", "yes do it"].contains(t) { return .merge }
      if ctx.mergeAsked, ["no", "not yet", "no thanks", "don't", "don't merge", "don't merge it", "wait"].contains(t) { return .open(here) }
    }

    let said = text.replacingOccurrences(of: "’", with: "'")
    // "In the photo book project, add a back cover". "For photo book, …" too, when that's all of its name.
    if let m = said.wholeMatch(of: /(?i)(?:in|for|on) ((?:the |my )?[^,:]+?)(?: project)?[,:] (.+)/) ?? said.wholeMatch(of: /(?i)(?:in|for|on) ((?:the|my) .+?) project (.+)/) {
      if let c = one(String(m.1), sure: true, ctx, { .tell($0, String(m.2)) }) { return c }
    }
    if let r = rest(t, ["stop"]), let c = one(r, ctx, { .stop($0) }) { return c }
    if let m = t.wholeMatch(of: /(?:how's|how is|what's|what is) (.+?) (?:doing|going|coming along|up to|at)/), let c = one(String(m.1), ctx, { .open($0) }) { return c }
    if let m = t.wholeMatch(of: /(?:does|is) (.+?) (?:need me|need anything|need anything from me|need something|waiting for me|waiting on me)/), let c = one(String(m.1), ctx, { .needMe($0) }) { return c }
    if let r = rest(t, ["show me", "show", "open", "go to", "pull up", "check on", "take me to"]), let c = one(r, ctx, { .open($0) }) { return c }

    // "Tell Photo Book to…". An agent by that name comes first.
    guard let r = rest(t, ["tell", "ask", "have", "get"]), !ctx.agents.contains(where: { a in ["", "the ", "my "].contains { (r + " ").hasPrefix($0 + normalize(a) + " ") } }) else { return nil }
    let words = r.split(separator: " ").map(String.init)
    guard words.count > 1 else { return nil }
    if let here = ctx.projectUp, let task = rest(r, ["the project", "this project", "the orchestrator"]) { return tell(ProjectSpot(here.project), task, text) }
    if let here = ctx.projectUp, !here.isLead, let task = rest(r, ["the thread", "this thread", "it"]) { return tell(here, task, text) }
    // The longest name that's really there. A word of the request never helps to choose.
    for n in stride(from: min(words.count - 1, 10), through: 1, by: -1) {
      let hits = spots(called: words[..<n].joined(separator: " "), sure: false, ctx)
      if hits.isEmpty { continue }
      let task = words[n...].joined(separator: " ")
      return hits.count == 1 ? tell(hits[0], task, text) : .which(words[..<n].joined(separator: " "), hits)
    }
    return nil
  }

  private static func tell(_ spot: ProjectSpot, _ task: String, _ text: String) -> ProjectCommand? {
    let task = ["to ", "that "].first(where: task.hasPrefix).map { String(task.dropFirst($0.count)) } ?? task
    if task.isEmpty { return nil }
    if ["stop", "stop it", "stop working", "wait", "pause", "hold on"].contains(task) { return .stop(spot) }
    // Their own words and capitals: the end of what they said that comes down to the same. "8:30" is one word here and two in the task.
    let all = text.split(separator: " ")
    let own = all.indices.lazy.map { all[$0...].joined(separator: " ") }.first { [task, task + " please"].contains(bare($0)) }
    return .tell(spot, own ?? task)
  }

  private static func one(_ name: String, sure: Bool = false, _ ctx: VoiceContext, _ found: (ProjectSpot) -> ProjectCommand) -> ProjectCommand? {
    let hits = spots(called: name, sure: sure, ctx)
    return hits.isEmpty ? nil : hits.count == 1 ? found(hits[0]) : .which(name, hits)
  }

  private static func rest(_ t: String, _ phrases: [String]) -> String? {
    phrases.sorted { $0.count > $1.count }.first { t.hasPrefix($0 + " ") }.map { String(t.dropFirst($0.count + 1)) }
  }

  /// The projects and threads a name could mean. Said on its own it has to be the whole name, or most of a long one. With "thread" or
  /// "project" after it, a part is enough. `sure` when the sentence already says that a project's name comes there.
  static func spots(called name: String, sure: Bool, _ ctx: VoiceContext) -> [ProjectSpot] {
    var said = plain(name.replacingOccurrences(of: "-", with: " ")).split(separator: " ").map(String.init)
    let article = said.first.flatMap { ["the", "my"].contains($0) ? said.removeFirst() : nil } ?? ""
    var kind = ""
    if let l = said.last, ["project", "thread", "one"].contains(l), said.count > 1 { kind = l; said.removeLast() }
    guard !said.isEmpty, said.contains(where: { $0.count > 1 }) else { return [] }
    // Without the spaces, because "MyApp" and "iPhone" are written as they are and said as one word or two.
    let keys: Set = [said.joined(), article + said.joined()]
    func words(_ s: String) -> [[String]] {
      [s.replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression), s].map { plain($0.replacingOccurrences(of: "-", with: " ")).split(separator: " ").map(String.init) }
    }

    if kind != "thread" {
      let same = ctx.boards.filter { words($0.name).contains { keys.contains($0.joined()) } }
      if !same.isEmpty { return same.map { ProjectSpot($0.id) } }
      if kind == "project" {
        let part = ctx.boards.filter { b in words(b.name).contains { Set(said).isSubset(of: $0) } }
        return part.map { ProjectSpot($0.id) }
      }
      if sure { return [] }
    }
    // The threads of the project that's up come before those of another one.
    let boards = ctx.boards.sorted { a, _ in a.id == ctx.projectUp?.project }
    let filler: Set<String> = ["the", "a", "an", "my", "of", "for", "to", "and", "with", "in", "on"]
    let content = said.filter { !filler.contains($0) }
    var same: [ProjectSpot] = [], part: [ProjectSpot] = []
    for b in boards {
      for t in b.threads where t.state != .done || b.id == ctx.projectUp?.project {
        let title = words(t.title)
        if title.contains(where: { keys.contains($0.joined()) }) { same.append(ProjectSpot(b.id, t.id)) }
        else if !content.isEmpty, title.contains(where: { w in
          let main = Set(w).subtracting(filler)
          return Set(content).isSubset(of: main) && (!kind.isEmpty || content.count > 1 && content.count * 2 >= main.count)
        }) { part.append(ProjectSpot(b.id, t.id)) }
      }
      if b.id == ctx.projectUp?.project, let hits = [same, part].first(where: { !$0.isEmpty }) { return hits }
    }
    return same.isEmpty ? part : same
  }
}
