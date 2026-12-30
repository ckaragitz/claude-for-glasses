import Foundation

// Memory as text people can read, copy and paste. That's how it comes in from the Claude app, which only a chat
// there can read, and how a copy is saved. Reading it happens on the phone and costs nothing.

public enum MemoryText {
  /// What to ask in a chat with Claude. The answer is one block, so the Claude app copies it with one tap.
  public static let ask = """
    Write out everything you remember about me, so I can add it to my glasses app. Go through all of it: my family and the people I know, my work and projects, decisions, what I still have to do, where I live and what I like.

    Put it all in one code block and use exactly this layout, one thing per line:

    ## People
    - Name: who they are to me and what matters about them
    ## Projects
    - Name: what it is and where it stands
    ## Decisions
    - Two to five words: what I decided and why
    ## To-dos
    - What I still have to do
    ## Good to know
    - Two to five words: the fact, in a sentence that makes sense on its own

    Write it the way I would say it: "my sister", not "your sister". Leave out passwords, card and account numbers, and anything you're not sure of.
    """

  // MARK: Writing

  /// Everything but finished to-dos, in the layout that `read` takes back.
  public static func write(_ g: MemoryGraph) -> String {
    var out = ["# What Claude remembers about me"]
    for kind in MemoryNode.Kind.allCases {
      let nodes = g.nodes.filter { $0.kind == kind && $0.done == nil }.sorted { $0.updated > $1.updated }
      guard !nodes.isEmpty else { continue }
      out.append("\n## \(heading(kind))")
      for n in nodes {
        let more = [n.owner.map { "owner: \($0)" }, n.due.map { "due: \($0)" }].compactMap { $0 }.joined(separator: "; ")
        // Several facts are a line each, under the same name. Reading puts them together again.
        let facts = MemoryGraph.lines(n.note), all = facts.count < 2 || n.isSentence ? [MemoryGraph.flat(n.said)] : facts.map { "\(flat(n.name)): \(flat($0))" }
        for (i, said) in all.enumerated() { out.append("- " + said + (i > 0 || more.isEmpty ? "" : " (\(flat(more)))")) }
      }
    }
    return out.joined(separator: "\n") + "\n"
  }

  private static func heading(_ k: MemoryNode.Kind) -> String {
    switch k {
    case .person: "People"
    case .project: "Projects"
    case .decision: "Decisions"
    case .todo: "To-dos"
    case .fact: "Good to know"
    }
  }

  private static func flat(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

  // MARK: Reading

  private struct Section {
    var kind = MemoryNode.Kind.fact
    /// What a heading said, when it's more than a kind: "Home network".
    var topic: String?
  }

  /// The facts in some text: Claude's answer to `ask`, its memory files, a saved copy, or a plain list.
  /// Anything it can't place becomes a fact in the words it was in.
  public static func read(_ text: String) -> [MemoryDelta.Entry] {
    var found: [MemoryDelta.Entry] = []
    var section = Section(), under: Section?
    /// How far in the last bullet was, and whether the next line can still belong to it.
    var indent = 0, open = false
    var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    lines = withoutFrontMatter(lines)

    for raw in lines {
      let line = raw.trimmingCharacters(in: .whitespaces)
      if line.isEmpty { open = false; continue }
      if line.hasPrefix("```") || line.hasPrefix("<!--") || line.allSatisfy({ "-*_=".contains($0) }) { continue }
      if let title = title(line) {
        section = Self.section(title)
        under = nil
        open = false
        continue
      }
      let deep = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
      guard let m = line.wholeMatch(of: /(?:[-*•–]|\d{1,3}[.)])\s+(.+)/) else {
        // The rest of a line that was wrapped.
        if open, deep > indent, !found.isEmpty { found[found.count - 1].note += " " + plain(line); continue }
        open = false
        if chatter(line) { continue }
        found += [entry(line, in: section)].compactMap { $0 }
        continue
      }
      let said = String(m.1)
      if deep > indent + 1, open || under != nil {
        // Under "Family:" each line is its own. Under "Ana: my sister" it's more about her.
        if let under { found += [entry(said, in: under)].compactMap { $0 }; continue }
        if let last = found.indices.last {
          let more = plain(said)
          found[last].note += found[last].note.isEmpty ? more : (found[last].note.last.map { ".!?".contains($0) } == true ? " " : "; ") + more
          continue
        }
      }
      indent = deep
      under = nil
      let words = plain(said)
      if words.hasSuffix(":"), words.split(separator: " ").count <= 4 {
        let inner = Self.section(String(words.dropLast()))
        // Within "People", a group is still people.
        under = inner.topic != nil && section.kind != .fact ? Section(kind: section.kind, topic: inner.topic) : inner
        open = false
        continue
      }
      open = false
      if let e = entry(said, in: section) { found.append(e); open = true }
    }
    return Array(together(found).prefix(1000))
  }

  /// The notes at the top of a memory file ("name: …" between two lines of dashes) are about the file, not the wearer.
  private static func withoutFrontMatter(_ lines: [String]) -> [String] {
    var out: [String] = [], i = 0
    while i < lines.count {
      if lines[i].trimmingCharacters(in: .whitespaces) == "---", i + 1 < lines.count, lines[i + 1].firstMatch(of: /^\w[\w-]*:/) != nil,
         let end = lines[(i + 1)...].prefix(20).firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
        i = end + 1
        continue
      }
      out.append(lines[i])
      i += 1
    }
    return out
  }

  /// "## People", "**People**" or "People:" on a line of its own.
  private static func title(_ line: String) -> String? {
    if let m = line.wholeMatch(of: /#{1,6}\s+(.+?)\s*#*/) { return plain(String(m.1)) }
    if let m = line.wholeMatch(of: /(?:\*\*|__)([^*_]+)(?:\*\*|__):?/) { return plain(String(m.1)) }
    guard line.hasSuffix(":"), line.split(separator: " ").count <= 4, line.first?.isLetter == true else { return nil }
    return plain(String(line.dropLast()))
  }

  private static func section(_ title: String) -> Section {
    let t = " " + title.lowercased().replacingOccurrences(of: "-", with: " ").filter { $0.isLetter || $0 == " " } + " "
    func has(_ words: [String]) -> Bool { words.contains { t.contains(" \($0) ") } }
    let general = t.split(separator: " ").allSatisfy { filler.contains(String($0)) }
    let topic: String? = general ? nil : String(title.trimmingCharacters(in: CharacterSet(charactersIn: ": ")).prefix(60))
    if has(["to do", "to dos", "todo", "todos", "tasks", "action items", "open items", "next steps"]) { return Section(kind: .todo) }
    if has(["decision", "decisions", "decided"]) { return Section(kind: .decision) }
    if has(["project", "projects"]) { return Section(kind: .project) }
    if has(["people", "person", "contacts", "relationships"]) { return Section(kind: .person) }
    if has(["family", "friends", "colleagues", "coworkers", "team", "relatives", "children", "kids"]) { return Section(kind: .person, topic: topic) }
    return Section(topic: topic)
  }

  /// Headings that only say it's about them.
  private static let filler: Set<String> = [
    "about", "me", "you", "the", "user", "my", "your", "what", "claude", "remembers", "remember", "knows", "of", "and", "s", "good", "to", "know", "facts", "fact",
    "personal", "preferences", "preference", "profile", "memory", "memories", "overview", "general", "other", "misc", "miscellaneous", "notes", "identity", "basics",
    "background", "likes", "summary", "context", "details", "information", "info", "things", "everything", "key", "important", "i", "more",
  ]

  /// "Here's everything I remember about you" isn't one of the things.
  private static func chatter(_ line: String) -> Bool {
    line.firstMatch(of: /(?i)^(here(?:'|’)?s|here is|here are|sure|of course|certainly|let me know|that(?:'|’)?s (?:everything|all|what)|this is (?:everything|all|what)|i (?:don(?:'|’)?t|do not) (?:have|remember)|if (?:you|anything))\b/) != nil
  }

  /// Without Markdown, and without the date it was noted.
  private static func plain(_ s: String) -> String {
    var t = s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
    t = t.replacing(/\[([^\]]+)\]\((?:https?:|\/|#)[^)]*\)/) { String($0.1) }
    if let m = t.firstMatch(of: /^\s*(?:\[(?:\d{4}-\d{2}(?:-\d{2})?|[Uu]nknown|[Dd]ate unknown)\]|\d{4}-\d{2}-\d{2})\s*[-–—:]\s*/) { t.removeSubrange(m.range) }
    return flat(t)
  }

  private static func entry(_ said: String, in s: Section) -> MemoryDelta.Entry? {
    var text = said, kind = s.kind
    if let m = text.firstMatch(of: /^\[([ xX])\]\s+/) {
      // Ticked off already.
      if m.1 != " " { return nil }
      text.removeSubrange(m.range)
      kind = .todo
    }
    text = plain(text)
    // "[person] Ana: …" is how memory is written for Claude, so that comes back in too.
    if let m = text.firstMatch(of: /^\[(person|project|decision|todo|fact)\]\s+/) {
      kind = MemoryNode.Kind(rawValue: String(m.1)) ?? kind
      text.removeSubrange(m.range)
    }
    guard text.contains(where: \.isLetter) else { return nil }
    var owner: String?, due: String?
    if kind == .todo, let m = text.firstMatch(of: /\s*\((?:owner: ([^;)]+))?(?:; )?(?:due: ([^)]+))?\)$/), m.1 != nil || m.2 != nil {
      owner = m.1.map(String.init)
      due = m.2.map(String.init)
      text.removeSubrange(m.range)
    }

    var name = "", note = text
    if let cut = split(text, most: kind == .person || kind == .project ? 6 : 5) {
      (name, note) = cut
      // "Ana (my sister): a vet"
      if kind == .person, let m = name.wholeMatch(of: /([^(]+?)\s*\(([^)]+)\)/) { (name, note) = (String(m.1), "\(m.2); \(note)") }
    } else if kind == .person {
      if let m = text.wholeMatch(of: /([^(:]{2,40}?)\s*\(([^)]+)\)/) { (name, note) = (String(m.1), String(m.2)) }
      else if let m = text.firstMatch(of: /^((?:\p{Lu}[\p{L}'’-]*\s+){0,2}\p{Lu}[\p{L}'’-]*)(?:,| (?:is|works|lives|has|likes|was|runs)\b)/) { name = String(m.1) }
      else if text.split(separator: " ").count <= 3, text.first?.isUppercase == true { (name, note) = (text, "") }
    } else if kind == .project, text.split(separator: " ").count <= 6 { (name, note) = (text, "") }
    // Nobody's name in it, so it's about people but not one of them.
    if name.isEmpty, kind != .todo { kind = .fact }
    if kind == .fact, let topic = s.topic {
      if name.isEmpty { note = note.localizedCaseInsensitiveContains(topic) ? note : "\(topic): \(note)" }
      else if !name.localizedCaseInsensitiveContains(topic) { name = "\(topic): \(name)" }
    }
    return .init(kind: kind, name: String(name.prefix(120)), note: String(note.prefix(2000)), owner: owner, due: due)
  }

  /// "Ana: my sister" or "Ana – my sister". Not "Up at 7:30", and not a long sentence that happens to have a colon.
  private static func split(_ text: String, most: Int) -> (String, String)? {
    let cuts = [": ", " – ", " — ", " - "].compactMap { text.range(of: $0) }
    guard let cut = cuts.min(by: { $0.lowerBound < $1.lowerBound }) else { return nil }
    let name = text[..<cut.lowerBound].trimmingCharacters(in: .whitespaces), note = text[cut.upperBound...].trimmingCharacters(in: .whitespaces)
    guard !name.isEmpty, !note.isEmpty, name.count <= 60, name.split(separator: " ").count <= most, name.contains(where: \.isLetter) else { return nil }
    return (name, note)
  }

  /// Two lines about the same thing are one entry, with a line for each.
  private static func together(_ all: [MemoryDelta.Entry]) -> [MemoryDelta.Entry] {
    var out: [MemoryDelta.Entry] = [], at: [String: Int] = [:]
    for e in all {
      let key = "\(e.kind.rawValue) " + (e.name.isEmpty ? "=" + e.note : e.name).lowercased()
      guard let i = at[key] else { at[key] = out.count; out.append(e); continue }
      if !e.name.isEmpty, !e.note.isEmpty, !MemoryGraph.has(out[i].note, e.note) {
        out[i].note += (out[i].note.isEmpty ? "" : "\n") + e.note
      }
    }
    return out
  }
}
