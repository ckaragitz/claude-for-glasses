import ClaudeKit
import UIKit

/// The simulator's version of the app's CodePicture.swift: same grid and colors, drawn as SVG.
@MainActor
enum CodePicture {
  static let width = 524.0
  private static var made: [String: UIImage] = [:]

  static func draw(_ lines: [CodeLine], shell: Bool, fit: CodeFit) -> UIImage? {
    let step = width / Double(fit.columns + 2), size = step / 0.62, row = (size * 1.48).rounded()
    var art = ""
    for (n, line) in lines.enumerated() {
      let y = Double(n) * row + row / 2 + size * 0.34
      func put(_ s: String, _ column: Int, _ k: CodeKind) {
        let safe = s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        art += "<text x='\(Double(column) * step)' y='\(y)' fill='#\(String(CodeColors.hex(k), radix: 16))'>\(safe)</text>"
      }
      if shell, let p = line.prompt { put(p, 0, .comment) }
      if line.joined { put("↪", (shell ? 2 : 0) + line.indent - 2, .comment) }
      var at = (shell ? 2 : 0) + line.indent
      for run in line.runs { for c in run.text { if c != " " { put(String(c), at, run.kind) }; at += columns(c) } }
    }
    if let done = made[art] { return done }
    let h = row * Double(max(lines.count, 1)), path = "\(out)/code-\(made.count).svg"
    let svg = "<svg xmlns='http://www.w3.org/2000/svg' width='\(width)' height='\(h)' viewBox='0 0 \(width) \(h)' font-family='SF Mono, JetBrains Mono, DejaVu Sans Mono, monospace' font-weight='500' font-size='\(size)'>\(art)</svg>"
    try! svg.write(toFile: path, atomically: true, encoding: .utf8)
    let image = UIImage(path: path)
    made[art] = image
    return image
  }
}
