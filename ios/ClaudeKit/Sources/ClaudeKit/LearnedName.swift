import Foundation

// How the glasses write this wearer's "Claude". It depends on the voice: "cloud" for one, for another a word nobody would think of.
// So they can say the name a few times, and pick what the glasses made of it.

extension VoiceRouter {
  /// What the glasses wrote when the wearer said the name.
  public enum NameTry: Equatable, Sendable {
    case works
    /// Not the name yet, but it can be.
    case new(String)
    /// As the name it would turn every other sentence into one for Claude.
    case common(String)
  }

  public static func tried(_ heard: String, learned: [String] = []) -> NameTry? {
    var words = plain(heard).split(separator: " ").map(String.init)
    if words.count > 1, ["hey", "hi", "hello", "ok", "okay", "yo", "so", "oh", "well"].contains(words[0]) { words.removeFirst() }
    guard let first = words.first else { return nil }
    func known(_ name: String) -> Bool { addressed(name + " what time is it") == "what time is it" }
    // One or two words are the name on its own, unless it's the name twice, or with a request. In a longer one they said more after it.
    let name = words.count == 2 && words[1] != first && addressed("cloud " + words[1]) == nil ? words.joined(separator: " ") : first
    if withName(heard, learned) != heard || known(name) || known(first) { return .works }
    return name.count < 3 || name.split(separator: " ").allSatisfy({ common.contains(String($0)) }) ? .common(name) : .new(name)
  }

  /// `text` with their own word for the name written as "cloud". Then everything that's known about "cloud" holds for it too: it counts before a
  /// pause or a request, and not in the middle of a sentence. Over Claude's voice (`own`) it can come later, unless Claude just said it.
  public static func withName(_ text: String, _ learned: [String], over own: String? = nil) -> String {
    let said = own.map { " \(plain($0)) " }
    let names = learned.map(plain).filter { !$0.isEmpty && said?.contains(" \($0) ") != true }.sorted { $0.count > $1.count }
      // They're kept without what `plain` drops: "C-Lo" is "c lo".
      .map { $0.replacingOccurrences(of: "'", with: "['’]").replacingOccurrences(of: " ", with: "[^A-Za-z0-9']+") }
    guard !names.isEmpty else { return text }
    let before = own == nil ? "^\\s*(?:(?:um|uh|so|oh|well|ok|okay|yo|hey|hi|hello)[,.!]?\\s+)?" : "(?<!\\S)", odd = "[^A-Za-z0-9'’\\s,.!?:]*"
    // Only the first one: "clock, add a clock to the page".
    guard let r = text.range(of: "\(before)\(odd)(?:\(names.joined(separator: "|")))\(odd)(?=$|[\\s,.!?:])", options: [.regularExpression, .caseInsensitive]),
          let lead = text[r].range(of: before, options: [.regularExpression, .caseInsensitive]) else { return text }
    return text.replacingCharacters(in: lead.upperBound..<r.upperBound, with: "cloud")
  }

  /// More than the name, while they're trying it out: "Claude, what time is it?" The name a few times in a row isn't,
  /// also when one of those comes out as a word that isn't known yet: "Claude. Clyde."
  public static func asksSomething(_ heard: String, learned: [String] = [], projects: [String] = []) -> Bool {
    var rest = heard, called = false
    while !rest.isEmpty, let more = addressed(withName(rest, learned), projects: projects) {
      rest = more
      called = true
    }
    return called && Set(plain(rest).split(separator: " ")).count > 2 && rest.range(of: "^\\s*\(request)", options: [.regularExpression, .caseInsensitive]) != nil
  }

  /// Something the app does, and not a question for Claude.
  public static func isCommand(_ text: String) -> Bool {
    if case .ask = route(text) { false } else { true }
  }

  private static let common: Set<String> = [
    "the", "a", "an", "and", "or", "but", "so", "if", "i", "i'm", "you", "he", "she", "it", "it's", "we", "they", "this", "that", "that's", "these", "those", "there", "here",
    "what", "what's", "who", "how", "why", "when", "where", "which", "is", "are", "was", "were", "do", "does", "did", "don't", "can", "will", "would", "should", "have", "has", "had",
    "yes", "yeah", "yep", "no", "nope", "okay", "ok", "right", "well", "now", "then", "just", "like", "not", "to", "in", "on", "at", "for", "of", "with", "my", "your", "our", "his", "her",
    "one", "two", "three", "all", "good", "great", "thanks", "thank", "please", "hello", "hi", "hey", "oh", "look", "listen", "wait", "sorry", "maybe", "let", "let's", "go", "get", "got",
    "see", "know", "think", "want", "need", "stop", "next", "back",
  ]
}
