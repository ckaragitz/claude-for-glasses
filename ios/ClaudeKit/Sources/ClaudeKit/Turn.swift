import Foundation

/// Whether they're done talking, going by the words so far. The glasses don't say, and nobody presses Enter when they speak.
///
/// Getting it wrong isn't equally bad both ways. Waiting too long costs a second. Not waiting long enough cuts someone off in the middle,
/// so only a question that's plainly whole gets the short wait.
public enum Turn: Equatable, Sendable {
  /// More is coming: "what's the weather in", or nothing yet.
  case goesOn
  /// It may be all of it.
  case open
  /// A whole question: "what's the weather in Lisbon".
  case done

  /// How long no new word has to come before it counts, in seconds.
  /// The glasses themselves call a sentence over after about 2.1 seconds. Much less than that for everything would send the first half of
  /// one with a pause in it.
  public var wait: TimeInterval {
    switch self {
    case .goesOn: 8
    case .open: 2
    case .done: 1.2
    }
  }

  /// How long until Claude starts on it, unseen. An answer takes about a second, so it's there when the question counts.
  /// Long enough that someone who's still talking doesn't set off one answer after another. What the glasses heard comes every 0.18 seconds,
  /// and two words are usually two of those apart. 0.2 was tried: the first words came 0.2 seconds sooner, but each question began about one
  /// more answer for nothing, and a long one ran out of `EarlyStarts` and got slower. 0.3 begins as many.
  public var head: TimeInterval? {
    switch self {
    case .goesOn: nil
    case .open: 1
    case .done: 0.4
    }
  }

  /// How long their last word may still be on its way after they've pressed the button. The glasses write a little later than people speak.
  public var tail: TimeInterval {
    switch self {
    case .goesOn: 2
    case .open: 1
    case .done: 0.8
    }
  }

  /// The glasses call a sentence over after about two seconds, also in the middle of one. Then the rest gets this much longer.
  public static let rest: TimeInterval = 2.5

  /// Whether what the glasses called over is only the beginning: "what's the weather in". Not everything that ends on a small word is.
  static func stopsShort(_ said: String) -> Bool {
    guard VoiceRouter.unfinished(said) else { return false }
    let who = "(it|this|that|these|those|he|she|they|we|you|i|everyone)"
    // "What is that", "what's going on", "what's it for", "who are they talking about". And "I'm in": the glasses begin every sentence with a
    // capital, so "Traffic" after it would look like the name of a place.
    let whole = #"(^| )(that|going on)$|^i'm in$|^(what|who|which|where)('s|'re| is| are| am| was| were) \#(who) (for|about|\w+ing (for|about|in|on|at|with|to|of|by))$"#
    return VoiceRouter.plain(said).range(of: whole, options: .regularExpression) == nil
  }

  /// All of it, when the glasses called it over after `begun` and this came then.
  public static func whole(_ begun: String, then more: String, _ ctx: VoiceContext = VoiceContext()) -> String {
    guard !begun.isEmpty else { return more }
    guard !more.isEmpty else { return begun }
    // They've begun again, or want something else now.
    if VoiceRouter.isStart(begun, of: more) || VoiceRouter.dropsIt(more, ctx) { return more }
    // The glasses end every sentence with a dot or a question mark, also this one.
    return begun.replacingOccurrences(of: #"[\s.,?!…]+$"#, with: "", options: .regularExpression) + " " + more
  }

  public static func of(_ said: String) -> Turn {
    guard !said.isEmpty, !VoiceRouter.unfinished(said) else { return .goesOn }
    return isWhole(said) ? .done : .open
  }

  private static func isWhole(_ said: String) -> Bool {
    let all = VoiceRouter.plain(said).replacingOccurrences(of: #"^((hey|hi|okay|ok|so|well|and|oh|please|claude) )+"#, with: "", options: .regularExpression)
    // A question for Claude. What's asked of Claude, like "can you fix the login", may turn into work, and that waits.
    guard all.range(of: #"^((what|who|where|when|why|how|which|whose)('s|'re|'d|'ll)?|is|isn't|are|aren't|was|were|do|does|don't|doesn't|did|didn't|has|have|will|should|(can|could|would)(?! (you|we)\b)|tell me|explain)\b"#, options: .regularExpression) != nil
    else { return false }
    let words = all.split(separator: " ").map(String.init)
    guard let last = words.last, !goingOn.contains(last), !last.hasSuffix("'s"), !last.hasSuffix("'re") else { return false }
    guard !said.trimmingCharacters(in: .whitespaces).hasSuffix(",") else { return false }
    // "What's" is two words. Three are too few to be sure of: "how old is…", "who won the…".
    let count = words.count + (words[0].contains("'") ? 1 : 0)
    return count >= 4 || count == 3 && said.contains("?")
  }

  /// A question hardly ever ends on one of these.
  private static let goingOn: Set<String> = Set("""
    from into onto near between than like as per versus vs around during after before since until without under over through against toward towards inside outside \
    behind above below across along beside within
    if because when while so but then which who whose whom what how why where whether
    is are was were am do does did can could will would should has have had be been being may might must let's
    i he she we they there you
    my your his her its our their this these those some any every each all no another both either many much more most few less several
    a an the not very really too just also only about exactly actually
    best worst biggest largest smallest highest lowest longest shortest tallest fastest oldest newest latest first last next new good better other same big great average \
    main current total nearest closest cheapest top own whole
    mr mrs ms dr saint st san santa new north south east west los las el la port fort mount lake united
    say spell pronounce translate sign call make cook get buy find fix use want need see tell give take put go
    till right old young little long half keep
    capital price population distance definition meaning difference number name word history
    hundred thousand million point dot plus minus times divided percent
    """.split(whereSeparator: \.isWhitespace).map(String.init))

  // MARK: They went on

  /// What came in after it counted belongs to the question: "on Friday", "no, I mean Porto". It may just as well be someone next to them,
  /// and then the answer has to stay. So only what can hardly begin a sentence of its own counts, and it has to be sure from the first words,
  /// because they come in one by one. Nil when the next word decides: "on", "by the".
  public static func isMore(_ words: String) -> Bool? {
    let t = VoiceRouter.plain(words)
    if t.isEmpty { return false }
    return goesWith(t) ? true : ["x", "it", "mean"].contains { goesWith("\(t) \($0)") } ? nil : false
  }

  private static func goesWith(_ t: String) -> Bool {
    func has(_ pattern: String) -> Bool { t.range(of: #"^((no|oh|sorry|wait|um|uh|well) )*("# + pattern + #")(?![\w'])"#, options: .regularExpression) != nil }
    // "On Friday", "in the evening", "for two people". Not "by the way", so "by the" isn't enough yet.
    let phrases = "by the way|by now|of course|in fact|in an? (sec|second|minute|moment|bit)|in that case|in my|for (sure|real|now|me|you)|to (be|me|you)|at (least|all)|on (my way|it|the other)|after (all|you)|with (me|you)"
    let small = "the|a|an|my|your|that|this"
    if has(#"(?!(\#(phrases))(?![\w']))(on|in|at|for|from|to|with|without|near|around|by|before|after|during|until|till|under|over|between|of|within|than|per|versus|vs|through|along|inside|outside) ((\#(small)) )?(?!(\#(small))(?![\w']))\w+"#) { return true }
    if has("today|tonight|tomorrow|yesterday|next|last|(mon|tues|wednes|thurs|fri|satur|sun)day|right now|this (morning|afternoon|evening|week|weekend|month|year|summer|winter|spring|fall|time)") { return true }
    // "What's twelve plus thirty", and then "times two".
    if has(#"(plus|minus|times|divided by|multiplied by) \w+"#) { return true }
    // They're putting it right.
    if has("i mean|i meant|make (it|that)|rather|instead") { return true }
    // "And in Madrid", not "and then he left". "When it rains", not "when are you coming".
    let own = "i|i'm|i'll|i've|i'd|we|we're|you|you're|he|he's|she|she's|they|they're|it's|that's|there's|then|so|what|why|how|who|did|do|does|are|is|was|were|can|could|have|has|will|would|should"
    return has(#"(and|or|but|not|actually) (?!(\#(own)|claude)(?![\w']))\w+"#) || has("(when|where|if|while|because|that) (i|i'm|we|we're|you|he|she|it|it's|they|the|my|our|there)")
  }
}

/// How often Claude may start on something that may not count. Each one uses their plan, or costs money.
public struct EarlyStarts: Sendable {
  public static let perQuestion = 4, perMinute = 20
  private var here = 0
  private var times: [TimeInterval] = []

  public init() {}

  /// They've begun to ask something else.
  public mutating func newQuestion() { here = 0 }

  /// Whether there may be one more, and if so it's counted. `now` in seconds, on any clock that only goes forward.
  public mutating func start(at now: TimeInterval) -> Bool {
    times.removeAll { now - $0 >= 60 }
    guard here < Self.perQuestion, times.count < Self.perMinute else { return false }
    here += 1
    times.append(now)
    return true
  }
}

/// Their words on the display, while they talk. Every new picture replaces the buttons, and a press on one that was just replaced is lost.
/// So new words come up when they pause, and every few seconds while they don't.
public struct LiveWords: Sendable {
  /// Without a new word for this long, they've paused. A press that's lost to that picture does little harm: a question goes out by itself soon after.
  public static let pause: TimeInterval = 0.5
  /// In a longer message, which only a press sends. By then they've pressed, if that was the end.
  public static let longPause: TimeInterval = 1.5
  /// The longest they wait for their words while they go on.
  public static let most: TimeInterval = 3

  /// What's on the display.
  public private(set) var shown = ""
  private var since = -TimeInterval.infinity

  public init() {}

  /// `words` just changed. Nil when they can be drawn now, or how long to wait until then.
  public mutating func change(_ words: String, pause: TimeInterval = LiveWords.pause, at now: TimeInterval) -> TimeInterval? {
    // The first ones say that it hears them, and bring the button to send it. None means that it starts over.
    if shown.isEmpty || words.isEmpty || now - since >= Self.most { show(words, at: now) }
    return words == shown ? nil : min(pause, since + Self.most - now)
  }

  public mutating func show(_ words: String, at now: TimeInterval) {
    if shown != words { since = now }
    shown = words
  }
}
