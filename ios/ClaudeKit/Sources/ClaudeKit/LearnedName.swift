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
    func works(_ name: String) -> Bool { learned.contains(name) || addressed(withName(name + " what time is it", learned)) == "what time is it" }
    // One or two words are the name on its own. In a longer one they said more after it.
    let name = words.count == 2 ? words.joined(separator: " ") : first
    if works(name) || works(first) { return .works }
    return name.count < 3 || name.split(separator: " ").allSatisfy({ common.contains(String($0)) }) ? .common(name) : .new(name)
  }

  /// `text` with their own word for the name written as "cloud". Then everything that's known about "cloud" holds for it too: it counts before a
  /// pause or a request, and not in the middle of a sentence. Over Claude's voice (`own`) it can come anywhere, unless Claude just said it.
  public static func withName(_ text: String, _ learned: [String], over own: String? = nil) -> String {
    let said = own.map { " \(plain($0)) " }
    let names = learned.map(plain).filter { !$0.isEmpty && said?.contains(" \($0) ") != true }.sorted { $0.count > $1.count }
      .map { $0.replacingOccurrences(of: " ", with: "\\s+").replacingOccurrences(of: "'", with: "['’]") }
    guard !names.isEmpty else { return text }
    let before = own == nil ? "^(\\s*(?:(?:um|uh|so|oh|well|ok|okay|yo|hey|hi|hello)[,.!]?\\s+)?)" : "(^|\\s)"
    return text.replacingOccurrences(of: before + "(?:\(names.joined(separator: "|")))(?=$|[\\s,.!?:])", with: "$1cloud", options: [.regularExpression, .caseInsensitive])
  }

  private static let common: Set<String> = [
    "the", "a", "an", "and", "or", "but", "so", "if", "i", "i'm", "you", "he", "she", "it", "it's", "we", "they", "this", "that", "that's", "these", "those", "there", "here",
    "what", "what's", "who", "how", "why", "when", "where", "which", "is", "are", "was", "were", "do", "does", "did", "don't", "can", "will", "would", "should", "have", "has", "had",
    "yes", "yeah", "yep", "no", "nope", "okay", "ok", "right", "well", "now", "then", "just", "like", "not", "to", "in", "on", "at", "for", "of", "with", "my", "your", "our", "his", "her",
    "one", "two", "three", "all", "good", "great", "thanks", "thank", "please", "hello", "hi", "hey", "oh", "look", "listen", "wait", "sorry", "maybe", "let", "let's", "go", "get", "got",
    "see", "know", "think", "want", "need", "stop", "next", "back",
  ]
}
