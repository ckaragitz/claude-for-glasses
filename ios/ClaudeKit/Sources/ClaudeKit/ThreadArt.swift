import Foundation

// The pictures of a project: its star, a circle for each thread, and the lines between them.
// Only shapes and where they go, so the iPhone, the glasses and the simulator draw the same thing.

public struct Art: Sendable, Hashable {
  public struct Ink: Sendable, Hashable {
    public var hex: UInt32, alpha: Double
    public init(_ hex: UInt32, _ alpha: Double = 1) { self.hex = hex; self.alpha = alpha }
  }
  public enum Weight: Sendable, Hashable { case regular, semibold, bold }
  public enum Shape: Sendable, Hashable {
    case disc(x: Double, y: Double, r: Double, Ink)
    /// Part of a circle, clockwise from the top. `turn` is 1 for all of it.
    case ring(x: Double, y: Double, r: Double, turn: Double, width: Double, Ink, dash: [Double] = [])
    /// Fades out from the middle.
    case glow(x: Double, y: Double, r: Double, Ink)
    /// Only M, L, C and Z, with the numbers of where they go.
    case line(String, x: Double, y: Double, scale: Double, width: Double, Ink, dash: [Double] = [])
    /// The same, filled in.
    case fill(String, x: Double, y: Double, scale: Double, Ink)
    case box(x: Double, y: Double, w: Double, h: Double, r: Double, Ink)
    /// `x` is its middle when it's centered. `y` is the line it stands on, and it's never wider than `max`.
    case text(String, x: Double, y: Double, size: Double, Weight, Ink, centered: Bool = false, max: Double)
    /// Claude's starburst, around its middle.
    case star(x: Double, y: Double, size: Double, alpha: Double = 1)
  }
  public var width: Double, height: Double
  public var shapes: [Shape]
  public init(width: Double, height: Double, _ shapes: [Shape] = []) { self.width = width; self.height = height; self.shapes = shapes }
}

// MARK: How a thread looks

/// What a thread's circle says: its color, how far it is, and the mark on its edge.
public struct ThreadLook: Sendable, Hashable {
  public enum Style: String, Sendable, Hashable, CaseIterable { case needs, stopped, review, working, landing, resting, idle }
  public enum Mark: Sendable, Hashable { case ask, stopped, ready, mac }
  /// Nil is the orchestrator, which has Claude's star.
  public var topic: ThreadTopic?
  public var style: Style
  /// The part of the ring that's there.
  public var progress = 1.0
  public var mark: Mark?

  public init(topic: ThreadTopic?, style: Style, progress: Double = 1, mark: Mark? = nil) { self.topic = topic; self.style = style; self.progress = progress; self.mark = mark }

  public init(_ t: ProjectThread) {
    topic = t.id == ProjectBoard.lead ? nil : ThreadTopic.of(t.title)
    switch t.state {
    case .needs: style = t.stopped != nil ? .stopped : .needs; mark = t.stopped != nil ? .stopped : .ask
    // A check mark beside "a check failed" says two things at once.
    case .review: style = .review; mark = t.pull?.checks == .failed ? nil : .ready
    case .finished: style = .review; mark = .ready
    case .working: style = .working; progress = t.progress; mark = t.onTheMac ? .mac : nil
    case .landing: style = .landing
    case .resting: style = .resting
    case .idle, .done: style = .idle
    }
  }

  /// The ring, and the line that goes to it.
  public var color: UInt32 { Self.color(style) }
  public static func color(_ s: Style) -> UInt32 {
    switch s { case .needs, .stopped: 0xEE8A66; case .review, .landing: 0xA6D383; case .working: 0x7FB8F0; case .resting: 0x8FA1B5; case .idle: 0x8E8E96 }
  }
  public var disc: UInt32 {
    // The star is the same color, so it needs something dark behind it.
    if topic == nil { return 0x2A1712 }
    return switch style { case .needs: 0xD97757; case .stopped: 0x2A1712; case .review, .landing: 0x26331F; case .working: 0x1D2A38; case .resting: 0x232830; case .idle: 0x2B2B2F }
  }
  public var ink: UInt32 {
    switch style { case .needs: 0x1A0F0B; case .stopped: 0xF4B9A4; case .review, .landing: 0xCDEBB4; case .working: 0xD3E7FB; case .resting: 0xB9C4D2; case .idle: 0xB9B9C0 }
  }
}

// MARK: Pieces

extension Art {
  static let check = "M4.5 12.5L9.8 17.8L19.5 6.8", mac = "M5 5L19 5L19 15L5 15ZM2.5 18.5L21.5 18.5"

  /// Its circle, `size` across with the ring, around (x, y).
  public static func node(_ look: ThreadLook, x: Double, y: Double, size: Double, dim: Double = 1) -> [Shape] {
    let u = size / 100, ring = 43 * u, color = Ink(look.color, dim)
    var s: [Shape] = []
    switch look.style {
    case .needs: s.append(.glow(x: x, y: y, r: 66 * u, Ink(look.color, 0.6 * dim)))
    case .review, .working: s.append(.glow(x: x, y: y, r: 60 * u, Ink(look.color, 0.22 * dim)))
    default: break
    }
    s.append(.disc(x: x, y: y, r: 36 * u, Ink(look.disc, dim)))
    if look.style == .idle || look.style == .working { s.append(.ring(x: x, y: y, r: ring, turn: 1, width: 5 * u, Ink(0xFFFFFF, 0.18 * dim))) }
    switch look.style {
    case .idle: break
    case .landing: s.append(.ring(x: x, y: y, r: ring, turn: 1, width: 5 * u, color, dash: [2 * Double.pi * ring / 8 * 0.6, 2 * Double.pi * ring / 8 * 0.4]))
    default: s.append(.ring(x: x, y: y, r: ring, turn: look.style == .working ? look.progress : 1, width: 5 * u, color))
    }
    if let t = look.topic { s.append(.line(t.path, x: x - 19 * u, y: y - 19 * u, scale: 38 * u / 24, width: 3.2 * u, Ink(look.ink, dim))) }
    else { s.append(.star(x: x, y: y, size: 42 * u, alpha: dim)) }
    guard let mark = look.mark else { return s }
    // The mark, with a dark edge around it so it stands apart from the ring.
    let bx = x + 32 * u, by = y + 30 * u
    s.append(.disc(x: bx, y: by, r: 18 * u, Ink(0x0C0C0E, dim)))
    s.append(.disc(x: bx, y: by, r: 14.5 * u, Ink(mark == .mac ? 0x26282C : mark == .ask ? 0xFFFFFF : look.color, dim)))
    switch mark {
    case .ask: s.append(.text("?", x: bx, y: by + 7.5 * u, size: 21 * u, .bold, Ink(0x1A0F0B, dim), centered: true, max: 40 * u))
    case .stopped: s.append(.text("!", x: bx, y: by + 7.5 * u, size: 21 * u, .bold, Ink(0x1A0F0B, dim), centered: true, max: 40 * u))
    case .ready: s.append(.line(check, x: bx - 9.5 * u, y: by - 9.5 * u, scale: 19 * u / 24, width: 2.8 * u, Ink(0x111214, dim)))
    case .mac: s.append(.line(mac, x: bx - 9.5 * u, y: by - 9.5 * u, scale: 19 * u / 24, width: 2.2 * u, Ink(0xFFFFFF, dim)))
    }
    return s
  }

  /// How thick the line to a thread is, and how bright. What needs them stands out.
  static func wire(_ look: ThreadLook) -> (width: Double, ink: Ink, dash: [Double]) {
    let you = [.needs, .stopped].contains(look.style)
    return (you ? 5 : 3, Ink(look.color, you ? 1 : 0.7), look.style == .idle ? [2, 9] : [])
  }

  // MARK: The tree, as it fits on the glasses. One picture for the star and its lines, and one for each thread below it, so each can be pressed.

  /// The star, and a line down to the middle of each column.
  public static func wires(_ looks: [ThreadLook], width w: Double = 552, height h: Double = 150, star size: Double = 88) -> Art {
    var art = Art(width: w, height: h)
    // Its light ends where the picture does.
    let sx = w / 2, sy = size * 0.75, down = h - sy
    for (i, look) in looks.enumerated().reversed() {
      let x = (Double(i) + 0.5) * w / Double(looks.count), l = wire(look)
      art.shapes.append(.line("M\(n(sx)) \(n(sy))C\(n(sx)) \(n(sy + down * 0.85)) \(n(x)) \(n(sy + down * 0.4)) \(n(x)) \(n(h + 2))", x: 0, y: 0, scale: 1, width: l.width, l.ink, dash: l.dash))
    }
    art.shapes += [.glow(x: sx, y: sy, r: min(sy, down), Ink(0xD97757, 0.6)), .star(x: sx, y: sy, size: size)]
    return art
  }

  /// A thread below its line: its circle, and its name in at most two lines.
  public static func column(_ look: ThreadLook, _ name: String, strong: Bool = false, width w: Double, size: Double = 102) -> Art {
    let gap = 14.0, top = gap + size * 0.455, x = w / 2, l = wire(look)
    var art = Art(width: w, height: gap + size + 58)
    art.shapes.append(.line("M\(n(x)) 0L\(n(x)) \(n(gap))", x: 0, y: 0, scale: 1, width: l.width, l.ink, dash: l.dash))
    art.shapes += node(look, x: x, y: top, size: size)
    for (i, row) in balanced(name, width: w - 10, size: 22, strong ? .semibold : .regular).enumerated() {
      art.shapes.append(.text(row, x: x, y: top + size * 0.5 + 24 + Double(i) * 26, size: 22, strong ? .semibold : .regular, Ink(strong ? 0xFFFFFF : 0xC3C6CC), centered: true, max: w - 6))
    }
    return art
  }

  /// The ones there's no room for: a dot for each, and how many.
  public static func more(_ looks: [ThreadLook], width w: Double, size: Double = 102) -> Art {
    let gap = 14.0, top = gap + size * 0.455, x = w / 2, l = wire(looks.first ?? ThreadLook(topic: nil, style: .idle)), shown = Array(looks.prefix(6)), per = 3
    var art = Art(width: w, height: gap + size + 58)
    let rows = (shown.count + per - 1) / per
    let first = top - Double(rows - 1) * 15
    art.shapes.append(.line("M\(n(x)) 0L\(n(x)) \(n(first - 18))", x: 0, y: 0, scale: 1, width: 3, Ink(l.ink.hex, 0.7), dash: l.dash))
    for (i, look) in shown.enumerated() {
      let r = i / per, inRow = min(per, shown.count - r * per)
      art.shapes += dot(look.style, x: x + (Double(i % per) - Double(inRow - 1) / 2) * 30, y: first + Double(r) * 30, size: 22)
    }
    art.shapes.append(.text("\(looks.count) more", x: x, y: top + size * 0.5 + 24, size: 22, .regular, Ink(0xC3C6CC), centered: true, max: w - 6))
    return art
  }

  /// A thread in one dot.
  public static func dot(_ style: ThreadLook.Style, x: Double, y: Double, size: Double) -> [Shape] {
    let look = ThreadLook(topic: nil, style: style)
    if [.needs, .stopped].contains(style) { return [.glow(x: x, y: y, r: size * 0.8, Ink(look.color, 0.7)), .disc(x: x, y: y, r: size / 2, Ink(look.color))] }
    return [.disc(x: x, y: y, r: size / 2 - 1, Ink(look.disc)), .ring(x: x, y: y, r: size / 2 - 1.5, turn: 1, width: 3, Ink(look.color))]
  }

  /// The same in a picture of its own, for a line of them.
  public static func dot(_ style: ThreadLook.Style) -> Art { Art(width: 32, height: 32, dot(style, x: 16, y: 16, size: 21)) }

  /// A thread as small as an icon in a list. There's no room for a ring that shows how far it is, or for a mark.
  public static func icon(_ look: ThreadLook) -> Art {
    var s: [Shape] = [.disc(x: 32, y: 32, r: 27, Ink(look.disc)), .ring(x: 32, y: 32, r: 29, turn: 1, width: 5, Ink(look.color), dash: look.style == .landing ? [14, 8.8] : [])]
    if look.style == .needs, look.topic != nil { s = [.disc(x: 32, y: 32, r: 31.5, Ink(look.color))] }
    s.append(look.topic.map { .line($0.path, x: 14, y: 14, scale: 1.5, width: 4, Ink(look.ink)) } ?? .star(x: 32, y: 32, size: 36))
    return Art(width: 64, height: 64, s)
  }

  /// The bell, in color while something needs them, and with a dot when there's only news.
  public enum Ring: Sendable, Hashable { case needs, news, quiet }
  public static func bell(_ r: Ring) -> Art {
    let body = "M12 3C8.4 3 5.8 5.7 5.8 9.2L5.8 13.6C5.8 14.4 5.4 15.1 4.8 15.8L4.2 16.5C3.5 17.3 4 18.5 5.1 18.5L18.9 18.5C20 18.5 20.5 17.3 19.8 16.5L19.2 15.8C18.6 15.1 18.2 14.4 18.2 13.6L18.2 9.2C18.2 5.7 15.6 3 12 3Z", clapper = "M9.4 20L14.6 20C14.4 21.3 13.3 22.2 12 22.2C10.7 22.2 9.6 21.3 9.4 20Z"
    let ink = Ink(r == .needs ? 0xEE8A66 : 0xFFFFFF)
    var s: [Shape] = r == .needs ? [.glow(x: 32, y: 32, r: 32, Ink(ink.hex, 0.5))] : []
    s += [body, clapper].map { .fill($0, x: 6, y: 5, scale: 52.0 / 24, ink) }
    // A dark edge keeps the dot apart from the bell.
    if r == .news { s += [.disc(x: 49, y: 14, r: 14, Ink(0x34373D)), .disc(x: 49, y: 14, r: 10, Ink(0xA6D383))] }
    return Art(width: 64, height: 64, s)
  }

  /// A project's own little square: what it's about, or its first letter.
  public static func tile(_ b: ProjectBoard) -> Art {
    let colors: [(UInt32, UInt32)] = [(0xEDBFA8, 0x5A3D33), (0xC9DCEE, 0x35485B), (0xB4D294, 0x3C4D31), (0xE3CF8E, 0x50472B), (0xD9C2EC, 0x4A3B5C)]
    let c = colors[b.id.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % colors.count], topic = ThreadTopic.of(b.name)
    let mark: Shape = topic == .code ? .text(String(b.name.first ?? "P").uppercased(), x: 32, y: 45, size: 36, .bold, Ink(c.0), centered: true, max: 60) : .line(topic.path, x: 12, y: 12, scale: 40 / 24, width: 4, Ink(c.0))
    return Art(width: 64, height: 64, [.box(x: 0, y: 0, w: 64, h: 64, r: 18, Ink(c.1)), mark])
  }

  /// A thread's circle with its name beside it, for the top of its own screen.
  public static func title(_ look: ThreadLook, _ name: String, _ sub: String, width w: Double = 552) -> Art {
    let x = 116.0, room = w - x - 4
    let one = wrap(name, width: room, size: 38, .bold, lines: 9).count == 1
    let rows = one ? [name] : wrap(name, width: room, size: 31, .bold, lines: 2), size = one ? 38.0 : 31.0, row = one ? 46.0 : 37.0
    let h = max(104, row * Double(rows.count) + 34), top = (h - row * Double(rows.count) - 28) / 2
    var art = Art(width: w, height: h, node(look, x: 50, y: h / 2, size: 90))
    for (i, r) in rows.enumerated() { art.shapes.append(.text(r, x: x, y: top + row * Double(i) + size * 0.9, size: size, .bold, Ink(0xFFFFFF), max: room)) }
    art.shapes.append(.text(cut(sub, width: room, size: 22, .regular), x: x, y: top + row * Double(rows.count) + 22, size: 22, .regular, Ink(0xC3C6CC), max: room))
    return art
  }

  /// The moment something needs them: that thread up close, and the others behind it.
  public static func moment(_ look: ThreadLook, others: [ThreadLook], width w: Double = 552, height h: Double = 290) -> Art {
    var art = Art(width: w, height: h)
    let cx = w / 2, sy = 42.0, y = h - 100
    // Two on each side at most, and none where the big one is.
    for (o, at) in zip(others.prefix(4), [(0.13, 0.52), (0.87, 0.52), (0.29, 0.3), (0.71, 0.3)]) {
      let x = w * at.0, oy = h * at.1 + 30
      art.shapes.append(.line("M\(n(cx)) \(n(sy))C\(n(cx)) \(n(sy + 80)) \(n(x)) \(n(sy + 10)) \(n(x)) \(n(oy - 25))", x: 0, y: 0, scale: 1, width: 3, Ink(o.color, 0.4)))
      art.shapes += node(o, x: x, y: oy, size: 54, dim: 0.5)
    }
    art.shapes.append(.line("M\(n(cx)) \(n(sy + 26))L\(n(cx)) \(n(y - 70))", x: 0, y: 0, scale: 1, width: 6, Ink(look.color)))
    art.shapes += [.glow(x: cx, y: sy, r: sy, Ink(0xD97757, 0.45)), .star(x: cx, y: sy, size: 62)]
    art.shapes += node(look, x: cx, y: y, size: 150)
    return art
  }

  /// A headline in the middle, with what it's about below it. The glasses' own text always starts on the left.
  public static func headline(_ title: String, _ sub: String, width w: Double = 552) -> Art {
    // A little smaller is better than one word alone on a second line.
    let size = measure(title, size: 40, .bold) > w - 8 && measure(title, size: 35, .bold) <= w - 8 ? 35.0 : 40.0
    let rows = balanced(title, width: w - 8, size: size, .bold)
    var art = Art(width: w, height: Double(rows.count) * 48 + 38)
    for (i, r) in rows.enumerated() { art.shapes.append(.text(r, x: w / 2, y: 38 + Double(i) * 48, size: size, .bold, Ink(0xFFFFFF), centered: true, max: w - 4)) }
    art.shapes.append(.text(cut(sub, width: w, size: 26, .regular), x: w / 2, y: Double(rows.count) * 48 + 27, size: 26, .regular, Ink(0xC3C6CC), centered: true, max: w - 4))
    return art
  }
}

private func n(_ v: Double) -> String { String(format: "%.1f", v) }

// MARK: Words in a picture

extension Art {
  /// About how wide words are, in the iPhone's font.
  static func measure(_ s: String, size: Double, _ w: Weight) -> Double {
    s.unicodeScalars.reduce(0.0) { sum, c in
      let i = Int(c.value) - 32
      return sum + Double(widths.indices.contains(i) ? widths[i] : c.value > 0x2E80 ? 100 : 62)
    } * size / 100 * (w == .regular ? 1 : w == .semibold ? 1.03 : 1.05)
  }
  // From a space to a tilde, in hundredths of the size.
  private static let widths = [28, 29, 47, 63, 64, 98, 64, 30, 36, 36, 50, 66, 29, 46, 29, 36, 63, 41, 61, 62, 65, 61, 62, 57, 62, 62, 29, 30, 66, 66, 66, 51, 97, 69, 65, 73, 72, 60, 59, 75, 74, 27, 57, 67, 57, 90, 75, 76,
                               64, 76, 64, 64, 65, 74, 69, 99, 68, 68, 63, 36, 36, 36, 47, 46, 32, 56, 61, 57, 61, 58, 37, 61, 59, 24, 24, 55, 24, 88, 59, 60, 61, 61, 38, 53, 33, 59, 56, 82, 55, 56, 55, 43, 33, 43, 66]

  static func cut(_ s: String, width: Double, size: Double, _ w: Weight) -> String {
    if measure(s, size: size, w) <= width { return s }
    var t = s
    while !t.isEmpty, measure(t + "…", size: size, w) > width { t.removeLast() }
    return t.trimmingCharacters(in: .whitespaces) + "…"
  }

  static func wrap(_ s: String, width: Double, size: Double, _ w: Weight, lines: Int) -> [String] {
    var rows: [String] = [], words = s.split(whereSeparator: \.isWhitespace).map(String.init)[...]
    while let first = words.first, rows.count < lines {
      if rows.count == lines - 1 { return rows + [cut(words.joined(separator: " "), width: width, size: size, w)] }
      var row = first
      words.removeFirst()
      while let next = words.first, measure(row + " " + next, size: size, w) <= width { row += " " + next; words.removeFirst() }
      rows.append(cut(row, width: width, size: size, w))
    }
    return rows.isEmpty ? [""] : rows
  }
}

extension Art {
  /// Two lines of about the same length, for words in the middle.
  static func balanced(_ s: String, width: Double, size: Double, _ w: Weight) -> [String] {
    let rows = wrap(s, width: width, size: size, w, lines: 2)
    guard rows.count == 2, rows[1].last != "…" else { return rows }
    for part in stride(from: 0.5, to: 1, by: 0.05) {
      let try2 = wrap(s, width: width * part, size: size, w, lines: 2)
      if !try2.contains(where: { $0.last == "…" }) { return try2 }
    }
    return rows
  }
}

// MARK: Lines

extension Art {
  public enum Step: Sendable, Equatable {
    case move(Double, Double), line(Double, Double), close
    case curve(Double, Double, Double, Double, Double, Double)
  }

  /// A line's points, for whatever draws it.
  public static func steps(_ d: String) -> [Step] {
    var out: [Step] = [], kind: Character = "M", number = "", at: [Double] = []
    func word() { if let v = Double(number) { at.append(v) }; number = "" }
    func end() {
      word()
      switch kind {
      case "M" where at.count == 2: out.append(.move(at[0], at[1]))
      case "L" where at.count == 2: out.append(.line(at[0], at[1]))
      case "C" where at.count == 6: out.append(.curve(at[0], at[1], at[2], at[3], at[4], at[5]))
      case "Z": out.append(.close)
      default: break
      }
      at = []
    }
    for c in d {
      if c.isLetter { if !(out.isEmpty && at.isEmpty && number.isEmpty) || kind == "Z" { end() }; kind = c } else if c == " " { word() } else { number.append(c) }
    }
    end()
    return out
  }

  /// As an SVG picture. `star` is the starburst's own address.
  public func svg(star: String) -> String {
    func num(_ v: Double) -> String { String(format: "%.2f", v) }
    func ink(_ i: Ink, _ what: String) -> String { "\(what)='#\(String(format: "%06x", i.hex))' \(what)-opacity='\(num(i.alpha))'" }
    func dashes(_ d: [Double]) -> String { d.isEmpty ? "" : " stroke-dasharray='\(d.map(num).joined(separator: " "))'" }
    var defs = "", body = ""
    for (i, s) in shapes.enumerated() {
      switch s {
      case .disc(let x, let y, let r, let c): body += "<circle cx='\(num(x))' cy='\(num(y))' r='\(num(r))' \(ink(c, "fill"))/>"
      case .ring(let x, let y, let r, let turn, let w, let c, let dash):
        let all = 2 * Double.pi * r, d = dash.isEmpty ? turn >= 1 ? [] : [all * turn, all] : dash
        body += "<circle cx='\(num(x))' cy='\(num(y))' r='\(num(r))' fill='none' stroke-width='\(num(w))' stroke-linecap='round' \(ink(c, "stroke"))\(dashes(d)) transform='rotate(-90 \(num(x)) \(num(y)))'/>"
      case .glow(let x, let y, let r, let c):
        defs += "<radialGradient id='g\(i)'><stop offset='0' \(ink(c, "stop").replacingOccurrences(of: "stop=", with: "stop-color="))/><stop offset='1' stop-color='#\(String(format: "%06x", c.hex))' stop-opacity='0'/></radialGradient>"
        body += "<circle cx='\(num(x))' cy='\(num(y))' r='\(num(r))' fill='url(#g\(i))'/>"
      case .line(let d, let x, let y, let scale, let w, let c, let dash):
        body += "<path d='\(d)' transform='translate(\(num(x)) \(num(y))) scale(\(num(scale)))' fill='none' stroke-width='\(num(w / scale))' stroke-linecap='round' stroke-linejoin='round' \(ink(c, "stroke"))\(dashes(dash.map { $0 / scale }))/>"
      case .fill(let d, let x, let y, let scale, let c): body += "<path d='\(d)' transform='translate(\(num(x)) \(num(y))) scale(\(num(scale)))' \(ink(c, "fill"))/>"
      case .box(let x, let y, let w, let h, let r, let c): body += "<rect x='\(num(x))' y='\(num(y))' width='\(num(w))' height='\(num(h))' rx='\(num(r))' \(ink(c, "fill"))/>"
      case .text(let t, let x, let y, let size, let w, let c, let centered, _):
        let safe = t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        body += "<text x='\(num(x))' y='\(num(y))' font-family='Inter, sans-serif' font-size='\(num(size))' font-weight='\(w == .bold ? 700 : w == .semibold ? 600 : 400)'\(centered ? " text-anchor='middle'" : "") \(ink(c, "fill"))>\(safe)</text>"
      case .star(let x, let y, let size, let a): body += "<image href='\(star)' x='\(num(x - size / 2))' y='\(num(y - size / 2))' width='\(num(size))' height='\(num(size))' opacity='\(num(a))'/>"
      }
    }
    return "<svg xmlns='http://www.w3.org/2000/svg' width='\(num(width))' height='\(num(height))' viewBox='0 0 \(num(width)) \(num(height))'><defs>\(defs)</defs>\(body)</svg>"
  }
}

extension ThreadTopic {
  /// Its icon, in a square of 24.
  public var path: String {
    switch self {
    case .bug: "M8 9.5L16 9.5L16 14.5C16 16.71 14.21 18.5 12 18.5C9.79 18.5 8 16.71 8 14.5ZM9 9.5C9 7.84 10.34 6.5 12 6.5C13.66 6.5 15 7.84 15 9.5M12 9.5L12 18.5M8 12L4.5 12M8 15.5L5 17.5M16 12L19.5 12M16 15.5L19 17.5M7 5.5L9 7.5M17 5.5L15 7.5"
    case .test: "M4 6.5L5.6 8.1L8.6 5M12 6.7L20 6.7M4 13L5.6 14.6L8.6 11.5M12 13.2L20 13.2M4 19.5L5.6 21.1L8.6 18M12 19.5L20 19.5"
    case .speed: "M4.7 18C2.57 14.43 3.33 9.85 6.51 7.16C9.68 4.47 14.32 4.47 17.49 7.16C20.67 9.85 21.43 14.43 19.3 18M12 14L15.7 9.5M12 14L12 14.1"
    case .upload: "M12 15.5L12 4.5M7.5 8.5L12 4L16.5 8.5M4.5 15L4.5 19.5L19.5 19.5L19.5 15"
    case .calendar: "M4 6L20 6L20 20L4 20ZM4 10.5L20 10.5M8.5 3.5L8.5 7.5M15.5 3.5L15.5 7.5"
    case .image: "M4 5L20 5L20 19L4 19ZM4 16L8.5 11.5L12.5 15.5L15 13L20 17.5M15.5 8.8L15.5 8.9"
    case .page: "M12 6.5C10 5 7 4.5 3.5 4.8L3.5 18.2C7 17.9 10 18.4 12 19.9C14 18.4 17 17.9 20.5 18.2L20.5 4.8C17 4.5 14 5 12 6.5ZM12 6.5L12 19.5"
    case .text: "M5 6L19 6M12 6L12 19M9 19L15 19"
    case .number: "M9 4L7 20M17 4L15 20M4.5 9L20 9M4 15L19.5 15"
    case .link: "M10 14C10.75 14.76 11.78 15.19 12.85 15.19C13.92 15.19 14.95 14.76 15.7 14L18.7 11C20.27 9.43 20.27 6.87 18.7 5.3C17.13 3.73 14.57 3.73 13 5.3L12 6.3M14 10C13.25 9.24 12.22 8.81 11.15 8.81C10.08 8.81 9.05 9.24 8.3 10L5.3 13C3.73 14.57 3.73 17.13 5.3 18.7C6.87 20.27 9.43 20.27 11 18.7L12 17.7"
    case .key: "M8 11C5.52 11 3.5 13.02 3.51 15.5C3.51 17.99 5.52 20 8.01 20C10.49 20 12.5 17.99 12.5 15.5C12.51 13.02 10.49 11 8.01 11ZM11.2 12.3L20 3.5M16.5 7L19.5 10"
    case .money: "M3 6L21 6L21 18.5L3 18.5ZM3 10.5L21 10.5M6.5 14.8L10.5 14.8"
    case .cart: "M3 4.5L5.5 4.5L7.8 15L17.5 15L19.5 7.5L6.2 7.5M9 19.2L9 19.3M16 19.2L16 19.3"
    case .map: "M3.5 6.5L9 4L15 6.5L20.5 4L20.5 17.5L15 20L9 17.5L3.5 20ZM9 4L9 17.5M15 6.5L15 20"
    case .chat: "M12 4C17 4 21 7.2 21 11.5C21 15.8 17 19 12 19C11 19 10 18.9 9.1 18.6L4.5 20.5L5.5 16.8C4 15.5 3 13.6 3 11.5C3 7.2 7 4 12 4Z"
    case .search: "M10.5 4C6.91 4 4 6.91 4.01 10.5C4.01 14.09 6.92 17 10.51 17C14.09 17 17 14.09 17 10.5C17.01 6.91 14.1 4 10.51 4ZM15.2 15.2L20 20"
    case .chart: "M4 20L20 20M7 16L7 11.5M12 16L12 5M17 16L17 9"
    case .paint: "M20 4L11 13M9.5 12.5C6.5 12.5 6 15 6 16.7C6 18 5 18.7 4 19C5 19.8 6.3 20 7.5 20C10.5 20 12.5 18.2 12.5 15.7C12.5 14 11.2 12.5 9.5 12.5Z"
    case .data: "M5 6.5C5 4.8 8.1 3.5 12 3.5C15.9 3.5 19 4.8 19 6.5C19 8.2 15.9 9.5 12 9.5C8.1 9.5 5 8.2 5 6.5ZM5 6.5L5 17.5C5 19.2 8.1 20.5 12 20.5C15.9 20.5 19 19.2 19 17.5L19 6.5M5 12C5 13.7 8.1 15 12 15C15.9 15 19 13.7 19 12"
    case .cloud: "M7 18.5C4.51 18.61 2.41 16.69 2.3 14.2C2.19 11.71 4.11 9.61 6.6 9.5C7.6 6.99 10.16 5.46 12.85 5.76C15.53 6.07 17.68 8.13 18.1 10.8C20 11.22 21.3 12.97 21.14 14.91C20.99 16.85 19.44 18.38 17.5 18.5Z"
    case .phone: "M7.5 3L16.5 3L16.5 21L7.5 21ZM11 17.8L13 17.8"
    case .sound: "M4 10L4 14M8 6.5L8 17.5M12 3.5L12 20.5M16 7.5L16 16.5M20 10L20 14"
    case .bell: "M6.5 16L6.5 11C6.5 7.96 8.96 5.5 12 5.5C15.04 5.5 17.5 7.96 17.5 11L17.5 16L19.3 18L4.7 18ZM10.3 21L13.7 21"
    case .list: "M9 6.5L20 6.5M9 12L20 12M9 17.5L20 17.5M4.7 6.5L4.7 6.6M4.7 12L4.7 12.1M4.7 17.5L4.7 17.6"
    case .tool: "M12.8 8.2L4.2 16.8L7.2 19.8L15.8 11.2M10.2 5.6L14.8 4L20 9.2L17 12.4Z"
    case .code: "M8.5 6.5L3 12L8.5 17.5M15.5 6.5L21 12L15.5 17.5"
    }
  }
}
