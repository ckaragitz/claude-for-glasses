import Foundation

/// Takes out of a report whatever says who, whose or which. Claude leaves those out when it writes, and this looks again on the iPhone,
/// with what only the iPhone knows: the names in their memory, their projects, their computers. In doubt, it's left out.
public struct PrivateDetails: Sendable {
  public static let leftOut = "[left out]"

  /// Anything they'd recognize by name: projects, computers, brands, agents, jobs.
  private var names: Set<String> = []
  /// People, whose names can be words too: "Will" is one, "will" isn't.
  private var people: Set<String> = []
  /// Written with a capital in the middle of what they said.
  private var capitals: Set<String> = []

  public init(names: [String] = [], people: [String] = []) {
    add(names)
    for p in people {
      // Typed in a hurry, "sam" is Sam too.
      let words = Self.words(p).map { $0.prefix(1).uppercased() + $0.dropFirst() }
      // "Anna Berg" is also Anna, and Mrs. Berg.
      self.people.formUnion(words.filter { ($0.count > 1 || Self.caseless($0.first)) && (!Self.ours($0) || Self.months.contains($0.lowercased())) })
      if words.count > 1 { add([p]) }
    }
  }

  public mutating func add(_ more: [String]) {
    // "acme/photo-book" is a repository of Acme's, and "~/Dev/photo-book" is a folder. Both are called "photo-book".
    // "Before/after" in the title of a job is neither.
    let parts = more.flatMap { n -> [String] in
      let at = n.contains(" ") && n.first != "/" && n.first != "~" ? [] : n.split(separator: "/").map(String.init)
      return [n] + (at.count > 1 ? [at[at.count - 1]] + (at.count == 2 && n.first != "/" && n.first != "~" ? [at[0]] : []) : [])
    }
    for n in parts {
      let words = Self.words(n)
      // A project called "Glasses app" says nothing about anyone, and without those words there'd be no report.
      guard words.joined().count > 1, !words.allSatisfy({ Self.ours($0) || Self.everyday.contains($0.lowercased()) }) else { continue }
      names.insert(words.joined(separator: " "))
    }
  }

  /// Learns the names in something they said.
  public mutating func heard(_ said: [String]) {
    for s in said { for w in Self.midSentence(in: s) where !Self.ours(w.word) { capitals.insert(w.word.lowercased()) } }
  }

  public func clean(_ text: String) -> String {
    var t = text.replacingOccurrences(of: #"[\u200B-\u200F\u2060\uFEFF]"#, with: "", options: .regularExpression)
    for p in Self.patterns { t = t.replacingOccurrences(of: p, with: Self.leftOut, options: [.regularExpression, .caseInsensitive]) }
    t = Self.longNumbers(t)
    // The longest first, so "Photo Book Two" doesn't leave a "Two".
    for n in names.sorted(by: { $0.count > $1.count }) {
      let words = n.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: #"[\s_.\-/]*"#)
      t = t.replacingOccurrences(of: Self.whole(words, n), with: Self.leftOut, options: [.regularExpression, .caseInsensitive])
    }
    for p in people { t = t.replacingOccurrences(of: Self.whole(NSRegularExpression.escapedPattern(for: p), p), with: Self.leftOut, options: .regularExpression) }
    // Any other name. At the start of a sentence every word has a capital, so there it takes having heard it as one.
    for w in Self.capitalized(in: t).reversed() where !Self.ours(w.word) && (w.inside || capitals.contains(w.word.lowercased())) {
      t.replaceSubrange(w.range, with: Self.leftOut)
    }
    let hole = NSRegularExpression.escapedPattern(for: Self.leftOut)
    return t.replacingOccurrences(of: "\(hole)(['’]s)?([\\s,&-]*(and )?\(hole))+", with: Self.leftOut, options: .regularExpression)
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
  }

  // MARK: What gives something away by its shape

  private static let patterns = [
    // Keys and tokens
    #"\b(sk|pk|rk|xi|ghp|gho|ghs|ghu|ghr|github_pat|glpat|xox[a-z]|akia|aiza|ya29|eyj)[-_a-z0-9][-_a-z0-9.]{7,}"#,
    // Email, also the way it's said
    #"[\w.+-]+@[\w-]+(\.[\w-]+)+"#, #"\b[\w.]+ at [\w-]+ dot (com|net|org|io|dev|app|ai|co|edu|gov|me|de|uk|fr|es|it|nl|ch|at|eu|us|ca|au)\b"#,
    // Links, addresses of computers, and @names, which GitHub would tell someone about
    #"\b[a-z][a-z0-9+.-]*://\S+"#, #"\b(?!(claude\.ai|github\.com|anthropic\.com)\b)([a-z0-9-]+\.)+(com|net|org|io|dev|app|ai|co|edu|gov|me|local|internal|lan|home|cloud|xyz|info|biz|de|uk|fr|es|nl|ch|eu|us|ca)\b(:\d+)?(/\S*)?"#,
    #"\b\d{1,3}(\.\d{1,3}){3}(:\d+)?\b"#, #"(?<!\w)@[\w-]+(/[\w-]+)?"#,
    // Paths and files
    #"(?<![\w/])(~|\.{1,2})?/[\w.@-]+(/[\w.@-]*)*"#, #"\b[a-z]:\\\S+"#,
    #"\b[\w-]+\.(pdf|docx?|xlsx?|pptx?|csv|txt|md|rtf|pages|numbers|key|swift|tsx?|jsx?|py|rb|go|rs|java|kt|cpp|sh|json|ya?ml|toml|html?|css|sql|env|png|jpe?g|heic|gif|mov|mp4|mp3|wav|zip)\b"#,
    // A long run of letters and digits: an ID, or a key nobody knows the shape of
    #"(?<![\w-])(?!claude-)(?=[\w-]*\d)(?=[\w-]*[a-z])[\w-]{16,}(?![\w-])"#,
  ]

  /// Phones, accounts, cards: seven digits or more, however they're spaced.
  private static func longNumbers(_ text: String) -> String {
    var t = text
    guard let r = try? NSRegularExpression(pattern: #"(?<![\w.])\+?\(?\d[\d ().\-]{5,}\d(?!\w)"#) else { return t }
    for m in r.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() {
      if let at = Range(m.range, in: t), t[at].filter(\.isNumber).count > 6 { t.replaceSubrange(at, with: leftOut) }
    }
    return t
  }

  /// Not in the middle of another word. Scripts without capitals often have no spaces either, so a name there counts anywhere.
  private static func whole(_ p: String, _ name: String) -> String {
    (caseless(name.first) ? "" : #"(?<![\p{L}\p{N}])"#) + p + (caseless(name.last) ? "" : #"(?![\p{L}\p{N}])"#)
  }

  private static func caseless(_ c: Character?) -> Bool { c.map { $0.isLetter && !$0.isUppercase && !$0.isLowercase } ?? false }

  /// "photo-book", "PhotoBook" and "Photo Book" are the same two words.
  private static func words(_ s: String) -> [String] {
    s.replacingOccurrences(of: #"([\p{Ll}0-9])(\p{Lu})"#, with: "$1 $2", options: .regularExpression)
      .split { !$0.isLetter && !$0.isNumber }.map(String.init)
  }

  // MARK: Names by their capital

  private struct Capital {
    var word: String
    var range: Range<String.Index>
    /// In the middle of a sentence, or in quotes.
    var inside: Bool
  }

  private static func capitalized(in t: String) -> [Capital] {
    guard let r = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}\[])\p{Lu}[\p{L}\p{N}]*(?:[-'’](?!s\b)[\p{L}]+)*"#) else { return [] }
    return r.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { m in
      guard let at = Range(m.range, in: t) else { return nil }
      let before = t[..<at.lowerBound]
      let start = before.trimmingCharacters(in: .whitespaces).isEmpty || before.range(of: #"([.!?:]\s+|\n\s*([-*•]\s*)?)$"#, options: .regularExpression) != nil
      return Capital(word: String(t[at]), range: at, inside: !start)
    }
  }

  private static func midSentence(in t: String) -> [Capital] { capitalized(in: t).filter(\.inside) }

  /// A word that's about the app and the things it works with, or that has a capital for another reason.
  private static func ours(_ word: String) -> Bool {
    let w = word.lowercased().replacingOccurrences(of: "’", with: "'")
    return known.contains(w) || known.contains(w.replacingOccurrences(of: #"('s|s)$"#, with: "", options: .regularExpression))
      || w.split(separator: "-").count > 1 && w.split(separator: "-").allSatisfy { known.contains(String($0)) }
  }

  /// "April" and "June" are people too, once there's one in their memory.
  private static let months: Set<String> = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]

  /// What a folder or a job can be called without saying anything about anyone. A report has these in every other sentence.
  private static let everyday: Set<String> = Set("""
    work works working worked play stuff things thing misc other others old temp tmp main master dev develop build builds release src source lib packages scripts tools data repo repos repository workspace
    web website site page pages server client backend frontend mobile desktop service in on off out up down before after over under again all any both not and or
    fix fixed bugs update updates change changes add added make making clean cleanup check review draft drafts first last one two three time day days week today tomorrow
    sign signup login logout read write reading writing open close start end show hide move left right top bottom with without for from to of at by is it was were be been
    """.split { $0 == " " || $0 == "\n" }.map(String.init))

  private static let known: Set<String> = months.union("""
    i i'm i'd i'll i've a an the and or but it this that
    claude clawd anthropic opus sonnet haiku fable cowork code api mcp sdk ai cli
    meta ray-ban ray ban display neural band apple iphone ipad mac macs macbook ios macos siri airpods android windows watch bluetooth wi-fi wifi
    google gmail drive calendar docs slides github elevenlabs slack notion zoom safari chrome tailscale wear
    app glasses screen display home chat look assistant agent agents job jobs plan plans board session sessions question questions answer answers approval approvals
    reminder reminders timer timers memory note notes list settings privacy voice feedback help quiet listening local remote defaults cloud computer heads-up heads up brand kit kits
    talk listen back next previous more done save send start over cancel skip change say try again go ahead log continue yes no stop remove read aloud full short open allow deny
    later queue wrap keep going waiting got ready thinking wearer bug idea issue report photo photos picture camera button buttons text type error message
    skill skills web search claude's email emails file files document documents deck decks project projects task tasks test tests demo new my
    ok okay am pm pdf url pr ui id qr tv usb gps lte hud vpn faq html json csv sms led cpu gpu ram hz db ms
    english spanish french german italian portuguese dutch japanese chinese korean
    monday tuesday wednesday thursday friday saturday sunday
    meeting meetings call calls message messages person people name names team someone their they
    """.split { $0 == " " || $0 == "\n" }.map(String.init))
}
