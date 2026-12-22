import Foundation

/// The light Markdown Claude is asked to write, as blocks a glasses screen can lay out.
public enum MDBlock: Sendable, Equatable {
  case paragraph(String)
  case bullet(String)
  case code(String, lang: String?)
  case heading(String)
}

/// Parse light Markdown. Safe while streaming: an unfinished code fence is a code block.
public func parseMarkdown(_ text: String) -> [MDBlock] {
  var out: [MDBlock] = []
  var para: [String] = []
  var code: [String]?
  var lang: String?

  func flush() {
    if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] }
  }
  for raw in text.components(separatedBy: "\n") {
    let line = raw.trimmingCharacters(in: .whitespaces)
    if line.hasPrefix("```") {
      if let c = code {
        out.append(.code(c.joined(separator: "\n"), lang: lang))
        code = nil
        lang = nil
      } else {
        flush()
        code = []
        let l = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
        lang = l.isEmpty ? nil : l
      }
      continue
    }
    if code != nil { code!.append(raw); continue }
    if line.isEmpty { flush(); continue }
    if let m = line.firstMatch(of: /^[-*•]\s+(.*)$/) { flush(); out.append(.bullet(String(m.1))); continue }
    if let m = line.firstMatch(of: /^\d+[.)]\s+(.*)$/) { flush(); out.append(.bullet(String(m.1))); continue }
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
  func size(_ b: MDBlock) -> Int {
    switch b {
    case .paragraph(let s), .heading(let s): return s.count + 30
    case .bullet(let s): return s.count + 14
    case .code(let s, let lang): return codeLines(s, lang: lang, columns: fit.columns).count * (budget / 14) + 30
    }
  }
  for b in blocks.flatMap({ split($0, fit) }) {
    var block = b
    // A paragraph longer than a page is split on sentence ends.
    if case .paragraph(let s) = b, s.count > budget {
      var chunk = ""
      for sentence in s.replacing(/([.!?])\s+/, with: { String($0.1) + "\u{1F}" }).split(separator: "\u{1F}") {
        if chunk.count + sentence.count > budget, !chunk.isEmpty {
          pages.append(cur + [.paragraph(chunk)]); cur = []; used = 0; chunk = ""
        }
        chunk += (chunk.isEmpty ? "" : " ") + sentence
      }
      block = .paragraph(chunk)
    }
    let n = size(block)
    if used + n > budget, !cur.isEmpty { pages.append(cur); cur = []; used = 0 }
    cur.append(block)
    used += n
  }
  if !cur.isEmpty { pages.append(cur) }
  return pages
}

/// A code block as pieces that each fit on a page.
private func split(_ b: MDBlock, _ fit: CodeFit) -> [MDBlock] {
  guard case .code(let code, let lang) = b else { return [b] }
  // An answer has less around it than an approval, so there's room for a little more.
  let most = fit.rows + 2
  var out: [MDBlock] = [], piece: [String] = [], rows = 0
  func flush() { if !piece.isEmpty { out.append(.code(piece.joined(separator: "\n"), lang: lang)); piece = []; rows = 0 } }
  for line in code.components(separatedBy: "\n") {
    let wrapped = codeLines(line, lang: lang, columns: fit.columns)
    if rows + wrapped.count > most { flush() }
    if wrapped.count > most {
      for start in stride(from: 0, to: wrapped.count, by: most) {
        out.append(.code(wrapped[start..<min(start + most, wrapped.count)].map(\.text).joined(), lang: lang))
      }
    } else { piece.append(line); rows += wrapped.count }
  }
  flush()
  return out.isEmpty ? [b] : out
}
