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
  static let assistantMarks = (0..<8).map { UIImage(named: "mark-assistant-\($0)") }

  /// The starburst breathing, and Clawd hopping. Both start on the still one.
  static let bursts = (0..<8).map { UIImage(named: "burst-\($0)") }
  static let hops = (0..<4).map { UIImage(named: "hop-\($0)") }
  /// The listening wave: calm until there are words, then lively. Loops without a seam.
  static let calmWave = (0..<8).map { UIImage(named: "wave-calm-\($0)") }
  static let liveWave = (0..<8).map { UIImage(named: "wave-live-\($0)") }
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
    case .code: codeMarks[tick / 2 % codeMarks.count]
    }
  }

  @MainActor
  static func view(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    switch s.screen {
    case .home: home(s, act)
    case .listening: listening(s, act)
    case .chat: chat(s, act)
    case .assistant: assistant(s, act)
    case .wrapUp: wrapUp(s, act)
    case .agents: agents(s, act)
    case .code: code(s, act)
    case .destinations: destinations(s, act)
    case .run(let id): s.run(id).map { run($0, act, tick: s.tick, large: s.largeText) } ?? agents(s, act)
    case .approval(let id): s.run(id).map { approval($0, act, tick: s.tick, hint: s.hint, page: s.page) } ?? agents(s, act)
    case .question(let id): s.run(id).map { question($0, act, tick: s.tick) } ?? agents(s, act)
    case .alert: alert(s, act)
    case .help: help(s, act)
    case .reminder: reminder(s, act)
    }
  }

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
    switch codeLang(tool: tool) { case "shell": "Terminal"; case "diff": "Edit"; default: tool?.replacingOccurrences(of: "mcp__", with: "").replacingOccurrences(of: "__", with: " ").replacingOccurrences(of: "_", with: " ") ?? "" }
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
        if i == 0, leadWithKeyFact, p.hasPrefix("**"), let fact = keyFact(p) {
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

  @MainActor
  static func home(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let working = s.runs.filter { $0.feed.isBusy }.count
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        mark(starburst)
        FlexBox(direction: .column, spacing: 2) {
          Text(s.handsFree ? "“Claude, …”" : "Hi, I'm Claude", style: .heading)
          Text(s.demo ? "Demo mode · add your key on the phone"
               : s.handsFree ? "Just say it, or press the action button" : "Press the action button to talk", style: .meta, color: .secondary)
        }.flexShrink(1)
      }
      if let hint = s.hint { Text(hint, style: .meta, color: .secondary) }
      if s.waiting == nil, s.alert != nil {
        nudge(s, act)
      } else if let r = s.waiting ?? s.runs.first(where: { $0.feed.isBusy }) {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          status(r.feed)
          FlexBox(direction: .column, spacing: 2) {
            Text(r.title, style: .body)
            Text(label(r.feed) + (working > 1 ? " · \(working) running" : ""), style: .meta, color: .secondary)
          }.flexShrink(1)
        }
        .padding(14).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.show(screen(for: r)) } }
      }
      tile(.assistant, s.assistant == nil ? "Assistant" : "Assistant is on", s.assistant == nil ? "Think out loud, or bring me to a meeting" : "Back to your board", s.tick) {
        if s.assistant == nil { act.startAssistant() } else { act.show(.assistant) }
      }
      tile(.agents, "Agents", s.agentNames.isEmpty ? "Hand off a job" : s.agentNames.prefix(3).joined(separator: " · "), s.tick) { act.show(.agents) }
      if let code = s.code {
        tile(.code, "Code", code.offline ? "\(code.label) is asleep" : "On \(code.label)", s.tick) { act.show(.code) }
      }
      ButtonGroup(alignment: .start) {
        Button(label: "Talk", iconName: .speechBubble) { Task { @MainActor in act.listen(.command) } }.actionRole(.primary)
        if s.visionEnabled {
          Button(label: "Look", style: .secondary, iconName: .eye) { Task { @MainActor in act.look() } }
        }
      }
    }
  }

  @MainActor
  static func listening(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let said = s.partialTranscript.isEmpty ? "Listening…" : "“\(s.partialTranscript)”"
    return FlexBox(direction: .column, spacing: 18, padding: EdgeInsets(all: 24)) {
      header("Listening", trailing: s.code != nil && s.mode == .code ? s.code?.label : nil, image: mark(for: s.mode, s.tick))
      if s.listenIntent == .look, let photo = s.photo {
        FlexBox(direction: .row, spacing: 16, crossAlignment: .center) {
          Image(image: photo, sizePreset: .fill, cornerRadius: .medium).flexGrow(1)
          FlexBox(direction: .column, spacing: 8) {
            Text(s.listenIntent.prompt, style: .meta, color: .secondary)
            Text(said, style: .heading)
          }.flexGrow(1)
        }
      } else {
        Text(s.listenIntent.prompt, style: .meta, color: .secondary)
        Text(said, style: .heading)
      }
      if let wave = (s.partialTranscript.isEmpty ? calmWave : liveWave)[s.tick % 8] { Image(image: wave, sizePreset: .fill) }
      ButtonGroup(alignment: .start) {
        Button(label: "Cancel", style: .outline, iconName: .x) { Task { @MainActor in act.show(s.assistant == nil ? .home : .assistant) } }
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
    let b = p.board
    // The newest settled things, a few lines at most: this is read at a glance.
    var lines: [(IconName, String)] = []
    lines += b.decisions.suffix(1).map { (.checkmarkCircle, $0) }
    lines += b.todos.suffix(2).map { (.arrowRight, $0.owner.isEmpty ? $0.text : "\($0.owner): \($0.text)") }
    if b.suggestion.isEmpty { lines += b.points.prefix(max(0, 3 - lines.count)).map { (.pencil, $0) } }
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(p.thinking ? "Thinking along" : "Listening", trailing: "\(p.minutes) min", image: mark(for: .assistant, p.thinking ? s.tick : 0))
      Text(b.now.isEmpty ? (b.title.isEmpty ? "I'm with you. Just talk." : b.title) : b.now, style: .heading)
      if b.now.isEmpty, lines.isEmpty { Text("With other people? Let them know you're taking notes.", style: .meta, color: .secondary) }
      for (icon, line) in lines {
        FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
          Icon(name: icon, style: .outline)
          Text(line, style: .body).flexShrink(1)
        }
      }
      if s.waiting != nil || s.alert?.kind == .approval || s.alert?.kind == .question {
        nudge(s, act)
      } else if !b.suggestion.isEmpty {
        FlexBox(direction: .column, spacing: 4) {
          Text("YOU COULD SAY", style: .meta, color: .secondary)
          Text(b.suggestion, style: .body)
        }
        .padding(14).background(.card).alignSelf(.stretch)
      }
      if let problem = p.problem {
        Text("\(problem) I'm still listening.", style: .meta, color: .secondary)
      } else if !p.hearing.isEmpty {
        Text("“\(tail(p.hearing, 60))”", style: .meta, color: .secondary)
      }
      ButtonGroup(alignment: .start) {
        Button(label: "Wrap up", iconName: .checkmark) { Task { @MainActor in act.wrapUp(nil) } }.actionRole(.primary)
        if s.visionEnabled {
          Button(label: "Capture", style: .secondary, iconName: .eye) { Task { @MainActor in act.capture() } }
        }
      }
    }
  }

  /// It's been a while: is anyone still there? Nothing is heard or sent until they say so.
  @MainActor
  static func checkIn(_ p: AssistantPanel, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header("Paused", trailing: "\(p.minutes) min", image: mark(for: .assistant))
      Text("Still going?", style: .heading)
      Text("I've stopped listening for now. Your notes are safe.", style: .body)
      ButtonGroup(alignment: .start) {
        Button(label: "Keep going", iconName: .checkmark) { Task { @MainActor in act.keepGoing() } }.actionRole(.primary)
        Button(label: "Wrap up", style: .secondary) { Task { @MainActor in act.wrapUp(nil) } }
      }
    }
  }

  /// A few things worth trying, picked for what's set up.
  @MainActor
  static func help(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header("Say “Claude,” then…")
      for (icon, line) in helpLines(s) {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          Icon(name: icon, style: .outline)
          Text(line, style: .body).flexShrink(1)
        }
      }
      ButtonGroup(alignment: .start) {
        Button(label: "Talk", iconName: .speechBubble) { Task { @MainActor in act.listen(.command) } }.actionRole(.primary)
        Button(label: "Home", style: .secondary) { Task { @MainActor in act.show(.home) } }
      }
    }
  }

  static func helpLines(_ s: GlassesSnapshot) -> [(IconName, String)] {
    var out: [(IconName, String)] = [(.speechBubble, "what's the weather later?")]
    if s.visionEnabled { out.append((.eye, "what's this plant?")) }
    out.append((.checkmarkCircle, "remind me at five to call Sam"))
    out.append((.pencil, "take notes"))
    out.append((.magicWand, s.agentNames.first.map { "ask \($0) to…" } ?? "make slides about our trip"))
    if s.code != nil { out.append((.code, "fix the login bug")) }
    return Array(out.prefix(5))
  }

  @MainActor
  static func reminder(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let r = s.ringing
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(r?.text.isEmpty == false ? "Reminder" : "Timer")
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
    let pages = paginate(parseMarkdown(p.result ?? ""), budget: 300)
    let page = min(s.page, max(pages.count - 1, 0))
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(p.writing ? "Writing it up" : "Saved to your notes", trailing: pages.count > 1 ? "\(page + 1)/\(pages.count)" : nil,
             image: mark(for: .assistant, p.writing ? s.tick : 0))
      Text(p.board.title.isEmpty ? "Notes" : p.board.title, style: .heading)
      if let problem = p.problem {
        Text(problem, style: .body)
      } else if pages.indices.contains(page) {
        for c in blocks(pages[page], leadWithKeyFact: false) { c }
      }
      if !p.writing {
        if !p.handoffs.isEmpty, p.problem == nil { Text("WHAT NEXT?", style: .meta, color: .secondary) }
        ButtonGroup(alignment: .start) {
          if p.problem != nil {
            Button(label: "Try again", iconName: .twoArrowsClockwise) { Task { @MainActor in act.wrapUp(nil) } }.actionRole(.primary)
          } else {
            for h in p.handoffs.prefix(2) {
              Button(label: name(h), style: .secondary, iconName: h == .agent ? .magicWand : .pencil) { Task { @MainActor in act.wrapUp(h) } }
            }
          }
          Button(label: "Done", style: .outline) { Task { @MainActor in act.show(.home) } }
        }
      }
    }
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
    let pages = paginate(parseMarkdown(feed.text + (writing ? " ▍" : "")), budget: budget(large: s.largeText), fit: s.largeText ? .large : .regular)
    let page = min(s.page, max(pages.count - 1, 0))
    let counter = pages.count > 1 ? "\(page + 1)/\(pages.count)" : (s.demo ? "DEMO" : nil)
    let step = feed.steps.last { $0.status == .running } ?? feed.steps.last
    let sources = feed.sources.prefix(3).map(\.domain).joined(separator: " · ")

    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(feed.phaseLabel, trailing: counter, image: mark(for: .chat, feed.isBusy ? s.tick : 0))
      if let prompt = s.prompt, page == 0 {
        Text("“\(tail(prompt, 70))”", style: .meta, color: .secondary)
      }
      if let error = feed.error {
        FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
          Icon(name: .exclamationTriangle)
          Text(error, style: .body).flexShrink(1)
        }
      } else if feed.text.isEmpty {
        if s.photo != nil, page == 0, let photo = s.photo {
          Image(image: photo, sizePreset: .fill, cornerRadius: .medium)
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
        ButtonGroup(alignment: .start) {
          if feed.error != nil, s.canRetry {
            Button(label: "Try again", iconName: .twoArrowsClockwise) { Task { @MainActor in act.retry() } }.actionRole(.primary)
          } else if page < pages.count - 1 {
            Button(label: "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
          } else {
            Button(label: "Ask again", iconName: .speechBubble) { Task { @MainActor in act.listen(.ask) } }.actionRole(.primary)
          }
          Button(label: s.assistant == nil ? "Home" : "Back", style: .secondary) { Task { @MainActor in act.show(s.assistant == nil ? .home : .assistant) } }
        }
      }
    }
  }

  @MainActor
  static func agents(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header("Agents", trailing: s.agentRuns.isEmpty ? nil : "\(s.agentRuns.filter { $0.feed.isBusy }.count) running", image: clawd)
      if s.agentRuns.isEmpty {
        FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
          mark(clawd)
          FlexBox(direction: .column, spacing: 4) {
            Text("What should we hand off?", style: .heading)
            Text("Give an agent a job and keep going. I'll ping you if it needs you.", style: .meta, color: .secondary)
          }.flexShrink(1)
        }
      } else {
        for r in s.agentRuns.prefix(3) {
          runRow(r, act)
        }
      }
      if let first = s.agentNames.first {
        Text("“Claude, ask \(first) to…”", style: .meta, color: .secondary)
      }
      ButtonGroup(alignment: .start) {
        Button(label: "New task", iconName: .magicWand) { Task { @MainActor in act.listen(.agentTask) } }.actionRole(.primary)
        Button(label: "Home", style: .secondary) { Task { @MainActor in act.show(.home) } }
      }
    }
  }

  @MainActor
  static func runRow(_ r: RunSummary, _ act: GlassesActions) -> any ViewComponent {
    FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
      status(r.feed)
      FlexBox(direction: .column, spacing: 2) {
        Text(r.title, style: .body)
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

  @MainActor
  static func code(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let runs = s.codeRuns
    let pickUp = (s.code?.pickUp ?? []).filter { row in !runs.contains { $0.id == row.id } }
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header("claude", trailing: s.code.map { $0.offline ? "\($0.label), asleep" : $0.label }, image: mark(for: .code, s.tick))
      if s.code?.offline == true {
        FlexBox(direction: .column, spacing: 4) {
          Text("\(s.code?.label ?? "Your computer") isn't answering", style: .heading)
          Text("It may be asleep. Send code somewhere else for now?", style: .meta, color: .secondary)
        }
      } else if runs.isEmpty && pickUp.isEmpty {
        Text("Ship something", style: .heading)
        promptLine("name the project and what to fix")
      }
      for r in runs.prefix(pickUp.isEmpty ? 3 : 2) {
        runRow(r, act)
      }
      if !pickUp.isEmpty {
        Text("PICK UP WHERE YOU LEFT OFF", style: .meta, color: .secondary)
        for row in pickUp.prefix(runs.isEmpty ? 3 : 1) {
          FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
            Icon(name: .code, style: row.live ? .filled : .outline)
            FlexBox(direction: .column, spacing: 2) {
              Text(row.title, style: .body)
              Text(row.detail, style: .meta, color: .secondary)
            }.flexShrink(1)
          }
          .padding(12).background(.card).alignSelf(.stretch)
          .onTap { Task { @MainActor in act.listen(.codePickup(sessionId: row.id)) } }
        }
      }
      ButtonGroup(alignment: .start) {
        if s.code?.offline == true, (s.code?.targets.count ?? 0) > 1 {
          Button(label: "Switch", iconName: .twoArrowsClockwise) { Task { @MainActor in act.show(.destinations) } }.actionRole(.primary)
        } else {
          Button(label: "New task", iconName: .code) { Task { @MainActor in act.listen(.codeTask) } }.actionRole(.primary)
          if (s.code?.targets.count ?? 0) > 1 {
            Button(label: "Switch", style: .secondary, iconName: .twoArrowsClockwise) { Task { @MainActor in act.show(.destinations) } }
          }
        }
        Button(label: "Home", style: .secondary) { Task { @MainActor in act.show(.home) } }
      }
    }
  }

  /// Where should code run? One tap, and it stays there until you switch again.
  @MainActor
  static func destinations(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header("claude", image: mark(for: .code, s.tick))
      Text("Send code to", style: .heading)
      for t in (s.code?.targets ?? []).prefix(4) {
        FlexBox(direction: .row, spacing: 16, crossAlignment: .center) {
          mark(picture(t.kind))
          FlexBox(direction: .column, spacing: 2) {
            Text(t.name, style: .body)
            Text(t.detail, style: .meta, color: .secondary)
          }.flexGrow(1).flexShrink(1)
          if t.active { Icon(name: .checkmark) }
        }
        .padding(12).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.useTarget(t.id) } }
      }
      Text("Or say “Claude, switch to…”", style: .meta, color: .secondary)
      ButtonGroup(alignment: .start) {
        Button(label: "Back", style: .secondary) { Task { @MainActor in act.show(.code) } }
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
      header(a.headline, trailing: a.project, image: mark(for: .code))
      Text(a.title, style: .heading)
      if pages.indices.contains(page) {
        codeCard(pages[page], label: toolName(a.tool), trailing: pages.count > 1 ? "\(page + 1) of \(pages.count)" : nil, shell: isShell(lang))
      } else if !a.text.isEmpty {
        Text(tail(a.text, 220), style: .body)
      }
      if let hint = s.hint { Text(hint, style: .meta, color: .secondary) }
      ButtonGroup(alignment: .start) {
        if a.kind == .approval {
          if last {
            Button(label: "Allow", iconName: .checkmark) { Task { @MainActor in act.alert(a.id, true) } }.actionRole(.primary)
          } else {
            Button(label: "See the rest", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
          }
          Button(label: "Deny", style: .outline, iconName: .x) { Task { @MainActor in act.alert(a.id, false) } }
        } else {
          Button(label: a.kind == .finished ? "Follow up" : "Answer") { Task { @MainActor in act.alert(a.id, nil) } }.actionRole(.primary)
        }
        Button(label: "Later", style: .secondary) { Task { @MainActor in act.show(s.assistant == nil ? .home : .assistant) } }
      }
    }
  }

  @MainActor
  static func run(_ r: RunSummary, _ act: GlassesActions, tick: Int = 0, large: Bool = false) -> FlexBox {
    let feed = r.feed
    let steps = feed.steps.suffix(feed.text.isEmpty ? 3 : 1)
    let report = paginate(parseMarkdown(feed.text), budget: large ? 130 : 260).first ?? []
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header(feed.phaseLabel, trailing: feed.elapsedMs.flatMap { $0 >= 1000 ? "\($0 / 1000)s" : nil }, image: mark(for: r.mode, feed.isBusy ? tick : 0))
      if r.isCode && feed.text.isEmpty { promptLine(r.title) } else { Text(r.title, style: .heading) }
      for st in steps {
        FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
          Icon(name: st.status == .done ? .checkmarkCircle : st.status == .failed ? .x : icon(st.icon),
               style: st.status == .running ? .outline : .filled)
          Text(st.label, style: .body)
          if let d = st.detail { Text(d, style: .meta, color: .secondary).flexShrink(1) }
        }
      }
      if !report.isEmpty {
        FlexBox(direction: .column, spacing: 8) {
          for c in blocks(report, leadWithKeyFact: true, large: large) { c }
        }
      }
      if let error = feed.error { Text(error, style: .body) }
      if let note = feed.note { Text(note, style: .meta, color: .secondary) }
      ButtonGroup(alignment: .start) {
        if feed.isBusy {
          Button(label: "Stop", style: .outline, iconName: .x) { Task { @MainActor in act.stopRun(r.id) } }
        } else {
          Button(label: "Follow up") { Task { @MainActor in act.listen(.followUp(runId: r.id)) } }.actionRole(.primary)
        }
        if feed.needsYou {
          Button(label: "Answer", iconName: .exclamationTriangle) { Task { @MainActor in act.show(screen(for: r)) } }.actionRole(.primary)
        }
        Button(label: r.isCode ? "Code" : "Agents", style: .secondary) { Task { @MainActor in act.show(r.isCode ? .code : .agents) } }
      }
    }
  }

  @MainActor
  static func approval(_ r: RunSummary, _ act: GlassesActions, tick: Int = 0, hint: String? = nil, page: Int = 0) -> FlexBox {
    guard let a = r.feed.approval else { return run(r, act) }
    let lang = codeLang(tool: a.tool), pages = approvalPages(a.code, lang: lang), at = min(page, max(pages.count - 1, 0)), last = at >= pages.count - 1
    return FlexBox(direction: .column, spacing: 16, padding: EdgeInsets(all: 24)) {
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        mark(mark(for: r.mode, tick))
        FlexBox(direction: .column, spacing: 4) {
          Text(r.isCode ? "CLAUDE CODE WANTS TO" : "THE AGENT WANTS TO", style: .meta, color: .secondary)
          Text(a.action, style: .heading)
        }.flexShrink(1)
      }
      if pages.indices.contains(at) {
        codeCard(pages[at], label: toolName(a.tool), trailing: pages.count > 1 ? "\(at + 1) of \(pages.count)" : nil, shell: isShell(lang))
      }
      Text(hint ?? r.title, style: .meta, color: .secondary)
      ButtonGroup(alignment: .start) {
        // Allow only shows up once there's nothing left to read.
        if last {
          Button(label: "Allow", iconName: .checkmark) { Task { @MainActor in act.decide(r.id, a.id, true) } }.actionRole(.primary)
        } else {
          Button(label: "See the rest", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
        }
        Button(label: "Deny", style: .outline, iconName: .x) { Task { @MainActor in act.decide(r.id, a.id, false) } }
      }
    }
  }

  @MainActor
  static func question(_ r: RunSummary, _ act: GlassesActions, tick: Int = 0) -> FlexBox {
    guard let q = r.feed.question else { return run(r, act) }
    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(r.title, image: mark(for: r.mode, tick))
      Text(q.text, style: .heading)
      for o in q.options.prefix(3) {
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          Icon(name: .arrowRight, style: .outline)
          Text(o, style: .body).flexShrink(1)
        }
        .padding(14).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.answer(r.id, q.id, o) } }
      }
      ButtonGroup(alignment: .start) {
        Button(label: "Say it", iconName: .speechBubble) { Task { @MainActor in act.listen(.answer(runId: r.id, questionId: q.id)) } }.actionRole(.primary)
        Button(label: "Later", style: .secondary) { Task { @MainActor in act.show(r.isCode ? .code : .agents) } }
      }
    }
  }
}
