@_exported import Foundation
/// Stand-in for UIImage that remembers a file, so the simulator can draw it.
public final class UIImage: @unchecked Sendable {
  public let path: String
  public init?(named: String) {
    let dir = ProcessInfo.processInfo.environment["ASSETS"] ?? ""
    let mark = "\(dir)/../Marks/\(named)@2x.png"
    path = FileManager.default.fileExists(atPath: mark) ? mark : "\(dir)/\(named).imageset/\(named)@3x.png"
    if !FileManager.default.fileExists(atPath: path) { return nil }
  }
  public init?(data: Data) { return nil }
  public init(path: String) { self.path = path }
}
public struct CGSize: Sendable { public var width: Double; public var height: Double; public init(width: Double, height: Double) { self.width = width; self.height = height } }
public struct CGPoint: Sendable { public static let zero = CGPoint() }
public struct CGRect: Sendable { public init(origin: CGPoint, size: CGSize) {} }
extension UIImage {
  public var size: CGSize { CGSize(width: 1, height: 1) }
  public func draw(in rect: CGRect) {}
  public func jpegData(compressionQuality: Double) -> Data? { nil }
}
public final class UIGraphicsImageRenderer { public init(size: CGSize) {}; public func image(_ f: (Int) -> Void) -> UIImage { fatalError() } }
@MainActor public final class UINotificationFeedbackGenerator { public init() {}; public enum FeedbackType { case warning, success, error }; public func notificationOccurred(_ t: FeedbackType) {} }
open class UIView {}
@MainActor public final class UIImpactFeedbackGenerator { public enum FeedbackStyle { case soft, light, rigid }; public init(style: FeedbackStyle) {}; public func impactOccurred() {} }
