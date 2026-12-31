import UIKit
// A stand-in for Meta's Display DSL (same API shape as MWDATDisplay 1.2.0) that renders to HTML,
// so the app's real glasses screens can be screenshotted on Linux.
public typealias CGFloat = Double
public protocol ViewComponent: Sendable { var html: String { get } }
public protocol DisplayableView: Sendable {}
public enum ButtonStyle: Sendable { case primary, secondary, outline }
public enum ActionRole: Sendable { case primary }
public enum IconName: String, Sendable { case arrowLeft, arrowRight, checkmark, checkmarkCircle, code, exclamationTriangle, eye, globeWesternHemisphere, magicWand, pencil, speechBubble, starCircleTriangleAi, twoArrowsClockwise, x }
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
/// Meta's own icons, by their names in the web toolkit. render.mjs puts the pictures in.
let toolkit: [IconName: String] = [
  .arrowLeft: "arrowleft", .arrowRight: "arrowright", .checkmark: "check", .checkmarkCircle: "circlecheck", .code: "code", .exclamationTriangle: "trianglealert", .eye: "eye",
  .globeWesternHemisphere: "globewesternhemisphere", .magicWand: "wand", .pencil: "pencil", .speechBubble: "speechbubble",
  .starCircleTriangleAi: "starcircletriangleai", .twoArrowsClockwise: "arrowsrefresh", .x: "x",
]
func picture(_ name: IconName, _ style: IconStyle) -> String { "<i data-icon='\(toolkit[name]!)__\(style)'></i>" }

public struct Button: Sendable, ViewComponent {
  let label: String; let style: ButtonStyle; let icon: IconName?; var primary = false
  public init(label: String, style: ButtonStyle = .primary, iconName: IconName? = nil, onClick: (@Sendable () -> Void)? = nil) { self.label = label; self.style = style; icon = iconName }
  public func actionRole(_ role: ActionRole) -> Button { var b = self; b.primary = true; return b }
  public func flexGrow(_ value: Float) -> Button { self }
  public var html: String {
    // Meta's display hides the word of a button with an icon until it has the focus.
    if let icon, !primary { return "<div class='btn \(style) bare'>\(picture(icon, .filled))</div>" }
    return "<div class='btn \(style) \(primary ? "focus" : "")'>\(icon.map { picture($0, .filled) } ?? "")\(esc(label))</div>"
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
  public var html: String { "<div class='icon'>\(picture(name, style))</div>" }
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
