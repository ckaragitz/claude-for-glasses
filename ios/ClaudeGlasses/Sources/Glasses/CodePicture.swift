import ClaudeKit
import UIKit

/// Draws code for the glasses. Meta's Text has no monospaced font and one color per line, so code is sent as a picture.
/// Bright colors on nothing: the display adds light, so black is see-through.
@MainActor
enum CodePicture {
  static let width: CGFloat = 524
  private static let cache = NSCache<NSString, UIImage>()

  static func draw(_ lines: [CodeLine], shell: Bool, fit: CodeFit) -> UIImage? {
    let key = "\(fit.columns)\(shell)" + lines.map { "\n\($0.prompt ?? "")\($0.indent)\($0.joined)" + $0.runs.map { "\($0.kind)\u{3}\($0.text)" }.joined(separator: "\u{4}") }.joined()
    if let done = cache.object(forKey: key as NSString) { return done }
    // Two columns for the prompt, then the code.
    let step = width / CGFloat(fit.columns + 2), size = step / 0.62, row = (size * 1.48).rounded()
    let font = UIFont.monospacedSystemFont(ofSize: size, weight: .medium)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 2
    format.opaque = false
    let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: row * CGFloat(max(lines.count, 1))), format: format).image { _ in
      for (n, line) in lines.enumerated() {
        let y = CGFloat(n) * row + (row - font.lineHeight) / 2
        func put(_ s: String, _ column: Int, _ color: UIColor) {
          (s as NSString).draw(at: CGPoint(x: CGFloat(column) * step, y: y), withAttributes: [.font: font, .foregroundColor: color])
        }
        if shell, let p = line.prompt { put(p, 0, color(.comment)) }
        if line.joined { put("↪", (shell ? 2 : 0) + line.indent - 2, color(.comment)) }
        var at = (shell ? 2 : 0) + line.indent
        for run in line.runs {
          // One character at a time, so every column lines up whatever the font does.
          for c in run.text {
            if c != " " { put(String(c), at, color(run.kind)) }
            at += columns(c)
          }
        }
      }
    }
    cache.setObject(image, forKey: key as NSString)
    return image
  }

  static func color(_ k: CodeKind) -> UIColor {
    let hex = CodeColors.hex(k)
    return UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
  }
}
