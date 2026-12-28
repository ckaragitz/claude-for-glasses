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
    case .listening: listening(s, act)
    case .chat: chat(s, act)
    case .assistant: assistant(s, act)
    case .headsUp: headsUp(s, act)
    case .quiet: quiet(s, act)
    case .wrapUp: wrapUp(s, act)
    case .agents: agents(s, act)
    case .code: code(s, act)
    case .destinations: destinations(s, act)
    case .run(let id): s.run(id).map { run($0, act, tick: s.tick, large: s.largeText, page: s.page, hint: s.hint, others: needing(s, but: id), row: s.code?.sessions.first { $0.id == id }) } ?? agents(s, act)
    case .approval(let id): s.run(id).map { approval($0, act, tick: s.tick, hint: s.hint, page: s.page) } ?? agents(s, act)
    case .question(let id): s.run(id).map { question($0, act, tick: s.tick, hint: s.hint) } ?? agents(s, act)
    case .alert: alert(s, act)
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

  /// "✳ Claude · Thinking"  ……  "1/3"
  static func header(_ label: String, trailing: String? = nil, image: UIImage? = starburst) -> FlexBox {
    FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
      mark(image)
      Text(label, style: .meta, color: .secondary).flexGrow(1)
      if let trailing { Text(trailing, style: .meta, color: .secondary) }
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
    Icon(name: f.needsYou ? .exclamationTriangle : f.isBusy ? .twoArrowsClockwise : f.error != nil ? .x : .checkmarkCircle,
         style: f.isBusy && !f.needsYou ? .outline : .filled)
  }

  /// "Needs your OK", "Has a question", or what it's doing.
  static func label(_ f: Feed) -> String {
    f.approval != nil ? "Needs your OK" : f.question != nil ? "Has a question" : f.phaseLabel
  }

  static func screen(for r: RunSummary) -> GlassesScreen {
    r.feed.approval != nil ? .approval(r.id) : r.feed.question != nil ? .question(r.id) : .run(r.id)
  }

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

  /// What needs them first, then what's running, then what's finished.
  static func sorted(_ runs: [RunSummary]) -> [RunSummary] {
    runs.filter(\.feed.needsYou) + runs.filter { !$0.feed.needsYou && $0.feed.isBusy } + runs.filter { !$0.feed.needsYou && !$0.feed.isBusy }
  }

  static func tally(_ runs: [RunSummary]) -> String? {
    let asking = runs.filter(\.feed.needsYou).count, busy = runs.filter { $0.feed.isBusy && !$0.feed.needsYou }.count
    return asking > 0 ? "\(asking) need\(asking == 1 ? "s" : "") you" : busy > 0 ? "\(busy) running" : nil
  }

  /// A job's report, in pages.
  static func report(_ f: Feed, large: Bool) -> [[MDBlock]] {
    paginate(parseMarkdown(f.text), budget: budget(large: large), fit: large ? .large : .regular)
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
  static func tile(_ mode: Mode, _ name: String, _ detail: String, _ tick: Int, _ go: @escaping @Sendable @MainActor () -> Void) -> any ViewComponent {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      mark(mark(for: mode, tick))
      FlexBox(direction: .column, spacing: 2) {
        Text(name, style: .body)
        Text(detail, style: .meta, color: .secondary)
      }.flexShrink(1)
    }
    .padding(14).background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in go() } }
  }

  /// One that can't be used yet, and why. Nothing happens on a press, so it doesn't take the focus.
  @MainActor
  static func off(_ mode: Mode, _ name: String, _ why: String) -> any ViewComponent {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      mark(mark(for: mode, 0))
      FlexBox(direction: .column, spacing: 2) {
        Text(name, style: .body, color: .secondary)
        Text(why, style: .meta, color: .secondary)
      }.flexShrink(1)
    }
    .padding(14).alignSelf(.stretch)
  }

  @MainActor
  static func home(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let working = s.runs.filter { $0.feed.isBusy }.count
    let title = s.greeting ?? (s.handsFree ? "“Claude, …”" : "Hi, I'm Claude")
    let line = s.hint ?? s.greetingLine ?? (s.demo ? "Demo mode · these are samples"
      : s.notSetUp ? "Not set up yet · open Claude on your iPhone"
      : s.handsFree ? "Just say it, or press the action button" : "Press the action button to talk")
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        mark(starburst)
        FlexBox(direction: .column, spacing: 2) {
          Text(title, style: .heading)
          Text(head(line, s.greeting == nil || s.hint != nil ? 90 : 60), style: s.greeting == nil || s.hint != nil ? .meta : .body, color: .secondary)
        }.flexShrink(1)
      }
      if s.waiting == nil, s.alert != nil {
        nudge(s, act)
      } else if let r = s.waiting ?? s.runs.first(where: { $0.feed.isBusy }) {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          status(r.feed)
          FlexBox(direction: .column, spacing: 2) {
            Text(head(r.title, 34), style: .body)
            Text(label(r.feed) + (working > 1 ? " · \(working) running" : ""), style: .meta, color: .secondary)
          }.flexShrink(1)
        }
        .padding(14).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.show(screen(for: r)) } }
      }
      tile(.assistant, s.assistant == nil ? "Assistant" : "Assistant is on", s.assistant == nil ? "Think out loud, or bring me to a meeting" : "Back to your board", s.tick) {
        if s.assistant == nil { act.startAssistant() } else { act.show(.assistant) }
      }
      if s.agentsOff, let jobs = tally(sorted(s.agentRuns)) {
        tile(.agents, "Jobs", jobs, s.tick) { act.show(.agents) }
      } else if s.agentsOff {
        off(.agents, "Agents", "Needs Remote: an API key")
      } else {
        tile(.agents, "Agents", s.agentNames.isEmpty ? "Hand off a job" : head(s.agentNames.prefix(3).joined(separator: " · "), 42), s.tick) { act.show(.agents) }
      }
      if let code = s.code {
        tile(.code, "Code", code.offline ? "\(code.label) is asleep" : tally(board(s)) ?? "On \(code.label)", s.tick) { act.show(.code) }
      }
      ButtonGroup(alignment: .start) {
        Button(label: "Talk", iconName: .speechBubble) { Task { @MainActor in act.listen(.command) } }.actionRole(.primary)
        if s.visionEnabled {
          Button(label: "Look", style: .secondary, iconName: .eye) { Task { @MainActor in act.look() } }
        }
        if let place = s.place {
          Button(label: place, style: .outline, iconName: .twoArrowsClockwise) { Task { @MainActor in act.nextPlace() } }
        }
      }
    }
  }

  @MainActor
  static func listening(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let looking = s.listenIntent == .look && s.photo != nil
    // Only the end of a long one, so the wave and the way out stay in view.
    let said = s.partialTranscript.isEmpty ? (looking ? s.listenIntent.prompt : "Go ahead…") : "“\(tail(s.partialTranscript, looking ? 54 : 110))”"
    // What they're answering stays up while they answer it.
    var about = s.listenIntent == .command ? "" : s.listenIntent.prompt, choices = ""
    if case .answer(let id, _) = s.listenIntent, let q = s.run(id)?.feed.question {
      about = q.text
      choices = q.options.prefix(4).map { head($0, 40) }.joined(separator: " · ")
    } else if case .followUp(let id) = s.listenIntent, let r = s.run(id) { about = r.title }
    return FlexBox(direction: .column, spacing: 18, padding: EdgeInsets(all: 24)) {
      header("Listening", trailing: s.code != nil && s.mode == .code ? s.code?.label : nil, image: mark(for: s.mode, s.tick))
      if s.listenIntent == .look, let photo = s.photo {
        // Their words get the full width, under the photo.
        Image(image: photo, sizePreset: .fill)
        Text(said, style: .heading)
      } else {
        if !about.isEmpty { Text(head(about, 120), style: choices.isEmpty ? .meta : .body, color: .secondary) }
        if !choices.isEmpty { Text(choices, style: .meta, color: .secondary) }
        Text(said, style: .heading)
      }
      if let wave = (s.partialTranscript.isEmpty ? calmWave : liveWave)[s.tick % 24] { Image(image: wave, sizePreset: .fill) }
      ButtonGroup(alignment: .start) {
        Button(label: "Cancel", style: .outline, iconName: .x) { Task { @MainActor in act.back() } }.actionRole(.primary)
      }
    }
  }

  /// One line for something that's waiting, so it never covers what the wearer is doing.
  @MainActor
  static func nudge(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let title = s.waiting.map { label($0.feed) } ?? s.alert?.headline ?? ""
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
          Button(label: "Capture", style: .secondary, iconName: .eye) { Task { @MainActor in act.capture() } }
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
        Button(label: "Wrap up", style: .secondary, iconName: .checkmark) { Task { @MainActor in act.wrapUp(nil) } }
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
        if let o = s.offer { Button(label: o.yes, style: .secondary, iconName: .pencil) { Task { @MainActor in act.offer(true) } } }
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
        Button(label: "Talk", iconName: .speechBubble) { Task { @MainActor in act.listen(.command) } }.actionRole(.primary)
        back("Home", .home, act)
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
              Button(label: name(h), style: .secondary, iconName: h == .agent ? .magicWand : .pencil) { Task { @MainActor in act.wrapUp(h) } }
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
    let counter = pages.count > 1 ? "\(page + 1)/\(pages.count)" : (s.demo ? "DEMO" : nil)
    let step = feed.steps.last { $0.status == .running } ?? feed.steps.last
    let sources = feed.sources.prefix(3).map(\.domain).joined(separator: " · ")
    // The microphone stays on after an answer, but only for its name. In place of "Done", so the page still fits.
    let followUp = s.handsFree && feed.done && feed.error == nil && feed.phaseLabel == "Done"

    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(followUp ? "Say “Claude, …” to ask more" : feed.phaseLabel, trailing: counter, image: mark(for: .chat, feed.isBusy ? s.tick : 0))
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
          } else if page < pages.count - 1 {
            Button(label: "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
          } else {
            Button(label: "Ask more", iconName: .speechBubble) { Task { @MainActor in act.listen(.command) } }.actionRole(.primary)
          }
          back(s.assistant == nil ? "Home" : "Back", s.assistant == nil ? .home : .assistant, act)
        }
      } else if feed.isBusy {
        ButtonGroup(alignment: .start) {
          Button(label: "Stop", style: .outline, iconName: .x) { Task { @MainActor in act.stopChat() } }.actionRole(.primary)
        }
      }
    }
  }

  /// The way back, on every screen but Home. The glasses keep their own back gesture for leaving the app, so this has to be
  /// easy to find: the same arrow, right after the first button.
  @MainActor
  static func back(_ to: String, _ screen: GlassesScreen, _ act: GlassesActions) -> Button {
    Button(label: to, style: .secondary, iconName: .arrowLeft) { Task { @MainActor in act.show(screen) } }
  }

  @MainActor
  static func agents(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let runs = sorted(s.agentRuns)
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header(s.agentsOff ? "Jobs" : "Agents", trailing: tally(runs), image: clawd)
      if s.agentsOff, runs.isEmpty {
        Text("Agents need Remote", style: .heading)
        Text("Add an API key on your iPhone. Until then, ask me for slides, a document or research, and your Mac does it.", style: .body, color: .secondary)
      } else if runs.isEmpty {
        Text("What should we hand off?", style: .heading)
        Text("Give an agent a job and keep going. I'll ping you if it needs you.", style: .body, color: .secondary)
      } else {
        for r in runs.prefix(3) {
          runRow(r, act)
        }
        if runs.count > 3 { Text("and \(runs.count - 3) more on your iPhone", style: .meta, color: .secondary) }
      }
      for c in note(s.hint) { c }
      if s.handsFree, s.hint == nil, runs.count < 3, let first = s.agentNames.first {
        Text("“Claude, ask \(first) to…”", style: .meta, color: .secondary)
      }
      ButtonGroup(alignment: .start) {
        Button(label: "New task", iconName: .magicWand) { Task { @MainActor in act.listen(.agentTask) } }.actionRole(.primary)
        back("Home", .home, act)
      }
    }
  }

  @MainActor
  static func runRow(_ r: RunSummary, _ act: GlassesActions) -> any ViewComponent {
    FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
      status(r.feed)
      FlexBox(direction: .column, spacing: 2) {
        Text(head(r.title, 60), style: .body)
        Text(label(r.feed), style: .meta, color: .secondary)
      }.flexShrink(1)
    }
    .padding(12).background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in act.show(screen(for: r)) } }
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
      CodeRow(id: r.id, title: r.title, detail: label(r.feed), state: r.feed.needsYou ? .needs : r.feed.isBusy ? .working : .done)
    }
    // Opened here, one that's waiting at the computer still counts as needing them.
    let there = s.code?.sessions ?? []
    let all = mine.map { m in there.first { $0.id == m.id && $0.state == .needs && m.state == .done } ?? m } + there.filter { t in !mine.contains { $0.id == t.id } }
    return CodeSession.State.allCases.flatMap { state in all.filter { row in row.state == state && s.code?.only.map { $0.contains(row.id) } != false } }
  }

  /// How many other sessions need them, seen from one of them.
  static func needing(_ s: GlassesSnapshot, but id: String) -> Int {
    s.run(id)?.isCode == true ? board(s).filter { $0.state == .needs && $0.id != id }.count : 0
  }

  /// "2 need you · 7 working · 3 done"
  static func tally(_ rows: [CodeRow]) -> String? {
    func n(_ s: CodeSession.State) -> Int { rows.filter { $0.state == s }.count }
    let parts = [n(.needs) > 0 ? "\(n(.needs)) need\(n(.needs) == 1 ? "s" : "") you" : nil, n(.working) > 0 ? "\(n(.working)) working" : nil, n(.done) > 0 ? "\(n(.done)) done" : nil]
    return parts.contains { $0 != nil } ? parts.compactMap { $0 }.joined(separator: " · ") : nil
  }

  static func boardPages(_ s: GlassesSnapshot) -> [[CodeRow]] {
    let rows = board(s)
    return stride(from: 0, to: rows.count, by: 5).map { Array(rows[$0..<min($0 + 5, rows.count)]) }
  }

  static func status(_ s: CodeSession.State) -> Icon {
    switch s {
    case .needs: Icon(name: .exclamationTriangle, style: .filled)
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
          Text("It may be asleep. Send code somewhere else for now?", style: .meta, color: .secondary)
        }
      } else if pages.isEmpty {
        Text("What should we build?", style: .heading)
        promptLine("name the project and what to fix")
      }
      if pages.indices.contains(at) {
        for row in pages[at].prefix(offline ? 2 : 5) {
          FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
            status(row.state)
            FlexBox(direction: .column, spacing: 0) {
              Text(head(row.title, 38), style: .body)
              Text(head(row.detail, 46), style: .meta, color: .secondary)
            }.flexShrink(1)
          }
          .padding(8).background(.card).alignSelf(.stretch)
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
        back("Home", .home, act)
        if !(offline && targets > 1) {
          if !last {
            Button(label: "More", style: .secondary, iconName: .arrowRight) { Task { @MainActor in act.page(1) } }
          } else if targets > 1 {
            Button(label: "Switch", style: .secondary, iconName: .twoArrowsClockwise) { Task { @MainActor in act.show(.destinations) } }
          }
        }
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
      if s.handsFree { Text("Or say “Claude, switch to…”", style: .meta, color: .secondary) }
      ButtonGroup(alignment: .start) {
        Button(label: "Back", style: .secondary) { Task { @MainActor in act.show(.code) } }.actionRole(.primary)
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
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      if a.kind == .approval {
        asks("CLAUDE CODE WANTS TO", approvalAction((a.tool ?? "bash").lowercased()), mark(for: .code))
      } else {
        header(a.headline, trailing: a.project, image: mark(for: .code))
        Text(head(a.title, 70), style: .heading)
      }
      if pages.indices.contains(page) {
        codeCard(pages[page], label: toolName(a.tool), trailing: pages.count > 1 ? "\(page + 1) of \(pages.count)" : nil, shell: isShell(lang))
      } else if a.kind != .approval, !a.text.isEmpty {
        Text(tail(a.text, 220), style: .body)
      }
      let from = a.kind == .approval ? [a.project, a.title].filter { !$0.isEmpty }.joined(separator: " · ") : nil
      for c in note(s.hint ?? (a.kind == .approval ? missing(a.text) ?? from : from)) { c }
      ButtonGroup(alignment: .start) {
        if a.kind == .approval {
          Button(label: "Allow", iconName: .checkmark) { Task { @MainActor in act.alert(a.id, true) } }.actionRole(.primary)
          if !last { Button(label: "More", style: .secondary, iconName: .arrowRight) { Task { @MainActor in act.page(1) } } }
          Button(label: "Deny", style: .outline, iconName: .x) { Task { @MainActor in act.alert(a.id, false) } }
        } else {
          Button(label: a.kind == .finished ? "Follow up" : a.kind == .waiting ? "Open" : "Answer", iconName: .speechBubble) { Task { @MainActor in act.alert(a.id, nil) } }.actionRole(.primary)
        }
        Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } }
      }
    }
  }

  @MainActor
  static func run(_ r: RunSummary, _ act: GlassesActions, tick: Int = 0, large: Bool = false, page: Int = 0, hint: String? = nil, others: Int = 0, row: CodeRow? = nil) -> FlexBox {
    let feed = r.feed, watching = row?.watchOnly == true
    // Once it's done, the result is what matters.
    let over = feed.done || feed.error != nil
    let steps = over ? [] : feed.steps.suffix(feed.text.isEmpty ? 3 : 1)
    let pages = report(feed, large: large), at = min(page, max(pages.count - 1, 0)), last = at >= pages.count - 1
    let took = feed.elapsedMs.flatMap { $0 >= 60_000 ? "\($0 / 60_000) min" : $0 >= 1000 ? "\($0 / 1000)s" : nil }
    // Something always has the focus, or a pinch does nothing.
    let there = watching || row?.answerThere == true, leaveFirst = !feed.needsYou && (feed.isBusy || last && there)
    let leave = back(r.isCode ? "Sessions" : "Agents", r.isCode ? .code : .agents, act)
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header(feed.phaseLabel, trailing: pages.count > 1 ? "\(at + 1)/\(pages.count)" : took, image: mark(for: r.mode, feed.isBusy ? tick : 0))
      if over, !pages.isEmpty { Text(head(r.title, 60), style: .meta, color: .secondary) }
      else if r.isCode && feed.text.isEmpty { promptLine(head(r.title, 90)) } else { Text(head(r.title, 70), style: .heading) }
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
      for c in note(hint ?? (last ? feed.note : nil) ?? (watching && feed.isBusy ? "It's open on your computer, so you can only watch it here." : nil)) { c }
      ButtonGroup(alignment: .start) {
        // One that's open on the computer can't be stopped from here.
        if feed.isBusy, !watching {
          Button(label: "Stop", style: .outline, iconName: .x) { Task { @MainActor in act.stopRun(r.id) } }
        } else if !feed.isBusy, !last {
          Button(label: "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
        } else if !feed.isBusy, !there {
          Button(label: "Follow up", iconName: .speechBubble) { Task { @MainActor in act.listen(.followUp(runId: r.id)) } }.actionRole(.primary)
        }
        if feed.needsYou {
          Button(label: "Answer", iconName: .exclamationTriangle) { Task { @MainActor in act.show(screen(for: r)) } }.actionRole(.primary)
        }
        if !leaveFirst { leave }
        // Straight on to the next one that's waiting, without going through the board.
        if others > 0, last || feed.isBusy { Button(label: "Next (\(others))", style: .secondary, iconName: .arrowRight) { Task { @MainActor in act.nextSession() } } }
        // While it works, a pinch goes back to the list. Stopping the job takes a swipe first.
        if leaveFirst { leave.actionRole(.primary) }
      }
    }
  }

  /// Who's asking, and for what.
  static func asks(_ who: String, _ what: String, _ image: UIImage?) -> FlexBox {
    FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
      mark(image)
      FlexBox(direction: .column, spacing: 4) {
        Text(who, style: .meta, color: .secondary)
        Text(what, style: .heading)
      }.flexShrink(1)
    }
  }

  @MainActor
  static func approval(_ r: RunSummary, _ act: GlassesActions, tick: Int = 0, hint: String? = nil, page: Int = 0) -> FlexBox {
    guard let a = r.feed.approval else { return run(r, act) }
    let lang = codeLang(tool: a.tool), pages = approvalPages(a.code, lang: lang), at = min(page, max(pages.count - 1, 0)), last = at >= pages.count - 1
    return FlexBox(direction: .column, spacing: 16, padding: EdgeInsets(all: 24)) {
      asks(r.isCode ? "CLAUDE CODE WANTS TO" : "THE AGENT WANTS TO", a.action, mark(for: r.mode, tick))
      if pages.indices.contains(at) {
        codeCard(pages[at], label: toolName(a.tool), trailing: pages.count > 1 ? "\(at + 1) of \(pages.count)" : nil, shell: isShell(lang))
      } else if let step = toolStep(a.tool) {
        Text(head(step, 60), style: .body)
      }
      Text(hint ?? missing(a.code) ?? head(r.title, 60), style: .meta, color: .secondary)
      ButtonGroup(alignment: .start) {
        Button(label: "Allow", iconName: .checkmark) { Task { @MainActor in act.decide(r.id, a.id, true) } }.actionRole(.primary)
        if !last { Button(label: "More", style: .secondary, iconName: .arrowRight) { Task { @MainActor in act.page(1) } } }
        Button(label: "Deny", style: .outline, iconName: .x) { Task { @MainActor in act.decide(r.id, a.id, false) } }
        Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } }
      }
    }
  }

  @MainActor
  static func question(_ r: RunSummary, _ act: GlassesActions, tick: Int = 0, hint: String? = nil) -> FlexBox {
    guard let q = r.feed.question else { return run(r, act) }
    return FlexBox(direction: .column, spacing: 10, padding: EdgeInsets(all: 24)) {
      header(head(r.title, 40), image: mark(for: r.mode, tick))
      Text(head(q.text, q.options.count > 3 ? 110 : 240), style: q.text.count > 80 ? .body : .heading)
      for o in q.options.prefix(4) {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          Icon(name: .arrowRight, style: .outline)
          Text(head(o, 40), style: .body).flexShrink(1)
        }
        .padding(12).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.answer(r.id, q.id, o) } }
      }
      for c in note(hint) { c }
      ButtonGroup(alignment: .start) {
        Button(label: "Say it", iconName: .speechBubble) { Task { @MainActor in act.listen(.answer(runId: r.id, questionId: q.id)) } }.actionRole(.primary)
        Button(label: "Later", style: .secondary) { Task { @MainActor in act.later() } }
      }
    }
  }
}
