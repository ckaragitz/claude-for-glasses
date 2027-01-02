import ClaudeKit
import MWDATDisplay
import UIKit

// The screens drawn on the glasses with Meta's Display DSL.
// Keep this file free of `import SwiftUI`: Text, Image and Button would clash.

enum GlassesScreens {
  static let clawd = UIImage(named: "clawd")
  static let starburst = UIImage(named: "starburst")
  /// The starburst in a terminal window, with a blinking cursor.
  static let codeMarks = (0..<2).map { UIImage(named: "mark-code-\($0)") }
  /// The starburst in turning rings.
  static let assistantMarks = (0..<24).map { UIImage(named: "mark-assistant-\($0)") }

  /// The starburst breathing, and Clawd hopping. Both start on the still one.
  static let bursts = (0..<24).map { UIImage(named: "burst-\($0)") }
  static let hops = (0..<24).map { UIImage(named: "hop-\($0)") }
  /// The listening wave: calm until there are words, then lively. Loops without a seam.
  static let calmWave = (0..<24).map { UIImage(named: "wave-calm-\($0)") }
  static let liveWave = (0..<24).map { UIImage(named: "wave-live-\($0)") }
  static let computer = UIImage(named: "place-computer")
  static let cloud = UIImage(named: "place-cloud")

  static func picture(_ k: TargetRow.Kind) -> UIImage? {
    switch k { case .agent: clawd; case .computer: computer; case .cloud: cloud }
  }

  /// Each mode's mark. It moves while something is happening.
  static func mark(for mode: Mode, _ tick: Int = 0) -> UIImage? {
    switch mode {
    case .chat: bursts[tick % bursts.count]
    case .assistant: assistantMarks[tick % assistantMarks.count]
    case .agents: hops[tick % hops.count]
    case .code: codeMarks[tick / 6 % codeMarks.count]
    }
  }

  @MainActor
  static func view(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    switch s.screen {
    case .home: home(s, act)
    case .more: more(s, act)
    case .listening: listening(s, act)
    case .chat: chat(s, act)
    case .assistant: assistant(s, act)
    case .headsUp: headsUp(s, act)
    case .quiet: quiet(s, act)
    case .micTest: s.micTest.map { micTest($0, act) } ?? home(s, act)
    case .wrapUp: wrapUp(s, act)
    case .agents: agents(s, act)
    case .code: code(s, act)
    case .destinations: destinations(s, act)
    case .check: check(s, act)
    case .starting: gotIt(title: s.sending?.title ?? "", project: s.sending?.project, since: s.sending?.since, mode: s.sending?.mode ?? .code, remote: s.sending?.remote == true, s, act) { act.stopSending() }
    case .desktop(let id): s.run(id).map { desktop(s, $0, act) } ?? code(s, act)
    case .full(let id): full(s, id.flatMap(s.run), act)
    case .ideas(let id): s.run(id).map { ideas(s, $0, act) } ?? code(s, act)
    case .run(let id): s.run(id).map { $0.detailed ? job(s, $0, act) : run(s, $0, act) } ?? agents(s, act)
    case .approval(let id): s.run(id).map { approval(s, $0, act) } ?? agents(s, act)
    case .question(let id): s.run(id).map { question(s, $0, act) } ?? agents(s, act)
    case .plan(let id): s.run(id).flatMap { r in r.planned.map { plan(s, r, $0, act) } } ?? agents(s, act)
    case .feedback: s.feedback.map { feedback(s, $0, act) } ?? home(s, act)
    case .projects: projects(s, act)
    case .alert: alert(s, act)
    case .notices: notices(s, act)
    case .failed: s.failed.map { failed(s, $0, act) } ?? notices(s, act)
    case .help: help(s, act)
    case .reminder: reminder(s, act)
    }
  }

  // Every group of buttons has one with `.actionRole(.primary)`: it has the focus when the screen appears. Without one
  // nothing does, and a pinch goes nowhere until they've swiped.

  // MARK: Pieces

  static func mark(_ image: UIImage?) -> any ViewComponent {
    if let image { return Image(image: image, sizePreset: .icon) }
    return Icon(name: .starCircleTriangleAi)
  }

  /// "✳ Claude · Thinking"  ……  "1/3", and the bell when it's an answer.
  static func header(_ label: String, trailing: String? = nil, image: UIImage? = starburst, bell: [any ViewComponent] = []) -> FlexBox {
    FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
      mark(image)
      Text(label, style: .meta, color: .secondary).flexGrow(1)
      if let trailing { Text(trailing, style: .meta, color: .secondary) }
      for b in bell { b }
    }.alignSelf(.stretch)
  }

  /// Code on a card: monospaced, colored, with what it is above it.
  @MainActor
  static func codeCard(_ lines: [CodeLine], label: String?, trailing: String? = nil, shell: Bool, fit: CodeFit = .regular) -> FlexBox {
    FlexBox(direction: .column, spacing: 8) {
      if label != nil || trailing != nil {
        FlexBox(direction: .row, spacing: 8) {
          Text(label ?? "", style: .meta, color: .secondary).flexGrow(1)
          if let trailing { Text(trailing, style: .meta, color: .secondary) }
        }.alignSelf(.stretch)
      }
      if let picture = CodePicture.draw(lines, shell: shell, fit: fit) {
        Image(image: picture, sizePreset: .fill)
      } else {
        Text(lines.map(\.text).joined(separator: "\n"), style: .body)
      }
    }
    .padding(14).background(.card).alignSelf(.stretch)
  }

  /// "Terminal" for a command, the tool's name for the rest.
  static func toolName(_ tool: String?) -> String {
    switch codeLang(tool: tool) { case "shell": "Terminal"; case "diff": "Edit"; default: head(toolStep(tool) ?? "Details", 36) }
  }

  static func icon(_ i: StepIcon) -> IconName {
    switch i {
    case .search, .globe: .globeWesternHemisphere
    case .terminal, .code: .code
    case .file: .eye
    case .pencil: .pencil
    case .sparkle: .starCircleTriangleAi
    case .check: .checkmarkCircle
    }
  }

  static func status(_ f: Feed) -> Icon {
    Icon(name: f.needsYou ? .exclamationTriangle : f.isBusy ? .twoArrowsClockwise : cutShort(f) ? .x : .checkmarkCircle,
         style: f.isBusy && !f.needsYou ? .outline : .filled)
  }

  /// The same, also for one that isn't running yet.
  static func status(_ r: RunSummary) -> Icon { r.waits ? Icon(name: .arrowRight, style: .outline) : status(r.feed) }

  /// "Needs your OK", "Has a question", or what it's doing.
  static func label(_ f: Feed) -> String {
    f.approval != nil ? "Needs your OK" : f.question != nil ? "Has a question" : f.phaseLabel
  }

  static func label(_ r: RunSummary) -> String { r.planned?.label ?? label(r.feed) }

  static func screen(for r: RunSummary) -> GlassesScreen {
    r.planned != nil ? .plan(r.id) : r.feed.approval != nil ? .approval(r.id) : r.feed.question != nil ? .question(r.id) : .run(r.id)
  }

  /// One that's only just sent has no screen of its own yet, so the app finds the right one.
  @MainActor
  static func open(_ r: RunSummary, _ act: GlassesActions) { if r.starting != nil { act.openSession(r.id) } else { act.show(screen(for: r)) } }

  static func tail(_ s: String, _ n: Int) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard t.count > n else { return t }
    let cut = t.suffix(n)
    return "…" + (cut.split(separator: " ", maxSplits: 1).last.map(String.init) ?? String(cut))
  }

  /// The start of something, cut at a word.
  static func head(_ s: String, _ n: Int) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard t.count > n else { return t }
    let cut = t.prefix(n)
    return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
  }

  /// A short explanation, above the buttons.
  @MainActor
  static func note(_ hint: String?) -> [any ViewComponent] { hint.map { [Text($0, style: .meta, color: .secondary)] } ?? [] }

  @MainActor
  static func warning(_ text: String) -> any ViewComponent {
    FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
      Icon(name: .exclamationTriangle)
      Text(head(text, 200), style: .body).flexShrink(1)
    }
  }

  /// What needs them first, then what's running, then what waits for their computer, then what's finished.
  static func sorted(_ runs: [RunSummary]) -> [RunSummary] {
    runs.filter(\.feed.needsYou) + runs.filter { !$0.feed.needsYou && $0.feed.isBusy && !$0.waits } + runs.filter(\.waits) + runs.filter { !$0.feed.needsYou && !$0.feed.isBusy }
  }

  /// "1 needs you · 2 running · 1 new". What's done and seen only counts when nothing is new.
  static func tally(_ runs: [RunSummary]) -> String? {
    let asking = runs.filter(\.feed.needsYou).count, waits = runs.filter(\.waits).count
    let failing = runs.filter { $0.fresh && failed($0.feed) }.count, fresh = runs.filter(\.fresh).count - failing
    // One that's still being planned isn't running yet.
    let busy = runs.filter { $0.feed.isBusy && !$0.feed.needsYou && $0.planned == nil }.count, planning = runs.filter { $0.planned?.task.isThinking == true }.count
    let done = runs.count - asking - busy - waits - planning
    // The three that matter most: there's no room for more.
    let parts = [asking > 0 ? "\(asking) need\(asking == 1 ? "s" : "") you" : nil, failing > 0 ? "\(failing) didn't finish" : nil, busy > 0 ? "\(busy) running" : nil, fresh > 0 ? "\(fresh) new" : nil, waits > 0 ? "\(waits) queued" : nil,
                 planning > 0 ? "\(planning) planning" : nil, fresh + failing == 0 && done > 0 ? "\(done) done" : nil]
    return runs.isEmpty ? nil : parts.compactMap { $0 }.prefix(3).joined(separator: " · ")
  }

  /// How a job that's over came out, in a word or two.
  static func outcome(_ f: Feed) -> String {
    if stopped(f) { return "Stopped" }
    // Without an end of its own, it's the computer or the app that has something to say about it.
    let ended = (f.stopReason ?? "end_turn") == "end_turn" || f.stopReason == "handed_off" && f.phaseLabel == "Done"
    // Whatever it was doing when it was cut off.
    if ["closed", "terminated"].contains(f.stopReason ?? "") { return "Didn't finish" }
    return f.error != nil || !ended && f.phaseLabel == "Done" ? "Didn't finish" : ended && f.phaseLabel != "Has a question" ? "Done" : f.phaseLabel
  }

  /// It ended without getting to its end.
  static func cutShort(_ f: Feed) -> Bool { ["Stopped", "Didn't finish"].contains(outcome(f)) || (f.stopReason ?? "").hasPrefix("error") }

  /// It ended by itself before it was done, or what they said never got there. Not when they stopped it, or its spending.
  static func failed(_ f: Feed) -> Bool {
    f.done && !stopped(f) && f.stopReason != "budget_reached" && (cutShort(f) || f.stopReason == "not_sent")
  }

  /// Where a job is, for a list: "Editing a file · 4:10", or "Done at 3:30 PM · 1 file".
  static func inShort(_ r: RunSummary, _ s: GlassesSnapshot) -> String {
    if r.feed.needsYou || r.planned != nil { return label(r) }
    if let new = r.starting { return new.stop ? "Stopping" : new.remote ? "Starting on Claude's servers" : "Starting on \(theirs(s))" }
    if r.feed.isBusy {
      if r.state(at: s.now) == .lost { return "Can't reach \(theirs(s))" }
      return [head(r.detailed ? r.feed.doing : r.feed.phaseLabel, 30), r.detailed ? clock(r, s) : nil].compactMap { $0 }.joined(separator: " · ")
    }
    let when = r.ended.map { Calendar.current.isDate($0, inSameDayAs: s.now) ? " at \($0.formatted(date: .omitted, time: .shortened))" : " \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? ""
    return [outcome(r.feed) + when, made(r.files.count)].compactMap { $0 }.joined(separator: " · ")
  }

  static func made(_ files: Int) -> String? { files == 0 ? nil : files == 1 ? "1 file" : "\(files) files" }

  /// What it made. The glasses can't open it, so this says where it is.
  static func files(_ r: RunSummary) -> String? {
    r.files.first.map { "On your iPhone: \(head($0, 40))" + (r.files.count > 1 ? " and \(r.files.count - 1) more" : "") }
  }

  /// The first of these there is. A chain of `??` with a condition in it can come out empty.
  static func first(_ lines: String?...) -> String? { lines.compactMap { $0 }.first }

  static func jobPages(_ s: GlassesSnapshot) -> [[RunSummary]] {
    let rows = sorted(s.agentRuns)
    return stride(from: 0, to: rows.count, by: 4).map { Array(rows[$0..<min($0 + 4, rows.count)]) }
  }

  /// An answer or a job's report, in pages.
  static func report(_ text: String, large: Bool) -> [[MDBlock]] {
    paginate(parseMarkdown(text), budget: budget(large: large), fit: large ? .large : .regular)
  }

  /// How much fits on a page of an answer.
  static func budget(large: Bool) -> Int { large ? 130 : 320 }

  /// Light Markdown as Display components: key fact as a heading, bullets, code cards.
  @MainActor
  static func blocks(_ blocks: [MDBlock], leadWithKeyFact: Bool, large: Bool = false) -> [any ViewComponent] {
    let bodyStyle: TextStyle = large ? .heading : .body
    var out: [any ViewComponent] = []
    for (i, b) in blocks.enumerated() {
      switch b {
      case .paragraph(let p):
        if i == 0, leadWithKeyFact, p.hasPrefix("**"), let fact = keyFact(p).map(plainInline) {
          out.append(Text(fact, style: .heading))
          let rest = plainInline(p).dropFirst(fact.count).trimmingCharacters(in: .whitespaces)
          if !rest.isEmpty { out.append(Text(rest, style: bodyStyle)) }
        } else {
          out.append(Text(plainInline(p), style: bodyStyle))
        }
      case .bullet(let t):
        out.append(FlexBox(direction: .row, spacing: 8) {
          Text("•", style: .body, color: .secondary)
          Text(plainInline(t), style: bodyStyle).flexShrink(1)
        })
      case .numbered(let n, let t):
        out.append(FlexBox(direction: .row, spacing: 8) {
          Text("\(n).", style: .body, color: .secondary)
          Text(plainInline(t), style: bodyStyle).flexShrink(1)
        })
      case .heading(let t):
        out.append(Text(plainInline(t), style: .heading))
      case .code(let code, let lang, _):
        let fit: CodeFit = large ? .large : .regular
        out.append(codeCard(codeLines(code, lang: lang, columns: fit.columns), label: isShell(lang) ? "Terminal" : lang?.capitalized, shell: isShell(lang), fit: fit))
      }
    }
    return out
  }

  // MARK: Screens

  /// A mode on the home screen: its mark, its name, and what it's for.
  @MainActor
  static func tile(tight: Bool = false, _ mode: Mode, _ name: String, _ detail: String, _ tick: Int, _ go: @escaping @Sendable @MainActor () -> Void) -> any ViewComponent {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      mark(mark(for: mode, tick))
      FlexBox(direction: .column, spacing: tight ? 0 : 2) {
        Text(name, style: .body)
        Text(detail, style: .meta, color: .secondary)
      }.flexShrink(1)
    }
    .padding(tight ? 8 : 14).background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in go() } }
  }

  /// One that can't be used yet, and why. Nothing happens on a press, so it doesn't take the focus.
  @MainActor
  static func off(tight: Bool = false, _ mode: Mode, _ name: String, _ why: String) -> any ViewComponent {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      mark(mark(for: mode, 0))
      FlexBox(direction: .column, spacing: tight ? 0 : 2) {
        Text(name, style: .body, color: .secondary)
        Text(why, style: .meta, color: .secondary)
      }.flexShrink(1)
    }
    .padding(tight ? 8 : 14).alignSelf(.stretch)
  }

  /// The job that's on right now, or else the one that waits for its turn.
  static func going(_ s: GlassesSnapshot) -> RunSummary? { s.runs.first { $0.feed.isBusy && !$0.feed.needsYou && !$0.waits } ?? s.runs.first(where: \.waits) }

  @MainActor
  static func home(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    if s.projects?.boards.isEmpty == false { return homeWithProjects(s, act) }
    let working = s.runs.filter { $0.feed.isBusy && $0.planned == nil }.count
    let title = s.greeting ?? (s.handsFree ? "“Claude, …”" : "Hi, I'm Claude")
    let line = s.hint ?? s.greetingLine ?? (s.demo ? "Demo mode · these are samples"
      : s.notSetUp ? "Not set up yet · open Claude on your iPhone"
      : s.bell.headline ?? (s.handsFree ? "Just say it, or press the action button" : "Press the action button to talk"))
    // What needs them and what's done is on the bell. This is what's going on.
    let top = going(s)
    // With a job up there and three tiles, there's no room for a big title: the display cuts off what doesn't fit, from the top.
    let full = top != nil && s.code != nil, bell = !s.bell.isEmpty
    return FlexBox(direction: .column, spacing: full ? 8 : 12, padding: EdgeInsets(all: 24)) {
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        mark(starburst)
        if full {
          if s.hint != nil { Text(head(line, bell ? 64 : 90), style: .meta, color: .secondary).flexGrow(1).flexShrink(1) }
          else if let hello = s.greeting { Text(head([hello, s.greetingLine].compactMap { $0 }.joined(separator: " · "), bell ? 64 : 90), style: .meta).flexGrow(1).flexShrink(1) }
          else { Text(title, style: .body).flexGrow(1).flexShrink(1) }
        } else {
          FlexBox(direction: .column, spacing: 2) {
            Text(title, style: .heading)
            Text(head(line, bell && s.hint == nil ? 60 : s.greeting == nil || s.hint != nil ? 90 : 60), style: s.greeting == nil || s.hint != nil ? .meta : .body, color: .secondary)
          }.flexGrow(1).flexShrink(1)
        }
        if bell { bellButton(s.bell, tight: full, act) }
      }.alignSelf(.stretch)
      if let r = top { goingRow(r, s, act) }
      for m in modes(s, act) { m }
      if let code = s.code {
        tile(.code, "Code", code.offline ? "\(code.label) is asleep" : tally(board(s)) ?? "On \(code.label)", s.tick) { act.show(.code) }
      }
      ButtonGroup(alignment: .start) {
        talk("Talk to Claude", nil, act).actionRole(.primary)
        if s.visionEnabled {
          Button(label: "Look", style: .secondary) { Task { @MainActor in act.look() } }
        }
        if let place = s.place {
          Button(label: place, style: .outline) { Task { @MainActor in act.nextPlace() } }
        }
      }
    }
  }

  @MainActor
  static func goingRow(_ r: RunSummary, _ s: GlassesSnapshot, tight: Bool = false, _ act: GlassesActions) -> any ViewComponent {
    let working = s.runs.filter { $0.feed.isBusy && $0.planned == nil }.count
    return FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
      status(r)
      FlexBox(direction: .column, spacing: tight ? 0 : 2) {
        if r.detailed {
          Text([head(r.isCode ? name(r) : r.title, 28), clock(r, s)].compactMap { $0 }.joined(separator: " · "), style: .body)
          Text(head(r.state(at: s.now) == .lost ? "Can't reach \(theirs(s))" : r.feed.doing, 34) + (working > 1 ? " · \(working) running" : ""), style: .meta, color: .secondary)
        } else {
          Text(head(r.title, 34), style: .body)
          Text((r.starting == nil ? label(r) : inShort(r, s)) + (working > (r.planned == nil ? 1 : 0) ? " · \(working) running" : ""), style: .meta, color: .secondary)
        }
      }.flexShrink(1)
    }
    .padding(tight ? 8 : 14).background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in open(r, act) } }
  }

  /// Assistant and agents, on Home or behind "More".
  @MainActor
  static func modes(_ s: GlassesSnapshot, tight: Bool = false, _ act: GlassesActions) -> [any ViewComponent] {
    let assistant = tile(tight: tight, .assistant, s.assistant == nil ? "Assistant" : "Assistant is on", s.assistant == nil ? "Think out loud, or bring me to a meeting" : "Back to your board", s.tick) {
      if s.assistant == nil { act.startAssistant() } else { act.show(.assistant) }
    }
    if s.agentsOff { return [assistant, tally(s.agentRuns).map { tile(tight: tight, .agents, "Jobs", $0, s.tick) { act.show(.agents) } } ?? off(tight: tight, .agents, "Agents", "Needs Remote: an API key")] }
    return [assistant, tile(tight: tight, .agents, "Agents", tally(s.agentRuns) ?? (s.agentNames.isEmpty ? "Hand off a job" : head(s.agentNames.prefix(3).joined(separator: " · "), 42)), s.tick) { act.show(.agents) }]
  }

  // MARK: Home, for someone with Claude Projects

  /// Four rows fit: what needs them, the job that's on, their projects, and "More".
  static func homeRows(_ s: GlassesSnapshot) -> (needs: Notice?, job: RunSummary?, boards: [ProjectBoard]) {
    let needs = s.bell.needs.first, job = going(s)
    return (needs, job, Array((s.projects?.boards ?? []).prefix(3 - (needs == nil ? 0 : 1) - (job == nil ? 0 : 1))))
  }

  @MainActor
  static func homeWithProjects(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let rows = homeRows(s), rest = [s.code == nil ? nil : "on your Mac", "assistant", "agents"].compactMap { $0 }.joined(separator: ", ")
    var greeted = s
    if s.hint == nil, let hi = s.greeting { greeted.hint = [hi, s.greetingLine].compactMap { $0 }.joined(separator: " · ") }
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      place(mark(starburst), "Home", greeted, trailing: s.demo ? "Demo mode" : s.handsFree ? "“Claude, …”" : "", bell: !s.bell.isEmpty, act)
      // What needs them is on top, and opens right there.
      if let n = rows.needs {
        listed(small(Art.icon(n.look)), n.title, n.line != nil && [.approval, .question].contains(n.kind) ? "Asks you: \(n.says)" : n.says, needs: true) {
          act.notice(.open(n.id))
        }
      }
      if let r = rows.job { goingRow(r, s, tight: true, act) }
      for b in rows.boards { project(b, s, act) }
      listed(mark(computer), "More", s.assistant != nil ? "Assistant is on" : rest.prefix(1).uppercased() + rest.dropFirst()) { act.show(.more) }
      ButtonGroup(alignment: .start) {
        talk("Talk to Claude", nil, act).actionRole(.primary)
        if s.visionEnabled { Button(label: "Look", style: .secondary) { Task { @MainActor in act.look() } } }
      }
    }
  }

  /// Everything that isn't a project.
  @MainActor
  static func more(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let all = s.projects?.boards.count ?? 0, shown = homeRows(s).boards.count
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      place(mark(starburst), "More", s, act)
      if all > shown { listed(mark(mark(for: .code)), "All projects", "\(all) of them") { act.show(.projects(.all)) } }
      if let code = s.code { listed(mark(computer), "On \(theirs(s))", code.offline ? "It's asleep" : tally(board(s)) ?? "Claude Code, without a project") { act.show(.code) } }
      for m in modes(s, tight: true, act) { m }
      ButtonGroup(alignment: .start) {
        talk("Talk to Claude", nil, act).actionRole(.primary)
        if let place = s.place { Button(label: place, style: .secondary) { Task { @MainActor in act.nextPlace() } } }
        back(.home, act)
      }
    }
  }

  @MainActor
  static func listening(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    if s.draft != nil { return dictating(s, act) }
    let looking = s.listenIntent == .look && s.photo != nil
    // Only the end of a long one, so the wave and the way out stay in view.
    let said = s.partialTranscript.isEmpty ? (looking ? s.listenIntent.prompt : "I'm listening…") : "“\(tail(s.partialTranscript, looking ? 54 : 110))”"
    // What they're answering stays up while they answer it.
    var about = s.listenIntent == .command ? "" : s.listenIntent.prompt, choices = ""
    if case .answer(let id, _) = s.listenIntent, let q = s.run(id)?.feed.question {
      about = q.text
      choices = q.options.prefix(4).map { head($0, 40) }.joined(separator: " · ")
    } else if case .followUp(let id) = s.listenIntent, let r = s.run(id) { about = r.title }
    else if case .plan(let id) = s.listenIntent, let q = s.run(id)?.planned?.task.question?.asked {
      about = q.text
      choices = q.options.prefix(4).map { head($0, 40) }.joined(separator: " · ")
    } else if case .answerThread(let spot, _, let ask, _) = s.listenIntent, let a = s.projects?.boards.thread(spot)?.ask, a.id == ask { choices = a.options.map { head($0, 40) }.joined(separator: " · ")
    } else if s.listenIntent.feedback != nil, s.feedback?.report.stage == .asking { choices = (s.feedback?.report.question?.options ?? []).map { head($0, 40) }.joined(separator: " · ") }
    return FlexBox(direction: .column, spacing: 18, padding: EdgeInsets(all: 24)) {
      header(s.goesOut ? "Sending…" : "Listening", trailing: s.code != nil && s.mode == .code ? s.code?.label : nil, image: mark(for: s.mode, s.tick))
      if s.listenIntent == .look, let photo = s.photo {
        // Their words get the full width, under the photo.
        Image(image: photo, sizePreset: .fill)
        Text(said, style: .heading)
      } else {
        if !about.isEmpty { Text(head(about, 120), style: choices.isEmpty ? .meta : .body, color: .secondary) }
        if !choices.isEmpty { Text(choices, style: .meta, color: .secondary) }
        Text(said, style: .heading)
      }
      if let wave = (s.partialTranscript.isEmpty || s.goesOut ? calmWave : liveWave)[s.tick % 24] { Image(image: wave, sizePreset: .fill) }
      ButtonGroup(alignment: .start) {
        // With other people talking it may never be quiet, so they can say themselves that this was it.
        if s.partialTranscript.isEmpty {
          Button(label: "Cancel", style: .outline, iconName: .x) { Task { @MainActor in act.back() } }.actionRole(.primary)
        } else {
          Button(label: "Send", iconName: .checkmark) { Task { @MainActor in act.draft(.send) } }.actionRole(.primary)
          Button(label: "Cancel", style: .outline) { Task { @MainActor in act.back() } }
        }
      }
    }
  }

  /// One line for something that's waiting, so it never covers what the wearer is doing.
  @MainActor
  static func nudge(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let title = s.waiting.map { label($0) } ?? s.alert?.headline ?? ""
    let detail = s.waiting?.title ?? s.alert?.title ?? ""
    let to = s.waiting.map(screen(for:)) ?? .alert
    return FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
      Icon(name: .exclamationTriangle)
      FlexBox(direction: .column, spacing: 2) {
        Text(title, style: .body)
        Text(tail(detail, 60), style: .meta, color: .secondary)
      }.flexShrink(1)
    }
    .padding(12).background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in act.show(to) } }
  }

  // MARK: Assistant

  @MainActor
  static func assistant(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let p = s.assistant ?? AssistantPanel()
    if p.checkingIn { return checkIn(p, act) }
    if p.confirmingWrap { return confirmWrapUp(p, act) }
    let b = p.board
    // The newest settled things, a few lines at most: this is read at a glance.
    var lines: [(IconName, String)] = []
    lines += b.decisions.suffix(1).map { (.checkmarkCircle, $0) }
    lines += b.todos.suffix(2).map { (.arrowRight, $0.owner.isEmpty ? $0.text : "\($0.owner): \($0.text)") }
    if s.largeText { lines = Array(lines.suffix(2)) } else if b.suggestion.isEmpty { lines += b.points.prefix(max(0, 3 - lines.count)).map { (.pencil, $0) } }
    // Something else to show takes a line's place, so the way out stays in view.
    if !b.suggestion.isEmpty || p.problem != nil || s.waiting != nil || s.alert != nil { lines = Array(lines.suffix(s.largeText ? 1 : 2)) }
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(p.thinking ? "Thinking along" : "Listening", trailing: s.demo ? "DEMO" : "\(p.minutes) min", image: mark(for: .assistant, p.thinking ? s.tick : 0))
      Text(b.now.isEmpty ? (b.title.isEmpty ? "I'm with you. Just talk." : b.title) : b.now, style: .heading)
      if b.now.isEmpty, lines.isEmpty {
        Text("I take notes on what's said. To ask for something, start with “Claude, …”", style: .meta, color: .secondary)
        Text("With other people? Let them know.", style: .meta, color: .secondary)
      }
      for (icon, line) in lines {
        FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
          Icon(name: icon, style: .outline)
          Text(head(line, s.largeText ? 50 : 66), style: s.largeText ? .heading : .body).flexShrink(1)
        }
      }
      if s.waiting != nil || s.alert?.kind == .approval || s.alert?.kind == .question {
        nudge(s, act)
      } else if !b.suggestion.isEmpty {
        FlexBox(direction: .column, spacing: 4) {
          Text("YOU COULD SAY", style: .meta, color: .secondary)
          Text(head(b.suggestion, 100), style: .body)
        }
        .padding(14).background(.card).alignSelf(.stretch)
      }
      if let problem = p.problem {
        Text(problem.contains("disconnected") ? problem : "\(problem) I'm still listening.", style: .meta, color: .secondary)
      } else if !p.hearing.isEmpty, b.suggestion.isEmpty {
        Text("“\(tail(p.hearing, 60))”", style: .meta, color: .secondary)
      }
      ButtonGroup(alignment: .start) {
        Button(label: "Wrap up", iconName: .checkmark) { Task { @MainActor in act.askToWrapUp() } }.actionRole(.primary)
        if s.visionEnabled {
          Button(label: "Capture", style: .secondary) { Task { @MainActor in act.capture() } }
        }
      }
    }
  }

  /// A stray pinch shouldn't end a meeting.
  @MainActor
  static func confirmWrapUp(_ p: AssistantPanel, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header("Assistant", trailing: "\(p.minutes) min", image: mark(for: .assistant))
      Text("Wrap up now?", style: .heading)
      Text("I'll stop listening and write your notes.", style: .body)
      ButtonGroup(alignment: .start) {
        Button(label: "Keep going") { Task { @MainActor in act.keepGoing() } }.actionRole(.primary)
        Button(label: "Wrap up", style: .secondary) { Task { @MainActor in act.wrapUp(nil) } }
      }
    }
  }

  /// Why it stopped listening.
  static func paused(_ p: AssistantPanel) -> (title: String, detail: String) {
    switch p.pause {
    case .unsure: ("Still going?", "I've stopped listening for now. Your notes are safe.")
    case .asked: ("Off the record", "I'm not listening, and nothing is being sent.")
    case .glassesOff: ("Pick up where you left off?", "Your glasses disconnected, so I stopped. Your notes are safe.")
    case .call: ("On hold for your call", "I'll listen again when it ends. None of the call is heard.")
    }
  }

  /// A meeting's about to start, and there's something open with who's in it.
  @MainActor
  static func headsUp(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    guard let h = s.headsUp else { return home(s, act) }
    let minutes = max(0, Int((h.start.timeIntervalSinceNow / 60).rounded()))
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(h.title, trailing: minutes == 0 ? "Now" : "In \(minutes) min", image: mark(for: .assistant))
      Text("Before you see \(h.with)", style: .heading)
      for line in h.lines.prefix(3) {
        FlexBox(direction: .row, spacing: 10) {
          Text("•", style: .body, color: .secondary)
          Text(line, style: .body).flexShrink(1)
        }
      }
      ButtonGroup(alignment: .start) {
        Button(label: "Got it", iconName: .checkmark) { Task { @MainActor in act.back() } }.actionRole(.primary)
        if let o = s.offer { Button(label: o.yes, style: .secondary) { Task { @MainActor in act.offer(true) } } }
      }
    }
  }

  @MainActor
  static func quiet(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      Text("Quiet", style: .body, color: .secondary)
      Text("Press the action button to talk.", style: .meta, color: .secondary)
      ButtonGroup(alignment: .start) {
        Button(label: "Wake up", style: .outline) { Task { @MainActor in act.back() } }.actionRole(.primary)
      }
    }
  }

  /// What to say while a microphone is tried out. It also shows whether the screen stays there meanwhile.
  @MainActor
  static func micTest(_ t: MicTest.Going, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header("Microphone test", trailing: t.way.name)
      Text(t.title, style: .heading)
      Text(t.detail, style: .body)
      ButtonGroup(alignment: .start) {
        Button(label: "Stop", style: .outline) { Task { @MainActor in act.back() } }.actionRole(.primary)
      }
    }
  }

  /// It's been a while: is anyone still there? Nothing is heard or sent until they say so.
  @MainActor
  static func checkIn(_ p: AssistantPanel, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header("Paused", trailing: "\(p.minutes) min", image: mark(for: .assistant))
      Text(paused(p).title, style: .heading)
      Text(paused(p).detail, style: .body)
      ButtonGroup(alignment: .start) {
        Button(label: p.pause == .asked ? "Resume" : "Keep going", iconName: .checkmark) { Task { @MainActor in act.keepGoing() } }.actionRole(.primary)
        Button(label: "Wrap up", style: .secondary) { Task { @MainActor in act.wrapUp(nil) } }
      }
    }
  }

  /// A few things worth trying, picked for what's set up.
  @MainActor
  static func help(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header(s.handsFree ? "Say “Claude,” then…" : "Press the action button, then say…")
      for (icon, line) in helpLines(s) {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          Icon(name: icon, style: .outline)
          Text(line, style: .body).flexShrink(1)
        }
      }
      ButtonGroup(alignment: .start) {
        talk("Talk to Claude", nil, act).actionRole(.primary)
        back(.home, act)
      }
    }
  }

  static func helpLines(_ s: GlassesSnapshot) -> [(IconName, String)] {
    var out: [(IconName, String)] = [(.speechBubble, "what's the weather later?")]
    if s.visionEnabled { out.append((.eye, "what's this plant?")) }
    out.append((.checkmarkCircle, "remind me at five to call Sam"))
    out.append((.pencil, "take notes"))
    out.append((.magicWand, s.agentNames.first.map { "ask \($0) to…" } ?? "make slides about our trip"))
    if s.code != nil { out.append((.code, (s.code?.sessions.count ?? 0) > 1 ? "what needs me?" : "fix the login bug")) }
    return Array(out.prefix(5))
  }

  @MainActor
  static func reminder(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let r = s.ringing
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(r?.isTimer == true ? "Timer" : "Reminder", trailing: r?.at.formatted(date: .omitted, time: .shortened))
      Text(r?.title ?? "", style: .heading)
      ButtonGroup(alignment: .start) {
        Button(label: "Done", iconName: .checkmark) { Task { @MainActor in act.reminder(false) } }.actionRole(.primary)
        Button(label: "10 more minutes", style: .secondary) { Task { @MainActor in act.reminder(true) } }
      }
    }
  }

  @MainActor
  static func wrapUp(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let p = s.assistant ?? AssistantPanel()
    let pages = notePages(p, large: s.largeText)
    let page = min(s.page, max(pages.count - 1, 0)), last = page >= pages.count - 1
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(p.writing ? "Writing it up" : p.problem == nil ? "Saved to your notes" : p.result == nil ? "Not written yet" : "Not saved", trailing: pages.count > 1 ? "\(page + 1)/\(pages.count)" : nil,
             image: mark(for: .assistant, p.writing ? s.tick : 0))
      Text(p.board.title.isEmpty ? "Notes" : p.board.title, style: .heading)
      if let problem = p.problem {
        warning(problem)
      } else if pages.indices.contains(page) {
        for c in blocks(pages[page], leadWithKeyFact: false, large: s.largeText) { c }
      }
      if !p.writing {
        if p.problem != nil, p.result == nil {
          ButtonGroup(alignment: .start) {
            Button(label: "Try again", iconName: .twoArrowsClockwise) { Task { @MainActor in act.wrapUp(nil) } }.actionRole(.primary)
            Button(label: "Save as is", style: .secondary) { Task { @MainActor in act.saveAsIs() } }
            Button(label: "Back", style: .outline) { Task { @MainActor in act.back() } }
          }
        } else if !last {
          ButtonGroup(alignment: .start) {
            Button(label: "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
            Button(label: "Done", style: .secondary) { Task { @MainActor in act.show(.home) } }
          }
        } else if let o = s.offer {
          Text(o.text, style: .body)
          ButtonGroup(alignment: .start) {
            Button(label: o.yes, iconName: .checkmark) { Task { @MainActor in act.offer(true) } }.actionRole(.primary)
            Button(label: "No thanks", style: .secondary) { Task { @MainActor in act.offer(false) } }
          }
        } else {
          for c in note(s.hint ?? (p.remembered > 0 ? "Remembered \(p.remembered) thing\(p.remembered == 1 ? "" : "s") from this." : nil)) { c }
          ButtonGroup(alignment: .start) {
            Button(label: "Done", iconName: .checkmark) { Task { @MainActor in act.show(.home) } }.actionRole(.primary)
            for h in p.handoffs.prefix(2) {
              Button(label: name(h), style: .secondary) { Task { @MainActor in act.wrapUp(h) } }
            }
          }
        }
      }
    }
  }

  static func notePages(_ p: AssistantPanel, large: Bool) -> [[MDBlock]] {
    paginate(parseMarkdown(p.result ?? ""), budget: large ? 130 : 260, fit: large ? .large : .regular)
  }

  static func name(_ h: Handoff) -> String {
    switch h {
    case .document: "Make a doc"
    case .slides: "Make slides"
    case .design: "Make a flyer"
    case .agent: "Give to agent"
    case .cowork: "Open in Cowork"
    }
  }

  @MainActor
  static func chat(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let feed = s.chat
    // A cursor while Claude is still writing.
    let writing = feed.phase == .writing && !feed.done
    // Bold that hasn't been closed yet is closed here, so no stars flash by.
    let open = writing && feed.text.components(separatedBy: "**").count % 2 == 0
    let pages = paginate(parseMarkdown(feed.text + (open ? "**" : "") + (writing ? " ▍" : "")), budget: budget(large: s.largeText), fit: s.largeText ? .large : .regular)
    let page = min(s.page, max(pages.count - 1, 0))
    if feed.done, feed.error == nil, pages.count > 1 { return short(s, act) }
    let counter = pages.count > 1 ? "\(page + 1)/\(pages.count)" : (s.demo ? "DEMO" : nil)
    let step = feed.steps.last { $0.status == .running } ?? feed.steps.last
    let sources = feed.sources.prefix(3).map(\.domain).joined(separator: " · ")
    // The microphone stays on after an answer, but only for its name. In place of "Done", so the page still fits.
    let followUp = s.handsFree && feed.done && feed.error == nil && feed.phaseLabel == "Done"

    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(followUp ? "Say “Claude, …” to ask more" : feed.phaseLabel, trailing: counter, image: mark(for: .chat, feed.isBusy ? s.tick : 0), bell: bellBeside(s, act))
      if let prompt = s.prompt, page == 0 {
        Text("“\(tail(prompt, 70))”", style: .meta, color: .secondary)
      }
      if let error = feed.error {
        warning(error)
      } else if feed.text.isEmpty {
        if s.photo != nil, page == 0, let photo = s.photo {
          Image(image: photo, sizePreset: .fill)
        }
        // One thing at a time: what it's doing now, or else what it's thinking.
        if let step {
          FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
            Icon(name: icon(step.icon), style: .outline)
            FlexBox(direction: .column, spacing: 2) {
              // The line above already says what kind of thing it's doing.
              if let d = step.detail, !d.isEmpty, step.label == feed.phaseLabel { Text(d, style: .body) } else {
                Text(step.label, style: .body)
                if let d = step.detail, !d.isEmpty { Text(d, style: .meta, color: .secondary) }
              }
            }.flexShrink(1)
          }
        } else if !feed.thinking.isEmpty {
          Text(tail(feed.thinking, 150), style: .body, color: .secondary)
        }
      } else if pages.indices.contains(page) {
        FlexBox(direction: .column, spacing: 10) {
          for c in blocks(pages[page], leadWithKeyFact: page == 0, large: s.largeText) { c }
        }
      }
      if feed.done || feed.error != nil {
        if page == pages.count - 1 || pages.isEmpty, !sources.isEmpty {
          Text(sources, style: .meta, color: .secondary)
        }
        for c in note(s.hint) { c }
        ButtonGroup(alignment: .start) {
          if feed.error != nil, s.canRetry {
            Button(label: "Try again", iconName: .twoArrowsClockwise) { Task { @MainActor in act.retry() } }.actionRole(.primary)
          } else {
            Button(label: "Ask more", iconName: .speechBubble) { Task { @MainActor in act.listen(.command) } }.actionRole(.primary)
          }
          back(s.assistant == nil ? .home : .assistant, act)
        }
      } else if feed.isBusy {
        ButtonGroup(alignment: .start) {
          Button(label: "Stop", style: .outline, iconName: .x) { Task { @MainActor in act.stopChat() } }.actionRole(.primary)
        }
      }
    }
  }

  /// A long answer, once it's all there: the start that makes sense alone. The rest is a button away.
  @MainActor
  static func short(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let feed = s.chat, room = budget(large: s.largeText), fit: CodeFit = s.largeText ? .large : .regular
    let all = shortVersion(feed.text, budget: room, fit: fit), pages = all.pages
    // "I'll look that up" is in the full answer, but it isn't the short one. Neither is "That's right", after one more search.
    let short = feed.answer.count * 2 > feed.text.count ? shortVersion(feed.answer, budget: room, fit: fit).blocks : all.blocks
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header("Short version", trailing: feed.elapsedMs.flatMap { $0 >= 1000 ? briefly(Double($0) / 1000) : nil } ?? (s.demo ? "DEMO" : nil), image: mark(for: .chat), bell: bellBeside(s, act))
      if let prompt = s.prompt { Text("“\(tail(prompt, 70))”", style: .meta, color: .secondary) }
      FlexBox(direction: .column, spacing: 10) {
        for c in blocks(short, leadWithKeyFact: true, large: s.largeText) { c }
      }
      for c in note(s.hint ?? "The full answer is \(pages) pages. It's on your iPhone too.") { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Full answer", iconName: .arrowRight) { Task { @MainActor in act.show(.full(nil)) } }.actionRole(.primary)
        Button(label: "Ask more", style: .secondary) { Task { @MainActor in act.listen(.command) } }
        back(s.assistant == nil ? .home : .assistant, act)
      }
    }
  }

  /// All of an answer, a page at a time.
  @MainActor
  static func full(_ s: GlassesSnapshot, _ r: RunSummary?, _ act: GlassesActions) -> FlexBox {
    let pages = report(r?.feed.answer ?? s.chat.text, large: s.largeText), at = min(s.page, max(pages.count - 1, 0)), last = at >= pages.count - 1
    let ask = r.map { can($0, s) } ?? true
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(r.map(name) ?? s.prompt.map { "“\(head($0, 30))”" } ?? "Full answer", trailing: "\(at + 1) of \(max(pages.count, 1))", image: mark(for: r?.mode ?? .chat), bell: bellBeside(s, act))
      if pages.indices.contains(at) {
        FlexBox(direction: .column, spacing: 10) {
          for c in blocks(pages[at], leadWithKeyFact: at == 0, large: s.largeText) { c }
        }
      }
      if last, r == nil, !s.chat.sources.isEmpty { Text(s.chat.sources.prefix(3).map(\.domain).joined(separator: " · "), style: .meta, color: .secondary) }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        if !last { Button(label: "Next", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary) }
        else if let r, ask, !r.feed.ideas.isEmpty { Button(label: "What next?") { Task { @MainActor in act.show(.ideas(r.id)) } }.actionRole(.primary) }
        else if ask { askMore(r, act).actionRole(.primary) }
        let short = back(r.map { .run($0.id) } ?? .chat, act, called: "Short version")
        if last, !ask { short.actionRole(.primary) } else { short }
        if !last, ask { askMore(r, act, first: false) }
        // Three wide ones don't fit next to each other. The short version leads back too.
        if last, r?.feed.ideas.isEmpty != false { if let r { list(r, s, act) } else { back(.home, act) } }
      }
    }
  }

  @MainActor
  static func askMore(_ r: RunSummary?, _ act: GlassesActions, first: Bool = true) -> Button {
    Button(label: "Ask more", style: first ? .primary : .secondary, iconName: first ? .speechBubble : nil) { Task { @MainActor in act.listen(r.map { .followUp(runId: $0.id) } ?? .command) } }
  }

  /// The way back, on every screen but Home. The glasses keep their own back gesture for leaving the app, so this has to be
  /// easy to find: the same word everywhere, and the last button wherever they can go on. One step up is where it leads.
  @MainActor
  static func back(_ screen: GlassesScreen, _ act: GlassesActions, called: String = "Back") -> Button {
    Button(label: called, style: .secondary) { Task { @MainActor in act.backTo(screen) } }
  }

  /// Where the lists of jobs and sessions are. With Claude Projects, Home is for those, and the rest is behind "More".
  static func above(_ s: GlassesSnapshot) -> GlassesScreen { s.projects?.boards.isEmpty == false ? .more : .home }

  @MainActor
  static func agents(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let runs = s.agentRuns, pages = jobPages(s), at = min(s.page, max(pages.count - 1, 0)), last = at >= pages.count - 1
    return FlexBox(direction: .column, spacing: runs.isEmpty ? 12 : 8, padding: EdgeInsets(all: 24)) {
      header(s.agentsOff ? "Jobs" : "Agents", trailing: tally(runs).map { $0 + (pages.count > 1 ? " · \(at + 1)/\(pages.count)" : "") }, image: clawd)
      if s.agentsOff, runs.isEmpty {
        Text("Agents need Remote", style: .heading)
        Text("Add an API key on your iPhone. Until then, ask me for slides, a document or research, and your Mac does it.", style: .body, color: .secondary)
      } else if runs.isEmpty {
        Text("What should we hand off?", style: .heading)
        Text("Give an agent a job and keep going. I'll ping you if it needs you.", style: .body, color: .secondary)
      } else if pages.indices.contains(at) {
        for r in pages[at] { runRow(r, s, act) }
      }
      for c in note(s.hint) { c }
      if s.handsFree, s.hint == nil, runs.count < 3, let first = s.agentNames.first {
        Text("“Claude, ask \(first) to…”", style: .meta, color: .secondary)
      }
      ButtonGroup(alignment: .start) {
        Button(label: "New task", iconName: .magicWand) { Task { @MainActor in act.listen(.agentTask) } }.actionRole(.primary)
        if !last { Button(label: "More", style: .secondary) { Task { @MainActor in act.page(1) } } }
        else if at > 0 { Button(label: "First page", style: .secondary) { Task { @MainActor in act.page(-at) } } }
        back(above(s), act)
      }
    }
  }

  @MainActor
  static func runRow(_ r: RunSummary, _ s: GlassesSnapshot, _ act: GlassesActions) -> any ViewComponent {
    FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
      status(r)
      FlexBox(direction: .column, spacing: 0) {
        // On one line each, or the page gets too high and loses its top.
        Text(head(r.title, r.fresh ? 27 : 32), style: .body)
        Text(head(inShort(r, s), r.fresh ? 34 : 42), style: .meta, color: .secondary)
      }.flexGrow(1).flexShrink(1)
      if r.fresh { Text("New", style: .meta) }
    }
    .padding(8).background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in open(r, act) } }
  }

  // MARK: Code

  /// A line at a prompt: "> fix the intro stutter".
  static func promptLine(_ text: String) -> FlexBox {
    FlexBox(direction: .row, spacing: 10) {
      Text(">", style: .body, color: .secondary)
      Text(text, style: .body).flexShrink(1)
    }
  }

  /// Every session on one board: the ones open here, then the rest from the computer. What needs them comes first.
  static func board(_ s: GlassesSnapshot) -> [CodeRow] {
    let mine = s.codeRuns.map { r in
      CodeRow(id: r.id, title: r.title, detail: label(r), state: r.feed.needsYou ? .needs : r.feed.isBusy ? .working : .done, cut: cutShort(r.feed), queued: r.waits)
    }
    // Opened here, one that's waiting at the computer still counts as needing them.
    // The computer puts the last change first. With two at work they'd swap places all the time, so those stand still.
    let sent = s.code?.sessions ?? [], there = sent.filter { $0.state == .working }.sorted { $0.id < $1.id } + sent.filter { $0.state != .working }
    let all = mine.map { m in there.first { $0.id == m.id && $0.state == .needs && m.state == .done } ?? m } + there.filter { t in !mine.contains { $0.id == t.id } }
    return CodeSession.State.allCases.flatMap { state in all.filter { row in row.state == state && s.code?.only.map { $0.contains(row.id) } != false } }
  }

  /// They stopped it.
  static func stopped(_ f: Feed) -> Bool { f.stopReason.map { ["stopped", "interrupted", "interrupt"].contains($0) } == true || f.phaseLabel == "Stopped" }

  /// How many other sessions need them, seen from one of them.
  static func needing(_ s: GlassesSnapshot, but id: String) -> Int {
    s.run(id)?.isCode == true ? board(s).filter { $0.state == .needs && $0.id != id }.count : 0
  }

  /// "2 need you · 7 working · 3 done"
  static func tally(_ rows: [CodeRow]) -> String? {
    func n(_ s: CodeSession.State) -> Int { rows.filter { $0.state == s }.count }
    let queued = rows.filter(\.queued).count, working = n(.working) - queued
    let parts = [n(.needs) > 0 ? "\(n(.needs)) need\(n(.needs) == 1 ? "s" : "") you" : nil, working > 0 ? "\(working) working" : nil, queued > 0 ? "\(queued) queued" : nil, n(.done) > 0 ? "\(n(.done)) done" : nil]
    return parts.contains { $0 != nil } ? parts.compactMap { $0 }.joined(separator: " · ") : nil
  }

  static func boardPages(_ s: GlassesSnapshot) -> [[CodeRow]] {
    let rows = board(s)
    return stride(from: 0, to: rows.count, by: 5).map { Array(rows[$0..<min($0 + 5, rows.count)]) }
  }

  static func status(_ row: CodeRow) -> Icon {
    switch row.state {
    case .done where row.cut: Icon(name: .x, style: .outline)
    case .needs: Icon(name: .exclamationTriangle, style: .filled)
    case .working where row.queued: Icon(name: .arrowRight, style: .outline)
    case .working: Icon(name: .twoArrowsClockwise, style: .outline)
    case .done: Icon(name: .checkmarkCircle, style: .filled)
    case .earlier: Icon(name: .code, style: .outline)
    }
  }

  @MainActor
  static func code(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let offline = s.code?.offline == true, targets = s.code?.targets.count ?? 0
    let pages = boardPages(s), at = min(s.page, max(pages.count - 1, 0)), last = at >= pages.count - 1
    let count = tally(board(s))
    return FlexBox(direction: .column, spacing: 8, padding: EdgeInsets(all: 24)) {
      header(count ?? "Code", trailing: pages.count > 1 ? "\(at + 1)/\(pages.count)" : s.code.map { offline ? "\($0.label), asleep" : $0.label }, image: mark(for: .code, s.tick))
      if offline {
        FlexBox(direction: .column, spacing: 4) {
          Text("\(s.code?.label ?? "Your computer") isn't answering", style: .heading)
          Text(targets > 1 ? "It may be asleep. Send code somewhere else for now?" : "It may be asleep. I'll keep looking for it.", style: .meta, color: .secondary)
        }
      } else if pages.isEmpty {
        Text("What should we build?", style: .heading)
        promptLine("name the project and what to fix")
      }
      if pages.indices.contains(at) {
        for row in pages[at].prefix(offline ? 2 : 5) {
          FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
            status(row)
            FlexBox(direction: .column, spacing: 0) {
              Text(head(row.title, 32), style: .body)
              Text(head(row.detail, 42), style: .meta, color: .secondary)
            }.flexShrink(1)
          }
          .padding(6).background(.card).alignSelf(.stretch)
          .onTap { Task { @MainActor in act.openSession(row.id) } }
        }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        if offline, targets > 1 {
          Button(label: "Switch", iconName: .twoArrowsClockwise) { Task { @MainActor in act.show(.destinations) } }.actionRole(.primary)
        } else {
          Button(label: "New task", iconName: .code) { Task { @MainActor in act.listen(.codeTask) } }.actionRole(.primary)
        }
        if !(offline && targets > 1) {
          if !last {
            Button(label: "More", style: .secondary) { Task { @MainActor in act.page(1) } }
          } else if targets > 1 {
            Button(label: "Switch", style: .secondary) { Task { @MainActor in act.show(.destinations) } }
          }
        }
        back(above(s), act)
      }
    }
  }

  /// Where should code run? One tap, and it stays there until you switch again.
  @MainActor
  static func destinations(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header("Code", image: mark(for: .code, s.tick))
      Text("Send code to", style: .heading)
      for t in (s.code?.targets ?? []).prefix(4) {
        FlexBox(direction: .row, spacing: 16, crossAlignment: .center) {
          mark(picture(t.kind))
          FlexBox(direction: .column, spacing: 2) {
            Text(head(t.name, 26), style: .body)
            Text(head(t.detail, 40), style: .meta, color: .secondary)
          }.flexGrow(1).flexShrink(1)
          if t.active { Icon(name: .checkmark) }
        }
        .padding(12).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.useTarget(t.id) } }
      }
      for c in note(s.hint ?? (s.handsFree ? "Or say “Claude, switch to…”" : nil)) { c }
      ButtonGroup(alignment: .start) {
        back(.code, act).actionRole(.primary)
      }
    }
  }

  /// A terminal you walked away from wants you.
  @MainActor
  static func alert(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    guard let a = s.alert else { return home(s, act) }
    let lang = codeLang(tool: a.tool)
    let pages = a.kind == .approval ? approvalPages(a.text, lang: lang) : []
    let page = min(s.page, max(pages.count - 1, 0)), last = page >= pages.count - 1
    return FlexBox(direction: .column, spacing: a.kind == .approval && s.hint != nil ? 8 : 14, padding: EdgeInsets(all: 24)) {
      if a.kind == .approval {
        asks("CLAUDE CODE WANTS TO", approvalAction((a.tool ?? "bash").lowercased()), mark(for: .code), nth: s.nth)
      } else {
        header(a.headline, trailing: s.nth ?? a.project, image: mark(for: .code))
        Text(head(a.title, 70), style: .heading)
      }
      if pages.indices.contains(page) {
        codeCard(pages[page], label: toolName(a.tool), trailing: pages.count > 1 ? "\(page + 1) of \(pages.count)" : nil, shell: isShell(lang))
      } else if a.kind != .approval, !a.text.isEmpty {
        Text(tail(a.text, 220), style: .body)
      }
      if a.kind == .approval { about([a.project, a.title].filter { !$0.isEmpty }.joined(separator: " · "), missing(a.text), s.hint) } else { for c in note(s.hint) { c } }
      ButtonGroup(alignment: .start) {
        if a.kind == .approval {
          Button(label: "Allow", iconName: .checkmark) { Task { @MainActor in act.alert(a.id, true) } }.actionRole(.primary)
          if !last { Button(label: "More", style: .secondary) { Task { @MainActor in act.page(1) } } }
          Button(label: "Deny", style: .outline) { Task { @MainActor in act.alert(a.id, false) } }
        } else {
          Button(label: a.kind == .finished ? "Follow up" : a.kind == .waiting ? "Open" : "Answer", iconName: .speechBubble) { Task { @MainActor in act.alert(a.id, nil) } }.actionRole(.primary)
        }
        Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } }
      }
    }
  }

  @MainActor
  static func run(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    let feed = r.feed, large = s.largeText
    // Once it's done, the result is what matters.
    let over = feed.done || feed.error != nil
    let steps = over ? [] : feed.steps.suffix(feed.text.isEmpty ? 3 : 1)
    let pages = report(feed.text, large: large), at = min(s.page, max(pages.count - 1, 0)), last = at >= pages.count - 1
    let took = feed.elapsedMs.flatMap { $0 >= 60_000 ? "\($0 / 60_000) min" : $0 >= 1000 ? "\($0 / 1000)s" : nil }
    // Something always has the focus, or a pinch does nothing.
    let leaveFirst = !feed.needsYou && feed.isBusy, leave = s.fromBell ? back(.notices, act) : back(.agents, act)
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header(feed.phaseLabel, trailing: pages.count > 1 ? "\(at + 1)/\(pages.count)" : took, image: mark(for: r.mode, feed.isBusy ? s.tick : 0), bell: over ? bellBeside(s, act) : [])
      if over, !pages.isEmpty { Text(head(r.title, 60), style: .meta, color: .secondary) }
      else { Text(head(r.title, 70), style: .heading) }
      for st in steps {
        FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
          Icon(name: st.status == .done ? .checkmarkCircle : st.status == .failed ? .x : icon(st.icon),
               style: st.status == .running ? .outline : .filled)
          Text(st.label, style: .body)
          if let d = st.detail { Text(d, style: .meta, color: .secondary).flexShrink(1) }
        }
      }
      if pages.indices.contains(at) {
        FlexBox(direction: .column, spacing: 8) {
          for c in blocks(pages[at], leadWithKeyFact: at == 0, large: large) { c }
        }
      }
      if last, let error = feed.error { warning(error) }
      for c in note(first(s.hint, last ? feed.note : nil, last && over ? files(r) : nil)) { c }
      ButtonGroup(alignment: .start) {
        if feed.isBusy {
          Button(label: "Stop", style: .outline) { Task { @MainActor in act.stopRun(r.id) } }
        } else if !last {
          Button(label: "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
        } else {
          Button(label: "Follow up", iconName: .speechBubble) { Task { @MainActor in act.listen(.followUp(runId: r.id)) } }.actionRole(.primary)
        }
        if feed.needsYou {
          Button(label: "Answer", iconName: .exclamationTriangle) { Task { @MainActor in act.show(screen(for: r)) } }.actionRole(.primary)
        }
        // While it works, a pinch goes back to the list. Stopping the job takes a swipe first.
        if leaveFirst { leave.actionRole(.primary) } else { leave }
      }
    }
  }

  // MARK: A job of Claude Code

  /// The project it's about, which is how they think of it.
  static func name(_ r: RunSummary) -> String { r.isCode ? splitTitle(r.title).project ?? "Claude Code" : r.mode == .agents ? "Agent" : "Claude" }
  static func asked(_ r: RunSummary) -> String { r.asked ?? (r.isCode ? splitTitle(r.title).title : r.title) }
  /// Back to the list it's on, or to the bell's when they came from there.
  @MainActor
  static func list(_ r: RunSummary?, _ s: GlassesSnapshot, _ act: GlassesActions) -> Button {
    s.fromBell ? back(.notices, act) : r?.isCode == false || r?.handed == true ? back(.agents, act) : back(.code, act)
  }
  static func clock(_ r: RunSummary, _ s: GlassesSnapshot) -> String? { r.feed.lasted(until: s.now).map(stopwatch) }
  static func row(_ r: RunSummary, _ s: GlassesSnapshot) -> CodeRow? { s.code?.sessions.first { $0.id == r.id } }
  /// It can be told more from here. One that's open on the computer can only be watched.
  static func can(_ r: RunSummary, _ s: GlassesSnapshot) -> Bool { row(r, s).map { !$0.watchOnly && !$0.answerThere } ?? true }

  /// "your Mac", or what they call the machine it runs on when that isn't on their desk.
  static func theirs(_ s: GlassesSnapshot) -> String {
    let there = s.code?.targets.first(where: \.active)
    return there?.kind == .cloud ? there?.name ?? "your computer" : "your Mac"
  }

  @MainActor
  static func job(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    if r.feed.needsYou { return steps(s, r, act) }
    switch r.state(at: s.now) {
    case .starting where r.asked != nil: return gotIt(title: asked(r), project: r.isCode ? splitTitle(r.title).project : nil, since: r.feed.began ?? r.sent, mode: r.mode, s, act) { act.stopRun(r.id) }
    case .lost: return lost(s, r, act)
    case .quiet: return nothingNew(s, r, act)
    case .done: return result(s, r, act)
    default: return steps(s, r, act)
    }
  }

  /// It arrived. Shown within a second, long before Claude Code has anything to say.
  @MainActor
  static func gotIt(title: String, project: String?, since: Date?, mode: Mode = .code, remote: Bool = false, _ s: GlassesSnapshot, _ act: GlassesActions, stop: @escaping @Sendable @MainActor () -> Void) -> FlexBox {
    FlexBox(direction: .column, spacing: 16, padding: EdgeInsets(all: 24)) {
      header("Got it", trailing: since.map { stopwatch(s.now.timeIntervalSince($0)) }, image: mark(for: mode, s.tick))
      Text(head(title, 90), style: .heading)
      FlexBox(direction: .row, spacing: 16, crossAlignment: .center) {
        mark(remote ? cloud : computer)
        FlexBox(direction: .column, spacing: 2) {
          Text(project ?? (mode == .code ? "Claude Code" : "Claude"), style: .body)
          Text(remote ? "Starting on Claude's servers" : project == nil ? "Starting on \(theirs(s))" : "Starting Claude Code on \(theirs(s))", style: .meta, color: .secondary)
        }.flexShrink(1)
      }
      .padding(14).background(.card).alignSelf(.stretch)
      Text("You can leave this screen. The result comes up here, or on your iPhone.", style: .meta, color: .secondary)
      ButtonGroup(alignment: .start) {
        back(.home, act).actionRole(.primary)
        Button(label: "Stop", style: .outline) { Task { @MainActor in stop() } }
      }
    }
  }

  /// What's done, what it's doing, and for how long.
  @MainActor
  static func steps(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    let feed = r.feed, watching = row(r, s)?.watchOnly == true, planned = !feed.plan.isEmpty, state = r.state(at: s.now)
    let at = feed.planAt
    let trailing = [planned ? "Step \(at + 1) of \(feed.plan.count)" : nil, clock(r, s)].compactMap { $0 }.joined(separator: " · ")
    // A few of a long list, with the one it's on in view.
    let room = s.largeText ? 3 : 5, from = max(0, min(at - 2, feed.plan.count - room))
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header(name(r) + (watching ? " · on \(theirs(s))" : ""), trailing: trailing.isEmpty ? nil : trailing, image: mark(for: r.mode, s.tick))
      if planned {
        for (n, item) in feed.plan.enumerated().dropFirst(from).prefix(room) {
          if n == at, item.state != .done {
            now(s, r, heading: item.now ?? item.text)
          } else {
            FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
              if item.state == .done { Icon(name: .checkmarkCircle) } else { Text("•", style: .heading, color: .secondary) }
              Text(head(item.text, 60), style: .body, color: .secondary).flexShrink(1)
            }
          }
        }
        if feed.plan.allSatisfy({ $0.state == .done }) { now(s, r, heading: nil) }
      } else {
        promptLine(head(asked(r), 84))
        for d in feed.history.suffix(s.largeText ? 2 : 4) {
          FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
            Icon(name: d.failed ? .x : .checkmarkCircle)
            Text(head(d.text, 60), style: .body, color: .secondary).flexShrink(1)
          }
        }
        now(s, r, heading: nil)
      }
      for c in note(s.hint ?? feed.note ?? (watching ? "To stop it, use \(theirs(s))." : nil)) { c }
      ButtonGroup(alignment: .start) {
        if feed.needsYou {
          Button(label: "Answer", iconName: .exclamationTriangle) { Task { @MainActor in act.show(screen(for: r)) } }.actionRole(.primary)
          list(r, s, act)
        } else {
          (watching || s.fromBell ? list(r, s, act) : back(.home, act)).actionRole(.primary)
          for b in onward(s, r, act) { b }
          if !watching, state != .done { stop(r, act) }
        }
      }
    }
  }

  /// The one thing it's on, in big letters.
  @MainActor
  static func now(_ s: GlassesSnapshot, _ r: RunSummary, heading: String?) -> FlexBox {
    let feed = r.feed, step = feed.current
    let lines: (String, String?) = {
      if feed.needsYou { return (label(feed), nil) }
      if let step {
        let long = step.began.map { s.now.timeIntervalSince($0) }.flatMap { $0 >= 5 ? inWords($0) + " so far" : nil }
        let small = heading == nil || heading == feed.doing ? step.words.small ?? step.detail : feed.doing
        return (heading ?? feed.doing, [small.map { head($0, long == nil ? 44 : 26) }, long].compactMap { $0 }.joined(separator: " · "))
      }
      let idle = feed.idleSince.map { s.now.timeIntervalSince($0) } ?? 0, went = feed.outcome.map { head($0, 40) }
      if feed.phase == .writing { return (heading ?? "Writing the answer", heading == nil ? nil : went.map { "\($0) · writing" } ?? "Writing") }
      let heard = feed.heard == nil ? nil : feed.contact.map { s.now.timeIntervalSince($0) }
      let alive = heard.map { "heard from \(theirs(s)) \($0 < 15 ? "just now" : inWords($0) + " ago")" }
      let title = idle >= 10 ? "Still thinking" : feed.phase == .thinking ? feed.phaseLabel : "Thinking"
      // How the tests went says more than how long ago the computer was heard from.
      if let went { return (heading ?? title, [went, heading == nil ? nil : title.lowercased(), idle >= 10 ? inWords(idle) : nil].compactMap { $0 }.joined(separator: " · ")) }
      return (heading ?? title, [heading == nil ? nil : title, idle >= 10 ? inWords(idle) : nil, idle >= 10 ? alive : nil].compactMap { $0 }.joined(separator: " · "))
    }()
    return FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      if feed.needsYou { Icon(name: .exclamationTriangle) } else if let step { Icon(name: icon(step.icon), style: .outline) } else { mark(bursts[s.tick % bursts.count]) }
      FlexBox(direction: .column, spacing: 2) {
        Text(head(lines.0, 60), style: .heading)
        if let small = lines.1, !small.isEmpty { Text(small, style: .meta, color: .secondary) }
      }.flexShrink(1)
    }
  }

  @MainActor
  static func stop(_ r: RunSummary, _ act: GlassesActions) -> Button {
    Button(label: "Stop", style: .outline) { Task { @MainActor in act.stopRun(r.id) } }
  }

  /// Desktop view, unless other sessions need them: then straight on to the next of those.
  @MainActor
  static func onward(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> [Button] {
    let others = needing(s, but: r.id)
    if others > 0 { return [Button(label: "Next (\(others))", style: .secondary) { Task { @MainActor in act.nextSession() } }] }
    return r.feed.log.isEmpty ? [] : [Button(label: "Desktop view", style: .secondary) { Task { @MainActor in act.show(.desktop(r.id)) } }]
  }

  /// The same lines as on the computer.
  @MainActor
  static func desktop(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    let fit: CodeFit = s.largeText ? .large : .regular, watching = row(r, s)?.watchOnly == true
    let lines = desktopLines(r.feed, now: s.now, rows: s.largeText ? 6 : 8, columns: fit.columns)
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header("\(name(r)) · as on \(theirs(s))", trailing: clock(r, s), image: mark(for: r.mode, s.tick))
      if let picture = CodePicture.draw(lines, shell: false, fit: fit) {
        Image(image: picture, sizePreset: .fill)
      } else {
        Text(lines.map(\.text).joined(separator: "\n"), style: .body)
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        back(.run(r.id), act, called: "Steps").actionRole(.primary)
        if r.feed.isBusy, !watching { stop(r, act) }
      }
    }
  }

  /// It's still at it, but there's been no news for a while.
  @MainActor
  static func nothingNew(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    let quiet = r.feed.news.map { s.now.timeIntervalSince($0) } ?? Feed.quietAfter, doing = r.feed.doing
    return FlexBox(direction: .column, spacing: 16, padding: EdgeInsets(all: 24)) {
      header(name(r), trailing: clock(r, s), image: mark(for: r.mode))
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        Icon(name: .exclamationTriangle, style: .outline)
        Text(quiet < 120 ? "Nothing new for a minute" : "Nothing new for \(inWords(quiet))", style: .heading).flexShrink(1)
      }
      Text("It's still \(head(doing.prefix(1).lowercased() + doing.dropFirst(), 60)). \(theirs(s, first: true)) is connected, so it's probably just slow.", style: .body)
      ButtonGroup(alignment: .start) {
        Button(label: "Keep waiting") { Task { @MainActor in act.keepWaiting(r.id) } }.actionRole(.primary)
        for b in onward(s, r, act) { b }
        if row(r, s)?.watchOnly != true { stop(r, act) }
      }
    }
  }
  static func theirs(_ s: GlassesSnapshot, first: Bool) -> String { let t = theirs(s); return first ? t.prefix(1).uppercased() + t.dropFirst() : t }

  /// The computer it runs on went away.
  @MainActor
  static func lost(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    let seen = r.feed.contact ?? r.feed.heard, doing = r.feed.doing
    return FlexBox(direction: .column, spacing: 16, padding: EdgeInsets(all: 24)) {
      header(name(r), trailing: seen.map { "Last seen at \($0.formatted(date: .omitted, time: .shortened))" }, image: mark(for: r.mode))
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        Icon(name: .exclamationTriangle)
        Text("I can't reach \(theirs(s))", style: .heading).flexShrink(1)
      }
      Text("Is it closed or asleep? I'll keep trying, and show you how the job is doing when it's back.", style: .body)
      for c in note(s.hint ?? "Last seen: \(head(doing.prefix(1).lowercased() + doing.dropFirst(), 50))") { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Try again", iconName: .twoArrowsClockwise) { Task { @MainActor in act.reach(r.id) } }.actionRole(.primary)
        back(.home, act)
      }
    }
  }

  /// How it came out, in short, and what they could say next.
  @MainActor
  static func result(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    let feed = r.feed, row = row(r, s), can = can(r, s), stopped = stopped(feed)
    let waits = row?.state == .needs, ideas = can && feed.error == nil && !stopped ? feed.ideas : [], fit: CodeFit = s.largeText ? .large : .regular
    // With a suggestion under it there's less room.
    let room = budget(large: s.largeText), short = shortVersion(feed.answer, budget: ideas.isEmpty ? room : room * 3 / 4, fit: fit)
    let more = short.pages > 1, others = needing(s, but: r.id)
    let when = waits ? (feed.ended ?? feed.heard).map { ago(s.now.timeIntervalSince($0)) } : feed.lasted(until: s.now).flatMap { $0 >= 1 ? briefly($0) : nil }
    let how = outcome(feed)
    // One from the list of jobs says which one it was.
    let title = waits ? "\(name(r)) · on \(theirs(s))" : "\(how) · \(r.isCode ? name(r) : head(asked(r), 28))"
    let leave = list(r, s, act), say = Button(label: "Say it", style: ideas.isEmpty || waits ? .primary : .secondary, iconName: ideas.isEmpty || waits ? .speechBubble : nil) { Task { @MainActor in act.listen(.followUp(runId: r.id)) } }
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(title, trailing: when, image: mark(for: r.mode), bell: bellBeside(s, act))
      if stopped {
        Text("Stopped.", style: .heading)
        Text("What it changed so far is still there.", style: .body)
      } else if let error = feed.error {
        promptLine(head(asked(r), 84))
        warning(error)
      } else if short.blocks.isEmpty {
        promptLine(head(asked(r), 84))
        Text(how != "Done" ? how + "." : feed.steps.isEmpty ? "Nothing to show yet." : "Done.", style: .heading)
      } else {
        FlexBox(direction: .column, spacing: 10) {
          for c in blocks(short.blocks, leadWithKeyFact: true, large: s.largeText) { c }
        }
      }
      if let idea = ideas.first {
        FlexBox(direction: .column, spacing: 4) {
          Text(waits ? "You could say" : "Claude suggests", style: .meta, color: .secondary)
          Text(head(idea, s.largeText ? 60 : 110), style: .body)
        }
        .padding(14).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.idea(r.id, idea) } }
      }
      for c in note(first(s.hint, feed.note, files(r), can ? nil : row?.answerThere == true ? "Answer it on \(theirs(s))." : "It's open on \(theirs(s)), so you can only read it here.")) { c }
      ButtonGroup(alignment: .start) {
        let read = Button(label: "Full answer", style: .secondary) { Task { @MainActor in act.show(.full(r.id)) } }
        if !can {
          leave.actionRole(.primary)
          if more { read }
        } else if let idea = ideas.first, !waits {
          Button(label: "Do it", iconName: .checkmark) { Task { @MainActor in act.idea(r.id, idea) } }.actionRole(.primary)
          if more { read } else if ideas.count > 1 {
            Button(label: "Other ideas", style: .secondary) { Task { @MainActor in act.show(.ideas(r.id)) } }
          } else { say }
        } else {
          say.actionRole(.primary)
          if more { read }
        }
        // Straight on to the next one that's waiting, without going through the board.
        if others > 0 { Button(label: "Next (\(others))", style: .secondary) { Task { @MainActor in act.nextSession() } } } else if can { leave }
      }
    }
  }

  static func ago(_ t: TimeInterval) -> String { t < 60 ? "just now" : briefly(t) + " ago" }

  /// A few things they could ask for next. The words on the card are the words that go out.
  @MainActor
  static func ideas(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header("What next?", trailing: name(r), image: mark(for: r.mode))
      for idea in r.feed.ideas.prefix(3) {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          Icon(name: .arrowRight, style: .outline)
          Text(idea, style: .body).flexShrink(1)
        }
        .padding(14).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.idea(r.id, idea) } }
      }
      if r.feed.ideas.isEmpty { Text("What should it do next?", style: .heading) }
      for c in note(s.hint ?? (r.feed.ideas.isEmpty ? nil : "Swipe to one and pinch, or say something else.")) { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Say it", iconName: .speechBubble) { Task { @MainActor in act.listen(.followUp(runId: r.id)) } }.actionRole(.primary)
        back(.run(r.id), act, called: "Result")
      }
    }
  }

  // MARK: A longer message

  /// Listening for something longer. Only they end it.
  @MainActor
  static func dictating(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let said = [s.draft?.words ?? "", s.partialTranscript].filter { !$0.isEmpty }.joined(separator: " ")
    var about = s.draft?.intent.prompt ?? ""
    if case .followUp(let id)? = s.draft?.intent, let r = s.run(id) { about = "What should \(name(r)) do next?" }
    // Who hears it matters most: the orchestrator, or only that thread.
    var to: String?
    if case .project(let spot, let name)? = s.draft?.intent { to = "\(spot.isLead ? "To" : "Only to") \(head(name, 26))" }
    return FlexBox(direction: .column, spacing: 16, padding: EdgeInsets(all: 24)) {
      header(to ?? (s.goesOut ? "Sending…" : "Listening · take your time"), trailing: to == nil ? nil : s.goesOut ? "Sending…" : "Take your time", image: mark(for: .code, s.tick))
      Text("Pausing won't send it.", style: .meta, color: .secondary)
      if said.isEmpty { Text(about, style: .heading) } else { Text(tail(said, s.largeText ? 120 : 210), style: said.count > 90 && !s.largeText ? .body : .heading) }
      if let wave = (s.partialTranscript.isEmpty || s.goesOut ? calmWave : liveWave)[s.tick % 24] { Image(image: wave, sizePreset: .fill) }
      Text("Say “send it”, or pinch Send.", style: .meta, color: .secondary)
      ButtonGroup(alignment: .start) {
        if said.isEmpty {
          Button(label: "Cancel", style: .outline, iconName: .x) { Task { @MainActor in act.draft(.cancel) } }.actionRole(.primary)
        } else {
          Button(label: "Send", iconName: .checkmark) { Task { @MainActor in act.draft(.send) } }.actionRole(.primary)
          Button(label: "Start over", style: .secondary) { Task { @MainActor in act.draft(.startOver) } }
          Button(label: "Cancel", style: .outline) { Task { @MainActor in act.draft(.cancel) } }
        }
      }
    }
  }

  /// What a longer message came down to, before it goes.
  @MainActor
  static func check(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let d = s.draft ?? Draft(intent: .codeTask)
    var to = d.project
    if case .followUp(let id) = d.intent, let r = s.run(id) { to = name(r) }
    if case .project(_, let name) = d.intent { to = head(name, 26) }
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header("Before I send it", trailing: to, image: mark(for: .code))
      if let title = d.title {
        Text(head(title, 70), style: .heading)
        for (n, step) in d.steps.prefix(s.largeText ? 3 : 5).enumerated() {
          FlexBox(direction: .row, spacing: 10) {
            Text("\(n + 1).", style: .body, color: .secondary)
            Text(head(step, 70), style: .body).flexShrink(1)
          }
        }
      } else {
        Text("“\(tail(d.words, s.largeText ? 140 : 280))”", style: .body)
      }
      for c in note(s.hint ?? (d.title != nil ? "Claude Code gets your exact words too." : d.reading ? "Making a short list of it…" : "It goes to \(d.intent.project == nil ? "Claude Code" : to ?? "the project") the way you said it.")) { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Send", iconName: .checkmark) { Task { @MainActor in act.draft(.send) } }.actionRole(.primary)
        Button(label: "Add more", style: .secondary) { Task { @MainActor in act.draft(.more) } }
        Button(label: "Cancel", style: .outline) { Task { @MainActor in act.draft(.cancel) } }
      }
    }
  }

  /// Who's asking, and for what.
  static func asks(_ who: String, _ what: String, _ image: UIImage?, nth: String? = nil) -> FlexBox {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      mark(image)
      FlexBox(direction: .column, spacing: 4) {
        FlexBox(direction: .row, spacing: 10) {
          Text(who, style: .meta, color: .secondary).flexGrow(1).flexShrink(1)
          if let nth { Text(nth, style: .meta, color: .secondary).flexShrink(0) }
        }.alignSelf(.stretch)
        Text(what, style: .heading)
      }.flexGrow(1).flexShrink(1)
    }.alignSelf(.stretch)
  }

  /// Under what's being allowed: which job wants it, and what they can't see of it. What just happened comes after that, and never takes its place.
  @MainActor
  static func about(_ job: String, _ missing: String?, _ hint: String?) -> FlexBox {
    // Two lines at most. Under a full page, a third one would push the top off the display.
    let more = [missing, hint.map { head($0, missing == nil ? 95 : 60) }].compactMap { $0 }.joined(separator: " ")
    return FlexBox(direction: .column, spacing: 4) {
      Text(head(job, more.isEmpty ? 60 : 44), style: .meta, color: .secondary)
      if !more.isEmpty { Text(more, style: .meta, color: .secondary) }
    }.alignSelf(.stretch)
  }

  @MainActor
  static func approval(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    guard let a = r.feed.approval else { return run(s, r, act) }
    let lang = codeLang(tool: a.tool), pages = approvalPages(a.code, lang: lang), at = min(s.page, max(pages.count - 1, 0)), last = at >= pages.count - 1
    // A full page, the name, a warning and a hint only fit closer together.
    return FlexBox(direction: .column, spacing: s.hint == nil ? 16 : 8, padding: EdgeInsets(all: 24)) {
      asks(r.isCode ? "CLAUDE CODE WANTS TO" : "THE AGENT WANTS TO", a.action, mark(for: r.mode, s.tick), nth: s.nth)
      if pages.indices.contains(at) {
        codeCard(pages[at], label: toolName(a.tool), trailing: pages.count > 1 ? "\(at + 1) of \(pages.count)" : nil, shell: isShell(lang))
      } else if let step = toolStep(a.tool) {
        Text(head(step, 60), style: .body)
      }
      about(r.title, missing(a.code), s.hint)
      ButtonGroup(alignment: .start) {
        Button(label: "Allow", iconName: .checkmark) { Task { @MainActor in act.decide(r.id, a.id, true) } }.actionRole(.primary)
        if !last { Button(label: "More", style: .secondary) { Task { @MainActor in act.page(1) } } }
        Button(label: "Deny", style: .outline) { Task { @MainActor in act.decide(r.id, a.id, false) } }
        Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } }
      }
    }
  }

  @MainActor
  static func question(_ s: GlassesSnapshot, _ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    guard let q = r.feed.question else { return run(s, r, act) }
    return FlexBox(direction: .column, spacing: 10, padding: EdgeInsets(all: 24)) {
      header(head(r.title, 40), trailing: s.nth, image: mark(for: r.mode, s.tick))
      Text(head(q.text, q.options.count > 3 ? 110 : 240), style: q.text.count > 80 ? .body : .heading)
      for o in q.options.prefix(4) {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          Icon(name: .arrowRight, style: .outline)
          Text(head(o, 40), style: .body).flexShrink(1)
        }
        .padding(12).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.answer(r.id, q.id, o) } }
      }
      for c in note(s.hint) { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Say it", iconName: .speechBubble) { Task { @MainActor in act.listen(.answer(runId: r.id, questionId: q.id)) } }.actionRole(.primary)
        Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } }
      }
    }
  }
}
