import Foundation

/// How a piece of code is colored.
public enum CodeKind: Sendable, Equatable { case plain, keyword, string, flag, number, comment, op, added, removed }

public struct CodeRun: Sendable, Equatable {
  public var text: String
  public var kind: CodeKind
  public init(_ text: String, _ kind: CodeKind) { self.text = text; self.kind = kind }
}

/// One row on the display.
public struct CodeLine: Sendable, Equatable {
  public var runs: [CodeRun]
  /// The rest of a line that didn't fit, drawn indented so it can't pass for a new one.
  public var continued: Bool
  /// Columns to draw it in from the edge.
  public var indent = 0
  public var text: String { runs.map(\.text).joined() }
}

/// How code fits on the glasses: characters across, and rows on a page.
public struct CodeFit: Sendable, Equatable {
  public var columns: Int, rows: Int
  public static let regular = CodeFit(columns: 39, rows: 7)
  public static let large = CodeFit(columns: 30, rows: 5)
}

/// Which colors an approval gets, by the tool that's asking.
public func codeLang(tool: String?) -> String {
  switch tool?.lowercased() {
  case nil, "bash": "shell"
  case "edit", "multiedit": "diff"
  default: "text"
  }
}

public func isShell(_ lang: String?) -> Bool { ["shell", "sh", "bash", "zsh", "console"].contains(lang?.lowercased() ?? "") }

private let words: Set<String> = [
  "as", "async", "await", "break", "case", "catch", "class", "const", "continue", "def", "default", "do", "elif", "else", "enum", "except", "export",
  "extends", "extension", "false", "finally", "fn", "for", "from", "func", "function", "guard", "if", "impl", "import", "in", "interface", "is", "let",
  "match", "mut", "new", "nil", "None", "not", "null", "package", "pass", "private", "protocol", "pub", "public", "raise", "return", "self", "static",
  "struct", "super", "switch", "this", "throw", "throws", "true", "True", "False", "try", "type", "use", "var", "void", "while", "with", "yield",
  "SELECT", "FROM", "WHERE", "INSERT", "UPDATE", "DELETE", "JOIN", "ORDER", "GROUP", "BY", "LIMIT", "AND", "OR",
]

/// One line of code, colored. Every character stays, in order.
public func highlight(_ line: String, lang: String?) -> [CodeRun] {
  let lang = lang?.lowercased()
  if lang == "diff" {
    if line.hasPrefix("+") { return [CodeRun(line, .added)] }
    if line.hasPrefix("-") { return [CodeRun(line, .removed)] }
    return line.isEmpty ? [] : [CodeRun(line, .plain)]
  }
  if lang == "text" {
    // "to: sam@example.com"
    if let m = line.firstMatch(of: /^[\w.-]+:(?=\s)/) { return [CodeRun(String(m.0), .flag), CodeRun(String(line[m.range.upperBound...]), .plain)].filter { !$0.text.isEmpty } }
    return line.isEmpty ? [] : [CodeRun(line, .plain)]
  }
  let shell = isShell(lang), hash = shell || ["python", "py", "ruby", "rb", "yaml", "yml", "toml"].contains(lang ?? "")
  let c = Array(line)
  var out: [CodeRun] = [], i = 0, command = true
  func add(_ s: String, _ k: CodeKind) {
    if out.last?.kind == k { out[out.count - 1].text += s } else { out.append(CodeRun(s, k)) }
  }
  while i < c.count {
    let ch = c[i], start = i
    if ch == "\"" || ch == "'" || (ch == "`" && !shell) {
      i += 1
      while i < c.count, c[i] != ch { i += c[i] == "\\" && ch != "'" ? 2 : 1 }
      i = min(i + 1, c.count)
      add(String(c[start..<i]), .string)
      command = false
    } else if ch == "#", hash, i == 0 || c[i - 1] == " " {
      add(String(c[i...]), .comment)
      i = c.count
    } else if ch == "/", !shell, !hash, i + 1 < c.count, c[i + 1] == "/", i == 0 || c[i - 1] != ":" {
      add(String(c[i...]), .comment)
      i = c.count
    } else if shell, "|&;<>".contains(ch) {
      while i < c.count, "|&;<>".contains(c[i]) { i += 1 }
      add(String(c[start..<i]), .op)
      command = ch != "<" && ch != ">"
    } else if ch == " " || ch == "\t" {
      i += 1
      add(String(ch), out.last?.kind ?? .plain)
    } else if shell {
      while i < c.count, !" \t\"'|&;<>".contains(c[i]) { i += 1 }
      let w = String(c[start..<i])
      let setting = w.contains("=") && !w.hasPrefix("-")
      add(w, command && !setting ? .keyword : w.hasPrefix("-") ? .flag : .plain)
      if !setting { command = ["sudo", "env", "xargs", "time", "nohup"].contains(w) }
    } else if ch.isLetter || ch == "_" {
      while i < c.count, c[i].isLetter || c[i].isNumber || c[i] == "_" { i += 1 }
      let w = String(c[start..<i])
      add(w, words.contains(w) ? .keyword : i < c.count && c[i] == "(" ? .flag : .plain)
    } else if ch.isNumber {
      while i < c.count, c[i].isNumber || c[i] == "." || c[i] == "_" { i += 1 }
      add(String(c[start..<i]), .number)
    } else {
      i += 1
      add(String(ch), .plain)
    }
  }
  return out
}

/// Characters that take no space, or turn text around, are spelled out: what's approved must be what's seen.
private func visible(_ s: String) -> String {
  guard s.unicodeScalars.contains(where: hidden) || s.contains("\t") else { return s }
  return s.unicodeScalars.map { $0 == "\t" ? "  " : hidden($0) ? "<\(String($0.value, radix: 16, uppercase: true))>" : String($0) }.joined()
}
private func hidden(_ u: Unicode.Scalar) -> Bool {
  switch u.value {
  case 0x09: false
  case 0..<0x20, 0x7F..<0xA0, 0xAD, 0x200B...0x200C, 0x200E...0x200F, 0x2028...0x202E, 0x2060...0x206F, 0xFEFF: true
  default: false
  }
}

/// Columns a character takes. Wide scripts and emoji take two.
public func columns(_ c: Character) -> Int { (c.unicodeScalars.first?.value ?? 0) >= 0x1100 && !"…–—‘’“”•→←✓✗".contains(c) ? 2 : 1 }

/// Code as rows that fit. Long commands break before `&&`, `|` and `;`'s next part, then between words, and nothing is left out.
public func codeLines(_ code: String, lang: String?, columns width: Int = CodeFit.regular.columns) -> [CodeLine] {
  code.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").flatMap { raw -> [CodeLine] in
    let line = visible(raw), runs = highlight(line, lang: lang)
    // Each character with its color, and how good a place it is to start a new row.
    var chars: [(c: Character, k: CodeKind, rank: Int)] = []
    for r in runs {
      for (n, ch) in r.text.enumerated() {
        let after = chars.last?.c == " "
        chars.append((ch, r.kind, r.kind == .op && n == 0 && "|&".contains(ch) ? 2 : after && ch != " " ? (chars.dropLast().last?.c == ";" ? 2 : 1) : 0))
      }
    }
    // Continued rows sit two columns in from the line they belong to.
    let hang = min(chars.prefix { $0.c == " " }.count + 2, width / 3)
    var out: [CodeLine] = [], at = 0
    repeat {
      let room = width - (out.isEmpty ? 0 : hang)
      var end = at, used = 0
      while end < chars.count, used + columns(chars[end].c) <= room { used += columns(chars[end].c); end += 1 }
      if end < chars.count {
        // The space at the edge of a row can hang over it.
        let last = chars[end].c == " " ? end + 1 : end
        let edge = min(last, chars.count - 1)
        let op = isShell(lang) ? stride(from: edge, to: at + room / 4, by: -1).first { chars[$0].rank == 2 } : nil
        let word = stride(from: edge, to: at + room / 3, by: -1).first { chars[$0].rank > 0 }
        end = max(op ?? word ?? end, at + 1)
      }
      var row: [CodeRun] = []
      for x in chars[at..<end] {
        if row.last?.kind == x.k { row[row.count - 1].text.append(x.c) } else { row.append(CodeRun(String(x.c), x.k)) }
      }
      out.append(CodeLine(runs: row, continued: !out.isEmpty, indent: out.isEmpty ? 0 : hang))
      at = end
    } while at < chars.count
    return out
  }
}

/// Exactly what's being approved, in screenfuls. Allow comes after the last one.
public func approvalPages(_ code: String?, lang: String = "shell", fit: CodeFit = .regular) -> [[CodeLine]] {
  guard let code, !code.isEmpty else { return [] }
  let lines = codeLines(code, lang: lang, columns: fit.columns)
  return stride(from: 0, to: lines.count, by: fit.rows).map { Array(lines[$0..<min($0 + fit.rows, lines.count)]) }
}

/// One palette for the glasses and the iPhone.
public enum CodeColors {
  public static func hex(_ k: CodeKind) -> Int {
    switch k {
    case .plain: 0xF4F1EC
    case .keyword: 0xF2A282
    case .string, .added: 0xB5DB93
    case .flag: 0x9CC8F2
    case .number: 0xE9C67E
    case .comment: 0x9A958E
    case .op: 0xC9A7E8
    case .removed: 0xFF9C94
    }
  }
}
