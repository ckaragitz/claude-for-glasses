import Foundation

// Whether they said "Claude", when speech recognition wrote another word. On real glasses that happens a lot: "cloud", "cloth", "clod".
// Those are real words too, so what comes next has to be something people say to Claude, and not about a cloud.

extension VoiceRouter {
  /// What the recognizer writes for "Claude".
  static let alikes = "cloud|cloth|clod|clot|clawed|clawd|claw|claus|clause|laud|quad"

  /// How a request starts, and hardly ever what comes after a real "cloud" or "cloth": not "cloud storage", "cloud is cheaper", "cloud does it all".
  private static let starts: String = {
    let questions = [
      "what(?:['’](?:s|re|d))?", "how(?:['’]s| (?:is|are|was|were|do|does|did|can|could|would|should|to|long|many|much|big|far|old|often|about|late|soon))", "why", "(?:who|where|when)(?:['’]s| (?:is|are|was|were|do|does|did|can|will|should))",
      "which (?:one|of|way|day|time|project|thread|session|job|file|folder)", "(?:can|could|would|will|should|did|do|have|are|were) (?:you|i|we)", "are there", "am i",
      "will (?:it|there|my)", "is (?:it|anyone|anybody|anything|today|tomorrow|my next)", "(?:is|was) there (?:a|an|any)", "was it", "do (?:it|my|they)",
      "did (?:my|anyone|anybody|anything)", "does (?:anyone|anybody|anything)", "any (?:new|news|ideas|emails?|messages|updates?)",
    ]
    let commands = [
      "add(?! ?ons?\\b)", "ask(?! (?:is|was|for|from|prices?)\\b)", "tell", "remind", "remember", "forget", "explain", "summari[sz]e", "define", "calculate", "(?:compare|convert|translate) [^.?!]{2,60}? (?:to|into|and|with|or)", "please(?= \\w)", "let['’]s",
      "let me (?:explain|think|see|know)", "my (?:next|projects?|sessions?|agents?|jobs?|threads?|list|day|calendar|reminders?)", "show me", "give me", "help(?: me)?", "undo", "read", "open(?! source)", "brief me",
      "find (?:me|my|out|a|the|it)", "make (?:me|a)", "set (?:a|an)", "start (?:a|an)", "take (?:notes|a (?:look|photo|picture|note))", "take [^.?!]{2,60}? off (?:my|the) list", "put [^.?!]{2,60}? on (?:my|the) list",
      "turn (?:it|the|this|that|these|my|on|off|up|down)", "look (?:at|up|into|for)", "switch (?:to|over|back)", "go (?:back|home|on|ahead|quiet|through|over|to(?! market))", "check on", "pull up", "bring (?:up|back)",
      "stop (?:it|that|this|the|my|all|talking|listening|working|everything)", "wrap (?:it |this )?up", "never ?mind", "be quiet", "keep going", "prep me", "have an agent", "i (?:want|need) you to", "i['’]d like you to",
      "i (?:just )?(?:found|think there['’]s|think there is|have an idea)", "i['’]m (?:in|at|home|back|visiting)", "there(?:['’]s| is) a (?:bug|glitch)", "report a (?:bug|problem)",
    ]
    // "Cloud build failed" is about a build. "Cloud build the app" isn't, and neither is "cloud log it".
    let doing = "add|allow|approve|book|build|call|cancel|capture|change|check|clean|clear|close|commit|compare|continue|convert|copy|count|create|delete|deny|deploy|describe|design|do|draft|draw|drop|email|end|finish|fix|generate|get|hide"
      + "|keep|list|log|make|mark|merge|message|move|note|order|pause|pick|plan|play|prepare|push|record|refactor|remove|rename|repeat|research|resume|review|run|save|say|schedule|search|send|show|start|test|text|translate|try|update|write"
    // "For the checkout page, can you add Apple Pay?"
    let about = "(?:in|for|on) [^.?!]{2,60}? (?:can|could|will|would) you (?:please |also |just )?(?:\(doing)|explain|find|tell|look|help)"
    let what = "(?:me|my|a|an|it|them|these|those|your|our|some|another|(?:the|this)(?! (?:week|month|year|morning|afternoon|evening|quarter|time|day|night|other|next|last|first))|all (?:my|the|of)|(?:that|all)(?=[\\s.!?]*$))"
    return "(?:\((questions + commands).joined(separator: "|"))|\(about)|(?:\(doing)) \(what))\\b(?!-)"
  }()

  /// Said on their own, and only then: "cloud next", but not "cloud next quarter".
  private static let whole = "(?:next(?: one| page)?|back|previous|stop|cancel|pause|mute|hide|allow|approve|deny|thanks|thank you|done|continue|snooze|repeat|start over|voice (?:on|off)|(?:bigger|larger|smaller) text|desktop view"
    + "|full answer|new (?:task|chat|topic|conversation))[\\s.!?]*$"

  /// What has to come after a word like "Claude". While they're still talking it waits for one word more, unless it's sure without.
  static let request = "(?:\(starts)|\(whole))"
  static let requestSoFar = "(?:\(starts)(?=\\s+\\w)|(?:stop(?: (?:it|that|this|talking|listening))?|undo|never ?mind|be quiet|take notes|wrap up|brief me|help me|go (?:back|home))[\\s.!?]*$)"

  /// "Cloud in Photo Book, add a page". One of their projects comes right after it, so it was the name.
  static func beforeProject(_ text: String, _ projects: [String]) -> Range<String.Index>? {
    guard !projects.isEmpty, let r = text.range(of: "^(?:(?:um|uh|so|oh|well|ok|okay|yo)[,.]?\\s+)?(?:\(alikes))\\s+(?=(?:in|for|on)\\s)", options: [.regularExpression, .caseInsensitive]) else { return nil }
    let said = Array(spoken(String(text[r.upperBound...])).dropFirst())
    // "Cloud for Photo Book is getting expensive" is about its cloud.
    let about: Set<String> = ["is", "isn't", "was", "wasn't", "are", "aren't", "were", "be", "has", "hasn't", "had", "costs", "cost", "will", "won't", "would", "could", "should", "can", "can't", "does", "doesn't", "did", "didn't",
                              "just", "still", "always", "never", "really", "also", "went", "goes", "runs", "works", "failed", "broke", "got", "gets", "keeps", "looks", "makes", "means", "needs", "seems", "and", "or"]
    let kinds: Set<String> = ["project", "folder", "repo", "repository", "directory", "codebase", "app"]
    func starts(_ said: [String], with name: [String]) -> Bool {
      guard !name.isEmpty, said.count > name.count, zip(name, said).allSatisfy({ alike($0, $1) }) else { return false }
      let kind = kinds.contains(said[name.count]), next = said.dropFirst(name.count + (kind ? 1 : 0)).first
      // A project of one word can be any word: "cloud in recipes".
      return (name.count > 1 || kind) && next.map { !about.contains($0) } == true
    }
    let bare = ["the", "my"].contains(said.first ?? "") ? Array(said.dropFirst()) : said
    return projects.map(spoken).contains { starts(said, with: $0) || starts(bare, with: $0) } ? r : nil
  }

  /// Where the name was in what they said. For the log, which never has their words, so that a name nobody heard can be looked into.
  public enum NameHeard: String, Sendable { case first, alike, later, no }
  public static func name(in text: String) -> NameHeard {
    let words = plain(text).split(separator: " ").map(String.init)
    func has(_ w: some Sequence<String>, _ names: String) -> Bool { w.contains { $0.range(of: "^(?:\(names))$", options: .regularExpression) != nil } }
    if has(words.prefix(3), "claude?") { return .first }
    if has(words.prefix(3), alikes) { return .alike }
    return has(words, "claude?|\(alikes)") ? .later : .no
  }
}
