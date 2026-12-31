import Foundation

// The bell, on the glasses and the iPhone: one list of everything that needs them and of what's new, wherever it comes from.
// The app says what's going on now, and this keeps when it came, whether they've seen it, and what they did about it.

/// One thing on the list.
public struct Notice: Codable, Sendable, Equatable, Identifiable {
  public enum Kind: String, Codable, Sendable {
    // These need them, so they count on the bell.
    case approval, question, waiting, plan, report, failed
    // And these are only news.
    case done, review, message, turn, reminder, settled
  }

  /// Where it comes from, and so what opens when they press it.
  public enum Source: Codable, Sendable, Hashable {
    /// A job, or a session that's open here.
    case run(String)
    /// A session on one of their computers that isn't open here.
    case alert(String, session: String, on: String)
    case thread(ProjectSpot)
    case plan(String), report(String), reminder(String)
    /// A job that never started, so there's nothing to open but what went wrong.
    case unstarted(String)
  }

  /// The same for as long as it's the same thing.
  public internal(set) var id: String
  public var kind: Kind
  public let source: Source
  public var title: String
  /// In place of the usual words for its kind: "Done, 1 file", or "You allowed it".
  public var line: String?
  public var at: Date
  /// They haven't opened it. That's what "New" says.
  public internal(set) var fresh = true
  /// It was on the list while they had that open, so the dot on the bell isn't about this one any more.
  public internal(set) var listed = false
  /// It has been on the display, or was put off. It doesn't come up by itself a second time.
  public internal(set) var came = false
  /// They said it doesn't need them. An answer can get lost on the way, and this can't, so it never comes back.
  public internal(set) var dismissed: Bool?
  /// Since when it isn't so any more. A computer that's asleep takes what it asked with it, and may bring it back.
  var gone: Date?
  /// It was read back from the file, which has none of a thread's words. It isn't on the list until its computer tells it again.
  var bare = false
  var isThere: Bool { gone == nil && !bare }

  /// It's only here so that it doesn't come up again. What it was called doesn't matter for that.
  mutating func leave(at time: Date) {
    gone = gone ?? time
    title = ""
    line = nil
  }

  /// `at` is when it began, if anyone knows.
  public init(_ id: String, _ kind: Kind, from source: Source, title: String, line: String? = nil, at: Date? = nil) {
    self.id = id
    self.kind = kind
    self.source = source
    self.title = title
    self.line = line
    self.at = at ?? Date()
  }

  public var needsYou: Bool { [.approval, .question, .waiting, .plan, .report, .failed].contains(kind) }
  /// It's about how things are, and not about something that happened. So it's only on the list for as long as that's true.
  var passes: Bool { needsYou || kind == .review }

  /// What it says under its name.
  public var says: String {
    if let line { return line }
    return switch kind {
    case .approval: "Wants your OK"
    case .question: "Has a question"
    case .waiting: "Waits for you"
    case .plan: "The plan is ready"
    case .report: "Your report is ready"
    case .failed: "Didn't finish"
    case .done: "Done"
    case .review: "Ready for review"
    case .message: "Wrote to you"
    case .turn: "Finished a turn"
    case .reminder: "Reminder"
    case .settled: "Settled"
    }
  }

  /// All of it in one line, for Home.
  public var headline: String {
    switch kind {
    case .done: "“\(title)” is done"
    case .review: "“\(title)” is ready for review"
    case .message: "\(title) wrote to you"
    case .turn: "“\(title)” finished a turn"
    // Its own words stay as they are.
    case .approval where line != nil, .question where line != nil: "\(title): \(says)"
    default: "\(title): \(says.prefix(1).lowercased() + says.dropFirst())"
    }
  }

  /// Its little circle, like the one a thread has.
  public var look: ThreadLook {
    let topic = kind == .reminder ? .bell : ThreadTopic.of(title)
    return switch kind {
    case .approval, .question, .waiting, .plan, .report: ThreadLook(topic: topic, style: .needs, mark: .ask)
    case .failed: ThreadLook(topic: topic, style: .stopped, mark: .stopped)
    case .done, .review: ThreadLook(topic: topic, style: .review, mark: .ready)
    case .message, .turn, .reminder, .settled: ThreadLook(topic: topic, style: .idle)
    }
  }
}

public struct NoticeBook: Codable, Sendable, Equatable {
  public private(set) var all: [Notice] = []
  /// News is only worth keeping for a while.
  static let most = 24, days = 3.0
  /// What they've dismissed is remembered longer, without what it was called, or it would come back after a few days without the app.
  static let dismissedDays = 90.0

  public init() {}

  /// What may be written down. Of a thread that's only which one it is and whether they've seen it: its name and its words stay on their computer.
  public var onDisk: NoticeBook {
    var b = self
    for i in b.all.indices {
      guard case .thread = b.all[i].source else { continue }
      b.all[i].title = ""
      b.all[i].line = nil
      b.all[i].bare = true
    }
    return b
  }

  // MARK: What's on it

  private static func newest(_ a: Notice, _ b: Notice) -> Bool { a.at != b.at ? a.at > b.at : a.id < b.id }

  /// What needs them, the newest first.
  public var needs: [Notice] { all.filter { $0.needsYou && $0.isThere }.sorted(by: Self.newest) }
  public var news: [Notice] { all.filter { !$0.needsYou && $0.isThere }.sorted(by: Self.newest) }
  /// The number on the bell.
  public var count: Int { all.filter { $0.needsYou && $0.isThere }.count }
  private var unseen: [Notice] { news.filter { $0.fresh && !$0.listed } }
  /// There's news they haven't come across yet.
  public var dot: Bool { !unseen.isEmpty }
  public var isEmpty: Bool { !all.contains(where: \.isThere) }

  public subscript(id: String) -> Notice? { all.first { $0.id == id && $0.isThere } }

  /// "3 things need you", or what the only one is about. Nil when there's nothing they don't know about.
  public var headline: String? {
    if count > 0 { return count == 1 ? needs[0].headline : "\(count) things need you" }
    let new = unseen
    return new.count == 1 ? new[0].headline : new.isEmpty ? nil : "\(new.count) new things"
  }

  /// "3 need you".
  public var tally: String? { count == 0 ? nil : count == 1 ? "1 needs you" : "\(count) need you" }

  /// One screenful of the list on the glasses.
  public struct Page: Sendable, Equatable {
    public var needs: [Notice], news: [Notice]
    /// The word above the news. Not again on the pages after.
    public var titled: Bool
  }

  /// Four fit. With nothing that needs them, the big words that say so take the place of one.
  public var pages: [Page] {
    let first = needs, rows = first + news
    var out: [Page] = [], from = 0
    while from < rows.count {
      let row = rows[from..<min(from + (out.isEmpty && first.isEmpty ? 3 : 4), rows.count)]
      out.append(Page(needs: row.filter(\.needsYou), news: row.filter { !$0.needsYou }, titled: from <= first.count && row.contains { !$0.needsYou }))
      from += row.count
    }
    return out
  }

  // MARK: Going through them

  /// The next one that needs them, after the ones they've had.
  public func next(after had: [String]) -> Notice? { needs.first { !had.contains($0.id) } }

  /// What they've had, once they leave this one for later. A plan has a new question by now, or a report its text, and that's the same card to them.
  public func passed(_ had: [String], _ source: Notice.Source) -> [String] {
    let here = needs.filter { $0.source == source && !had.contains($0.id) }.map(\.id)
    return here.isEmpty ? had : had.dropLast() + here
  }

  /// "2 of 3", with the one they're on as the last of what they've had. Nil when there's only one.
  public func place(_ had: [String]) -> String? {
    let all = had.count + needs.filter { !had.contains($0.id) }.count
    return all > 1 && !had.isEmpty ? "\(had.count) of \(all)" : nil
  }

  /// What had to wait until they were done with something else, the oldest first.
  public func held(but skip: (Notice) -> Bool = { _ in false }) -> Notice? { needs.last { !$0.came && !skip($0) } }

  // MARK: What happens

  /// What's going on now. Anything else that needed them has been settled, and news stays for a while.
  public mutating func take(_ now: [Notice], at time: Date = Date()) {
    let old = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var next: [Notice] = []
    for var n in now where !next.contains(where: { $0.id == n.id }) {
      if let o = old[n.id] {
        // They've answered it, and whoever asked hasn't heard yet.
        if o.kind == .settled { continue }
        n.at = o.at
        n.fresh = o.fresh
        n.listed = o.listed
        n.came = o.came
      } else if n.kind == .failed, time.timeIntervalSince(n.at) > 600 {
        // It ended while nobody was looking. That's on the list, and not a reason to bring it up now.
        n.came = true
      } else if n.kind == .waiting, case .thread = n.source {
        // Nobody knows for what, and it's only answered in the Claude app.
        n.came = true
      }
      next.append(n)
    }
    let here = Set(next.map(\.id)), renewed = Set(next.filter { !$0.needsYou }.map(\.source)), told = Set(now.map(\.id))
    for var o in all where !here.contains(o.id) {
      let over = renewed.contains(o.source) || time.timeIntervalSince(o.at) > Self.days * 86400
      if told.contains(o.id) || o.dismissed == true && time.timeIntervalSince(o.at) < Self.dismissedDays * 86400 {
        // They've dealt with it. Without it here it would need them again, so it only leaves the list.
        if over { o.leave(at: time) }
      } else if o.passes {
        o.gone = o.gone ?? time
        guard time.timeIntervalSince(o.gone ?? time) < 86400 else { continue }
      } else if over { continue }
      next.append(o)
    }
    let kept = Set(next.filter { !$0.needsYou && $0.isThere }.sorted(by: Self.newest).prefix(Self.most).map(\.id))
    // Always in the same order, so what hasn't changed looks the same.
    all = next.compactMap { n in
      if n.needsYou || !n.isThere || kept.contains(n.id) { return n }
      guard n.dismissed == true || n.kind == .settled && told.contains(n.id) else { return nil }
      var off = n
      off.leave(at: time)
      return off
    }.sorted(by: Self.newest)
  }

  /// What a job's end is called on the list. Its computer tells it again now and then, and not always to the second.
  public func ending(_ what: String, at time: Date) -> String {
    let same = all.first { n in
      guard n.id.hasPrefix(what + "/"), let was = Double(n.id.dropFirst(what.count + 1)) else { return false }
      return abs(was - time.timeIntervalSince1970) < 60
    }
    return same?.id ?? "\(what)/\(Int(time.timeIntervalSince1970))"
  }

  /// It got something new to do. However soon that ends, it's another end than the one before.
  public mutating func begin(_ source: Notice.Source) {
    for i in all.indices where all[i].source == source && !all[i].needsYou && !all[i].id.hasSuffix("/before") { all[i].id += "/before" }
    // One that happened before that is enough to look back on.
    var had = Set<String>()
    all.removeAll { $0.source == source && $0.id.hasSuffix("/before") && !had.insert($0.id).inserted }
  }

  /// They dealt with it, and this is what they did: "You allowed it". It stays as news, so they can look back.
  public mutating func settle(_ id: String, _ words: String, dismissed: Bool = false, at time: Date = Date()) {
    guard let i = all.firstIndex(where: { $0.id == id }), all[i].needsYou else { return }
    let source = all[i].source
    all[i].kind = .settled
    all[i].line = words
    all[i].dismissed = dismissed ? true : nil
    all[i].at = time
    all[i].fresh = false
    all[i].listed = true
    all[i].came = true
    all[i].gone = nil
    all.removeAll { $0.id != id && $0.source == source && !$0.needsYou }
  }

  /// Their answer didn't get through after all, so it needs them again.
  public mutating func reopen(where mine: (Notice) -> Bool) { all.removeAll { $0.kind == .settled && $0.dismissed != true && mine($0) } }

  /// They've said it doesn't need them, and whoever asks may not know.
  public func isDismissed(_ id: String) -> Bool { all.contains { $0.id == id && $0.dismissed == true } }
  /// They've answered it.
  public func isAnswered(_ id: String) -> Bool { all.contains { $0.id == id && $0.kind == .settled && $0.dismissed != true } }

  /// They opened it, here or anywhere else.
  public mutating func open(where mine: (Notice) -> Bool) {
    for i in all.indices where all[i].gone == nil && mine(all[i]) {
      all[i].fresh = false
      all[i].listed = true
      all[i].came = true
    }
  }

  /// It's on the display, by itself or because they went there.
  public mutating func show(where mine: (Notice) -> Bool) {
    for i in all.indices where all[i].gone == nil && !all[i].came && mine(all[i]) { all[i].came = true }
  }

  /// "Later" is about everything that's waiting, or one card would only make room for the next.
  public mutating func putOff() { show { $0.needsYou } }

  /// These were on the list while they looked at it. So they know, and none of them has to come up by itself any more.
  public mutating func list(_ ids: [String]) {
    for i in all.indices where ids.contains(all[i].id) {
      all[i].listed = true
      all[i].came = true
    }
  }

  /// What it's about is gone from this iPhone.
  public mutating func forget(where gone: (Notice) -> Bool) { all.removeAll(where: gone) }
}

// MARK: Where they come from

extension Notice {
  /// A question or a plan for a task that isn't running yet.
  public init?(_ t: PlannedTask) {
    guard t.needsYou else { return nil }
    self.init("plan/\(t.id)/\(t.turn)", t.question == nil ? .plan : .question, from: .plan(t.id), title: t.title, line: t.question == nil && (t.plan == nil || t.problem != nil) ? "Needs a look" : nil)
  }

  /// A report about this app that waits for their words, their answer or their yes.
  public init?(_ r: FeedbackReport) {
    guard r.needsYou else { return nil }
    let asks = [.sorting, .telling, .asking].contains(r.stage)
    self.init("report/\(r.id)/\(r.turn)", asks ? .question : .report, from: .report(r.id), title: r.title, line: asks && r.stage != .asking ? "Waits for your words" : nil)
  }

  /// A session on one of their computers that isn't open here.
  public init(_ a: Attention, on target: String, at: Date? = nil) {
    let kind: Kind = switch a.kind { case .approval: .approval; case .question: .question; case .waiting: .waiting; case .finished: .done }
    self.init("alert/\(a.id)", kind, from: .alert(a.id, session: a.sessionId, on: target), title: a.title.isEmpty ? a.project : a.title, at: at)
  }

  /// One that rang, and that they haven't put away.
  public init(_ r: Reminder) {
    self.init("reminder/\(r.id)/\(Int(r.at.timeIntervalSince1970))", .reminder, from: .reminder(r.id), title: r.title, line: r.isTimer ? "Timer" : nil, at: r.at)
  }

  /// What the threads of a project need or have to say. What needs them is always on the list, and the rest is there if they want to hear of it.
  public static func from(_ b: ProjectBoard, wants: ProjectAlerts = ProjectAlerts(), now: Date = Date()) -> [Notice] {
    ProjectWatch.news(in: b).compactMap { n in
      let kind: Kind, wanted: Bool
      var line: String?
      switch n.kind {
      // What it wants is what they need to know, and the picture beside it says that it's a question.
      case .approval: (kind, wanted, line) = (.approval, true, n.text.isEmpty ? nil : n.text)
      case .question: (kind, wanted, line) = (.question, true, n.text.isEmpty ? nil : n.text)
      case .elsewhere: (kind, wanted, line) = (.waiting, true, "Waits for you in the Claude app")
      case .stopped: (kind, wanted, line) = (.failed, true, "Stopped")
      case .finished: (kind, wanted) = (.done, wants.review)
      case .review: (kind, wanted) = (.review, wants.review)
      case .message: (kind, wanted) = (.message, wants.messages)
      case .turn: (kind, wanted) = (.turn, wants.turns)
      }
      // What was there long before the app looked isn't news.
      guard wanted, n.waits || n.kind == .elsewhere || now.timeIntervalSince(n.at) < 86400 else { return nil }
      return Notice(n.id, kind, from: .thread(ProjectSpot(n.project, n.thread)), title: n.thread == ProjectBoard.lead ? n.projectName : n.title, line: line, at: n.at)
    }
  }
}

/// Why a job didn't get to its end, in what it said itself if it said anything.
public func whyItFailed(_ f: Feed) -> String {
  if let e = f.error, !e.isEmpty { return e }
  // What it said is from before that.
  if f.stopReason == "not_sent" { return "Your words didn't reach it." }
  let last = parseMarkdown(f.answer).reversed().compactMap { b -> String? in
    switch b {
    case .paragraph(let t), .bullet(let t), .numbered(_, let t): return plainInline(t)
    default: return nil
    }
  }.first { !$0.isEmpty }
  return last ?? "It ended before it was done, and didn't say why."
}

// MARK: By voice

/// What they say to a job that didn't finish.
public enum FailedCommand: Sendable, Equatable { case retry, later, dismiss }

extension VoiceRouter {
  /// Nil when it's about something else, or when it's what should be different the next time.
  public static func failed(_ said: String) -> FailedCommand? {
    let t = plain(said)
    func has(_ p: String) -> Bool { t.range(of: "^(\(p))( please| now| then| claude)*$", options: .regularExpression) != nil }
    if has("((yes|yeah|ok|okay|sure) )?((try|do|run|start) (it |that |this )?again|retry( it| that)?|again|have another go|give it another (try|go))") { return .retry }
    if has("(not now|later|maybe later|not yet|keep it for later)") { return .later }
    if has("(dismiss( it| that| this)?|never mind|nevermind|forget( about)? (it|that)|i know|got it|that's fine|it's fine|skip( it)?)") { return .dismiss }
    return nil
  }
}
