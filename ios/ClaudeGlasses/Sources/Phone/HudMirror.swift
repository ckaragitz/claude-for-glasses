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
    .phaseGlow(glow, flash: flash)
    .animation(.spring(duration: 0.45, bounce: 0.15), value: screenKey)
    .onChange(of: snap.partialTranscript) {
      // Each new word from the microphone kicks the waveform.
      voiceEnergy = 1
      withAnimation(.easeOut(duration: 0.9)) { voiceEnergy = 0.25 }
    }
  }

  private var screenKey: String { String(describing: snap.screen) }

  private var glow: GlowStyle {
    switch snap.screen {
    case .listening: .listening
    case .approval: .asking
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
    case .run(let id): if let r = snap.run(id) { run(r) } else { agents }
    case .approval(let id): if let r = snap.run(id) { approval(r) } else { agents }
    }
  }

  private func header(_ label: String, active: Bool, trailing: String? = nil) -> some View {
    HStack(spacing: 8) {
      StarburstView(active: active, size: 18)
      SwiftUI.Text(label).font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
      Spacer()
      if let trailing { SwiftUI.Text(trailing).font(.caption).foregroundStyle(Theme.secondary) }
    }
  }

  private var home: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 14) {
        ClawdView(mood: snap.demo ? .idle : .happy, size: 52)
        VStack(alignment: .leading, spacing: 3) {
          SwiftUI.Text("Hi, I'm Claude").font(Theme.title(24))
          SwiftUI.Text(snap.demo ? "Demo mode" : "Private · straight to Anthropic")
            .font(.footnote).foregroundStyle(Theme.secondary)
        }
      }
      Spacer(minLength: 0)
      HStack(spacing: 10) {
        hudButton("Ask", "bubble.left.fill", primary: true) { act.listen(.ask) }
        if snap.visionEnabled { hudButton("Look", "eye.fill") { act.look() } }
        hudButton("Agents", "wand.and.stars") { act.show(.agents) }
        if snap.code != nil { hudButton("Code", "chevron.left.forwardslash.chevron.right") { act.show(.code) } }
      }
    }
  }

  private var listening: some View {
    VStack(alignment: .leading, spacing: 14) {
      header("Listening", active: true, trailing: "to Claude")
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
      Waveform(level: max(voiceEnergy, snap.partialTranscript.isEmpty ? 0.3 : 0.45)).frame(height: 30)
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
          SwiftUI.Text("No agents yet. Give one a task and keep going.").foregroundStyle(Theme.secondary)
        }
      }
      ForEach(snap.agentRuns.prefix(3)) { runRow($0) }
      Spacer(minLength: 0)
      hudButton("New task", "wand.and.stars", primary: true) { act.listen(.agentTask) }
    }
  }

  private func runRow(_ r: RunSummary) -> some View {
    Button { act.show(r.feed.approval != nil ? .approval(r.id) : .run(r.id)) } label: {
      HStack(spacing: 10) {
        ClawdView(mood: r.feed.mood, size: 26)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(r.title).font(.subheadline.weight(.semibold)).lineLimit(1)
          SwiftUI.Text(r.feed.approval != nil ? "Needs your OK" : r.feed.phaseLabel)
            .font(.caption).foregroundStyle(r.feed.approval != nil ? Theme.accent : Theme.secondary)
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
      header("Code", active: snap.codeRuns.contains { $0.feed.isBusy }, trailing: snap.code?.label)
      if snap.codeRuns.isEmpty && pickUp.isEmpty {
        HStack(spacing: 14) {
          ClawdView(mood: .idle, size: 48)
          SwiftUI.Text("Name the project and what to build or fix.").foregroundStyle(Theme.secondary)
        }
      }
      ForEach(snap.codeRuns.prefix(2)) { runRow($0) }
      if !pickUp.isEmpty {
        SwiftUI.Text("PICK UP WHERE YOU LEFT OFF").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.secondary)
        ForEach(pickUp.prefix(2)) { row in
          Button { act.listen(.codePickup(sessionId: row.id)) } label: {
            HStack(spacing: 10) {
              SwiftUI.Image(systemName: "chevron.left.forwardslash.chevron.right").foregroundStyle(Theme.accent).frame(width: 26)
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
      hudButton("New task", "chevron.left.forwardslash.chevron.right", primary: true) { act.listen(.codeTask) }
    }
  }

  private func run(_ r: RunSummary) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        ClawdView(mood: r.feed.mood, size: 22)
        SwiftUI.Text(r.feed.phaseLabel).font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
        Spacer()
      }
      SwiftUI.Text(r.title).font(Theme.title(20)).lineLimit(2)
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
          ClawdView(mood: .asking, size: 44)
          VStack(alignment: .leading, spacing: 2) {
            SwiftUI.Text(r.isCode ? "CLAUDE CODE WANTS TO" : "THE AGENT WANTS TO").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.secondary)
            SwiftUI.Text(a.action).font(Theme.title(20))
          }
        }
        if let code = a.code {
          SwiftUI.Text(code).font(.system(.callout, design: .monospaced)).foregroundStyle(Theme.accent)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        }
        Spacer(minLength: 0)
        HStack(spacing: 10) {
          hudButton("Allow", "checkmark", primary: true) { act.decide(r.id, a.id, true) }
          hudButton("Deny", "xmark") { act.decide(r.id, a.id, false) }
        }
      }
    }
  }

  private func hudButton(_ title: String, _ icon: String, primary: Bool = false, action: @escaping @MainActor () -> Void) -> some View {
    Button(action: action) {
      Label(title, systemImage: icon)
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14).padding(.vertical, 9)
        .foregroundStyle(primary ? .black : .white)
        .background(primary ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
    }
    .buttonStyle(.plain)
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
          ctx.fill(Path(roundedRect: rect, cornerRadius: w * 0.25), with: .color(Theme.accent.opacity(0.5 + 0.5 * level)))
        }
      }
    }
  }
}
