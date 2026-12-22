import ClaudeKit
import SwiftUI

// Motion for the phone app. Everything here honours Reduce Motion.

extension View {
  /// A light sweep across the content, for text that's still being worked out.
  func shimmer(_ on: Bool = true) -> some View { modifier(Shimmer(on: on)) }

  /// A border that pulses to ask for attention.
  func attentionPulse(_ on: Bool, cornerRadius: CGFloat = 16) -> some View {
    modifier(AttentionPulse(on: on, cornerRadius: cornerRadius))
  }
}

struct Shimmer: ViewModifier {
  var on: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func body(content: Content) -> some View {
    if on && !reduceMotion {
      content.overlay {
        TimelineView(.animation) { ctx in
          let phase = (ctx.date.timeIntervalSinceReferenceDate * 0.6).truncatingRemainder(dividingBy: 1)
          GeometryReader { geo in
            LinearGradient(colors: [.clear, .white.opacity(0.55), .clear], startPoint: .leading, endPoint: .trailing)
              .frame(width: geo.size.width * 0.45)
              .offset(x: (geo.size.width * 1.6) * phase - geo.size.width * 0.5)
          }
          .blendMode(.plusLighter)
        }
        .mask(content)
        .allowsHitTesting(false)
      }
    } else {
      content
    }
  }
}

struct AttentionPulse: ViewModifier {
  var on: Bool
  var cornerRadius: CGFloat
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  func body(content: Content) -> some View {
    content.overlay {
      if on {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
          RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(Theme.accent, lineWidth: 1.5)
            .opacity(0.7 + 0.3 * sin(ctx.date.timeIntervalSinceReferenceDate * 2.5))
        }
        .allowsHitTesting(false)
        .transition(.opacity)
      }
    }
  }
}

/// A blinking text cursor appended while Claude is writing.
struct StreamingText: View {
  var text: String
  var writing: Bool
  var size: CGFloat = 16
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// Bold that isn't finished yet is closed, so no stars flash by.
  private var closed: String { text.components(separatedBy: "**").count % 2 == 0 ? text + "**" : text }

  var body: some View {
    if writing {
      TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
        let on = reduceMotion || Int(ctx.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
        // A space as wide as the cursor, so the last line doesn't move as it blinks.
        MarkdownText(text: closed + (on ? " ▍" : " \u{2007}"), size: size)
      }
      .animation(.easeOut(duration: 0.2), value: text)
      // It's read out once it's finished.
      .accessibilityHidden(true)
    } else {
      MarkdownText(text: text, size: size)
    }
  }
}

/// A dot that softly pulses (for "connected").
struct PulsingDot: View {
  var color: Color
  var pulsing: Bool
  @State private var on = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    ZStack {
      if pulsing, !reduceMotion {
        Circle().fill(color.opacity(0.5)).frame(width: 7, height: 7)
          .scaleEffect(on ? 2.4 : 1).opacity(on ? 0 : 0.8)
          .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false), value: on)
      }
      Circle().fill(color).frame(width: 7, height: 7)
    }
    .onAppear { on = true }
  }
}
