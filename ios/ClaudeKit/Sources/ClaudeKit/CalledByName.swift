import Foundation

// Whether they said "Claude", when speech recognition wrote another word. On real glasses that happens a lot: "cloud", "cloth", "clod".
// Those are real words too, so what comes next has to be something people say to Claude, and not about a cloud.

extension VoiceRouter {
  /// What the recognizer writes for "Claude".
  static let alikes = "cloud|cloth|clod|clot|clawed|clawd"

  /// How a request starts. Nothing here goes on from "cloud" or "cloth" in a normal sentence: "cloud storage", "cloud is cheaper".
  static let requests: String = {
    let questions = [
      "what", "how", "why", "(?:who|where|when)(?:['’]s| (?:is|are|was|were|do|does|did|can|will|should))",
      "which (?:one|of|way|day|time|project|thread|session|job|file|folder)", "(?:can|could|would|will|should|did|do|have|are|were) (?:you|i|we)", "are there", "am i",
      "will (?:it|there|my)", "is (?:it|anyone|anybody|anything|today|tomorrow|my next)", "is there (?:a|an|any)", "was (?:it|there)", "do (?:it|my|they)",
      "did (?:it|my|anyone|anybody|anything)", "does (?:my|anyone|anybody|anything)", "any (?:new|news|ideas|emails?|messages|updates?)",
      // "For the checkout page, can you add Apple Pay?"
      "(?:in|for|on) [^.?!]{2,60}? (?:can|could|will|would) you",
    ]
    let commands = [
      "add(?!-| ?ons?\\b)", "ask", "tell", "remind", "remember", "forget", "explain", "summari[sz]e", "translate", "define", "calculate", "compare", "convert", "please", "let['’]s", "let me", "my (?:next|projects?|sessions?|agents?|jobs?|threads?|list|day|calendar|reminders?)",
      "show me", "give", "help(?: me)?", "undo", "read", "open", "brief me", "find (?:me|my|out|a|the|it)", "make (?:me|a)", "set (?:a|an)", "start (?:a|an)", "take (?:a|the|this|that|it|me|notes)",
      "turn (?:it|the|this|that|these|my|on|off|up|down)", "look (?:at|up|into|for)", "switch (?:to|over|back)", "go (?:back|home|to|on|ahead|quiet|through|over)", "check on", "pull up", "bring (?:up|back)",
      "stop (?:it|that|this|the|my|all|talking|listening|working|everything)", "wrap (?:it |this )?up", "never ?mind", "be quiet", "keep going", "prep me", "i (?:want|need) you to", "i['’]d like you to",
      "i (?:just )?(?:found|think there['’]s|think there is|have an idea)", "i['’]m (?:in|at|home|back|visiting)", "there(?:['’]s| is) a (?:bug|glitch)", "report a (?:bug|problem)",
    ]
    // "Cloud build failed" is about a build. "Cloud build the app" isn't, and neither is "cloud log it".
    let doing = "add|allow|approve|book|build|call|cancel|capture|change|check|clean|clear|close|commit|continue|copy|count|create|delete|deny|deploy|describe|design|do|draft|draw|drop|email|end|finish|fix|generate|get|have|hide|keep"
      + "|list|log|make|mark|merge|message|move|note|order|pause|pick|plan|play|prepare|push|put|record|refactor|remove|rename|repeat|research|resume|review|run|save|say|schedule|search|send|set|show|start|test|text|try|update|write"
    let what = "(?:me|my|a|an|it|them|these|those|your|our|some|another|(?:the|this|that|all)(?! (?:week|month|year|morning|afternoon|evening|quarter|time|day|night|other|next|last|first)))"
    // Said on their own, and only then.
    let whole = "(?:next(?: one| page)?|back|previous|stop|cancel|pause|mute|hide|allow|approve|deny|thanks|thank you|done|continue|snooze|repeat|start over|voice (?:on|off)|(?:bigger|larger|smaller) text|desktop view|full answer"
      + "|new (?:task|chat|topic|conversation))[\\s.!?]*$"
    return "(?:(?:\((questions + commands).joined(separator: "|"))|(?:\(doing)) \(what))\\b|\(whole))"
  }()

  /// "Cloud in Photo Book, add a page". One of their projects comes right after it, so it was the name.
  static func beforeProject(_ text: String, _ projects: [String]) -> Range<String.Index>? {
    guard !projects.isEmpty, let r = text.range(of: "^(?:\(alikes))\\s+(?=(?:in|for|on)\\s)", options: [.regularExpression, .caseInsensitive]),
          project(in: String(text[r.upperBound...]), projects) != nil else { return nil }
    return r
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
