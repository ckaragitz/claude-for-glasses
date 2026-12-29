import Foundation

/// Where Claude does something: on the wearer's own computer, on their Claude plan, or through Claude's API, with their key.
public enum Place: String, Codable, Sendable, CaseIterable {
  case local, remote
  public var name: String { self == .local ? "Local" : "Remote" }
  public var other: Place { self == .local ? .remote : .local }
}

/// What can be done in either place. Claude Code always runs where it's set up, and their own agents only run in their Anthropic account.
public enum Work: String, Codable, Sendable, CaseIterable {
  case chat, web, look, assistant, files
  public var name: String {
    switch self {
    case .chat: "Chat"
    case .web: "Chat that needs the web"
    case .look: "Look"
    case .assistant: "Assistant"
    case .files: "Slides, documents and research"
    }
  }

  /// What a question is. Searching takes most of the time, and the two places aren't equally quick at it.
  /// It's only a guess at who's quicker: either place can search, whatever this says.
  public static func of(_ question: String, photo: Bool, web: Bool = true) -> Work {
    if photo { return .look }
    let needs = #"\b(weather|forecast|(rain|snow)(ing)?|umbrella|how (hot|cold|warm) is it|news|headlines?|scores?|who won|who's winning|standings|stocks?|share price|price of|exchange rate|traffic|flights?|showtimes|open (now|today|tonight|tomorrow|late)|what time does .+ (open|close)|latest|right now|this weekend|search|google|look (it |that )?up|online)\b"#
    return web && question.range(of: needs, options: [.regularExpression, .caseInsensitive]) != nil ? .web : .chat
  }
}

extension Work {
  /// Probably about reading their own email, so it's asked on their computer first. Getting it wrong costs little, because that can
  /// answer everything else too. The helper there is stricter about what it looks up (`asksMail` in code-server/src/mail.ts).
  public static func isMail(_ question: String) -> Bool {
    let reads = #"\b(my|any|new|unread|latest|last|recent) (\w+ )?(e-?mails?|mails?|inbox|gmail)\b|\b(in|on|check|search|open|read) (my )?(gmail|inbox)\b|\be-?mails? from\b|\b(e-?mailed|mailed) me\b"#
    // "Did Sam reply to my email" is about reading. "Reply to Sam's last email" isn't.
    let writes = #"^\W*((please|can you|could you|claude)\W+)*(write|draft|compose|send|reply|forward|delete|archive)\b"#
    let has = { (words: String) in question.range(of: words, options: [.regularExpression, .caseInsensitive]) != nil }
    return has(reads) && !has(writes)
  }
}

/// Where each kind of work goes.
public struct Places: Codable, Equatable, Sendable {
  /// Everything in one place, and nowhere else. Nil goes by each one's own.
  public var all: Place?
  /// Only the ones they changed.
  public var chosen: [Work: Place] = [:]
  /// Seconds until the first words, timed from this phone.
  public var timed: [Work: [Place: Double]] = [:]
  public init() {}

  /// Whichever was quicker from this phone. Local until both are timed, or when it's too close to notice.
  public func usual(_ w: Work) -> Place {
    guard let t = timed[w], let local = t[.local], let remote = t[.remote] else { return .local }
    return remote + 0.2 <= local ? .remote : .local
  }

  public func place(for w: Work) -> Place { all ?? chosen[w] ?? usual(w) }

  /// First choice first. The other place fills in when that one can't, unless they've put everything in one.
  public func order(for w: Work) -> [Place] {
    if let all { return [all] }
    let first = place(for: w)
    return [first, first.other]
  }

  public mutating func choose(_ p: Place, for w: Work) { chosen[w] = p == usual(w) ? nil : p }
}

/// Seconds until the first words of an answer, the middle of a few tries, and what it cost. No time means it didn't answer.
public func firstWords(_ engine: any ChatAnswering, asking questions: [String], photo: Data? = nil) async -> (seconds: Double?, cost: Double) {
  var times: [Double] = [], cost = 0.0
  for q in questions {
    await engine.reset()
    // It gets ready while they talk, so that isn't part of the wait.
    await (engine as? MacChat)?.prepare()
    let began = Date()
    var first: Double?
    for await e in engine.ask(q, photo: photo, context: nil) {
      if case .text = e, first == nil { first = Date().timeIntervalSince(began) }
      if case .spent(let d) = e { cost += d }
    }
    if let first { times.append(first) }
  }
  await engine.reset()
  return (times.isEmpty ? nil : times.sorted()[times.count / 2], cost)
}
