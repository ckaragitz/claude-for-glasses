import ClaudeKit
import SwiftUI

enum Theme {
  static let accent = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
  static let background = Color(red: 0.055, green: 0.051, blue: 0.047)
  static let surface = Color(red: 0.10, green: 0.094, blue: 0.086)
  static let raised = Color(red: 0.14, green: 0.13, blue: 0.12)
  static let hairline = Color.white.opacity(0.08)
  static let secondary = Color.white.opacity(0.6)

  static func title(_ size: CGFloat = 28) -> Font { .system(size: size, weight: .semibold, design: .serif) }
}

/// Clawd, the pixel crab, with a little life in him.
struct ClawdView: View {
  enum Mood { case idle, working, asking, happy, sleepy }
  var mood: Mood = .idle
  var size: CGFloat = 56
  @State private var up = false

  var body: some View {
    SwiftUI.Image("clawd")
      .resizable()
      .interpolation(.none)
      .aspectRatio(contentMode: .fit)
      .frame(width: size, height: size)
      .offset(y: up ? -size * 0.06 : 0)
      .rotationEffect(.degrees(mood == .asking ? (up ? -6 : 6) : 0))
      .opacity(mood == .sleepy ? 0.55 : 1)
      .animation(animation, value: up)
      .onAppear { up = true }
      .accessibilityLabel("Clawd")
  }

  private var animation: Animation? {
    switch mood {
    case .idle: .easeInOut(duration: 1.4).repeatForever()
    case .working: .easeInOut(duration: 0.28).repeatForever()
    case .asking: .easeInOut(duration: 0.5).repeatForever()
    case .happy: .spring(duration: 0.4, bounce: 0.6).repeatForever()
    case .sleepy: .easeInOut(duration: 2.6).repeatForever()
    }
  }
}

/// The Claude starburst; it turns while Claude is working.
struct StarburstView: View {
  var active = false
  var size: CGFloat = 22
  @State private var turn = 0.0

  var body: some View {
    SwiftUI.Image("starburst")
      .resizable()
      .aspectRatio(contentMode: .fit)
      .frame(width: size, height: size)
      .rotationEffect(.degrees(turn))
      .scaleEffect(active ? 1.0 : 0.92)
      .onChange(of: active, initial: true) { _, on in
        if on {
          withAnimation(.linear(duration: 6).repeatForever(autoreverses: false)) { turn = 360 }
        } else {
          withAnimation(.easeOut(duration: 0.4)) { turn = 0 }
        }
      }
      .accessibilityHidden(true)
  }
}

extension Feed {
  var mood: ClawdView.Mood {
    if approval != nil { return .asking }
    if done { return .happy }
    return isBusy ? .working : .idle
  }
}

/// Light Markdown rendered for the phone: bold key fact, bullets, code cards.
struct MarkdownText: View {
  var text: String
  var size: CGFloat = 17

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(Array(parseMarkdown(text).enumerated()), id: \.offset) { _, block in
        switch block {
        case .paragraph(let p):
          inline(p)
        case .bullet(let b):
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(Theme.accent).frame(width: 5, height: 5).offset(y: -3)
            inline(b)
          }
        case .heading(let h):
          SwiftUI.Text(h).font(Theme.title(size + 3))
        case .code(let code, let lang):
          VStack(alignment: .leading, spacing: 6) {
            if let lang {
              SwiftUI.Text(lang.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(Theme.accent).tracking(1)
            }
            SwiftUI.Text(code).font(.system(size: size - 2, design: .monospaced)).textSelection(.enabled)
          }
          .padding(12)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
      }
    }
  }

  private func inline(_ s: String) -> some View {
    var attributed = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(s)
    for run in attributed.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
      attributed[run.range].foregroundColor = Theme.accent
    }
    for run in attributed.runs where run.inlinePresentationIntent?.contains(.code) == true {
      attributed[run.range].font = .system(size: size - 1, design: .monospaced)
    }
    return SwiftUI.Text(attributed).font(.system(size: size)).fixedSize(horizontal: false, vertical: true)
  }
}

struct Pill: View {
  var text: String
  var color: Color = Theme.secondary
  var dot: Color?
  var body: some View {
    HStack(spacing: 6) {
      if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
      SwiftUI.Text(text).font(.caption.weight(.semibold))
    }
    .foregroundStyle(color)
    .padding(.horizontal, 10).padding(.vertical, 5)
    .background(Theme.raised, in: Capsule())
  }
}
