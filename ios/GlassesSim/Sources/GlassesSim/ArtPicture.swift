import ClaudeKit
import UIKit

/// The simulator's version of the app's ArtPicture.swift: the same shapes, as SVG.
@MainActor
enum ArtPicture {
  private static var made: [Art: UIImage] = [:]
  /// A picture inside a picture has to bring its own.
  private static let star = UIImage(named: "starburst").flatMap { FileManager.default.contents(atPath: $0.path) }.map { "data:image/png;base64,\($0.base64EncodedString())" } ?? ""

  static func image(_ art: Art) -> UIImage? {
    if let done = made[art] { return done }
    let path = "\(out)/code-art-\(made.count).svg"
    try! art.svg(star: star).write(toFile: path, atomically: true, encoding: .utf8)
    let image = UIImage(path: path)
    made[art] = image
    return image
  }
}
