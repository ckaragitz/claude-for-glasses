import Foundation

/// Demo mode: scripted, realistic Claude streams so the glasses and phone UI
/// can be tried end to end before an API key is added. Nothing leaves the phone.
public struct DemoChat: ChatAnswering {
  public var speed: Double
  public init(speed: Double = 1) { self.speed = speed }

  struct Script {
    var thinking: [String]
    var search: (query: String, results: Int, sources: [Source])?
    var answer: String
  }

  static func pick(_ text: String, photo: Bool) -> Script {
    let t = text.lowercased()
    func has(_ words: String...) -> Bool { words.contains { t.contains($0) } }
    if photo {
      return Script(
        thinking: ["The wearer shared what they're looking at. ", "I'll identify it and answer directly."],
        search: nil,
        answer: "Those are **sea oats**, the grass that builds beach dunes.\n\n- Their roots hold the sand in place\n- Seed heads turn gold in summer\n- Protected by law in several states\n\nLovely to look at, but leave them growing.")
    }
    if has("weather", "rain", "umbrella", "temperature", "forecast") {
      return Script(
        thinking: ["Looking up today's forecast. ", "I'll pull the key numbers from a current source."],
        search: ("weather forecast today", 8, [
          Source(title: "Hourly forecast", domain: "weather.gov", url: "https://weather.gov/"),
          Source(title: "10-day forecast", domain: "weather.com", url: "https://weather.com/"),
        ]),
        answer: "**Mostly sunny, 64°F** right now, peaking at 71° around 3 PM.\n\n- Rain: under 10% until tonight\n- Wind: light, 5 mph\n\nNo umbrella needed.")
    }
    if has("score", "game", "won", "playing tonight") {
      return Script(
        thinking: ["Looking for the latest result. ", "Scores change fast, so I'll search."],
        search: ("final score last night", 6, [
          Source(title: "Box score", domain: "espn.com", url: "https://espn.com/"),
          Source(title: "Recap", domain: "apnews.com", url: "https://apnews.com/"),
        ]),
        answer: "**They won 27–20.** The go-ahead touchdown came with 2:14 left, and a fourth-down stop sealed it.")
    }
    if has("code", "python", "javascript", "script", "function", "regex", "command", "terminal") {
      return Script(
        thinking: ["A small code example will answer this best. ", "Keeping it short enough to read on the display."],
        search: nil,
        answer: "Here's a **one-liner** that finds your 5 biggest files:\n\n```shell\ndu -ah . | sort -rh | head -5\n```\n\n`du` measures sizes, `sort -rh` puts the largest first.")
    }
    if has("translate", "spanish", "french", "say ") {
      return Script(
        thinking: ["A quick translation. ", "I'll add pronunciation so it can be said out loud."],
        search: nil,
        answer: "**¿Dónde está la estación de tren?**\n\n- Say: *DON-deh es-TAH lah es-tah-SYON deh tren*\n- Means: Where is the train station?")
    }
    return Script(
      thinking: ["Parsing the question. ", "A direct answer works best here."],
      search: nil,
      answer: "Happy to help. I'm in **demo mode** right now, so this is a sample answer. Add your Claude API key on the phone and you'll get live answers right here.")
  }

  public func describe(_ photo: Data, about: String) async throws -> (text: String, cost: Double) {
    try await Task.sleep(nanoseconds: UInt64(900_000_000 * speed))
    return ("The car is on level 3 of the garage, space B12, by the blue stairwell.", 0)
  }

  public func ask(_ text: String, photo: Data?, context: String?) -> AsyncStream<HudEvent> {
    let speed = self.speed
    return AsyncStream { c in
      let task = Task {
        func wait(_ ms: Double) async throws { try await Task.sleep(nanoseconds: UInt64(ms / speed * 1_000_000)) }
        let started = Date()
        let s = Self.pick(text, photo: photo != nil)
        do {
          c.yield(.phase(.thinking, photo == nil ? "Thinking" : "Looking"))
          try await wait(450)
          for t in s.thinking { c.yield(.thinking(t)); try await wait(380) }
          if let search = s.search {
            c.yield(.phase(.searching, "Searching the web"))
            c.yield(.step(id: "demo_search", status: .start, icon: .search, label: "Searching the web", detail: search.query))
            try await wait(1300)
            c.yield(.step(id: "demo_search", status: .end, icon: .search, label: "Found \(search.results) results", detail: nil))
            c.yield(.sources(search.sources))
            try await wait(300)
          }
          c.yield(.phase(.writing, "Answering"))
          for chunk in wordChunks(s.answer) { c.yield(.text(chunk)); try await wait(Double.random(in: 28...58)) }
          c.yield(.phase(.done, "Done"))
          c.yield(.done(stopReason: "end_turn", elapsedMs: Int(Date().timeIntervalSince(started) * 1000)))
        } catch {}
        c.finish()
      }
      c.onTermination = { _ in task.cancel() }
    }
  }

  public func reset() async {}
}

/// Split text into word-sized chunks (keeping whitespace and newlines) for streaming.
func wordChunks(_ text: String) -> [String] {
  var out: [String] = []
  var cur = ""
  var inSpace = false
  for ch in text {
    let space = ch == " " || ch == "\n"
    if !space && inSpace { out.append(cur); cur = "" }
    cur.append(ch)
    inSpace = space
  }
  if !cur.isEmpty { out.append(cur) }
  return out
}

public struct DemoAgents: AgentStarting {
  public var speed: Double
  public var autoApprove: Bool
  public init(speed: Double = 1, autoApprove: Bool = false) {
    self.speed = speed
    self.autoApprove = autoApprove
  }
  public func start(_ task: String, with agent: ConnectedAgent?) async throws -> any AgentRunning {
    let run = DemoAgentRun(title: (agent.map { "\($0.name): " } ?? "") + titleFor(task), speed: speed, autoApprove: autoApprove)
    run.go(task)
    return run
  }
}

final class DemoAgentRun: AgentRunning, @unchecked Sendable {
  let id: String
  let title: String
  let events: AsyncStream<HudEvent>
  private let c: AsyncStream<HudEvent>.Continuation
  private let speed: Double
  private let autoApprove: Bool
  private let script: Script
  private let lock = NSLock()
  private var pending: (id: String, resume: CheckedContinuation<Bool, Never>)?
  private var task: Task<Void, Never>?

  init(title: String, speed: Double, autoApprove: Bool, script: Script = .agent, id: String = UUID().uuidString) {
    self.id = id
    self.title = title
    self.speed = speed
    self.autoApprove = autoApprove
    self.script = script
    (events, c) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
  }

  /// A session that was already going: what it's doing, or what it said.
  func show(_ s: CodeSession?) {
    let note = s?.note ?? "Working"
    if s?.state == .working { c.yield(.phase(.working, note)); return }
    c.yield(.phase(.writing, "Latest"))
    c.yield(.text(s?.state == .needs ? "**\(note).** Answer it at your computer." : "**\(note).**\n\nSay what's next, and I'll carry on."))
    c.yield(.phase(.done, s?.state == .needs ? note : "Done"))
    c.yield(.done(stopReason: "end_turn", elapsedMs: 0))
  }

  enum Script { case agent, code, cowork }
  struct Step { var icon: StepIcon; var label: String; var detail: String; var ms: Double; var ask = false }

  static func plan(_ task: String, script: Script = .agent) -> ([Step], String) {
    let t = task.lowercased()
    if script == .cowork {
      return ([
        Step(icon: .file, label: "Reading your notes", detail: "Acme renewal", ms: 1000),
        Step(icon: .pencil, label: "Outlining 6 slides", detail: "Story first", ms: 1500),
        Step(icon: .pencil, label: "Designing the slides", detail: "3 of 6", ms: 1900),
      ], "**Your deck is ready.** Six slides, open on your Mac.\n\n- Leads with the 40% drop in tickets\n- Slide 4 needs your pricing numbers\n\nTell me what to change.")
    }
    if t.hasPrefix("make a presentation") || t.hasPrefix("write a document") || t.hasPrefix("make a one-page design") {
      return ([
        Step(icon: .file, label: "Reading your notes", detail: "Acme renewal", ms: 1000),
        Step(icon: .pencil, label: "Outlining", detail: "Story first", ms: 1300),
        Step(icon: .pencil, label: "Designing it", detail: "Acme renewal", ms: 1700),
        Step(icon: .search, label: "Checking the work", detail: "Every page", ms: 1400),
      ], "**It's ready.** It leads with the October ship date.\n\n- Pricing still needs your numbers\n\nTell me what to change.")
    }
    if script == .code {
      return ([
        Step(icon: .search, label: "Searching the code", detail: "IntroClip", ms: 1100),
        Step(icon: .file, label: "Reading a file", detail: "GlassesController.swift", ms: 1200),
        Step(icon: .pencil, label: "Editing a file", detail: "GlassesController.swift", ms: 1500),
        Step(icon: .terminal, label: "Running a command", detail: "swift test", ms: 1800, ask: true),
        Step(icon: .terminal, label: "Running a command", detail: "git push -u origin claude/intro-stutter", ms: 1200),
        Step(icon: .code, label: "Opening a pull request", detail: "Fix intro clip stutter", ms: 1100),
      ], "**Fixed, and the PR is up.** The intro re-rendered the screen mid-clip.\n\n- Paused redraws while a clip plays\n- All **12 tests** pass\n- PR #42 on `claude/intro-stutter`")
    }
    if ["research", "compare", "find", "best", "look up", "look into"].contains(where: t.contains) {
      return ([
        Step(icon: .search, label: "Searching the web", detail: String(task.prefix(40)), ms: 1600),
        Step(icon: .globe, label: "Reading a page", detail: "consumerreports.org", ms: 1800),
        Step(icon: .globe, label: "Reading a page", detail: "wirecutter.com", ms: 1500),
        Step(icon: .terminal, label: "Running a command", detail: "python compare.py", ms: 1400, ask: true),
        Step(icon: .pencil, label: "Writing a file", detail: "summary.md", ms: 1100),
      ], "**Top pick: the mid-range model.** It matches the premium one on every test that matters and costs **$120 less**.\n\n- Runner-up: the budget option, if size beats battery\n- Full comparison saved to `summary.md`")
    }
    return ([
      Step(icon: .file, label: "Reading a file", detail: "README.md", ms: 1200),
      Step(icon: .search, label: "Searching files", detail: "TODO", ms: 1000),
      Step(icon: .pencil, label: "Editing a file", detail: "app.ts", ms: 1500),
      Step(icon: .terminal, label: "Running a command", detail: "npm test", ms: 2000, ask: true),
      Step(icon: .terminal, label: "Running a command", detail: "git commit -m \"Fix\"", ms: 1200),
    ], "**All set.** The date parser was dropping time zones.\n\n- Fixed `parseDate` in app.ts\n- Added 2 tests, all **48 pass**\n- Committed on branch `fix-date-parser`\n\nReady for your review.")
  }

  func go(_ task: String) {
    let speed = self.speed
    self.task = Task {
      func wait(_ ms: Double) async throws { try await Task.sleep(nanoseconds: UInt64(ms / speed * 1_000_000)) }
      let started = Date()
      let (steps, report) = Self.plan(task, script: script)
      do {
        c.yield(.phase(.thinking, script == .agent ? "Starting agent" : script == .cowork ? "Sent to Cowork" : "Starting Claude Code")); try await wait(900)
        c.yield(.phase(.thinking, "Planning")); try await wait(1100)
        for (i, step) in steps.enumerated() {
          let id = "demo_step_\(i)_\(UUID().uuidString.prefix(4))"
          c.yield(.phase(step.icon == .search || step.icon == .globe ? .searching : .working, step.label))
          c.yield(.step(id: id, status: .start, icon: step.icon, label: step.label, detail: step.detail))
          if step.ask {
            if autoApprove {
              c.yield(.note("Auto mode allowed: \(step.detail)"))
            } else {
              let allow = await withCheckedContinuation { cont in
                // Ready for the answer before asking, so a quick tap is never lost.
                lock.withLock { pending = (id, cont) }
                c.yield(.approval(Approval(id: id, tool: "bash", summary: "\(step.label): \(step.detail)", action: approvalAction("bash"), code: step.detail)))
                c.yield(.phase(.waiting, "Needs your OK"))
              }
              try Task.checkCancellation()
              c.yield(.phase(.working, allow ? "Approved" : "Denied"))
              if !allow {
                c.yield(.step(id: id, status: .error, icon: .check, label: "Skipped", detail: nil))
                continue
              }
            }
          }
          try await wait(step.ms)
          c.yield(.step(id: id, status: .end, icon: .check, label: "Done", detail: nil))
          c.yield(.phase(.thinking, "Thinking")); try await wait(500)
        }
        c.yield(.phase(.writing, "Reporting back"))
        for chunk in wordChunks(report) { c.yield(.text(chunk)); try await wait(Double.random(in: 28...58)) }
        c.yield(.phase(.done, "Done"))
        c.yield(.done(stopReason: "end_turn", elapsedMs: Int(Date().timeIntervalSince(started) * 1000)))
      } catch {}
    }
  }

  func decide(_ approvalId: String, allow: Bool) async {
    let p: CheckedContinuation<Bool, Never>? = lock.withLock {
      guard let p = pending, p.id == approvalId else { return nil }
      pending = nil
      return p.resume
    }
    p?.resume(returning: allow)
  }

  func answer(_ questionId: String, with text: String) async {
    c.yield(.resolved(id: questionId, label: "Going with \(text)"))
  }

  func interrupt() async {
    task?.cancel()
    let p = lock.withLock { () -> CheckedContinuation<Bool, Never>? in defer { pending = nil }; return pending?.resume }
    p?.resume(returning: false)
    c.yield(.note("Stopped by you"))
    c.yield(.phase(.done, "Stopped"))
    c.yield(.done(stopReason: "interrupted", elapsedMs: 0))
  }

  func send(_ text: String) async {
    task?.cancel()
    go(text)
  }

  func dismiss() async -> Bool {
    task?.cancel()
    c.finish()
    return true
  }
}
