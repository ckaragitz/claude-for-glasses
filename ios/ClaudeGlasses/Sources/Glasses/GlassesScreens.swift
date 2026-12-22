import ClaudeKit
import MWDATDisplay
import UIKit

// The screens drawn on the glasses with Meta's Display DSL.
// Keep this file free of `import SwiftUI`: Text, Image and Button would clash.

enum GlassesScreens {
  static let clawd = UIImage(named: "clawd")
  static let starburst = UIImage(named: "starburst")

  @MainActor
  static func view(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    switch s.screen {
    case .home: home(s, act)
    case .listening: listening(s, act)
    case .chat: chat(s, act)
    case .agents: agents(s, act)
    case .code: code(s, act)
    case .run(let id): s.run(id).map { run($0, act, tick: s.tick) } ?? agents(s, act)
    case .approval(let id): s.run(id).map { approval($0, act) } ?? agents(s, act)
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
    }
  }

  /// "Thinking" → "Thinking·", "Thinking··", "Thinking···" while busy.
  static func busy(_ label: String, _ on: Bool, _ tick: Int) -> String {
    on ? label + String(repeating: "·", count: tick % 4) : label
  }

  /// A little level meter that moves while listening. Plain dots, so it
  /// reads on any font the glasses use.
  static func meter(_ tick: Int, heard: Int) -> String {
    let gain: Double = heard > 0 ? 1 : 0.5
    var parts: [String] = []
    for i in 0..<11 {
      let phase: Double = Double(i) * 0.8 + Double(tick) * 1.3 + Double(heard) * 0.7
      let level: Double = abs(sin(phase)) * gain
      parts.append(level > 0.55 ? "●" : (level > 0.25 ? "•" : "·"))
    }
    return parts.joined(separator: " ")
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

  static func tail(_ s: String, _ n: Int) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard t.count > n else { return t }
    let cut = t.suffix(n)
    return "…" + (cut.split(separator: " ", maxSplits: 1).last.map(String.init) ?? String(cut))
  }

  /// Light Markdown as Display components: key fact as a heading, bullets, code cards.
  static func blocks(_ blocks: [MDBlock], leadWithKeyFact: Bool) -> [any ViewComponent] {
    var out: [any ViewComponent] = []
    for (i, b) in blocks.enumerated() {
      switch b {
      case .paragraph(let p):
        if i == 0, leadWithKeyFact, p.hasPrefix("**"), let fact = keyFact(p) {
          out.append(Text(fact, style: .heading))
          let rest = plainInline(p).dropFirst(fact.count).trimmingCharacters(in: .whitespaces)
          if !rest.isEmpty { out.append(Text(rest, style: .body)) }
        } else {
          out.append(Text(plainInline(p), style: .body))
        }
      case .bullet(let t):
        out.append(FlexBox(direction: .row, spacing: 8) {
          Text("•", style: .body, color: .secondary)
          Text(plainInline(t), style: .body).flexShrink(1)
        })
      case .heading(let t):
        out.append(Text(plainInline(t), style: .heading))
      case .code(let code, let lang):
        out.append(
          FlexBox(direction: .column, spacing: 6) {
            if let lang { Text(lang.uppercased(), style: .meta, color: .secondary) }
            Text(code, style: .body)
          }
          .padding(14).background(.card).alignSelf(.stretch))
      }
    }
    return out
  }

  // MARK: Screens

  @MainActor
  static func home(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 18, padding: EdgeInsets(all: 24)) {
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        mark(clawd)
        FlexBox(direction: .column, spacing: 4) {
          Text("Hi, I'm Claude", style: .heading)
          Text(s.demo ? "Demo mode · add your key on the phone" : "Private · straight to Anthropic", style: .meta, color: .secondary)
        }
      }
      FlexBox(direction: .column, spacing: 8) {
        Text("TRY SAYING", style: .meta, color: .secondary)
        Text("“What's the weather this afternoon?”", style: .body)
        Text(s.visionEnabled ? "Press Look: “What plant is this?”" : "“Research the best carry-on bag”", style: .body)
      }
      .padding(16).background(.card).alignSelf(.stretch)
      .onTap { Task { @MainActor in act.listen(.ask) } }
      if let r = s.runs.first {
        let busy = s.runs.filter { $0.feed.isBusy }.count
        FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
          Icon(name: r.feed.approval != nil ? .exclamationTriangle : busy > 0 ? .twoArrowsClockwise : .checkmarkCircle,
               style: busy > 0 ? .outline : .filled)
          FlexBox(direction: .column, spacing: 2) {
            Text(busy > 0 ? "\(busy) task\(busy == 1 ? "" : "s") working" : (r.isCode ? "Claude Code finished" : "Agent finished"), style: .body)
            Text("\(r.title) · \(r.feed.approval != nil ? "needs your OK" : r.feed.phaseLabel)", style: .meta, color: .secondary)
          }.flexShrink(1)
        }
        .padding(14).background(.card).alignSelf(.stretch)
        .onTap { Task { @MainActor in act.show(r.feed.approval != nil ? .approval(r.id) : .run(r.id)) } }
      }
      ButtonGroup(alignment: .start) {
        Button(label: "Ask", iconName: .speechBubble) { Task { @MainActor in act.listen(.ask) } }.actionRole(.primary)
        if s.visionEnabled {
          Button(label: "Look", style: .secondary, iconName: .eye) { Task { @MainActor in act.look() } }
        }
        Button(label: "Agents", style: .secondary, iconName: .magicWand) { Task { @MainActor in act.show(.agents) } }
        if s.code != nil {
          Button(label: "Code", style: .secondary, iconName: .code) { Task { @MainActor in act.show(.code) } }
        }
      }
    }
  }

  @MainActor
  static func listening(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let said = s.partialTranscript.isEmpty ? "Listening…" : "“\(s.partialTranscript)”"
    return FlexBox(direction: .column, spacing: 18, padding: EdgeInsets(all: 24)) {
      header(busy("Listening", true, s.tick), trailing: "to Claude")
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
      Text(meter(s.tick, heard: s.partialTranscript.count), style: .heading, color: .secondary)
      ButtonGroup(alignment: .start) {
        Button(label: "Cancel", style: .outline, iconName: .x) { Task { @MainActor in act.show(.home) } }
      }
    }
  }

  @MainActor
  static func chat(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let feed = s.chat
    // A blinking cursor while Claude is still writing.
    let writing = feed.phase == .writing && !feed.done
    let pages = paginate(parseMarkdown(feed.text + (writing && s.tick % 2 == 0 ? " ▍" : "")))
    let page = min(s.page, max(pages.count - 1, 0))
    let counter = pages.count > 1 ? "\(page + 1)/\(pages.count)" : (s.demo ? "DEMO" : nil)
    let step = feed.steps.last { $0.status == .running } ?? feed.steps.last
    let sources = feed.sources.prefix(3).map(\.domain).joined(separator: " · ")

    return FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header(busy(feed.phaseLabel, feed.isBusy, s.tick), trailing: counter)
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
        if !feed.thinking.isEmpty {
          Text(tail(feed.thinking, 150), style: .body, color: .secondary)
        }
        if let step {
          FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
            Icon(name: icon(step.icon), style: .outline)
            Text([step.label, step.detail].compactMap { $0 }.joined(separator: " · "), style: .meta).flexShrink(1)
          }
        }
      } else if pages.indices.contains(page) {
        FlexBox(direction: .column, spacing: 10) {
          for c in blocks(pages[page], leadWithKeyFact: page == 0) { c }
        }
      }
      if feed.done || feed.error != nil {
        if page == pages.count - 1 || pages.isEmpty, !sources.isEmpty {
          Text(sources, style: .meta, color: .secondary)
        }
        ButtonGroup(alignment: .start) {
          if page < pages.count - 1 {
            Button(label: "More", iconName: .arrowRight) { Task { @MainActor in act.page(1) } }.actionRole(.primary)
          } else {
            Button(label: "Ask again", iconName: .speechBubble) { Task { @MainActor in act.listen(.ask) } }.actionRole(.primary)
          }
          Button(label: "Home", style: .secondary) { Task { @MainActor in act.show(.home) } }
        }
      }
    }
  }

  @MainActor
  static func agents(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    FlexBox(direction: .column, spacing: 14, padding: EdgeInsets(all: 24)) {
      header("Agents", trailing: s.agentRuns.isEmpty ? nil : "\(s.agentRuns.filter { $0.feed.isBusy }.count) running")
      if s.agentRuns.isEmpty {
        FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
          mark(clawd)
          FlexBox(direction: .column, spacing: 4) {
            Text("No agents yet", style: .heading)
            Text("Give one a task and keep going. I'll ping you if it needs an OK.", style: .meta, color: .secondary)
          }.flexShrink(1)
        }
      } else {
        for r in s.agentRuns.prefix(3) {
          runRow(r, act)
        }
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
      Icon(name: r.feed.approval != nil ? .exclamationTriangle : r.feed.isBusy ? .twoArrowsClockwise : .checkmarkCircle,
           style: r.feed.isBusy ? .outline : .filled)
      FlexBox(direction: .column, spacing: 2) {
        Text(r.title, style: .body)
        Text(r.feed.approval != nil ? "Needs your OK" : r.feed.phaseLabel, style: .meta, color: .secondary)
      }.flexShrink(1)
    }
    .padding(12).background(.card).alignSelf(.stretch)
    .onTap { Task { @MainActor in act.show(r.feed.approval != nil ? .approval(r.id) : .run(r.id)) } }
  }

  @MainActor
  static func code(_ s: GlassesSnapshot, _ act: GlassesActions) -> FlexBox {
    let runs = s.codeRuns
    let pickUp = (s.code?.pickUp ?? []).filter { row in !runs.contains { $0.id == row.id } }
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header("Code", trailing: s.code?.label)
      if runs.isEmpty && pickUp.isEmpty {
        FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
          mark(clawd)
          FlexBox(direction: .column, spacing: 4) {
            Text("Ship something", style: .heading)
            Text("Name the project and what to build or fix. I'll branch, test and open a PR.", style: .meta, color: .secondary)
          }.flexShrink(1)
        }
      }
      for r in runs.prefix(pickUp.isEmpty ? 3 : 2) {
        runRow(r, act)
      }
      if !pickUp.isEmpty {
        Text("PICK UP WHERE YOU LEFT OFF", style: .meta, color: .secondary)
        for row in pickUp.prefix(runs.isEmpty ? 3 : 1) {
          FlexBox(direction: .row, spacing: 12, crossAlignment: .center) {
            Icon(name: .code, style: .outline)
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
        Button(label: "New task", iconName: .code) { Task { @MainActor in act.listen(.codeTask) } }.actionRole(.primary)
        Button(label: "Home", style: .secondary) { Task { @MainActor in act.show(.home) } }
      }
    }
  }

  @MainActor
  static func run(_ r: RunSummary, _ act: GlassesActions, tick: Int = 0) -> FlexBox {
    let feed = r.feed
    let steps = feed.steps.suffix(feed.text.isEmpty ? 3 : 1)
    let report = paginate(parseMarkdown(feed.text), budget: 260).first ?? []
    return FlexBox(direction: .column, spacing: 12, padding: EdgeInsets(all: 24)) {
      header(busy(feed.phaseLabel, feed.isBusy, tick), trailing: feed.elapsedMs.map { "\($0 / 1000)s" }, image: clawd)
      Text(r.title, style: .heading)
      for st in steps {
        FlexBox(direction: .row, spacing: 10, crossAlignment: .center) {
          Icon(name: st.status == .done ? .checkmarkCircle : st.status == .failed ? .x : icon(st.icon),
               style: st.status == .running ? .outline : .filled)
          Text(st.status == .running ? busy(st.label, true, tick) : st.label, style: .body)
          if let d = st.detail { Text(d, style: .meta, color: .secondary).flexShrink(1) }
        }
      }
      if !report.isEmpty {
        FlexBox(direction: .column, spacing: 8) {
          for c in blocks(report, leadWithKeyFact: true) { c }
        }
      }
      if let note = feed.note { Text(note, style: .meta, color: .secondary) }
      ButtonGroup(alignment: .start) {
        if feed.isBusy {
          Button(label: "Stop", style: .outline, iconName: .x) { Task { @MainActor in act.stopRun(r.id) } }
        } else {
          Button(label: "Follow up", iconName: .speechBubble) { Task { @MainActor in act.listen(.followUp(runId: r.id)) } }.actionRole(.primary)
        }
        Button(label: r.isCode ? "Code" : "Agents", style: .secondary) { Task { @MainActor in act.show(r.isCode ? .code : .agents) } }
      }
    }
  }

  @MainActor
  static func approval(_ r: RunSummary, _ act: GlassesActions) -> FlexBox {
    guard let a = r.feed.approval else { return run(r, act) }
    return FlexBox(direction: .column, spacing: 16, padding: EdgeInsets(all: 24)) {
      FlexBox(direction: .row, spacing: 14, crossAlignment: .center) {
        mark(clawd)
        FlexBox(direction: .column, spacing: 4) {
          Text(r.isCode ? "CLAUDE CODE WANTS TO" : "THE AGENT WANTS TO", style: .meta, color: .secondary)
          Text(a.action, style: .heading)
        }.flexShrink(1)
      }
      if let code = a.code {
        FlexBox(direction: .column, spacing: 6) {
          Text(a.tool.lowercased() == "bash" ? "SHELL" : a.tool.uppercased(), style: .meta, color: .secondary)
          Text(code, style: .body)
        }
        .padding(14).background(.card).alignSelf(.stretch)
      }
      Text(r.title, style: .meta, color: .secondary)
      ButtonGroup(alignment: .start) {
        Button(label: "Allow", iconName: .checkmark) { Task { @MainActor in act.decide(r.id, a.id, true) } }.actionRole(.primary)
        Button(label: "Deny", style: .outline, iconName: .x) { Task { @MainActor in act.decide(r.id, a.id, false) } }
      }
    }
  }
}
