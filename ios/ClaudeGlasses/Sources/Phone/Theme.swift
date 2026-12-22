import ClaudeKit
import SwiftUI

enum Theme {
  static let accent = Color(red: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255)
  static let background = Color(red: 0.055, green: 0.051, blue: 0.047)
  static let surface = Color(red: 0.10, green: 0.094, blue: 0.086)
  static let raised = Color(red: 0.14, green: 0.13, blue: 0.12)
  static let hairline = Color.white.opacity(0.08)
  static let secondary = Color.white.opacity(0.6)

  static let sky = Color(red: 0x6A / 255, green: 0x9B / 255, blue: 0xCC / 255)
  static let green = Color(red: 0xA6 / 255, green: 0xC6 / 255, blue: 0x86 / 255)
  static let ice = Color(red: 0xBF / 255, green: 0xD4 / 255, blue: 0xE8 / 255)

  /// Each mode has its own light: orange for Claude, sky for agents, terminal green for code, ice for Assistant.
  static func color(_ mode: Mode) -> Color {
    switch mode {
    case .chat: accent
    case .assistant: ice
    case .agents: sky
    case .code: green
    }
  }

  /// Grows with the iPhone's text size.
  static func title(_ size: CGFloat = 28) -> Font {
    .system(size: UIFontMetrics(forTextStyle: .title2).scaledValue(for: size), weight: .semibold, design: .serif)
  }
}

/// How far something has turned. It adds up as time passes, so a change of speed never makes it jump.
@MainActor
final class Turning {
  private var last: Date?
  private var value = 0.0
  func to(_ now: Date, rate: Double) -> Double {
    if let last { value += min(max(now.timeIntervalSince(last), 0), 0.1) * rate }
    last = now
    return value
  }
}

extension View {
  /// Room for a fingertip around a small icon.
  func hitTarget() -> some View { frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }

  /// The return key sends. A field that grows with its text would add a line instead.
  func sends(_ text: Binding<String>, _ send: @escaping () -> Void) -> some View {
    onChange(of: text.wrappedValue) { old, new in
      // One new line and nothing else is the return key. Pasting several lines still works.
      guard new.count == old.count + 1, new.filter(\.isNewline).count == old.filter(\.isNewline).count + 1 else { return }
      text.wrappedValue = old
      if !old.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { send() }
    }
  }
}

/// Clawd, the pixel crab. His poses are stepped at a low frame rate on purpose, like a sprite.
struct ClawdView: View {
  enum Mood { case idle, working, asking, happy, sleepy }
  var mood: Mood = .idle
  var size: CGFloat = 56
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 12, paused: reduceMotion)) { ctx in
      let p = Pose.at(ctx.date.timeIntervalSinceReferenceDate, mood)
      SwiftUI.Image("clawd")
        .resizable()
        .interpolation(.none)
        .aspectRatio(contentMode: .fit)
        .frame(width: size, height: size)
        .scaleEffect(x: p.sx, y: p.sy, anchor: .bottom)
        .rotationEffect(.degrees(p.r), anchor: .bottom)
        .offset(x: p.x * size, y: p.y * size)
        .opacity(mood == .sleepy ? 0.6 : 1)
        .overlay(alignment: .topTrailing) {
          if mood == .sleepy { Zzz(t: ctx.date.timeIntervalSinceReferenceDate, size: size) }
        }
    }
    .accessibilityHidden(true)
  }

  struct Pose {
    var x = 0.0, y = 0.0, r = 0.0, sx = 1.0, sy = 1.0

    /// Snap a value to a few levels so motion reads as pixel steps.
    static func steps(_ v: Double, _ n: Double) -> Double { (v * n).rounded() / n }

    static func at(_ t: Double, _ mood: Mood) -> Pose {
      switch mood {
      case .idle:
        return Pose(y: -0.04 * steps((sin(t * 2.2) + 1) / 2, 2))
      case .working:
        // Scuttle side to side with little steps.
        let beat = Int(t * 8) % 4
        return Pose(x: [-0.06, 0, 0.06, 0][beat], y: beat % 2 == 0 ? -0.03 : 0)
      case .asking:
        return Pose(r: [-9, 0, 9, 0][Int(t * 3) % 4])
      case .happy:
        let phase = (t * 1.5).truncatingRemainder(dividingBy: 1)
        let landing = phase < 0.1
        return Pose(y: -0.28 * steps(sin(phase * .pi), 5), sx: landing ? 1.12 : 1, sy: landing ? 0.86 : 1)
      case .sleepy:
        return Pose(y: 0.03 * steps((sin(t * 0.9) + 1) / 2, 2))
      }
    }
  }
}

/// Little z's drifting up from a sleepy Clawd.
struct Zzz: View {
  var t: Double
  var size: CGFloat
  var body: some View {
    ZStack {
      ForEach(0..<3, id: \.self) { i in
        let phase = (t * 0.5 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
        SwiftUI.Text("z")
          .font(.system(size: size * (0.18 + 0.1 * phase), weight: .heavy, design: .rounded))
          .foregroundStyle(Theme.accent.opacity(1 - phase))
          .offset(x: size * 0.25 * phase, y: -size * 0.5 * phase)
      }
    }
    .offset(x: size * 0.1, y: -size * 0.05)
  }
}

/// The Claude starburst. While Claude works it turns, breathes and glows.
struct StarburstView: View {
  var active = false
  var size: CGFloat = 22
  @State private var turning = Turning()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(paused: !active || reduceMotion)) { ctx in
      let t = ctx.date.timeIntervalSinceReferenceDate
      SwiftUI.Image("starburst")
        .resizable()
        .aspectRatio(contentMode: .fit)
        .frame(width: size, height: size)
        .rotationEffect(.degrees(turning.to(ctx.date, rate: active ? 75 : 0).truncatingRemainder(dividingBy: 360)))
        .scaleEffect(active ? 1 + 0.07 * sin(t * 3.2) : 0.94)
        .shadow(color: Theme.accent.opacity(active ? 0.75 : 0), radius: active ? size * 0.35 : 0)
    }
    .animation(.easeOut(duration: 0.4), value: active)
    .accessibilityHidden(true)
  }
}

/// A mode's mark: the starburst, the starburst in turning rings, Clawd, or the starburst in a terminal window.
struct ModeMark: View {
  var mode: Mode
  var active = false
  var size: CGFloat = 26
  var mood: ClawdView.Mood?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    switch mode {
    case .chat: StarburstView(active: active, size: size)
    case .agents: ClawdView(mood: mood ?? (active ? .working : .idle), size: size)
    case .code: frames("mark-code", count: 2, every: 0.53)
    case .assistant: frames("mark-assistant", count: active ? 8 : 1, every: active ? 0.25 : 60)
    }
  }

  private func frames(_ name: String, count: Int, every: Double) -> some View {
    TimelineView(.periodic(from: .now, by: reduceMotion ? 3600 : every)) { ctx in
      SwiftUI.Image("\(name)-\(Int(ctx.date.timeIntervalSinceReferenceDate / every) % count)")
        .resizable().aspectRatio(contentMode: .fit).frame(width: size, height: size)
    }
    .shadow(color: Theme.color(mode).opacity(active ? 0.6 : 0), radius: active ? size * 0.3 : 0)
    .accessibilityHidden(true)
  }
}

extension Feed {
  var mood: ClawdView.Mood {
    if needsYou { return .asking }
    if done { return .happy }
    return isBusy ? .working : .idle
  }
}

/// Code in the same colors as on the glasses. Lines wrap where the screen ends.
struct CodeText: View {
  var code: String
  var lang: String?
  var size: CGFloat = 14
  @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

  var body: some View {
    // Every sign is read aloud: in a command, they're the part that matters.
    SwiftUI.Text(colored).speechAlwaysIncludesPunctuation().font(.system(size: size * scale, design: .monospaced)).textSelection(.enabled)
      .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var colored: AttributedString {
    var out = AttributedString()
    // Rows as long as the text: colored, with hidden characters spelled out, and wrapped by the screen.
    for (n, line) in codeLines(code, lang: lang, columns: 100_000).enumerated() {
      if n > 0 { out += AttributedString("\n") }
      for run in line.runs {
        var piece = AttributedString(run.text)
        let hex = CodeColors.hex(run.kind)
        piece.foregroundColor = Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
        out += piece
      }
    }
    return out
  }
}

/// Light Markdown rendered for the phone: bold key fact, bullets, code cards.
struct MarkdownText: View {
  var text: String
  var size: CGFloat = 17
  @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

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
        case .numbered(let n, let b):
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            SwiftUI.Text("\(n).").font(.system(size: size * scale, weight: .semibold)).foregroundStyle(Theme.accent).monospacedDigit()
            inline(b)
          }
        case .heading(let h):
          SwiftUI.Text(h).font(Theme.title(size + 3))
        case .code(let code, let lang, _):
          VStack(alignment: .leading, spacing: 6) {
            if let lang {
              SwiftUI.Text(lang.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(Theme.accent).tracking(1)
            }
            CodeText(code: code, lang: lang, size: size - 2)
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
      attributed[run.range].font = .system(size: (size - 1) * scale, design: .monospaced)
    }
    return SwiftUI.Text(attributed).font(.system(size: size * scale)).fixedSize(horizontal: false, vertical: true)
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
