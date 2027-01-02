import Foundation

/// How much Claude says out loud.
public enum SpeechMode: String, Codable, Sendable, CaseIterable {
  case off
  /// One short line. The rest is on the display.
  case short
  /// Whole answers.
  case everything

  /// What it is until they pick one.
  public static let usual = everything
  /// What was saved. One short line used to be the usual, and was saved without anyone picking it, so it only counts when it's their `pick`.
  public static func saved(_ mode: SpeechMode?, pick: Bool) -> SpeechMode {
    guard let mode, pick || mode != .short else { return usual }
    return mode
  }
}

/// An answer as it's said out loud, while it's still being written.
public struct SpokenAnswer: Sendable {
  public let mode: SpeechMode
  private var said = 0, letters = 0
  /// How much was said by the time it last went and did something.
  private var before = 0
  private var lines: [String] = []
  public private(set) var finished = false
  /// In letters. 1500 is about a minute and a half, and nobody can skim a voice.
  private let most: Int

  public init(_ mode: SpeechMode, most: Int = 1500) {
    self.mode = mode
    self.most = most
  }

  /// It goes and does something first, like a search. What it said until now wasn't the answer, so the one line is still to come.
  /// When all of it is said, "I'll look that up" is said right away, and not together with what it found.
  public mutating func goesOn(_ text: String) -> [String] {
    if mode == .short { finished = false; return [] }
    let out = more(Spoken.sentences(text, done: true, headings: true))
    before = said
    return out
  }

  /// What to say next, now that this much is there. `done` when nothing more is coming.
  public mutating func next(_ text: String, done: Bool) -> [String] {
    guard !finished, mode != .off else { return [] }
    let all = Spoken.sentences(text, done: done, headings: mode == .everything)
    defer { if done { finished = true } }
    if mode == .short {
      guard let line = Spoken.short(all, done: done) else { return done && !text.isEmpty ? [Spoken.onDisplay] : [] }
      finished = true
      // Nothing came after what it did, so this is what it said before.
      if lines.contains(line) { return [] }
      lines.append(line)
      // What it leads into is a list, and that's on the display.
      if line.hasSuffix(":") { return [line.dropLast() + ".", Spoken.onDisplay] }
      // Without a word about it, a line that ends early sounds like the voice broke off.
      let start = Spoken.clipped(line)
      return start == line ? [line] : [start, Spoken.restOnDisplay]
    }
    let out = more(all)
    guard done, !finished, !text.isEmpty else { return out }
    if said == 0 { return [Spoken.onDisplay] }
    // It ends with something that's only for reading, so silence isn't the end of it.
    return Spoken.endsUnsaid(text) ? out + [said == before ? Spoken.onDisplay : Spoken.restOnDisplay] : out
  }

  /// The sentences that weren't said yet, until it's enough.
  private mutating func more(_ all: [String]) -> [String] {
    guard !finished, mode != .off else { return [] }
    var out: [String] = []
    for s in all.dropFirst(said) {
      if letters > 0, letters + s.count > most {
        finished = true
        return out + [Spoken.restOnDisplay]
      }
      said += 1
      letters += s.count
      out.append(s)
    }
    return out
  }
}

/// What Claude says out loud. Never code, commands, links or file paths: those are for reading.
public enum Spoken {
  static let onDisplay = "It's on your display."
  static let restOnDisplay = "The rest is on your display."

  // MARK: Answers

  /// The sentences of an answer, without what only makes sense on a screen. Until it's `done`, only the ones that have surely ended.
  static func sentences(_ markdown: String, done: Bool, headings: Bool = false) -> [String] {
    let blocks = parseMarkdown(markdown)
    var out: [String] = []
    for (i, b) in blocks.enumerated() {
      let text: String
      switch b {
      case .code: continue
      case .heading(let t): if headings { text = t } else { continue }
      case .paragraph(let t): text = withoutTable(t)
      case .bullet(let t): text = t
      case .numbered(let n, let t): text = "\(n). \(t)"
      }
      var parts = split(text)
      // More of the last one may still be on its way.
      if !done, i == blocks.count - 1, !parts.isEmpty { parts.removeLast() }
      out += parts.map(aloud).filter { $0.contains(where: \.isLetter) || $0.contains(where: \.isNumber) }
    }
    return out
  }

  /// A table is for reading. It can come right after a line of text.
  private static func withoutTable(_ paragraph: String) -> String {
    if paragraph.hasPrefix("|") { return "" }
    guard paragraph.contains(/\|\s*:?-{2,}/), let from = paragraph.firstIndex(of: "|") else { return paragraph }
    return String(paragraph[..<from])
  }

  /// Whether the last thing in it is code or a table.
  static func endsUnsaid(_ markdown: String) -> Bool {
    switch parseMarkdown(markdown).last {
    case .code: true
    case .paragraph(let t): withoutTable(t) != t
    default: false
    }
  }

  /// The one line that says it: the first sentence, and the next one too when the first is only "Yes."
  static func short(_ sentences: [String], done: Bool) -> String? {
    guard var line = sentences.first else { return nil }
    if line.count < 15 {
      guard sentences.count > 1 || done else { return nil }
      if sentences.count > 1 { line += " " + sentences[1] }
    }
    return line
  }

  /// A long sentence ends early, at a pause.
  static func clipped(_ s: String, _ most: Int = 240) -> String {
    guard s.count > most else { return s }
    let head = s.prefix(most)
    let at = head.lastIndex { ",;:".contains($0) }.flatMap { head.distance(from: head.startIndex, to: $0) > most / 2 ? $0 : nil } ?? head.lastIndex(of: " ") ?? head.endIndex
    return head[..<at] + "."
  }

  /// Where one sentence ends and another begins. "Dr. Lee", "3.5" and "e.g. this" stay whole.
  static func split(_ s: String) -> [String] {
    let c = Array(s)
    var out: [String] = [], from = 0, i = 0
    func add(upTo end: Int) {
      let t = String(c[from..<end]).trimmingCharacters(in: .whitespaces)
      if !t.isEmpty { out.append(t) }
      from = end
    }
    while i < c.count {
      if "。！？".contains(c[i]) { add(upTo: i + 1) } else if ".!?".contains(c[i]) {
        var end = i + 1
        while end < c.count, ".!?\"”’)*_".contains(c[end]) { end += 1 }
        if end < c.count, c[end] == " " {
          let word = String(c[from..<i]).split(separator: " ").last.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) } ?? ""
          let next = c[end...].first { $0.isLetter || $0.isNumber }
          // The number of a list item is the start of what's in it.
          let short = c[i] == "." && (abbreviations.contains(word) || word == "no" && next?.isNumber == true || word.count == 1 && word != "i" && word.first?.isLetter == true || String(c[from..<i]).allSatisfy { $0.isNumber || $0 == " " })
          if !short, c[i] != "." || next?.isLowercase != true { add(upTo: end) }
        }
        i = end
        continue
      }
      i += 1
    }
    add(upTo: c.count)
    return out
  }

  private static let abbreviations: Set = ["mr", "mrs", "ms", "dr", "prof", "st", "vs", "e.g", "i.e", "etc", "approx", "u.s", "u.k", "jr", "sr", "inc", "ltd"]

  /// A sentence without its Markdown, and without what nobody says out loud.
  static func aloud(_ sentence: String) -> String {
    var t = sentence
    t = t.replacing(/!?\[([^\]]*)\]\([^)]*\)/) { String($0.1) }
    // A name in code, like `total`, can be said. A command can't.
    t = t.replacing(/`+([^`]+)`+/) { $0.1.count <= 24 && $0.1.split(separator: " ").count <= 2 ? String($0.1) : "the code on your display" }
    t = plainInline(t)
    t = t.replacing(/https?:\/\/[^\s)>\]]+/) { m in
      let end = String(m.0.reversed().prefix { ".,;:!?".contains($0) }.reversed())
      return (domainOf(String(m.0)) ?? "a link") + end
    }
    // Only the last part of a path: "src/app/Main.swift" is "Main.swift". "And/or" and "24/7" aren't paths.
    let start = #"(^|[\s("])(?:~|\.{1,2})?"#
    t = t.replacingOccurrences(of: start + #"/?(?:[\w.@-]+/)+([\w-]+\.[A-Za-z]\w{0,5})\b"#, with: "$1$2", options: .regularExpression)
    t = t.replacingOccurrences(of: start + #"/(?:[\w.@-]+/)+([\w.-]*\w)"#, with: "$1$2", options: .regularExpression)
    t = t.replacingOccurrences(of: #"(\w)_(?=\w)"#, with: "$1 ", options: .regularExpression)
    t = t.replacingOccurrences(of: #"~(?=\d)"#, with: "about ", options: .regularExpression)
    t = t.replacingOccurrences(of: "→", with: " to ").replacingOccurrences(of: #"\s*—\s*"#, with: ", ", options: .regularExpression)
    t = String(t.filter { c in !"*`#|_~".contains(c) && !c.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F } })
    t = t.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
    // Without an end, the voice runs on into what's next.
    if let last = t.last, last.isLetter || last.isNumber || ")\"”%".contains(last) { t += "." }
    return t
  }

  // MARK: News

  /// A job that's done, and the first thing it says about it. Nobody asked just now, so whole answers are a few sentences here too.
  /// With the job on the display, "Claude, read it to me" says all of it. It isn't there by itself, so that's never said.
  public static func done(_ name: String, _ answer: String, _ mode: SpeechMode) -> [String] {
    var a = SpokenAnswer(mode, most: 400)
    return ["\(called(name)) is done."] + a.next(answer, done: true).filter { ![onDisplay, restOnDisplay].contains($0) }
  }

  /// Only what kind of step it is. The command itself has to be read before it's allowed.
  public static func needsOK(_ name: String, _ action: String = "") -> [String] {
    let what = aloud(action.prefix(1).lowercased() + action.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: ".?"))
    return ["\(called(name)) needs your OK\(what.isEmpty ? "" : " to \(what)")."]
  }

  /// The same for a thread, with what it wants to do in its own words. "Allow" and "yes" are never said here: the microphone hears this too.
  /// `there` when only the Claude app can take the answer.
  public static func asksOK(_ name: String, _ wants: String, there: Bool = false) -> [String] {
    let t = clipped(aloud(wants), 160)
    let quiet = t.isEmpty || t.range(of: #"\b(yes|yeah|yep|allow\w*|approv\w*|do it|go ahead)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    return ["\(called(name)) needs your OK."] + (quiet ? [] : [t]) + (there ? ["That one is answered on your phone."] : quiet ? ["It's on your display."] : [])
  }

  /// "What did I miss?" One alone is said like when it came in, so not all of a long one, and nothing that sounds like a yes.
  public static func missed(_ b: NoticeBook) -> [String] {
    guard b.count == 1, let n = b.needs.first else { return [aloud(b.headline ?? "Nothing new")] }
    return switch n.kind {
    case .approval: n.line.map { asksOK(n.title, $0) } ?? needsOK(n.title)
    case .question where n.line != nil: question(n.title, n.line!, choices: false)
    default: [aloud(n.headline)]
    }
  }

  public static func question(_ name: String, _ text: String, choices: Bool) -> [String] {
    ["\(called(name)) has a question."] + sentences(text, done: true).prefix(3).map { clipped($0) } + (choices ? ["The choices are on your display."] : [])
  }

  /// The plan is up. Its steps are only read out for someone who wants everything read.
  /// What they could say back is never said here: the microphone hears this too, and it must not take it for their yes.
  public static func plan(_ name: String, _ plan: TaskPlan?, _ mode: SpeechMode) -> [String] {
    guard let plan else { return ["\(called(name)) needs a look. There's no plan yet."] }
    let what = mode == .everything ? plan.steps.enumerated().map { "\($0.offset + 1). \(aloud($0.element))" } : [plan.result ?? plan.steps.first ?? ""].map { clipped(aloud($0)) }
    return ["The plan for \(called(name)) is ready."] + what.filter { !$0.isEmpty }.map { ".!?".contains($0.last!) ? $0 : $0 + "." } + ["Want me to start?"]
  }

  /// A report about this app. That it goes out with "log it" is only on the display: the microphone hears this too.
  public static func feedback(_ question: String, choices: Bool) -> [String] {
    ["About your report."] + sentences(question, done: true).prefix(2).map { clipped($0) } + (choices ? ["The choices are on your display."] : [])
  }
  public static func feedbackReady() -> [String] { ["Your report is on your display, just as everyone will read it."] }

  public static func waiting(_ name: String) -> [String] { ["\(called(name)) is waiting for you."] }

  /// Why is on the display.
  public static func failed(_ name: String) -> [String] { ["\(called(name)) didn't finish."] }

  public static func reminder(_ r: Reminder) -> [String] { [aloud(r.isTimer ? r.title : "Reminder: \(r.title)")] }

  public static func headsUp(_ h: DayPlan.HeadsUp, at now: Date = Date()) -> [String] {
    let minutes = Int((h.start.timeIntervalSince(now) / 60).rounded())
    let when = minutes < 1 ? "now" : minutes == 1 ? "in a minute" : "in \(minutes) minutes"
    return [aloud("\(h.title) starts \(when)\(h.with.isEmpty ? "" : ", with \(h.with)")")] + h.lines.prefix(1).map(aloud)
  }

  /// "family-photos" is said as "family photos".
  private static func called(_ name: String) -> String {
    let t = aloud(name.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")).trimmingCharacters(in: CharacterSet(charactersIn: "….: "))
    return t.isEmpty ? "Your job" : clipped(t, 60).trimmingCharacters(in: CharacterSet(charactersIn: "."))
  }

  // MARK: Hearing itself

  /// The glasses' microphone hears their own speakers. This is what the wearer said, out of what was heard while `said`
  /// was being spoken. Nil when it was only Claude. `afterwards` when it had been silent for a while by then.
  public static func wearer(_ heard: String, over said: String, projects: [String] = [], learned: [String] = [], afterwards: Bool = false) -> String? {
    wearer(heard, over: said, projects: projects, learned: learned, afterwards: afterwards, names: [])
  }

  /// What has come after `sent` in the same sentence. A request goes out after a pause, and the glasses may not call its sentence over by then.
  /// Then they write Claude's answer behind it, or the next thing that's said. All of it when it isn't the same sentence after all.
  public static func more(_ heard: String, after sent: String) -> String {
    func each(_ s: String) -> [String] { s.split(whereSeparator: \.isWhitespace).map { VoiceRouter.soundsLikeName(String($0)) ? name : VoiceRouter.plain(String($0)) } }
    let old = each(sent), now = Array(each(heard).prefix(2 * old.count + 4))
    // The glasses may have changed some of it since: "seven thirty" is "7:30" by now. So it ends where the fewest words differ.
    var differ = Array(0...now.count)
    for (i, word) in old.enumerated() {
      var next = [i + 1]
      for (j, other) in now.enumerated() { next.append(min(differ[j] + (word == other ? 0 : 1), differ[j + 1] + 1, next[j] + 1)) }
      differ = next
    }
    // When it can end in several places, then rather before the next "Claude" than after it.
    let ends = differ.indices.map { (at: $0, off: differ[$0], after: now.indices.contains($0) && now[$0] == name ? 0 : 1) }
    guard let end = ends.min(by: { ($0.off, $0.after, -$0.at) < ($1.off, $1.after, -$1.at) }), 2 * end.off <= old.count else { return heard }
    return heard.split(whereSeparator: \.isWhitespace).dropFirst(end.at).joined(separator: " ")
  }

  /// Whether Claude's own voice is in this, when Claude had begun to answer and they may have gone on all the same.
  public static func hasOwn(_ said: String, in heard: String) -> Bool {
    let own = list(said), words = list(heard)
    // Two words in a row that Claude says too are Claude's. So is the one that Claude has just begun with.
    let pairs = Set(zip(own, own.dropFirst()).map { "\($0) \($1)" })
    return words.first.map { $0 == own.first } == true || zip(words, words.dropFirst()).contains { pairs.contains("\($0) \($1)") }
  }

  /// How many words came before theirs.
  public static func cameIn(_ mine: String, in heard: String) -> Int { max(0, list(heard).count - list(mine).count) }

  /// The same sentence a few words later, while Claude is silent and still listening to it. The name has counted `after` that many words,
  /// so whatever follows is theirs, also when it's all in Claude's words. Nil when the name isn't there any more.
  public static func wearer(_ heard: String, after: Int, over said: String, projects: [String] = [], learned: [String] = []) -> String? {
    let named = VoiceRouter.withName(heard, learned, over: said)
    // The words before it may be written a little differently by now.
    let near = named.ranges(of: anyName).map { (mine: String(named[$0.lowerBound...]), off: abs(list(String(named[..<$0.lowerBound])).count - after)) }
      .filter { $0.off <= 2 }.sorted { $0.off < $1.off }.map(\.mine)
    let all = (after == 0 ? [VoiceRouter.withName(heard, learned)] : []) + near
    // Claude may have said a word like it just before: "…in the cloud today Claude, tell me a joke".
    return all.first { VoiceRouter.addressed($0, projects: projects) != nil } ?? all.first
  }

  /// `names` are the wearer's own words for the name, when one of them was written as "cloud" here.
  private static func wearer(_ heard: String, over said: String, projects: [String], learned: [String], afterwards: Bool, names: [String]) -> String? {
    // Just the name is them calling, also when Claude's answer was about Claude.
    if afterwards, VoiceRouter.soundsLikeName(VoiceRouter.withName(heard, learned)) { return heard }
    // Their own word for the name counts wherever they came in.
    let named = VoiceRouter.withName(heard, learned, over: said)
    if named != heard, let mine = wearer(named, over: said, projects: projects, learned: [], afterwards: false, names: learned), VoiceRouter.addressed(mine, projects: projects) != nil || VoiceRouter.soundsLikeName(mine) { return mine }
    let inOrder = list(said), own = Set(inOrder), offered = offers(said)
    /// How much of it is in what Claude's saying.
    func echo(_ s: String) -> Bool {
      let w = words(s)
      return w.isEmpty || Double(w.filter { own.contains($0) }.count) >= 0.6 * Double(w.count)
    }
    /// "Claude, stop" is never an echo, unless that's really what Claude is saying. `before` is what was heard before it.
    func meant(_ s: String, after before: String = "") -> Bool {
      guard let rest = VoiceRouter.addressed(s, projects: projects) ?? (VoiceRouter.soundsLikeName(s) ? "" : nil) else { return false }
      let called = VoiceRouter.plain(s).split(separator: " ").first { VoiceRouter.soundsLikeName(String($0)) }
      let sounds = called.map { ([String($0)] + names).map(consonants) } ?? []
      /// Claude's own word, which the microphone may write as the name. Maybe only its start: "cloth" for "clothing".
      func alike(_ word: String) -> Bool {
        let sound = consonants(word)
        return sounds.contains { near($0, sound) || $0.count > 1 && sound.starts(with: $0) }
      }
      // "Say “undo that” to put it back." So "cloud undo that" is them, doing what it said.
      // Unless Claude was about to say a word like that: "the boat is cloud undo that", when it was "called" and the microphone missed "say".
      if offered.contains(list(rest)) {
        let last = list(before).last
        if !inOrder.indices.contains(where: { i in inOrder[i] == last && inOrder[(i + 1)...].prefix(2).contains(where: alike) }) { return true }
      }
      if own.contains(name) { return !echo(rest) && !rest.isEmpty }
      if rest.isEmpty || VoiceRouter.name(in: s) == .first || !echo(rest) { return true }
      // "Wash the clothes. Add soda" can be heard as "cloth add soda": Claude says those words right after one that sounds like the name.
      guard called != nil else { return false }
      let after = list(rest)
      return !inOrder.indices.contains { i in
        // The microphone misses a few words now and then.
        let next = inOrder[(i + 1)...].prefix(after.count + 5)
        return alike(inOrder[i]) && Double(after.filter { next.contains($0) }.count) >= 0.6 * Double(after.count)
      }
    }
    if meant(heard) { return heard }
    // They talked over it, so its words come first: "…sunny with a high of Claude, stop".
    let marks = heard.ranges(of: anyName)
    // The first one is where they came in: "Claude, run it in the cloud". Unless Claude says its own name, then it's the last.
    for r in own.contains(name) ? marks.reversed() : marks where r.lowerBound > heard.startIndex {
      let mine = String(heard[r.lowerBound...])
      let before = String(heard[..<r.lowerBound])
      if echo(before), meant(mine, after: before) { return mine }
    }
    return echo(heard) ? nil : heard
  }

  private static let name = "claude"
  private static var anyName: Regex<Substring> { /(?i)\b(?:(?:hey|ok|okay)[,.]? )?(?:claude|claud|cloud|cloth|clod|clot|clawed|clawd|claw|clause|laud|quad)\b/ }

  /// What Claude tells them to say. Not with its name, because then its own voice sounds just like them.
  private static func offers(_ said: String) -> [[String]] {
    said.matches(of: /(?i)\b(?:say|or) [“"]([^”"]{1,60})[”"]/).map { list(String($0.1)) }.filter { !$0.isEmpty && !$0.contains(name) }
  }

  private static func words(_ s: String) -> Set<String> { Set(list(s)) }
  private static func list(_ s: String) -> [String] {
    VoiceRouter.plain(s).split(separator: " ").map { VoiceRouter.soundsLikeName(String($0)) ? name : String($0) }
  }

  /// Roughly how a word sounds: "cloud", "crowd" and "called" are all "klt".
  static func consonants(_ word: String) -> [Character] {
    let like: [Character: Character] = ["c": "k", "g": "k", "q": "k", "x": "k", "r": "l", "d": "t", "z": "s", "m": "n", "v": "f", "b": "p"]
    return word.lowercased().filter { $0.isLetter && !"aeiouwyh".contains($0) }.map { like[$0] ?? $0 }.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
  }

  /// At most one of them is another, or missing.
  static func near(_ a: [Character], _ b: [Character]) -> Bool {
    guard abs(a.count - b.count) <= 1 else { return false }
    let front = zip(a, b).prefix { $0 == $1 }.count, back = zip(a.reversed(), b.reversed()).prefix { $0 == $1 }.count
    return front + back >= max(a.count, b.count) - 1
  }
}
