import ClaudeKit
import SwiftUI

// Motion for the phone app. Everything here honours Reduce Motion.

/// How lively the glow is for each moment.
struct GlowStyle: Equatable {
  var intensity: Double   // 0…1
  var speed: Double       // degrees per second the light travels around the ring
  var breathe: Bool

  static let idle = GlowStyle(intensity: 0.25, speed: 12, breathe: false)
  static let listening = GlowStyle(intensity: 0.9, speed: 0, breathe: true)
  static let thinking = GlowStyle(intensity: 0.85, speed: 70, breathe: false)
  static let searching = GlowStyle(intensity: 1, speed: 160, breathe: false)
  static let writing = GlowStyle(intensity: 0.7, speed: 45, breathe: false)
  static let asking = GlowStyle(intensity: 1, speed: 0, breathe: true)

  static func `for`(_ feed: Feed) -> GlowStyle {
    guard feed.isBusy else { return .idle }
    switch feed.phase {
    case .searching, .working: return .searching
    case .writing: return .writing
    case .waiting: return .asking
    default: return .thinking
    }
  }
}

/// A ring of light, in the mode's color, that travels around a rounded shape. The hero effect
/// around the glasses mirror: slow while idle, racing while searching, breathing while listening.
struct PhaseGlow: ViewModifier {
  var style: GlowStyle
  var cornerRadius: CGFloat
  /// Bump to flash the ring (an answer just landed).
  var flash: Int
  var tint: Color
  @State private var flashLevel = 0.0
  @State private var turning = Turning()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content.overlay {
      TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { ctx in
        let t = ctx.date.timeIntervalSinceReferenceDate
        let breath = style.breathe && !reduceMotion ? 0.55 + 0.45 * sin(t * 2.4) : 1
        let level = min(1, style.intensity * breath + flashLevel)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let ring = AngularGradient(
          colors: [tint, tint.opacity(0.05), Theme.accent, tint.opacity(0.05), tint],
          center: .center, angle: .degrees(turning.to(ctx.date, rate: style.speed).truncatingRemainder(dividingBy: 360)))
        ZStack {
          shape.strokeBorder(ring, lineWidth: 6).blur(radius: 18).opacity(level * 0.9)
          shape.strokeBorder(ring, lineWidth: 1.5).opacity(0.35 + level * 0.65)
        }
        .allowsHitTesting(false)
      }
    }
    .animation(.easeInOut(duration: 0.6), value: style)
    .onChange(of: flash) {
      flashLevel = 1
      withAnimation(.easeOut(duration: 1.1)) { flashLevel = 0 }
    }
  }
}

extension View {
  func phaseGlow(_ style: GlowStyle, cornerRadius: CGFloat = 28, flash: Int = 0, tint: Color = Theme.accent) -> some View {
    modifier(PhaseGlow(style: style, cornerRadius: cornerRadius, flash: flash, tint: tint))
  }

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
          let p = (sin(ctx.date.timeIntervalSinceReferenceDate * 4) + 1) / 2
          RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(Theme.accent, lineWidth: 1.5 + p * 1.5)
            .shadow(color: Theme.accent.opacity(0.3 + 0.5 * p), radius: 6 + 10 * p)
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

/// Starbursts that pop out and tumble down when an agent finishes. Bump `trigger` to fire.
struct Celebration: View {
  var trigger: Int
  @State private var start: Date?
  @State private var seeds: [Particle] = []
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private let duration = 1.8

  struct Particle {
    var angle: Double, speed: Double, spin: Double, size: Double, delay: Double
  }

  var body: some View {
    TimelineView(.animation(paused: start == nil)) { ctx in
      Canvas { gc, size in
        guard let start, let burst = gc.resolveSymbol(id: 0) else { return }
        let t = ctx.date.timeIntervalSince(start)
        let origin = CGPoint(x: size.width / 2, y: size.height * 0.32)
        for p in seeds {
          let local = t - p.delay
          guard local > 0, local < duration else { continue }
          let x = origin.x + cos(p.angle) * p.speed * local
          let y = origin.y + sin(p.angle) * p.speed * local + 520 * local * local
          var g = gc
          g.opacity = 1 - local / duration
          g.translateBy(x: x, y: y)
          g.rotate(by: .degrees(p.spin * local))
          g.scaleBy(x: p.size, y: p.size)
          g.draw(burst, at: .zero)
        }
      } symbols: {
        SwiftUI.Image("starburst").resizable().frame(width: 26, height: 26).tag(0)
      }
    }
    .allowsHitTesting(false)
    .onChange(of: trigger) {
      guard !reduceMotion else { return }
      seeds = (0..<26).map { _ in
        Particle(angle: .random(in: -.pi ... 0), speed: .random(in: 220...520), spin: .random(in: -540...540),
                 size: .random(in: 0.5...1.3), delay: .random(in: 0...0.15))
      }
      start = .now
      Task {
        try? await Task.sleep(for: .seconds(2.2))
        start = nil
      }
    }
  }
}

/// A slow, warm aurora behind the app that brightens while Claude works.
struct AmbientBackdrop: View {
  var energy: Double   // 0…1
  /// The current mode's light.
  var tint: Color = Theme.accent
  @State private var turning = Turning()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { ctx in
      let t = turning.to(ctx.date, rate: 0.08 + 0.25 * energy)
      GeometryReader { geo in
        let w = geo.size.width, h = geo.size.height
        ZStack {
          Theme.background
          blob(tint, x: w * (0.25 + 0.15 * sin(t)), y: h * (0.12 + 0.05 * cos(t * 1.3)), r: w * 0.9, a: 0.16 + 0.18 * energy)
          blob(Color(red: 0.55, green: 0.32, blue: 0.75), x: w * (0.85 + 0.1 * cos(t * 0.8)), y: h * (0.35 + 0.08 * sin(t * 0.7)), r: w * 0.8, a: 0.07 + 0.06 * energy)
          blob(Color(red: 1, green: 0.62, blue: 0.4), x: w * (0.5 + 0.2 * sin(t * 0.6)), y: h * (0.95 + 0.04 * sin(t)), r: w, a: 0.06 + 0.08 * energy)
        }
      }
    }
    .animation(.easeInOut(duration: 1.2), value: energy)
    .animation(.easeInOut(duration: 0.8), value: tint)
    .ignoresSafeArea()
  }

  private func blob(_ c: Color, x: CGFloat, y: CGFloat, r: CGFloat, a: Double) -> some View {
    RadialGradient(colors: [c.opacity(a), c.opacity(0)], center: .center, startRadius: 0, endRadius: r / 2)
      .frame(width: r, height: r)
      .position(x: x, y: y)
      .blendMode(.screen)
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
