import ClaudeKit
import SwiftUI

/// A live, phone-sized mirror of what's on the glasses display.
/// The display is additive (black is see-through), so it's drawn as light on dark glass.
struct HudMirror: View {
  var snap: GlassesSnapshot
  var act: GlassesActions
  /// Bumped when an answer lands, to flash the ring.
  var flash: Int = 0
  @State private var voiceEnergy = 0.0

  var body: some View {
    ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: 28, style: .continuous)
        .fill(LinearGradient(colors: [Color(white: 0.09), .black], startPoint: .top, endPoint: .bottom))
      content
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .id(screenKey)
        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.97)).combined(with: .offset(y: 8)),
                                removal: .opacity))
    }
    .aspectRatio(1, contentMode: .fit)
    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    .phaseGlow(glow, flash: flash, tint: tint)
    .animation(.spring(duration: 0.45, bounce: 0.15), value: screenKey)
    .onChange(of: snap.partialTranscript) {
      // Each new word from the microphone kicks the waveform.
      voiceEnergy = 1
      withAnimation(.easeOut(duration: 0.9)) { voiceEnergy = 0.25 }
    }
  }

  private var tint: Color { Theme.color(snap.mode) }

  private var screenKey: String { String(describing: snap.screen) }

  private var glow: GlowStyle {
    switch snap.screen {
    case .listening: .listening
    case .approval, .question, .alert, .reminder: .asking
    case .assistant: snap.assistant?.thinking == true ? .thinking : GlowStyle(intensity: 0.6, speed: 0, breathe: true)
    case .wrapUp: snap.assistant?.writing == true ? .writing : .idle
    case .chat: .for(snap.chat)
    case .run(let id): snap.run(id).map { .for($0.feed) } ?? .idle
    default: .idle
    }
  }

  @ViewBuilder private var content: some View {
    switch snap.screen {
    case .home: home
    case .listening: listening
    case .chat: chat
    case .agents: agents
    case .code: code
    case .assistant: assistant
    case .wrapUp: wrapUp
    case .destinations: destinations
    case .alert: alertCard
    case .help: help
    case .reminder: reminder
    case .question(let id): if let r = snap.run(id) { question(r) } else { agents }
    case .run(let id): if let r = snap.run(id) { run(r) } else { agents }
    case .approval(let id): if let r = snap.run(id) { approval(r) } else { agents }
    }
  }

  private func header(_ label: String, active: Bool, trailing: String? = nil, mood: ClawdView.Mood? = nil) -> some View {
    HStack(spacing: 8) {
      ModeMark(mode: snap.mode, active: active, size: snap.mode == .chat ? 18 : 26, mood: mood)
      SwiftUI.Text(label).font(snap.mode == .code ? .system(.subheadline, design: .monospaced).weight(.semibold) : .subheadline.weight(.medium))
        .foregroundStyle(tint)
      Spacer()
      if let trailing { SwiftUI.Text(trailing).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1) }
    }
  }

  private var home: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 14) {
        StarburstView(active: snap.handsFree, size: 40)
        VStack(alignment: .leading, spacing: 3) {
          SwiftUI.Text(snap.handsFree ? "“Claude, …”" : "Hi, I'm Claude").font(Theme.title(24))
          SwiftUI.Text(snap.hint ?? (snap.demo ? "Demo mode" : snap.handsFree ? "Just say it" : "Press the action button to talk"))
            .font(.footnote).foregroundStyle(Theme.secondary)
        }
      }
      if snap.waiting != nil || snap.alert != nil { nudge }
      Spacer(minLength: 0)
      HStack(spacing: 10) {
        tile(.assistant, "Assistant") { if snap.assistant == nil { act.startAssistant() } else { act.show(.assistant) } }
        tile(.agents, "Agents") { act.show(.agents) }
        if snap.code != nil { tile(.code, "Code") { act.show(.code) } }
      }
      HStack(spacing: 10) {
        hudButton("Talk", "waveform", primary: true) { act.listen(.command) }
        if snap.visionEnabled { hudButton("Look", "eye.fill") { act.look() } }
      }
    }
  }

  private func tile(_ mode: Mode, _ name: String, action: @escaping @MainActor () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 8) {
        ModeMark(mode: mode, size: 34)
        SwiftUI.Text(name).font(.caption.weight(.semibold))
      }
      .frame(maxWidth: .infinity).padding(.vertical, 12)
      .background(Theme.color(mode).opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.color(mode).opacity(0.25)))
    }
    .buttonStyle(.plain)
  }

  /// Something is waiting, without covering what's on screen.
  private var nudge: some View {
    let run = snap.waiting
    return Button { act.show(run.map(GlassesScreens.screen(for:)) ?? .alert) } label: {
      HStack(spacing: 10) {
        SwiftUI.Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.accent)
        VStack(alignment: .leading, spacing: 1) {
          SwiftUI.Text(run.map { GlassesScreens.label($0.feed) } ?? snap.alert?.headline ?? "").font(.subheadline.weight(.semibold))
          SwiftUI.Text(run?.title ?? snap.alert?.title ?? "").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
        }
        Spacer()
      }
      .padding(10).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain)
  }

  private var listening: some View {
    VStack(alignment: .leading, spacing: 14) {
      header("Listening", active: true, trailing: snap.mode == .code ? snap.code?.label : nil)
      HStack(alignment: .top, spacing: 14) {
        if snap.listenIntent == .look, let photo = snap.photo {
          SwiftUI.Image(uiImage: photo).resizable().scaledToFill()
            .frame(width: 110, height: 110).clipShape(RoundedRectangle(cornerRadius: 14))
        }
        VStack(alignment: .leading, spacing: 8) {
          SwiftUI.Text(snap.listenIntent.prompt).font(.footnote).foregroundStyle(Theme.secondary)
          SwiftUI.Text(snap.partialTranscript.isEmpty ? "Listening…" : "“\(snap.partialTranscript)”")
            .font(Theme.title(22))
        }
      }
      Spacer(minLength: 0)
      Waveform(level: max(voiceEnergy, snap.partialTranscript.isEmpty ? 0.3 : 0.45), tint: tint).frame(height: 30)
    }
  }

  private var help: some View {
    VStack(alignment: .leading, spacing: 12) {
      header("Say “Claude,” then…", active: false)
      ForEach(GlassesScreens.helpLines(snap).map(\.1), id: \.self) { SwiftUI.Text($0).font(.callout.weight(.medium)) }
      Spacer(minLength: 0)
      hudButton("Talk", "waveform", primary: true) { act.listen(.command) }
    }
  }

  private var reminder: some View {
    VStack(alignment: .leading, spacing: 14) {
      header(snap.ringing?.text.isEmpty == false ? "Reminder" : "Timer", active: true)
      SwiftUI.Text(snap.ringing?.title ?? "").font(Theme.title(26))
      Spacer(minLength: 0)
      HStack(spacing: 10) {
        hudButton("Done", "checkmark", primary: true) { act.reminder(false) }
        hudButton("10 more minutes", "clock") { act.reminder(true) }
      }
    }
  }

  // MARK: Assistant

  @ViewBuilder private var assistant: some View {
    if snap.assistant?.checkingIn == true {
      VStack(alignment: .leading, spacing: 14) {
        header("Paused", active: false, trailing: "\(snap.assistant?.minutes ?? 0)m")
        SwiftUI.Text("Still going?").font(Theme.title(26))
        SwiftUI.Text("I've stopped listening for now. Your notes are safe.").foregroundStyle(Theme.secondary)
        Spacer(minLength: 0)
        HStack(spacing: 10) {
          hudButton("Keep going", "checkmark", primary: true) { act.keepGoing() }
          hudButton("Wrap up", "note.text") { act.wrapUp(nil) }
        }
      }
    } else { board }
  }

  private var board: some View {
    let p = snap.assistant ?? AssistantPanel()
    let b = p.board
    return VStack(alignment: .leading, spacing: 11) {
      header(p.thinking ? "Thinking along" : "Listening", active: p.thinking, trailing: "● \(p.minutes)m")
      SwiftUI.Text(b.now.isEmpty ? (b.title.isEmpty ? "I'm with you. Just talk." : b.title) : b.now).font(Theme.title(21)).contentTransition(.opacity)
      ForEach(b.decisions.suffix(1), id: \.self) { line("checkmark.circle.fill", $0) }
      ForEach(Array(b.todos.suffix(2).enumerated()), id: \.offset) { _, t in line("arrow.right.circle", t.owner.isEmpty ? t.text : "\(t.owner): \(t.text)") }
      if b.suggestion.isEmpty { ForEach(b.points.prefix(3), id: \.self) { line("circle.fill", $0) } }
      if snap.waiting != nil || snap.alert?.kind == .approval || snap.alert?.kind == .question {
        nudge
      } else if !b.suggestion.isEmpty {
        VStack(alignment: .leading, spacing: 4) {
          SwiftUI.Text("YOU COULD SAY").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(tint)
          SwiftUI.Text(b.suggestion).font(.callout.weight(.medium))
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        .transition(.scale(scale: 0.95).combined(with: .opacity))
      }
      Spacer(minLength: 0)
      if let problem = p.problem {
        SwiftUI.Text("\(problem) What's said is kept.").font(.caption).foregroundStyle(.orange)
      } else if !p.hearing.isEmpty {
        SwiftUI.Text("“\(p.hearing)”").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
      }
      HStack(spacing: 10) {
        hudButton("Wrap up", "checkmark", primary: true) { act.wrapUp(nil) }
        if snap.visionEnabled { hudButton("Capture", "camera.fill") { act.capture() } }
      }
    }
    .animation(.spring(duration: 0.45), value: b)
  }

  private func line(_ icon: String, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      SwiftUI.Image(systemName: icon).font(.caption2).foregroundStyle(tint).frame(width: 16)
      SwiftUI.Text(text).font(.subheadline)
    }
    .transition(.move(edge: .bottom).combined(with: .opacity))
  }

  private var wrapUp: some View {
    let p = snap.assistant ?? AssistantPanel()
    return VStack(alignment: .leading, spacing: 12) {
      header(p.writing ? "Writing it up" : "Saved to your notes", active: p.writing)
      SwiftUI.Text(p.board.title.isEmpty ? "Notes" : p.board.title).font(Theme.title(21))
      if let problem = p.problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
      ScrollView(showsIndicators: false) {
        MarkdownText(text: p.result ?? "", size: 14).frame(maxWidth: .infinity, alignment: .leading)
      }
      if !p.writing {
        HStack(spacing: 8) {
          if p.result == nil {
            hudButton("Try again", "arrow.clockwise", primary: true) { act.wrapUp(nil) }
          } else {
            ForEach(p.handoffs, id: \.self) { h in
              hudButton(GlassesScreens.name(h), h == .slides ? "rectangle.on.rectangle" : "doc.text") { act.wrapUp(h) }
            }
          }
          hudButton("Done", "checkmark") { act.show(.home) }
        }
      }
    }
  }

  private var chat: some View {
    let feed = snap.chat
    return VStack(alignment: .leading, spacing: 12) {
      header(feed.phaseLabel, active: feed.isBusy, trailing: snap.demo ? "DEMO" : nil)
      if let prompt = snap.prompt {
        SwiftUI.Text("“\(prompt)”").font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
      }
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 12) {
          if let error = feed.error {
            Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            if snap.canRetry { hudButton("Try again", "arrow.clockwise", primary: true) { act.retry() } }
          } else if feed.text.isEmpty {
            if let photo = snap.photo {
              SwiftUI.Image(uiImage: photo).resizable().scaledToFill()
                .frame(height: 120).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 14))
            }
            if !feed.thinking.isEmpty {
              SwiftUI.Text(feed.thinking).font(.callout.italic()).foregroundStyle(Theme.secondary).lineLimit(4)
                .shimmer(feed.isBusy)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.3), value: feed.thinking)
            }
            if let step = feed.steps.last {
              StepRow(step: step).transition(.move(edge: .leading).combined(with: .opacity))
            }
          } else {
            StreamingText(text: feed.text, writing: feed.phase == .writing && !feed.done, size: 16)
            if !feed.sources.isEmpty {
              SwiftUI.Text(feed.sources.prefix(3).map(\.domain).joined(separator: " · "))
                .font(.caption).foregroundStyle(Theme.secondary)
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private var agents: some View {
    VStack(alignment: .leading, spacing: 12) {
      header("Agents", active: snap.agentRuns.contains { $0.feed.isBusy })
      if snap.agentRuns.isEmpty {
        HStack(spacing: 14) {
          ClawdView(mood: .sleepy, size: 48)
          SwiftUI.Text("Hand off a job and keep going.").foregroundStyle(Theme.secondary)
        }
      }
      ForEach(snap.agentRuns.prefix(3)) { runRow($0) }
      Spacer(minLength: 0)
      hudButton("New task", "wand.and.stars", primary: true) { act.listen(.agentTask) }
    }
  }

  private func runRow(_ r: RunSummary) -> some View {
    Button { act.show(GlassesScreens.screen(for: r)) } label: {
      HStack(spacing: 10) {
        ModeMark(mode: r.mode, active: r.feed.isBusy, size: 26, mood: r.feed.mood)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(r.title).font(.subheadline.weight(.semibold)).lineLimit(1)
          SwiftUI.Text(GlassesScreens.label(r.feed))
            .font(.caption).foregroundStyle(r.feed.needsYou ? Theme.accent : Theme.secondary)
        }
        Spacer()
      }
      .padding(10)
      .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain)
  }

  private var code: some View {
    let pickUp = (snap.code?.pickUp ?? []).filter { row in !snap.codeRuns.contains { $0.id == row.id } }
    return VStack(alignment: .leading, spacing: 10) {
      header("claude", active: snap.codeRuns.contains { $0.feed.isBusy }, trailing: snap.code.map { "\($0.offline ? "○" : "●") \($0.label)" })
      if snap.code?.offline == true {
        SwiftUI.Text("\(snap.code?.label ?? "Your computer") isn't answering").font(Theme.title(20))
        SwiftUI.Text("It may be asleep. Send code somewhere else for now?").font(.footnote).foregroundStyle(Theme.secondary)
      } else if snap.codeRuns.isEmpty && pickUp.isEmpty {
        PromptLine(text: "name the project and what to fix", cursor: true).foregroundStyle(Theme.secondary)
      }
      ForEach(snap.codeRuns.prefix(2)) { runRow($0) }
      if !pickUp.isEmpty {
        SwiftUI.Text("PICK UP WHERE YOU LEFT OFF").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.secondary)
        ForEach(pickUp.prefix(2)) { row in
          Button { act.listen(.codePickup(sessionId: row.id)) } label: {
            HStack(spacing: 10) {
              SwiftUI.Image(systemName: row.live ? "terminal.fill" : "terminal").foregroundStyle(tint).frame(width: 26)
              VStack(alignment: .leading, spacing: 2) {
                SwiftUI.Text(row.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                SwiftUI.Text(row.detail).font(.caption).foregroundStyle(Theme.secondary)
              }
              Spacer()
            }
            .padding(10)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
          }
          .buttonStyle(.plain)
        }
      }
      Spacer(minLength: 0)
      HStack(spacing: 10) {
        if snap.code?.offline != true { hudButton("New task", "terminal", primary: true) { act.listen(.codeTask) } }
        if (snap.code?.targets.count ?? 0) > 1 {
          hudButton("Switch", "arrow.triangle.2.circlepath", primary: snap.code?.offline == true) { act.show(.destinations) }
        }
      }
    }
  }

  private var destinations: some View {
    VStack(alignment: .leading, spacing: 10) {
      header("claude", active: false)
      SwiftUI.Text("Send code to").font(Theme.title(21))
      ForEach(snap.code?.targets ?? []) { t in
        Button { act.useTarget(t.id) } label: {
          HStack(spacing: 10) {
            if let picture = GlassesScreens.picture(t.kind) { SwiftUI.Image(uiImage: picture).resizable().scaledToFit().frame(width: 30, height: 30) }
            VStack(alignment: .leading, spacing: 1) {
              SwiftUI.Text(t.name).font(.subheadline.weight(.semibold))
              SwiftUI.Text(t.detail).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            Spacer()
            if t.active { SwiftUI.Image(systemName: "checkmark.circle.fill").foregroundStyle(tint).accessibilityLabel("In use") }
          }
          .padding(10).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
      }
      Spacer(minLength: 0)
    }
  }

  @ViewBuilder private var alertCard: some View {
    if let a = snap.alert {
      VStack(alignment: .leading, spacing: 12) {
        header(a.headline, active: true, trailing: a.project)
        SwiftUI.Text(a.title).font(Theme.title(20)).lineLimit(2)
        if a.kind == .approval { exact(a.text) } else {
          PromptLine(text: a.text)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
          Spacer(minLength: 0)
        }
        if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
        HStack(spacing: 10) {
          if a.kind == .approval {
            hudButton("Allow", "checkmark", primary: true) { act.alert(a.id, true) }
            hudButton("Deny", "xmark") { act.alert(a.id, false) }
          } else {
            hudButton(a.kind == .finished ? "Follow up" : "Answer", "waveform", primary: true) { act.alert(a.id, nil) }
          }
          hudButton("Later", "clock") { act.show(.home) }
        }
      }
    } else { home }
  }

  @ViewBuilder private func question(_ r: RunSummary) -> some View {
    if let q = r.feed.question {
      VStack(alignment: .leading, spacing: 12) {
        header(r.title, active: true, mood: .asking)
        SwiftUI.Text(q.text).font(Theme.title(20))
        ForEach(q.options.prefix(3), id: \.self) { o in
          Button { act.answer(r.id, q.id, o) } label: {
            SwiftUI.Text(o).font(.subheadline.weight(.semibold)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
              .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
          }
          .buttonStyle(.plain)
        }
        Spacer(minLength: 0)
        hudButton("Say it", "waveform", primary: true) { act.listen(.answer(runId: r.id, questionId: q.id)) }
      }
    } else { run(r) }
  }

  private func run(_ r: RunSummary) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        ModeMark(mode: r.mode, active: r.feed.isBusy, size: 24, mood: r.feed.mood)
        SwiftUI.Text(r.feed.phaseLabel).font(.subheadline.weight(.medium)).foregroundStyle(tint)
        Spacer()
      }
      if r.isCode { PromptLine(text: r.title) } else { SwiftUI.Text(r.title).font(Theme.title(20)).lineLimit(2) }
      ScrollView(showsIndicators: false) {
        VStack(alignment: .leading, spacing: 8) {
          if !r.feed.text.isEmpty { MarkdownText(text: r.feed.text, size: 15) }
          ForEach(r.feed.steps.suffix(r.feed.text.isEmpty ? 4 : 2)) {
            StepRow(step: $0).transition(.move(edge: .bottom).combined(with: .opacity))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(duration: 0.4), value: r.feed.steps.count)
      }
    }
  }

  private func approval(_ r: RunSummary) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      if let a = r.feed.approval {
        HStack(spacing: 12) {
          ModeMark(mode: r.mode, active: true, size: 44, mood: .asking)
          VStack(alignment: .leading, spacing: 2) {
            SwiftUI.Text(r.isCode ? "CLAUDE CODE WANTS TO" : "THE AGENT WANTS TO").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.secondary)
            SwiftUI.Text(a.action).font(Theme.title(20))
          }
        }
        if let code = a.code { exact(code) } else { Spacer(minLength: 0) }
        if let hint = snap.hint { SwiftUI.Text(hint).font(.footnote).foregroundStyle(Theme.secondary) }
        HStack(spacing: 10) {
          hudButton("Allow", "checkmark", primary: true) { act.decide(r.id, a.id, true) }
          hudButton("Deny", "xmark") { act.decide(r.id, a.id, false) }
        }
      }
    }
  }

  /// All of what's being approved. There's room to scroll here, so nothing is on another page.
  private func exact(_ code: String) -> some View {
    ScrollView {
      SwiftUI.Text(code).font(.system(.callout, design: .monospaced)).foregroundStyle(tint).textSelection(.enabled)
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
  }

  private func hudButton(_ title: String, _ icon: String, primary: Bool = false, action: @escaping @MainActor () -> Void) -> some View {
    Button(action: action) {
      Label(title, systemImage: icon)
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14).padding(.vertical, 9)
        .foregroundStyle(primary ? .black : .white)
        .background(primary ? AnyShapeStyle(tint) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
    }
    .buttonStyle(.plain)
  }
}

/// A line at a terminal prompt: `> fix the intro stutter█`
struct PromptLine: View {
  var text: String
  var cursor = false
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      SwiftUI.Text(">").foregroundStyle(Theme.green)
      SwiftUI.Text(text).lineLimit(4)
      if cursor {
        TimelineView(.periodic(from: .now, by: 0.53)) { ctx in
          Rectangle().fill(Theme.green).frame(width: 8, height: 15)
            .opacity(Int(ctx.date.timeIntervalSinceReferenceDate / 0.53) % 2 == 0 ? 1 : 0)
        }
      }
    }
    .font(.system(.subheadline, design: .monospaced))
  }
}

struct StepRow: View {
  var step: Step
  var body: some View {
    HStack(spacing: 8) {
      Group {
        switch step.status {
        case .running: ProgressView().controlSize(.mini).tint(Theme.accent)
        case .done: SwiftUI.Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            .transition(.scale(scale: 0.3).combined(with: .opacity))
        case .failed: SwiftUI.Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
      }
      .frame(width: 16)
      .animation(.spring(duration: 0.35, bounce: 0.5), value: step.status)
      SwiftUI.Text(step.label).font(.subheadline)
      if let d = step.detail {
        SwiftUI.Text(d).font(.system(.caption, design: .monospaced)).foregroundStyle(Theme.accent.opacity(0.85)).lineLimit(1)
      }
    }
  }
}

/// A live waveform while listening; `level` (0…1) rises as words come in.
struct Waveform: View {
  var level: Double = 0.4
  var tint: Color = Theme.accent
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(paused: reduceMotion)) { t in
      Canvas { ctx, size in
        let bars = 32
        let w = size.width / CGFloat(bars)
        let time = t.date.timeIntervalSinceReferenceDate
        for i in 0..<bars {
          let x = Double(i) / Double(bars - 1)
          let envelope = sin(x * .pi)                       // taller in the middle
          let wave = abs(sin(Double(i) * 0.55 + time * 6) * cos(Double(i) * 0.21 - time * 2.3))
          let h = max(0.08, (0.15 + 0.85 * wave) * envelope * level) * size.height
          let rect = CGRect(x: CGFloat(i) * w + w * 0.25, y: (size.height - h) / 2, width: w * 0.5, height: h)
          ctx.fill(Path(roundedRect: rect, cornerRadius: w * 0.25), with: .color(tint.opacity(0.5 + 0.5 * level)))
        }
      }
    }
  }
}
