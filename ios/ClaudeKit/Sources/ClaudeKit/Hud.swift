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
}

/// Splits exactly what's being approved into screenfuls. Nothing is dropped or tidied up.
public func approvalPages(_ code: String?, size: Int = 200) -> [String] {
  guard let code, !code.isEmpty else { return [] }
  var out: [String] = [], rest = Substring(code)
  while rest.count > size {
    let head = rest.prefix(size)
    // Break after a space or a new line when there's one nearby, so words stay whole.
    let cut = head.lastIndex { $0 == " " || $0 == "\n" }.map { rest.index(after: $0) } ?? head.endIndex
    let end = rest.distance(from: rest.startIndex, to: cut) > size / 2 ? cut : head.endIndex
    out.append(String(rest[..<end]))
    rest = rest[end...]
  }
  return out + [String(rest)]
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
  case done(stopReason: String, elapsedMs: Int)
  case error(String, retryable: Bool)
}

public struct MadeFile: Sendable, Equatable, Identifiable {
  public let id: String
  public let name: String
  public init(id: String, name: String) { self.id = id; self.name = name }
}

public struct Step: Sendable, Equatable, Identifiable {
  public enum Status: Sendable, Equatable { case running, done, failed }
  public let id: String
  public let icon: StepIcon
  public let label: String
  public var detail: String?
  public var status: Status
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
  public var approval: Approval?
  public var question: Question?
  public var error: String?
  /// Trying the same thing again could work.
  public var retryable = false
  public var done = false
  public var elapsedMs: Int?
  /// Advances with every streamed fragment; drives the starburst's motion.
  public var pulse = 0

  public init(phase: Phase = .listening, phaseLabel: String = "Ready") {
    self.phase = phase
    self.phaseLabel = phaseLabel
  }

  /// Waiting on an OK or an answer from the wearer.
  public var needsYou: Bool { approval != nil || question != nil }

  public var isBusy: Bool {
    !done && error == nil && [.thinking, .searching, .working, .writing, .waiting].contains(phase)
  }

  public mutating func apply(_ event: HudEvent) {
    switch event {
    case .phase(let p, let label):
      phase = p
      phaseLabel = label
      if p != .waiting { approval = nil; question = nil }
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
        if status == .start {
          steps[i].detail = detail ?? steps[i].detail
        } else if label != "Done" {
          steps[i].detail = label
        }
      } else {
        steps.append(Step(id: id, icon: icon, label: label, detail: detail, status: mapped))
      }
      pulse += 1
    case .approval(let a):
      approval = a
    case .question(let q):
      question = q
    case .resolved(let id, let label):
      if approval?.id == id { approval = nil }
      if question?.id == id { question = nil }
      phaseLabel = label
    case .sources(let items):
      sources = items
    case .note(let text):
      note = text
    case .files, .spent: break
    case .done(_, let ms):
      done = true
      elapsedMs = ms
      approval = nil
      question = nil
    case .error(let message, let again):
      error = message
      retryable = again
      phase = .error
      phaseLabel = "Error"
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
  default: return (.sparkle, "Using \(name.replacingOccurrences(of: "_", with: " "))", nil)
  }
}

/// The exact command or target an approval is about, capped for the display.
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
  default: "Use \(name.replacingOccurrences(of: "_", with: " "))"
  }
}

public func exactTarget(_ name: String, _ input: JSON) -> String? {
  let path = input["file_path"]?.string ?? ""
  let value: String? =
    switch name {
    case "bash": input["command"]?.string
    case "web_fetch": input["url"]?.string
    case "web_search": input["query"]?.string
    case "write": [path, input["content"]?.string ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
    case "edit": [path, input["old_string"]?.string.map { "Replace: \($0)" }, input["new_string"]?.string.map { "With: \($0)" }].compactMap { $0 }.joined(separator: "\n")
    case "read": path
    case "glob", "grep": input["pattern"]?.string
    // Any other tool: everything it was given, so nothing is approved unseen.
    default: input.object.map { o in o.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.string ?? $0.value.compact)" }.joined(separator: "\n") }
    }
  guard let value, !value.isEmpty else { return nil }
  // Far more than anyone reads on glasses, and it says how much is left out.
  return value.count > 4000 ? "\(value.prefix(4000))\n… and \(value.count - 4000) more characters, not shown" : value
}

public func domainOf(_ url: String?) -> String? {
  guard let url, let host = URLComponents(string: url)?.host else { return nil }
  return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
}
