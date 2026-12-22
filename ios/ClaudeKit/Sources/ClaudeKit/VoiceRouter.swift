import Foundation

// "Claude, …" turns into the right thing: an answer, an agent, code, a document.
// It runs on the phone, instantly. Anything it doesn't recognize is a question for Claude.

public enum VoiceCommand: Sendable, Equatable {
  /// Settles the approval that's on the display.
  case approve(Bool)
  /// Someone said "allow" while other people may be talking, so it takes a tap instead.
  case confirmByTap
  case answer(String)
  case ask(String)
  /// Take a photo. `question` is nil when they only said "look at this".
  case look(String?)
  case agent(task: String, name: String?)
  case code(String, cloud: Bool)
  /// Says something to the run that's on the display.
  case followUp(String)
  case switchTo(String)
  /// Turns Assistant on. `about` is what they're working on, if they said.
  case assistant(about: String?)
  /// Wraps Assistant up, optionally sending the result somewhere.
  case wrapUp(Handoff?)
  /// Adds a photo to what Assistant is following.
  case capture
  case nudge
  /// Makes a document or a deck.
  case make(Handoff, String)
  case stop, home, next, back
  case showAgents, showCode
}

/// Where Assistant's work can go.
public enum Handoff: String, Sendable, Equatable, Codable, CaseIterable {
  case document, slides, agent
  /// One page made to be looked at: a flyer, a poster, a one-pager.
  case design
  /// A new Cowork session in the Claude app on the wearer's Mac.
  case cowork
}

/// What the app is showing, which changes what words mean.
public struct VoiceContext: Sendable {
  public var approvalUp = false
  public var options: [String]? = nil
  public var runUp = false
  public var assistantOn = false
  /// A document or deck Claude is working on with the wearer.
  public var draftOpen = false
  public var codeReady = false
  public var onCode = false
  public var onAgents = false
  public var lookOn = false
  public var agents: [String] = []
  public var targets: [String] = []
  public init() {}
}

public enum VoiceRouter {
  /// The words after "Claude", or nil when they weren't talking to Claude.
  /// Speech recognition writes the name a few ways.
  public static func addressed(_ text: String) -> String? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    // "cloud" is a real word, so it only counts with a greeting or a pause after it.
    let pattern = #"^(?:(?:hey|hi|ok|okay|yo)[,.!]?\s+(?:claude|claud|clawed|clod|cloud)|claude|claud|cloud(?=[,.!?]))(?=$|[\s,.!?:])[\s,.!?:]*"#
    guard let r = t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
    return String(t[r.upperBound...])
  }

  public static func route(_ said: String, _ ctx: VoiceContext = VoiceContext()) -> VoiceCommand {
    let text = said.trimmingCharacters(in: .whitespacesAndNewlines)
    let t = normalize(text)

    // Approvals match whole phrases only: "allow me to explain" must never approve anything.
    if ctx.approvalUp {
      let yes = ["allow", "allow it", "approve", "approve it", "approved", "yes", "yes allow it", "yes do it", "do it", "go ahead", "yes go ahead"]
      let no = ["deny", "deny it", "no", "don't", "dont", "don't do it", "no don't", "reject", "reject it", "not now"]
      if yes.contains(t) { return ctx.assistantOn ? .confirmByTap : .approve(true) }
      if no.contains(t) { return .approve(false) }
    }

    if ["stop", "stop it", "cancel", "never mind", "nevermind", "stop talking"].contains(t) { return .stop }
    if ["home", "go home", "go back home", "close"].contains(t) { return .home }
    if ["next", "more", "next page", "keep going"].contains(t) { return .next }
    if ["back", "previous", "go back", "previous page"].contains(t) { return .back }
    if ["agents", "show agents", "show my agents"].contains(t) { return .showAgents }
    if ctx.codeReady, ["code", "code mode", "show code", "open code"].contains(t) { return .showCode }

    if let options = ctx.options { return .answer(match(text, options)) }

    // Assistant
    if ctx.assistantOn {
      if let r = after(t, ["wrap up", "wrap it up", "wrap this up", "we're done", "we're done here", "that's a wrap", "stop listening", "stop taking notes", "end assistant"]) {
        return .wrapUp(handoff(in: r))
      }
      if t.hasPrefix("send this to") || t.hasPrefix("send it to") || t.hasPrefix("put this in") || t.hasPrefix("put it in") || t.hasPrefix("turn this into") {
        if let h = handoff(in: t) { return .wrapUp(h) }
      }
      if ["capture this", "capture that", "take a picture", "take a photo", "get this", "get that", "add this to the notes", "remember this slide", "save this whiteboard"].contains(t) {
        return .capture
      }
      if ["what should i say", "what do i say", "help me out", "what should i ask", "any ideas"].contains(t) { return .nudge }
    }
    if let r = after(t, ["start assistant", "assistant mode", "assistant", "take notes", "start taking notes", "listen in", "listen to this meeting",
                         "record this meeting", "help me with this meeting", "sit in on this", "work with me", "let's think", "let's work", "i'm working"]) {
      let about = strip(r, ["on ", "through ", "about ", "in ", "for "])
      return .assistant(about: about.isEmpty ? nil : original(about, in: text))
    }

    // Destinations
    if let r = after(t, ["switch to", "switch over to", "use my", "use the", "route to", "send code to"]), !ctx.targets.isEmpty,
       let hit = named(r, ctx.targets) { return .switchTo(hit) }

    // Agents by name: "ask Research to compare…", "tell Bookkeeper…"
    for name in ctx.agents.sorted(by: { $0.count > $1.count }) {
      let n = normalize(name)
      for verb in ["ask", "tell", "have", "get", "send this to", "hand this to"] {
        for form in ["\(verb) \(n) ", "\(verb) the \(n) ", "\(verb) my \(n) "] where t.hasPrefix(form) {
          let task = strip(String(t.dropFirst(form.count)), ["agent ", "to ", "about "])
          if !task.isEmpty { return .agent(task: original(task, in: text), name: name) }
        }
      }
    }
    if let r = after(t, ["start an agent to", "start an agent", "have an agent", "get an agent to", "ask an agent to", "send an agent to", "kick off an agent to", "agent"]) {
      let task = strip(r, ["to ", "that ", "and "])
      if task.isEmpty { return .showAgents }
      return .agent(task: original(task, in: text), name: nil)
    }

    // Documents and decks. While a draft is open, talk about it goes to the draft.
    if let h = making(t) { return .make(h, text) }
    if ctx.draftOpen, t.range(of: #"\b(slides?|deck|presentation|doc|document|draft|page|section|heading|title)\b"#, options: .regularExpression) != nil {
      return .followUp(text)
    }

    // Look
    if ctx.lookOn {
      if ["look", "look at this", "look at that", "take a look", "see this"].contains(t) { return .look(nil) }
      if t.range(of: #"^(what|who|which|where)('s| is| are| was)? (this|that|these|those|i looking|am i looking)\b"#, options: .regularExpression) != nil
          || t.hasPrefix("read this") || t.hasPrefix("translate this") {
        return .look(text)
      }
    }

    // Code. "in the cloud" counts only at the start or end, so "fix the cloud upload" stays local.
    var spoken = text
    var cloud = false
    for p in [#"^in the cloud[,:]?\s+"#, #"[\s,]+(?:in|on) the cloud[.!]?$"#] {
      if let r = spoken.range(of: p, options: [.regularExpression, .caseInsensitive]) { spoken.removeSubrange(r); cloud = true }
    }
    if ctx.codeReady {
      let c = normalize(spoken)
      if let r = after(c, ["code", "in code", "tell claude code to", "ask claude code to", "have claude code", "claude code", "in the terminal", "in my terminal"]), !r.isEmpty {
        return .code(original(strip(r, ["to "]), in: spoken), cloud: cloud)
      }
      if cloud || ctx.onCode && !ctx.runUp { return .code(spoken, cloud: cloud) }
      if !ctx.runUp, looksLikeCode(c) { return .code(spoken, cloud: false) }
    }

    if ctx.runUp { return .followUp(text) }
    if ctx.onAgents { return .agent(task: text, name: nil) }
    return .ask(text)
  }

  // MARK: Pieces

  static func normalize(_ s: String) -> String {
    s.lowercased().replacingOccurrences(of: "’", with: "'")
      .replacingOccurrences(of: #"[.,!?;:“”"]"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespaces)
      .replacingOccurrences(of: #"^(please|can you|could you|can we|would you)( please)? "#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #" please$"#, with: "", options: .regularExpression)
  }

  /// What follows the longest matching phrase, or nil. Matches whole words.
  private static func after(_ t: String, _ phrases: [String]) -> String? {
    for p in phrases.sorted(by: { $0.count > $1.count }) {
      if t == p { return "" }
      if t.hasPrefix(p + " ") { return String(t.dropFirst(p.count + 1)) }
    }
    return nil
  }

  private static func strip(_ s: String, _ prefixes: [String]) -> String {
    for p in prefixes where s.hasPrefix(p) { return String(s.dropFirst(p.count)) }
    return s
  }

  /// The wearer's own wording and capitalization for the tail of a request.
  private static func original(_ tail: String, in text: String) -> String {
    let want = tail.split(separator: " ").count
    let words = text.split(separator: " ")
    guard want > 0, want <= words.count else { return tail }
    return words.suffix(want).joined(separator: " ")
  }

  private static func handoff(in t: String) -> Handoff? {
    if t.range(of: cowork, options: .regularExpression) != nil { return .cowork }
    if t.range(of: #"\b(slides?|deck|presentation)\b"#, options: .regularExpression) != nil { return .slides }
    if t.range(of: #"\b\#(designs)\b"#, options: .regularExpression) != nil { return .design }
    if t.range(of: #"\b(docs?|document|write ?up)\b"#, options: .regularExpression) != nil { return .document }
    if t.range(of: #"\bagent\b"#, options: .regularExpression) != nil { return .agent }
    return nil
  }

  private static let designs = "(flyers?|posters?|one[- ]pagers?|infographic|invitation|brochure|handout)"

  /// However speech recognition spells it.
  private static let cowork = #"\bco[- ]?work\b"#

  private static func making(_ t: String) -> Handoff? {
    // "Open this in Cowork", "make a slide deck in Cowork". A question about Cowork is just a question.
    if t.range(of: #"^(let's |lets |i want to |i need to |help me )?(open|start|make|turn|create|build|draft|write|do|put|send|take|move|continue|finish|work on|spin up|use)\b.*"# + cowork,
               options: .regularExpression) != nil { return .cowork }
    // "Turn these ideas into a slide deck"
    if let r = t.range(of: #"^(let's |lets |i want to |i need to |help me )?(turn|make) .+ into (a |an |some )?([a-z]+ ){0,2}(deck|slides|presentation|doc|document|\#(designs))($| (for|about|with|on|and|that)\b)"#,
                       options: .regularExpression) {
      return handoff(in: String(t[r]).components(separatedBy: " into ").last ?? t)
    }
    guard t.range(of: #"^(let's |lets |i want to |i need to |help me )?(make|create|start|draft|write|build|put together|spin up|open)( me| us| up)? (a |an |the |my |this |that |some )?([a-z]+ ){0,3}(deck|slides|presentation|doc|document|google doc|claude doc|\#(designs))\b"#,
                  options: .regularExpression) != nil else { return nil }
    return handoff(in: t)
  }

  private static func looksLikeCode(_ t: String) -> Bool {
    t.range(of: #"^(fix|refactor|debug|implement|look into|investigate|review|add|remove|update|run|rename|clean up|write)\b.*\b(bug|code|codebase|middleware|endpoint|api|function|tests?|repo|branch|pull request|pr|commit|build|component|module|database|migration|auth|login|crash|lint|script|app)\b"#,
            options: .regularExpression) != nil
  }

  private static func named(_ said: String, _ names: [String]) -> String? {
    func words(_ s: String) -> Set<String> {
      Set(normalize(s).split(separator: " ").map(String.init)).subtracting(["my", "the", "a", "to", "code", "on"])
    }
    let w = words(said)
    return names.map { ($0, words($0).intersection(w).count) }.filter { $0.1 > 0 }.max { $0.1 < $1.1 }?.0
  }

  /// "The first one", "Keep it", or whatever they actually said.
  static func match(_ said: String, _ options: [String]) -> String {
    let t = normalize(said)
    let ordinals = [["first", "one", "option one", "1"], ["second", "two", "option two", "2"], ["third", "three", "option three", "3"]]
    if let exact = options.first(where: { normalize($0) == t }) { return exact }
    for (i, words) in ordinals.enumerated() where i < options.count {
      if words.contains(where: { t == $0 || t == "the \($0)" || t == "the \($0) one" || t == "\($0) one" }) { return options[i] }
    }
    let close = options.filter { t.contains(normalize($0)) }
    return close.count == 1 ? close[0] : said
  }
}
