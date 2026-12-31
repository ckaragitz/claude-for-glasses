import Foundation

/// What Claude is doing right now, sized for a heads-up display. The same
/// protocol as the relay's `hud.ts`, so the web app and the iPhone app tell
/// the same story.
public enum Phase: String, Sendable, Equatable {
  case listening, thinking, searching, working, writing, waiting, done, error
}

public enum StepIcon: String, Sendable, Equatable {
  case search, globe, terminal, file, pencil, code, sparkle, check
}

public enum StepStatus: Sendable, Equatable {
  case start, end, error
}

public struct Source: Sendable, Equatable {
  public let title: String
  public let domain: String
  public let url: String
}

public struct Approval: Sendable, Equatable {
  public let id: String
  public let tool: String
  public let summary: String
  /// The plain-language step ("Running a command").
  public let action: String
  /// The exact command or target, shown verbatim.
  public let code: String?
  public init(id: String, tool: String, summary: String, action: String, code: String?) {
    self.id = id
    self.tool = tool
    self.summary = summary
    self.action = action
    self.code = code
  }
}

/// Something only the wearer can decide, with short answers to pick from.
public struct Question: Sendable, Equatable {
  public let id: String
  public let text: String
  public let options: [String]
  public init(id: String, text: String, options: [String]) {
    self.id = id
    self.text = text
    self.options = options
  }
}

public enum HudEvent: Sendable, Equatable {
  case phase(Phase, String)
  case thinking(String)
  case text(String)
  case step(id: String, status: StepStatus, icon: StepIcon, label: String, detail: String?)
  case approval(Approval)
  case question(Question)
  /// An approval or question was settled, here or somewhere else (like the terminal).
  case resolved(id: String, label: String)
  case sources([Source])
  case note(String)
  /// About what this just cost, in dollars at list price.
  case spent(Double)
  /// Files the agent finished, ready to download.
  case files([MadeFile])
  /// A new turn has started. What came before it is history.
  case began
  /// The computer it runs on says so: when the next event happened, or only that it's still there.
  case heard(Date, thinking: Bool)
  /// More about a step, after its own event.
  case words(id: String, StepWords)
  /// What it says it will do, when it keeps a list. All of it each time.
  case plan([PlanItem])
  /// Its words between two steps, in a session that's only watched.
  case said(String)
  /// What they might want to say next, likeliest first.
  case next([String])
  case done(stopReason: String, elapsedMs: Int)
  case error(String, retryable: Bool)
}

public struct MadeFile: Sendable, Equatable, Identifiable {
  public let id: String
  public let name: String
  public init(id: String, name: String) { self.id = id; self.name = name }
}

/// A step of Claude Code in plain words.
public struct StepWords: Sendable, Equatable {
  /// "Running the tests", and "Ran the tests" once it's over.
  public var now: String?, past: String?
  /// The command, or how much an edit changes.
  public var small: String?
  /// How Claude Code shows it on the computer: "Bash(npm test)".
  public var line: String?
  /// The end of what a command printed.
  public var out: String?
  public init(now: String? = nil, past: String? = nil, small: String? = nil, line: String? = nil, out: String? = nil) {
    self.now = now
    self.past = past
    self.small = small
    self.line = line
    self.out = out
  }
}

/// One thing on Claude's list of what to do.
public struct PlanItem: Sendable, Equatable {
  public enum State: String, Sendable { case todo, doing, done }
  public var text: String, now: String?, state: State
  public init(_ text: String, now: String? = nil, _ state: State = .todo) {
    self.text = text
    self.now = now
    self.state = state
  }
}

public struct Step: Sendable, Equatable, Identifiable {
  public enum Status: Sendable, Equatable { case running, done, failed }
  public let id: String
  public let icon: StepIcon
  public let label: String
  public var detail: String?
  public var status: Status
  public var words = StepWords()
  /// By the clock of the computer it runs on. Nil when nobody said.
  public var began: Date?
}

/// Everything shown for one Claude turn or agent run, folded from HUD events.
public struct Feed: Sendable, Equatable {
  public var phase: Phase
  public var phaseLabel: String
  public var thinking = ""
  public var text = ""
  public var steps: [Step] = []
  public var sources: [Source] = []
  public var note: String?
  /// Everything waiting on the wearer, oldest first. An agent keeps working while it waits, and can ask again.
  public var approvals: [Approval] = []
  public var questions: [Question] = []
  public var approval: Approval? {
    get { approvals.first }
    set { if let v = newValue { approvals = [v] } else if !approvals.isEmpty { approvals.removeFirst() } }
  }
  public var question: Question? {
    get { questions.first }
    set { if let v = newValue { questions = [v] } else if !questions.isEmpty { questions.removeFirst() } }
  }
  public var error: String?
  /// Trying the same thing again could work.
  public var retryable = false
  public var done = false
  public var elapsedMs: Int?
  /// Advances with every streamed fragment; drives the starburst's motion.
  public var pulse = 0
  /// Its list of what to do, if it keeps one.
  public var plan: [PlanItem] = []
  /// What they might want to say next.
  public var ideas: [String] = []
  public var stopReason: String?
  /// When this turn began and ended, when its computer last said anything, and when there was last something new.
  public var began: Date?, ended: Date?, heard: Date?, news: Date?
  /// When the last step ended, by the computer's clock.
  public var idleSince: Date?
  /// When anything last came in, by the clock here. What happened before that may be old news.
  public var contact: Date?
  /// Everything in the order it happened, the way the computer shows it.
  public enum Entry: Sendable, Equatable { case said(String), step(String) }
  public var log: [Entry] = []
  /// How much of `text` came before the last step.
  private var saidBefore = 0
  /// What it said since the last step: once it's done, that's the answer.
  public var answer: String {
    let last = String(text.dropFirst(saidBefore)).trimmingCharacters(in: .whitespacesAndNewlines)
    return last.isEmpty && done ? text.trimmingCharacters(in: .whitespacesAndNewlines) : last
  }

  public init(phase: Phase = .listening, phaseLabel: String = "Ready") {
    self.phase = phase
    self.phaseLabel = phaseLabel
  }

  /// Waiting on an OK or an answer from the wearer.
  public var needsYou: Bool { approval != nil || question != nil }

  public var isBusy: Bool {
    !done && error == nil && [.thinking, .searching, .working, .writing, .waiting].contains(phase)
  }

  /// Someone gave it more to do: what comes now is about that.
  private mutating func startOver() {
    text = ""; thinking = ""; steps = []; note = nil; error = nil
    plan = []; ideas = []; log = []; saidBefore = 0; stopReason = nil; ended = nil; elapsedMs = nil
    done = false
  }

  public mutating func apply(_ event: HudEvent) {
    switch event {
    case .heard, .next, .words: break
    default: news = heard
    }
    switch event {
    case .began:
      startOver()
      began = heard
      idleSince = heard
      if phase == .done || phase == .error { phase = .thinking; phaseLabel = "Thinking" }
    case .heard(let at, let thinking):
      heard = at
      if thinking { news = at }
    case .words(let id, let w):
      guard let i = steps.firstIndex(where: { $0.id == id }) else { break }
      let old = steps[i].words
      steps[i].words = StepWords(now: w.now ?? old.now, past: w.past ?? old.past, small: w.small ?? old.small, line: w.line ?? old.line, out: w.out ?? old.out)
    case .plan(let items):
      plan = items
    case .said(let words):
      log.append(.said(words))
      pulse += 1
    case .next(let list):
      ideas = list
    case .phase(let p, let label):
      // Other work going on doesn't answer the wearer's card. Only .resolved and .done take it away.
      if needsYou, p != .waiting, p != .done { break }
      if done, p != .done { startOver() }
      phase = p
      phaseLabel = label
      if p != .done { done = false }
    case .thinking(let delta):
      thinking += delta
      pulse += 1
    case .text(let delta):
      text += delta
      pulse += 1
    case .step(let id, let status, let icon, let label, let detail):
      let mapped: Step.Status = status == .start ? .running : status == .end ? .done : .failed
      if let i = steps.firstIndex(where: { $0.id == id }) {
        // Keep the original label ("Searching the web"); adopt the result as detail.
        steps[i].status = mapped
        if mapped != .running { idleSince = heard }
        if status == .start {
          steps[i].detail = detail ?? steps[i].detail
        } else if label != "Done" {
          steps[i].detail = label
        }
      } else {
        // What it said on the way here isn't the answer yet.
        let words = String(text.dropFirst(saidBefore)).trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { log.append(.said(words)) }
        saidBefore = text.count
        ideas = []
        steps.append(Step(id: id, icon: icon, label: label, detail: detail, status: mapped, began: heard))
        log.append(.step(id))
      }
      pulse += 1
    case .approval(let a):
      if !approvals.contains(where: { $0.id == a.id }) { approvals.append(a) }
    case .question(let q):
      if !questions.contains(where: { $0.id == q.id }) { questions.append(q) }
    case .resolved(let id, let label):
      approvals.removeAll { $0.id == id }
      questions.removeAll { $0.id == id }
      phaseLabel = label
    case .sources(let items):
      sources = items
    case .note(let text):
      // What Auto mode allowed doesn't push out something they should know, like a Stop that didn't get through.
      if !Self.isRoutine(text) || worthSaying == nil { note = text }
    case .files, .spent: break
    case .done(let reason, let ms):
      done = true
      stopReason = reason
      ended = heard
      elapsedMs = ms
      // Nothing is still going when it's over. Its own end may have been missed.
      for i in steps.indices where steps[i].status == .running { steps[i].status = reason == "end_turn" ? .done : .failed }
      approvals = []
      questions = []
    case .error(let message, let again):
      error = message
      retryable = again
      phase = .error
      phaseLabel = "That didn't work"
    }
  }
}

/// A short, human label for an agent tool call.
public func describeAgentTool(_ name: String, _ input: JSON) -> (icon: StepIcon, label: String, detail: String?) {
  func str(_ k: String) -> String? { input[k]?.string }
  func short(_ s: String?, _ n: Int = 48) -> String? {
    guard let s else { return nil }
    return s.count > n ? String(s.prefix(n - 1)) + "…" : s
  }
  func base(_ p: String?) -> String? { p?.split(separator: "/").last.map(String.init) }
  switch name {
  case "bash": return (.terminal, "Running a command", short(str("command")))
  case "read": return (.file, "Reading a file", short(base(str("file_path"))))
  case "write": return (.pencil, "Writing a file", short(base(str("file_path"))))
  case "edit": return (.pencil, "Editing a file", short(base(str("file_path"))))
  case "glob", "grep": return (.search, "Searching files", short(str("pattern")))
  case "web_search": return (.search, "Searching the web", short(str("query")))
  case "web_fetch": return (.globe, "Reading a page", short(domainOf(str("url"))))
  case "create_pull_request": return (.code, "Opening a pull request", short(str("title")))
  case "create_branch": return (.code, "Creating a branch", short(str("branch")))
  case "create_issue": return (.code, "Filing an issue", short(str("title")))
  default: return (.sparkle, "Using \(toolTitle(name))", nil)
  }
}

/// What an approval card asks, as an imperative ("Run a command").
public func approvalAction(_ name: String) -> String {
  switch name {
  case "bash": "Run a command"
  case "read": "Read a file"
  case "write": "Write a file"
  case "edit": "Edit a file"
  case "glob", "grep": "Search your files"
  case "web_search": "Search the web"
  case "web_fetch": "Open a web page"
  default: "Use \(toolParts(name)?.app ?? toolTitle(name))"
  }
}

/// The exact command or target an approval is about, capped for the display.
public func exactTarget(_ name: String, _ input: JSON) -> String? {
  let fields = input.object ?? [:]
  // A value with several lines is set in, so none of them can pass for another field.
  func say(_ keys: [String], comment: Bool = false) -> [String] {
    keys.map { "\(comment ? "# " : "")\($0): \((fields[$0]?.string ?? fields[$0]?.compact ?? "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: comment ? "\n#   " : "\n    "))" }
  }
  /// The main thing, then every other setting that changes what happens.
  func rest(_ lines: [String], _ used: Set<String>) -> [String] {
    let quiet: [JSON] = [.null, .bool(false), .string("")]
    let more = fields.keys.filter { !used.contains($0) && !["description", "timeout"].contains($0) && !quiet.contains(fields[$0]!) }.sorted()
    return lines + say(more, comment: name == "bash")
  }
  let main: [String: String] = ["bash": "command", "web_fetch": "url", "web_search": "query", "read": "file_path", "glob": "pattern", "grep": "pattern", "write": "file_path", "edit": "file_path"]
  let lines: [String]
  if let key = main[name], let it = fields[key]?.string, !it.isEmpty {
    switch name {
    case "write":
      let text = fields["content"]?.string ?? ""
      lines = rest([it, text.isEmpty ? "(empties the file)" : text], ["file_path", "content"])
    case "edit":
      let all = fields["replace_all"] == .bool(true) ? ["(every match in the file)"] : []
      lines = rest([it] + all + diffLines("-", fields["old_string"]?.string) + diffLines("+", fields["new_string"]?.string), ["file_path", "old_string", "new_string", "replace_all"])
    default: lines = rest([it], [key])
    }
  } else {
    // Any other tool, or an odd request: everything it was given, so nothing is approved unseen.
    lines = say(fields.keys.sorted())
  }
  let value = lines.joined(separator: "\n")
  guard !value.isEmpty else { return nil }
  // Far more than anyone reads on glasses, and it says how much is left out.
  return value.count > 4000 ? "\(value.prefix(4000))\n… and \(value.count - 4000) more characters, not shown" : value
}

/// Every line of one side of an edit, marked, so a changed file reads as a diff.
private func diffLines(_ mark: String, _ s: String?) -> [String] {
  guard let s, !s.isEmpty else { return [] }
  return s.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { "\(mark) \($0)" }
}

/// "mcp__google_calendar__create_event" → the app, "Google Calendar", and what it's asked to do, "Create event".
private func toolParts(_ name: String) -> (app: String, step: String)? {
  guard name.hasPrefix("mcp__"), let cut = name.dropFirst(5).range(of: "__") else { return nil }
  func words(_ s: Substring) -> [String] { s.split(whereSeparator: { "_- ".contains($0) }).map(String.init) }
  func cap(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
  var app = words(name[name.index(name.startIndex, offsetBy: 5)..<cut.lowerBound])
  if app.count > 2, app.prefix(2).map({ $0.lowercased() }) == ["claude", "ai"] { app.removeFirst(2) }
  let step = words(name[cut.upperBound...]).joined(separator: " ")
  return app.isEmpty || step.isEmpty ? nil : (app.map(cap).joined(separator: " "), cap(step))
}

/// What a connected app is asked to do. The title of an approval only names the app.
public func toolStep(_ name: String?) -> String? { name.flatMap(toolParts)?.step }

/// Both in one line, where there's no card to put the second under.
public func fullAction(_ action: String, tool: String?) -> String { toolStep(tool).map { "\(action): \($0)" } ?? action }

/// "mcp__google_calendar__create_event" → "google calendar: create event".
public func toolTitle(_ name: String) -> String {
  (name.hasPrefix("mcp__") ? String(name.dropFirst(5)) : name).replacingOccurrences(of: "__", with: ": ").replacingOccurrences(of: "_", with: " ")
}

public func domainOf(_ url: String?) -> String? {
  guard let url, let host = URLComponents(string: url)?.host else { return nil }
  return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
}
