import ClaudeKit
import SwiftUI

/// A live, phone-sized mirror of what's on the glasses display.
/// The display is additive (black is see-through), so it's drawn as light on dark glass.
struct HudMirror: View {
  var snap: GlassesSnapshot
  var act: GlassesActions

  var body: some View {
    ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: 28, style: .continuous)
        .fill(LinearGradient(colors: [Color(white: 0.09), .black], startPoint: .top, endPoint: .bottom))
      RoundedRectangle(cornerRadius: 28, style: .continuous)
        .strokeBorder(LinearGradient(colors: [Theme.accent.opacity(glow), Theme.hairline], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
      content
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .aspectRatio(1, contentMode: .fit)
    .shadow(color: Theme.accent.opacity(glow * 0.35), radius: 30)
    .animation(.easeInOut(duration: 0.25), value: snap.screen)
  }

  private var glow: Double {
    switch snap.screen {
    case .chat: snap.chat.isBusy ? 0.9 : 0.35
    case .listening: 0.9
    case .approval: 1
    default: 0.25
    }
  }

  @ViewBuilder private var content: some View {
    switch snap.screen {
    case .home: home
    case .listening: listening
    case .chat: chat
    case .agents: agents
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
      }
    }
  }

  private var listening: some View {
    VStack(alignment: .leading, spacing: 14) {
      header("Listening", active: true, trailing: "on-device")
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
      Waveform().frame(height: 26)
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
            }
            if let step = feed.steps.last {
              StepRow(step: step)
            }
          } else {
            MarkdownText(text: feed.text, size: 16)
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
      header("Agents", active: snap.runs.contains { $0.feed.isBusy })
      if snap.runs.isEmpty {
        HStack(spacing: 14) {
          ClawdView(mood: .sleepy, size: 48)
          SwiftUI.Text("No agents yet. Give one a task and keep going.").foregroundStyle(Theme.secondary)
        }
      }
      ForEach(snap.runs.prefix(3)) { r in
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
      Spacer(minLength: 0)
      hudButton("New task", "wand.and.stars", primary: true) { act.listen(.agentTask) }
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
          ForEach(r.feed.steps.suffix(r.feed.text.isEmpty ? 4 : 2)) { StepRow(step: $0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private func approval(_ r: RunSummary) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      if let a = r.feed.approval {
        HStack(spacing: 12) {
          ClawdView(mood: .asking, size: 44)
          VStack(alignment: .leading, spacing: 2) {
            SwiftUI.Text("THE AGENT WANTS TO").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.secondary)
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
        case .failed: SwiftUI.Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
      }
      .frame(width: 16)
      SwiftUI.Text(step.label).font(.subheadline)
      if let d = step.detail {
        SwiftUI.Text(d).font(.system(.caption, design: .monospaced)).foregroundStyle(Theme.accent.opacity(0.85)).lineLimit(1)
      }
    }
  }
}

/// A gentle live waveform while listening.
struct Waveform: View {
  var body: some View {
    TimelineView(.animation) { t in
      Canvas { ctx, size in
        let bars = 28
        let w = size.width / CGFloat(bars)
        let time = t.date.timeIntervalSinceReferenceDate
        for i in 0..<bars {
          let phase = Double(i) * 0.45 + time * 5
          let h = (0.25 + 0.75 * abs(sin(phase) * cos(phase * 0.37))) * size.height
          let rect = CGRect(x: CGFloat(i) * w + w * 0.25, y: (size.height - h) / 2, width: w * 0.5, height: h)
          ctx.fill(Path(roundedRect: rect, cornerRadius: w * 0.25), with: .color(Theme.accent.opacity(0.85)))
        }
      }
    }
  }
}
