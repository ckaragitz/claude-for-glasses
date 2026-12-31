import Foundation

// How a job of Claude Code reads on the glasses: what's been done, what it's doing, how long it's been, and how it came out.
// Plain functions of a Feed and a time, so every screen says the same.

/// What a job looks like from here right now.
public enum JobState: Sendable, Equatable {
  /// It was only just sent.
  case starting
  case working
  /// Between two steps.
  case thinking
  case writing
  /// Nothing new for a while, though the computer is there.
  case quiet
  /// The computer it runs on has stopped answering.
  case lost
  case done
}

extension Feed {
  /// How long without anything new before it says so. Test runs are often longer than half a minute.
  public static let quietAfter = 60.0
  /// Its computer says something every ten seconds.
  public static let lostAfter = 45.0

  public var current: Step? { steps.last { $0.status == .running } }

  /// `patient`: they've seen that nothing's new, and chose to wait.
  public func state(at now: Date, patient: Bool = false, unreachable: Bool = false) -> JobState {
    if done || error != nil || phase == .done { return .done }
    if unreachable || heard.map({ now.timeIntervalSince(contact ?? $0) > Self.lostAfter }) == true { return .lost }
    if steps.isEmpty, plan.isEmpty, answer.isEmpty, phase == .thinking, phaseLabel != "Thinking" { return .starting }
    if !patient, !needsYou, let news, now.timeIntervalSince(news) >= Self.quietAfter { return .quiet }
    if current != nil { return .working }
    return phase == .writing ? .writing : .thinking
  }

  /// A note they should see right away. In Auto mode there's one for nearly every step, and those can wait.
  public var worthSaying: String? { note.flatMap { $0.hasPrefix("Auto mode allowed") ? nil : $0 } }

  /// How long what it said last was on its way, by two clocks that may not agree. When this gets shorter, it's telling its past.
  public var lag: TimeInterval? { contact.flatMap { c in heard.map { c.timeIntervalSince($0) } } }
  /// What it said last is from now, and not from its past. Never so when the two clocks are further apart.
  public var isCurrent: Bool { lag.map { abs($0) < 3 } == true }

  /// Whether a turn ended while this iPhone was following along, or is only part of a past that's being told. That comes in within a second, however
  /// long it took, and so does a turn that went on while the iPhone slept. But a past is told right when its session is opened.
  ///
  /// `seen` and `there` are how long the turn took by the clock here and by its computer's, `ago` how long ago it ended, `later` that it ended after the
  /// last one that's known, `followed` how long ago the first word of its session got here, `sent` how long ago they asked it for something, if they
  /// did, and `last` that nothing newer came in with it.
  public static func endedLive(seen: TimeInterval, there: TimeInterval, ago: TimeInterval, later: Bool, followed: TimeInterval, sent: TimeInterval?, last: Bool) -> Bool {
    // It was over before anything of its session got here, so it's the past, however slowly that comes in. The two clocks can be a little apart, so
    // what they asked for themselves gets more time. After half a minute all of the past is in, and then those clocks don't matter.
    guard followed > 30 || ago < followed + 3 || sent.map({ ago < $0 + 30 }) == true else { return false }
    return seen > 1 || there > 1 && later && followed > 5 && last
  }

  /// "Running the tests", or what it's up to between steps.
  public var doing: String {
    if let s = current { return s.words.now ?? s.label }
    if let i = plan.first(where: { $0.state == .doing }) { return i.now ?? i.text }
    return phase == .writing ? "Writing the answer" : phaseLabel
  }

  /// Where it is in its plan. Between two items, that's the next one.
  public var planAt: Int { plan.firstIndex { $0.state == .doing } ?? plan.firstIndex { $0.state != .done } ?? max(plan.count - 1, 0) }

  /// How the last command went, until the next step starts: "3 tests passed".
  public var outcome: String? { current == nil ? steps.last?.words.out : nil }

  /// What's done, oldest first, with steps of the same kind in one line: "Read 3 files".
  public var history: [DoneStep] {
    var out: [(DoneStep, StepIcon, Set<String>)] = []
    for s in steps where s.status != .running {
      let text = s.words.past ?? s.label, failed = s.status == .failed
      if !failed, let last = out.last, !last.0.failed, last.1 == s.icon {
        let all = last.2.union([text])
        let many: String? = switch s.icon {
        case .file: "Read \(all.count) files"
        case .pencil: "Edited \(all.count) files"
        case .globe: "Looked at \(all.count) pages"
        default: nil
        }
        if all.count == 1 { continue }
        if let many { out[out.count - 1] = (DoneStep(text: many), s.icon, all); continue }
      }
      out.append((DoneStep(text: text, failed: failed), s.icon, [text]))
    }
    return out.map(\.0)
  }

  /// How long it's been at it, or how long it took.
  public func lasted(until now: Date) -> TimeInterval? {
    if done, let ms = elapsedMs, ms > 0 { return Double(ms) / 1000 }
    guard let began else { return nil }
    return max(0, (done ? ended ?? now : now).timeIntervalSince(began))
  }
}

public struct DoneStep: Sendable, Equatable {
  public var text: String, failed: Bool
  public init(text: String, failed: Bool = false) { self.text = text; self.failed = failed }
}

/// "1:23", like a stopwatch.
public func stopwatch(_ s: TimeInterval) -> String {
  let t = Int(max(0, s))
  return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}

/// "48 seconds", "3 minutes".
public func inWords(_ s: TimeInterval) -> String {
  let t = Int(max(0, s)), (n, unit) = t < 60 ? (t, "second") : t < 3600 ? (t / 60, "minute") : (t / 3600, "hour")
  return "\(n) \(unit)\(n == 1 ? "" : "s")"
}

/// "45 s", "4 min".
public func briefly(_ s: TimeInterval) -> String {
  let t = Int(max(0, s))
  return t < 60 ? "\(t) s" : t < 3600 ? "\(t / 60) min" : "\(t / 3600) h \(t / 60 % 60) min"
}

/// "Photo Book: Fix the cover" is about Photo Book.
public func splitTitle(_ title: String) -> (project: String?, title: String) {
  guard let r = title.range(of: ": "), title.distance(from: title.startIndex, to: r.lowerBound) <= 40 else { return (nil, title) }
  return (String(title[..<r.lowerBound]), String(title[r.upperBound...]))
}

/// The start of an answer that makes sense alone, and whether there's more. One that fits on the display is shown whole.
public func shortVersion(_ text: String, budget: Int = 320, fit: CodeFit = .regular) -> (blocks: [MDBlock], pages: Int) {
  let all = parseMarkdown(text), split = paginate(all, budget: budget, fit: fit), pages = split.count
  // One that starts with a list or code has no short version. Its first page is the start.
  guard pages > 1, case .paragraph(let first)? = all.first(where: { if case .heading = $0 { false } else { true } }) else { return (split.first ?? [], pages) }
  let most = fit == .large ? 110 : 220
  var p = first
  if p.count > most {
    // As many whole sentences as fit, or as many words when there isn't one.
    let head = String(p.prefix(most))
    let end = head.ranges(of: /[.!?](?=\s)/).last?.upperBound
    p = end.map { String(head[..<$0]) } ?? (head.lastIndex(of: " ").map { String(head[..<$0]) } ?? head) + "…"
    if (p.components(separatedBy: "**").count - 1) % 2 == 1 { p += "**" }
  }
  // The outcome leads, in bigger letters.
  if !p.contains("**"), let end = p.firstRange(of: /[.!?](?=\s|$)/)?.upperBound, p.distance(from: p.startIndex, to: end) <= 60 {
    p = "**\(plainInline(String(p[..<end])))**" + p[end...]
  }
  return ([.paragraph(p)], pages)
}

/// The job as Claude Code shows it on the computer: its words, every command and edit, and how they went. The newest rows.
public func desktopLines(_ feed: Feed, now: Date, rows: Int = 8, columns width: Int = CodeFit.regular.columns) -> [CodeLine] {
  func clipped(_ s: String, _ n: Int) -> String {
    var out = "", used = 0
    let one = s.split(whereSeparator: \.isNewline).joined(separator: " ")
    for c in one {
      used += columns(c)
      if used > n { return String(out.dropLast()) + "…" }
      out.append(c)
    }
    return out
  }
  func trimmed(_ s: String) -> String { s.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) }
  func row(_ runs: [CodeRun]) -> CodeLine { CodeLine(runs: runs, continued: false) }
  /// Its words, wrapped, with the first row marked. Only the start of a long one.
  func words(_ s: String, most: Int) -> [CodeLine] {
    let plain = parseMarkdown(s).map { b in
      switch b {
      case .paragraph(let t), .heading(let t): plainInline(t)
      case .bullet(let t): "- " + plainInline(t)
      case .numbered(let n, let t): "\(n). " + plainInline(t)
      case .code(let c, _, _): c.split(separator: "\n").first.map(String.init) ?? ""
      }
    }.joined(separator: "\n")
    let all = codeLines(plain, lang: "plain", columns: width - 2)
    var out: [CodeLine] = all.prefix(most).enumerated().map { n, l in row([CodeRun(n == 0 ? "● " : "  ", .plain), CodeRun(trimmed(l.text), .plain)]) }
    if all.count > most, let last = out.popLast() { out.append(row([last.runs[0], CodeRun(clipped(last.runs[1].text + " …", width - 2), .plain)])) }
    return out
  }
  var out: [CodeLine] = []
  for e in feed.log {
    switch e {
    case .said(let s): out += words(s, most: 3)
    case .step(let id):
      guard let s = feed.steps.first(where: { $0.id == id }) else { continue }
      let line = s.words.line ?? [s.label, s.detail].compactMap { $0 }.joined(separator: ": ")
      out.append(row([CodeRun("● ", s.status == .failed ? .removed : s.status == .done ? .added : .number), CodeRun(clipped(line, width - 2), .plain)]))
      let under = s.status == .running ? "Running…" + (s.began.map { " \(briefly(now.timeIntervalSince($0)))" } ?? "")
        : s.words.out ?? (s.icon == .pencil ? s.words.small : nil) ?? (s.status == .failed ? "Didn't work" : nil)
      if let under { out.append(row([CodeRun("  " + clipped(under, width - 2), s.status == .running ? .number : .comment)])) }
    }
  }
  if feed.done || feed.phase == .writing, !feed.answer.isEmpty, feed.log.last != .said(feed.answer) { out += words(feed.answer, most: 5) }
  if !feed.done, feed.error == nil, feed.current == nil, feed.phase == .thinking { out.append(row([CodeRun("✳ Thinking…", .number)])) }
  return out.suffix(rows)
}
