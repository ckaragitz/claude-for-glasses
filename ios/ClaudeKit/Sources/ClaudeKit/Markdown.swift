import Foundation

/// The light Markdown Claude is asked to write, as blocks a glasses screen can lay out.
public enum MDBlock: Sendable, Equatable {
  case paragraph(String)
  case bullet(String)
  /// "3." and its text.
  case numbered(String, String)
  /// `continues`: the rest of a block that started on the page before.
  case code(String, lang: String?, continues: Bool = false)
  case heading(String)
}

/// Parse light Markdown. Safe while streaming: an unfinished code fence is a code block.
public func parseMarkdown(_ text: String) -> [MDBlock] {
  var out: [MDBlock] = []
  var para: [String] = []
  var code: [String]?
  var lang: String?
  var fence = 0

  func flush() {
    if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] }
  }
  for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
    let line = raw.trimmingCharacters(in: .whitespaces)
    // A fence closes only with one at least as long, and "```like this```" on one line isn't one.
    let ticks = line.prefix { $0 == "`" }.count, after = line.dropFirst(ticks).trimmingCharacters(in: .whitespaces)
    if ticks >= 3, code == nil, !after.contains("`") {
      flush()
      code = []
      fence = ticks
      lang = after.isEmpty ? nil : after
      continue
    }
    if let c = code, ticks >= fence, after.isEmpty {
      out.append(.code(c.joined(separator: "\n"), lang: lang))
      code = nil
      lang = nil
      continue
    }
    if code != nil { code!.append(raw); continue }
    if line.isEmpty { flush(); continue }
    if let m = line.firstMatch(of: /^[-*•]\s+(.*)$/) { flush(); out.append(.bullet(String(m.1))); continue }
    if let m = line.firstMatch(of: /^(\d{1,2})[.)]\s+(.*)$/) { flush(); out.append(.numbered(String(m.1), String(m.2))); continue }
    if let m = line.firstMatch(of: /^#{1,6}\s+(.*)$/) { flush(); out.append(.heading(String(m.1))); continue }
    para.append(line)
  }
  flush()
  if let c = code { out.append(.code(c.joined(separator: "\n"), lang: lang)) }
  return out
}

/// Inline Markdown removed (`code`, **bold**, *italic*), for plain-text surfaces.
public func plainInline(_ s: String) -> String {
  var t = s
  t = t.replacing(/`{2,}(.+?)`{2,}/) { String($0.1) }
  t = t.replacing(/\*\*(.+?)\*\*/) { String($0.1) }
  t = t.replacing(/__(.+?)__/) { String($0.1) }
  t = t.replacing(/(^|[^\w*])\*(?!\s)([^*]+?)\*(?!\w)/) { String($0.1) + String($0.2) }
  t = t.replacing(/`([^`]+)`/) { String($0.1) }
  return t
}

/// The first **bold** span, which the prompt reserves for the one key fact.
public func keyFact(_ text: String) -> String? {
  text.firstMatch(of: /\*\*(.+?)\*\*/).map { String($0.1) }
}

/// Split blocks into display pages of roughly `budget` characters each, so long
/// answers can be paged with a swipe instead of scrolling.
/// Code that's longer than a page is split between rows.
public func paginate(_ blocks: [MDBlock], budget: Int = 340, fit: CodeFit = .regular) -> [[MDBlock]] {
  var pages: [[MDBlock]] = []
  var cur: [MDBlock] = []
  var used = 0
  // Heights in display points: what overflows is lines, not letters.
  let large = fit == .large, line = large ? 40 : 31, across = large ? 30 : 40
  let room = large ? 330 : budget * 21 / 20
  func rows(_ s: String, _ across: Int) -> Int { max(1, (s.reduce(0) { $0 + columns($1) } + across - 1) / across) }
  func size(_ b: MDBlock) -> Int {
    switch b {
    case .paragraph(let s): return rows(s, across) * line + 10
    case .heading(let s): return rows(s, 30) * 40 + 10
    case .bullet(let s), .numbered(_, let s): return rows(s, across - 2) * line + 10
    case .code(let s, let lang, _): return codeLines(s, lang: lang, columns: fit.columns).count * (large ? 40 : 31) + 70
    }
  }
  for b in blocks.flatMap({ split($0, fit) }) {
    var block = b
    // A paragraph longer than a page is split where a sentence ends, or failing that between words.
    let words: String? = switch b { case .paragraph(let s), .bullet(let s), .numbered(_, let s): s; default: nil }
    if let s = words, size(b) > room {
      if used > 0 { pages.append(cur); cur = []; used = 0 }
      var chunk = "", first = true, open = false
      func made(_ t: String) -> MDBlock {
        defer { first = false }
        // Bold that runs over the page is closed here and opened again there.
        var t = open ? "**" + t : t
        open = (t.components(separatedBy: "**").count - 1) % 2 == 1
        if open { t += "**" }
        t = t.replacingOccurrences(of: "****", with: "")
        guard first else { return .paragraph(t) }
        return switch b { case .bullet: .bullet(t); case .numbered(let n, _): .numbered(n, t); default: .paragraph(t) }
      }
      let most = s.contains { columns($0) == 2 } ? budget / 2 : budget
      for piece in sentences(s, upTo: most) {
        if chunk.count + piece.count > most, !chunk.isEmpty { pages.append([made(chunk)]); chunk = "" }
        chunk += (chunk.isEmpty || wide(chunk.last) ? "" : " ") + piece
      }
      block = made(chunk)
    }
    let n = size(block)
    if used + n > room, !cur.isEmpty {
      // A heading goes with what's under it.
      var next: [MDBlock] = []
      if cur.count > 1, case .heading = cur[cur.count - 1] { next = [cur.removeLast()] }
      pages.append(cur)
      cur = next
      used = next.reduce(0) { $0 + size($1) }
    }
    cur.append(block)
    used += n
  }
  if !cur.isEmpty { pages.append(cur) }
  return pages
}

private func wide(_ c: Character?) -> Bool { c.map { columns($0) == 2 } ?? false }

/// Sentences, with any that are longer than a page broken at a space, or anywhere if there's none.
private func sentences(_ s: String, upTo most: Int) -> [String] {
  let marked = s.replacing(/([.!?])\s+/, with: { String($0.1) + "\u{1F}" }).replacing(/([。！？])/, with: { String($0.1) + "\u{1F}" })
  return marked.split(separator: "\u{1F}").flatMap { sentence -> [String] in
    var left = Substring(sentence), out: [String] = []
    while left.count > most {
      let head = left.prefix(most), at = head.lastIndex(of: " ") ?? head.endIndex
      out.append(String(left[..<at]))
      left = left[at...].drop { $0 == " " }
    }
    if !left.isEmpty { out.append(String(left)) }
    return out
  }
}

/// A code block as pieces that each fit on a page.
private func split(_ b: MDBlock, _ fit: CodeFit) -> [MDBlock] {
  guard case .code(let code, let lang, _) = b else { return [b] }
  // An answer has less around it than an approval, so there's room for a little more.
  let most = fit.rows + 2
  var out: [MDBlock] = [], piece: [String] = [], rows = 0
  func flush() { if !piece.isEmpty { out.append(.code(piece.joined(separator: "\n"), lang: lang, continues: !out.isEmpty)); piece = []; rows = 0 } }
  for line in code.components(separatedBy: "\n") {
    let wrapped = codeLines(line, lang: lang, columns: fit.columns)
    if rows + wrapped.count > most { flush() }
    if wrapped.count > most {
      for start in stride(from: 0, to: wrapped.count, by: most) {
        out.append(.code(wrapped[start..<min(start + most, wrapped.count)].map(\.text).joined(), lang: lang, continues: !out.isEmpty))
      }
    } else { piece.append(line); rows += wrapped.count }
  }
  flush()
  return out.isEmpty ? [b] : out
}
