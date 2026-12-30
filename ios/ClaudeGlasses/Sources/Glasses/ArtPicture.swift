import ClaudeKit
import UIKit

/// Draws the pictures of a project (ClaudeKit's Art) for the glasses and the iPhone.
@MainActor
enum ArtPicture {
  private static let cache = NSCache<NSNumber, UIImage>()
  private static let star = UIImage(named: "starburst")

  /// Drawn at twice the size, like code is, so thin lines stay sharp.
  static func image(_ art: Art, scale: CGFloat = 2) -> UIImage? {
    var h = Hasher()
    h.combine(art)
    h.combine(scale)
    let key = h.finalize() as NSNumber
    if let done = cache.object(forKey: key) { return done }
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    format.opaque = false
    let image = UIGraphicsImageRenderer(size: CGSize(width: art.width, height: art.height), format: format).image { draw(art, in: $0.cgContext) }
    cache.setObject(image, forKey: key)
    return image
  }

  /// Into a context that has its zero at the top left.
  static func draw(_ art: Art, in c: CGContext) {
    c.setLineCap(.round)
    c.setLineJoin(.round)
    for shape in art.shapes {
      c.saveGState()
      switch shape {
      case .disc(let x, let y, let r, let ink):
        c.setFillColor(color(ink))
        c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
      case .ring(let x, let y, let r, let turn, let width, let ink, let dash):
        c.setStrokeColor(color(ink))
        c.setLineWidth(width)
        if !dash.isEmpty { c.setLineDash(phase: 0, lengths: dash.map { CGFloat($0) }) }
        // From the top. Down is up here, so this goes the way a clock does.
        c.addArc(center: CGPoint(x: x, y: y), radius: r, startAngle: -.pi / 2, endAngle: -.pi / 2 + 2 * .pi * min(turn, 1), clockwise: false)
        c.strokePath()
      case .glow(let x, let y, let r, let ink):
        let ends = [color(ink), color(Art.Ink(ink.hex, 0))] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: ends, locations: [0, 1]) {
          c.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
        }
      case .line(let d, let x, let y, let scale, let width, let ink, let dash):
        c.setStrokeColor(color(ink))
        c.setLineWidth(width)
        if !dash.isEmpty { c.setLineDash(phase: 0, lengths: dash.map { CGFloat($0) }) }
        path(d, x, y, scale, in: c)
        c.strokePath()
      case .fill(let d, let x, let y, let scale, let ink):
        c.setFillColor(color(ink))
        path(d, x, y, scale, in: c)
        c.fillPath()
      case .box(let x, let y, let w, let h, let r, let ink):
        c.setFillColor(color(ink))
        c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil))
        c.fillPath()
      case .text(let t, let x, let y, let size, let weight, let ink, let centered, let max):
        UIGraphicsPushContext(c)
        func words(_ size: CGFloat) -> NSAttributedString {
          NSAttributedString(string: t, attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight == .bold ? .bold : weight == .semibold ? .semibold : .regular), .foregroundColor: UIColor(cgColor: color(ink))])
        }
        // Its width was a guess, so a line that turns out wider gets a little smaller.
        var s = words(size)
        if s.size().width > max { s = words(size * max / s.size().width) }
        let font = s.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        s.draw(at: CGPoint(x: centered ? x - s.size().width / 2 : x, y: y - Double(font?.ascender ?? CGFloat(size))))
        UIGraphicsPopContext()
      case .star(let x, let y, let size, let alpha):
        UIGraphicsPushContext(c)
        star?.draw(in: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size), blendMode: .normal, alpha: alpha)
        UIGraphicsPopContext()
      }
      c.restoreGState()
    }
  }

  private static func path(_ d: String, _ x: Double, _ y: Double, _ scale: Double, in c: CGContext) {
    func p(_ a: Double, _ b: Double) -> CGPoint { CGPoint(x: x + a * scale, y: y + b * scale) }
    for step in Art.steps(d) {
      switch step {
      case .move(let a, let b): c.move(to: p(a, b))
      case .line(let a, let b): c.addLine(to: p(a, b))
      case .curve(let a, let b, let e, let f, let g, let h): c.addCurve(to: p(g, h), control1: p(a, b), control2: p(e, f))
      case .close: c.closePath()
      }
    }
  }

  private static func color(_ i: Art.Ink) -> CGColor {
    UIColor(red: CGFloat(i.hex >> 16 & 0xFF) / 255, green: CGFloat(i.hex >> 8 & 0xFF) / 255, blue: CGFloat(i.hex & 0xFF) / 255, alpha: i.alpha).cgColor
  }
}
