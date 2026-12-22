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
  /// Cut in the middle of a word, so it carries straight on from the row above.
  public var joined = false
  /// The very first row. Later lines of a command are its input, not new commands.
  public var first = false
  /// The sign in front of a row of shell: "$" where it starts, ">" where it goes on.
  public var prompt: String? { continued ? nil : first ? "$" : ">" }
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

/// What a line leaves open for the next one: a quote, or text being fed to a command.
private enum Open: Equatable { case nothing, quote(Character), text(until: String) }

/// One line of code, colored. Every character stays, in order.
public func highlight(_ line: String, lang: String?) -> [CodeRun] {
  var open = Open.nothing
  return highlight(line, lang: lang, open: &open)
}

private func highlight(_ line: String, lang: String?, open: inout Open) -> [CodeRun] {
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
  if case .text(let end) = open {
    if line.trimmingCharacters(in: .whitespaces) == end { open = .nothing }
    return line.isEmpty ? [] : [CodeRun(line, .string)]
  }
  func add(_ s: String, _ k: CodeKind) {
    if out.last?.kind == k { out[out.count - 1].text += s } else { out.append(CodeRun(s, k)) }
  }
  /// Moves past the end of a quote, or to the end of the line with it still open.
  func close(_ q: Character) {
    while i < c.count, c[i] != q { i += c[i] == "\\" && q != "'" ? 2 : 1 }
    open = i < c.count || !(shell || q == "`") ? .nothing : .quote(q)
    i = min(i + 1, c.count)
  }
  if case .quote(let q) = open {
    close(q)
    add(String(c[0..<i]), .string)
    command = false
  }
  while i < c.count {
    let ch = c[i], start = i
    if ch == "\"" || ch == "'" || (ch == "`" && !shell) {
      i += 1
      close(ch)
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
  // "cat <<EOF" feeds the lines after it to the command.
  if shell, open == .nothing, let m = line.firstMatch(of: /<<-?\s*['"\\]?(\w+)/), !line.contains("<<<") { open = .text(until: String(m.1)) }
  return out
}

/// Characters that take no space, turn text around, or pass for another are spelled out: what's approved must be what's seen.
/// `strict` is for approvals. It also spells out letters from another alphabet hiding in a Latin word.
public func spelledOut(_ s: String, strict: Bool = false) -> String {
  func code(_ u: Unicode.Scalar) -> String { "<\(String(u.value, radix: 16, uppercase: true))>" }
  guard s.unicodeScalars.contains(where: { $0.value > 0x7E || $0.value < 0x20 }) else { return s }
  let plain = s.map { ch -> String in
    let us = Array(ch.unicodeScalars)
    if us.count == 1, (0x20...0x7E).contains(us[0].value) { return String(ch) }
    let emoji = us[0].properties.isEmojiPresentation || (us[0].properties.isEmoji && us[0].value >= 0x203C) || us.contains { $0.value == 0x20E3 }
    var marks = 0
    return us.map { u -> String in
      if u == "\t" { return "  " }
      if emoji, [0xFE0F, 0x200D, 0x20E3].contains(u.value) || u.properties.isEmoji { return String(u) }
      if [.nonspacingMark, .enclosingMark, .spacingMark].contains(u.properties.generalCategory) { marks += 1 }
      let p = u.properties
      let gone = p.isDefaultIgnorableCodePoint || (p.isWhitespace && u != " ") || u.value == 0x2800 || u.value == 0xFEFF
        || [.control, .format, .surrogate, .privateUse, .unassigned].contains(p.generalCategory)
      return gone || marks > 2 ? code(u) : String(u)
    }.joined()
  }.joined()
  guard strict else { return plain }
  return plain.split(separator: " ", omittingEmptySubsequences: false).map { word in
    guard word.unicodeScalars.contains(where: { $0.isASCII && $0.properties.isAlphabetic }) else { return String(word) }
    // Greek, Cyrillic, Armenian, Cherokee and full-width letters that look Latin.
    return word.unicodeScalars.map { u in
      switch u.value {
      case 0x370...0x58F, 0x13A0...0x13FF, 0x1F00...0x1FFF, 0xFF00...0xFFEF: code(u)
      default: String(u)
      }
    }.joined()
  }.joined(separator: " ")
}

/// Columns a character takes. Wide scripts and emoji take two.
public func columns(_ c: Character) -> Int {
  guard let u = c.unicodeScalars.first, u.value > 0x7E || c.unicodeScalars.count > 1 else { return 1 }
  if u.properties.isEmojiPresentation || c.unicodeScalars.contains(where: { $0.value == 0xFE0F || $0.value == 0x20E3 }) { return 2 }
  switch u.value {
  case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F000...: return 2
  default: return 1
  }
}

/// Code as rows that fit. Long commands break before `&&`, `|` and `;`'s next part, then between words, and nothing is left out.
public func codeLines(_ code: String, lang: String?, columns width: Int = CodeFit.regular.columns, strict: Bool = false) -> [CodeLine] {
  var open = Open.nothing, first = true
  return code.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").flatMap { raw -> [CodeLine] in
    let line = spelledOut(raw, strict: strict), runs = highlight(line, lang: lang, open: &open)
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
    var out: [CodeLine] = [], at = 0, cut = false
    defer { first = false }
    repeat {
      let room = width - (out.isEmpty ? 0 : hang)
      var end = at, used = 0, joined = false
      while end < chars.count, used + columns(chars[end].c) <= room { used += columns(chars[end].c); end += 1 }
      if end < chars.count {
        // The space at the edge of a row can hang over it.
        let last = chars[end].c == " " ? end + 1 : end
        let edge = min(last, chars.count - 1)
        let op = isShell(lang) ? stride(from: edge, to: at + room / 4, by: -1).first { chars[$0].rank == 2 } : nil
        let word = stride(from: edge, to: at + room / 3, by: -1).first { chars[$0].rank > 0 }
        joined = op == nil && word == nil
        end = max(op ?? word ?? end, at + 1)
      }
      var row: [CodeRun] = []
      for x in chars[at..<end] {
        if row.last?.kind == x.k { row[row.count - 1].text.append(x.c) } else { row.append(CodeRun(String(x.c), x.k)) }
      }
      out.append(CodeLine(runs: row, continued: !out.isEmpty, indent: out.isEmpty ? 0 : hang, joined: cut, first: first && out.isEmpty))
      at = end
      cut = joined
    } while at < chars.count
    return out
  }
}

/// Exactly what's being approved, in screenfuls. Allow comes after the last one.
public func approvalPages(_ code: String?, lang: String = "shell", fit: CodeFit = .regular) -> [[CodeLine]] {
  guard let code, !code.isEmpty else { return [] }
  let lines = codeLines(code, lang: lang, columns: fit.columns, strict: true)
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

/// Whether an approval can be read in full. What can't be shown can't be allowed from here.
public func canAllow(_ code: String?) -> Bool {
  guard let code, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
  return !code.hasSuffix("not shown")
}

/// Said in place of a request that came without its details.
public let nothingToShow = "Claude didn't say what this will do, so it can't be allowed from here."

/// An approval as a notification: word for word when it's short enough to be read there. Otherwise
/// it can only be denied or opened.
public func approvalNotice(_ code: String?) -> (text: String, whole: Bool) {
  guard canAllow(code), let code else { return (code.map { String(spelledOut($0, strict: true).prefix(140)) + "… Open to read the rest." } ?? nothingToShow, false) }
  let text = spelledOut(code, strict: true)
  if text.count <= 150, text.filter(\.isNewline).count < 3 { return (text, true) }
  let short = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(3).joined(separator: "\n").prefix(140)
  return ("\(short)… Open to read the rest.", false)
}
