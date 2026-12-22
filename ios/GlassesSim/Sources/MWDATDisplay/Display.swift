import UIKit
// A stand-in for Meta's Display DSL (same API shape as MWDATDisplay 1.2.0) that renders to HTML,
// so the app's real glasses screens can be screenshotted on Linux.
public typealias CGFloat = Double
public protocol ViewComponent: Sendable { var html: String { get } }
public protocol DisplayableView: Sendable {}
public enum ButtonStyle: Sendable { case primary, secondary, outline }
public enum ActionRole: Sendable { case primary }
public enum IconName: String, Sendable { case arrowRight, checkmark, checkmarkCircle, code, exclamationTriangle, eye, globeWesternHemisphere, magicWand, pencil, speechBubble, starCircleTriangleAi, twoArrowsClockwise, x }
public enum IconStyle: Sendable { case filled, outline }
public enum ImageSize: Sendable { case icon, fill }
public enum CornerRadius: Sendable { case none, small, medium }
public enum TextStyle: Sendable { case heading, body, meta }
public enum TextColor: Sendable { case primary, secondary }
public enum Direction: Sendable { case column, row, columnReverse, rowReverse }
public enum Alignment: Sendable { case start, center, end, stretch }
public enum Background: Sendable { case none, card }
public enum ButtonGroupAlignment: Sendable { case start, center, end }
public struct EdgeInsets: Sendable {
  let t, b, l, r: CGFloat
  public init(top: CGFloat = 0, bottom: CGFloat = 0, leading: CGFloat = 0, trailing: CGFloat = 0) { t = top; b = bottom; l = leading; r = trailing }
  public init(all v: CGFloat) { t = v; b = v; l = v; r = v }
}
func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
func align(_ a: Alignment) -> String { switch a { case .start: "flex-start"; case .center: "center"; case .end: "flex-end"; case .stretch: "stretch" } }
/// Drawn stand-ins for Meta's icons. The real ones differ a little.
let glyph: [IconName: String] = [
  .arrowRight: "M4 12h16M13 5l7 7-7 7", .checkmark: "M4 12.5l5.5 5.5L20 7", .checkmarkCircle: "M5 12.5l5 5L19 8", .code: "M8 6l-6 6 6 6M16 6l6 6-6 6",
  .exclamationTriangle: "M12 4v10M12 19.5v.01", .eye: "M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12zM12 9a3 3 0 1 0 0 6 3 3 0 0 0 0-6z",
  .globeWesternHemisphere: "M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20zM2 12h20M12 2c3 3 4 6.500 4 10s-1 7-4 10c-3-3-4-6.500-4-10s1-7 4-10z",
  .magicWand: "M4 20L15 9M17 2v5M14.500 4.500h5M20 10v4M18 12h4", .pencil: "M4 20l1-5L16 4l4 4L9 19z", .speechBubble: "M4 4h16v12h-9l-5 4v-4H4z",
  .starCircleTriangleAi: "M12 3v18M4.200 7.500l15.600 9M19.800 7.500l-15.600 9", .twoArrowsClockwise: "M20 11a8 8 0 0 0-14.500-3.500M5 3v5h5M4 13a8 8 0 0 0 14.500 3.500M19 21v-5h-5", .x: "M6 6l12 12M18 6L6 18",
].mapValues { "<svg width='19' height='19' viewBox='0 0 24 24' fill='none' stroke='currentColor' stroke-width='2.4' stroke-linecap='round' stroke-linejoin='round' style='display:block'><path d='\($0)'/></svg>" }

public struct Button: Sendable, ViewComponent {
  let label: String; let style: ButtonStyle; let icon: IconName?; var primary = false
  public init(label: String, style: ButtonStyle = .primary, iconName: IconName? = nil, onClick: (@Sendable () -> Void)? = nil) { self.label = label; self.style = style; icon = iconName }
  public func actionRole(_ role: ActionRole) -> Button { var b = self; b.primary = true; return b }
  public func flexGrow(_ value: Float) -> Button { self }
  public var html: String {
    "<div class='btn \(style) \(primary ? "focus" : "")'>\(icon.map { "<span class='g'>\(glyph[$0] ?? "")</span>" } ?? "")\(esc(label))</div>"
  }
}
@resultBuilder public enum ButtonGroupBuilder {
  public static func buildBlock(_ c: [Button]...) -> [Button] { c.flatMap { $0 } }
  public static func buildArray(_ c: [[Button]]) -> [Button] { c.flatMap { $0 } }
  public static func buildOptional(_ c: [Button]?) -> [Button] { c ?? [] }
  public static func buildEither(first c: [Button]) -> [Button] { c }
  public static func buildEither(second c: [Button]) -> [Button] { c }
  public static func buildExpression(_ e: Button) -> [Button] { [e] }
}
public struct ButtonGroup: Sendable, ViewComponent {
  let buttons: [Button]; let a: ButtonGroupAlignment
  public init(alignment: ButtonGroupAlignment = .center, @ButtonGroupBuilder content: () -> [Button]) { buttons = content(); a = alignment }
  public var html: String { "<div class='bg' style='justify-content:\(a == .start ? "flex-start" : a == .end ? "flex-end" : "center")'>\(buttons.map(\.html).joined())</div>" }
}
@resultBuilder public enum ComponentBuilder {
  public static func buildBlock(_ c: [any ViewComponent]...) -> [any ViewComponent] { c.flatMap { $0 } }
  public static func buildArray(_ c: [[any ViewComponent]]) -> [any ViewComponent] { c.flatMap { $0 } }
  public static func buildOptional(_ c: [any ViewComponent]?) -> [any ViewComponent] { c ?? [] }
  public static func buildEither(first c: [any ViewComponent]) -> [any ViewComponent] { c }
  public static func buildEither(second c: [any ViewComponent]) -> [any ViewComponent] { c }
  public static func buildExpression(_ e: any ViewComponent) -> [any ViewComponent] { [e] }
}
public struct FlexBox: Sendable, ViewComponent, DisplayableView {
  let dir: Direction; let spacing: CGFloat; let main: Alignment; let cross: Alignment; let pad: EdgeInsets?; let kids: [any ViewComponent]
  var grow: Float = 0; var shrink: Float = 1; var selfAlign: Alignment?; var padAll: CGFloat?; var card = false; var tappable = false
  public init(direction: Direction = .column, spacing: CGFloat = 0, alignment: Alignment = .start, crossAlignment: Alignment = .start, wrap: Bool = false, padding: EdgeInsets? = nil, @ComponentBuilder content: () -> [any ViewComponent]) {
    dir = direction; self.spacing = spacing; main = alignment; cross = crossAlignment; pad = padding; kids = content()
  }
  public func flexGrow(_ v: Float) -> FlexBox { var f = self; f.grow = v; return f }
  public func flexShrink(_ v: Float) -> FlexBox { var f = self; f.shrink = v; return f }
  public func alignSelf(_ v: Alignment) -> FlexBox { var f = self; f.selfAlign = v; return f }
  public func padding(_ v: CGFloat) -> FlexBox { var f = self; f.padAll = v; return f }
  public func background(_ v: Background) -> FlexBox { var f = self; f.card = v == .card; return f }
  public func onTap(_ h: @escaping @Sendable () -> Void) -> FlexBox { var f = self; f.tappable = true; return f }
  public var html: String {
    let d = dir == .row ? "row" : "column"
    let p = padAll.map { "padding:\($0)px;" } ?? pad.map { "padding:\($0.t)px \($0.r)px \($0.b)px \($0.l)px;" } ?? ""
    let style = "display:flex;flex-direction:\(d);gap:\(spacing)px;justify-content:\(align(main));align-items:\(align(cross));flex-grow:\(grow);flex-shrink:\(shrink);min-width:0;\(p)\(selfAlign.map { "align-self:\(align($0));" } ?? "")"
    return "<div class='fb \(card ? "card" : "")' style='\(style)'>\(kids.map(\.html).joined())</div>"
  }
}
public struct Icon: Sendable, ViewComponent {
  let name: IconName; let style: IconStyle
  public init(name: IconName, style: IconStyle = .filled) { self.name = name; self.style = style }
  public var html: String { "<div class='icon \(style)'>\(glyph[name] ?? "")</div>" }
}
public struct Image: Sendable, ViewComponent {
  let src: String; let size: ImageSize; let radius: CornerRadius; var grow: Float = 0
  public init(uri: String, sizePreset: ImageSize = .icon, cornerRadius: CornerRadius = .none) { src = uri; size = sizePreset; radius = cornerRadius }
  public init(image: UIImage, sizePreset: ImageSize = .fill, cornerRadius: CornerRadius = .none) { src = "file://" + image.path; size = sizePreset; radius = cornerRadius }
  public func flexGrow(_ v: Float) -> Image { var i = self; i.grow = v; return i }
  public var html: String { "<img class='img \(size) r-\(radius)' style='flex-grow:\(grow)' src='\(src)'>" }
}
public struct Text: Sendable, ViewComponent {
  let content: String; let style: TextStyle; let color: TextColor; var grow: Float = 0; var shrink: Float = 1
  public init(_ content: String, style: TextStyle = .body, color: TextColor = .primary) { self.content = content; self.style = style; self.color = color }
  public func flexGrow(_ v: Float) -> Text { var t = self; t.grow = v; return t }
  public func flexShrink(_ v: Float) -> Text { var t = self; t.shrink = v; return t }
  public var html: String { "<div class='t \(style) \(color)' style='flex-grow:\(grow);flex-shrink:\(shrink)'>\(esc(content).replacingOccurrences(of: "\n", with: "<br>"))</div>" }
}
