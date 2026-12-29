import SwiftUI

/// Assistant's mark: the starburst inside turning rings.
struct RingsView: View {
  var active: Bool
  var size: CGFloat
  @State private var turning = Turning()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    TimelineView(.animation(paused: !active || reduceMotion)) { ctx in
      let t = turning.to(ctx.date, rate: active ? 60 : 0)
      ZStack {
        Canvas { gc, area in
          let c = CGPoint(x: area.width / 2, y: area.height / 2), k = area.width / 96
          func arc(_ r: Double, _ from: Double, _ sweep: Double, _ w: Double, _ color: Color) {
            var p = Path()
            p.addArc(center: c, radius: r * k, startAngle: .degrees(from), endAngle: .degrees(from + sweep), clockwise: false)
            gc.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: w * k, lineCap: .round))
          }
          for a in [0.0, 120, 240] { arc(44, a + t, 78, 5, Theme.ice) }
          for a in [0.0, 180] { arc(34, a - t * 1.5, 110, 3, Theme.sky) }
        }
        SwiftUI.Image("starburst").resizable().aspectRatio(contentMode: .fit).frame(width: size * 0.46, height: size * 0.46)
      }
      .frame(width: size, height: size)
    }
  }
}

extension View {
  /// A card on the page: a plain system surface.
  func card(_ radius: CGFloat = 20) -> some View { background(Theme.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous)) }

  /// What floats at the bottom stands on the page's own color, so the words that scroll under it don't shine through.
  func bottomBar() -> some View {
    background {
      VStack(spacing: 0) {
        LinearGradient(colors: [Theme.background.opacity(0), Theme.background], startPoint: .top, endPoint: .bottom).frame(height: 22)
        Theme.background
      }
      .padding(.top, -22).ignoresSafeArea().allowsHitTesting(false)
    }
  }

  /// What scrolls up goes behind a plain top edge, not between the buttons there.
  @ViewBuilder func hidesUnderTheTop() -> some View {
    #if compiler(>=6.2)
    if #available(iOS 26, *) { scrollEdgeEffectStyle(.hard, for: .top) } else { self }
    #else
    self
    #endif
  }

  /// For controls that float over the page. Liquid Glass where the iPhone has it, and a system material where it doesn't.
  @ViewBuilder func floating(_ radius: CGFloat = 26) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    #if compiler(>=6.2)
    if #available(iOS 26, *) { glassEffect(.regular, in: shape) } else { background(.regularMaterial, in: shape) }
    #else
    background(.regularMaterial, in: shape)
    #endif
  }
}
