import Foundation

// Claude Projects, the way the Claude app has them: an orchestrator you talk to, and threads that do the work.
// The helper on their computer puts each one together from what its threads report (code-server/src/boards.ts).

/// One thread, or the orchestrator itself.
public struct ProjectThread: Sendable, Equatable, Identifiable {
  /// The groups of the Claude app's own Overview, what waits for you first. "Resting" waits for the plan's limit and goes on by itself.
  /// "Finished" is ready for review there too, but it only says what came of it, and asks for nothing.
  public enum State: String, Sendable, CaseIterable { case needs, review, working, landing, resting, finished, idle, done }

  /// What it waits for. Without options it wants words, and with a tool a yes or a no.
  public struct Ask: Sendable, Equatable, Identifiable {
    public var id: String, text: String, options: [String], best: Int?, at: Date
    /// What follows from each option, in the same order. Empty when nobody said.
    public var notes: [String] = []
    public var tool: String?
    /// Exactly what the tool would do.
    public var detail: String?
    /// It can only be answered in the Claude app now.
    public var late: Bool
    /// The project's own list says that it waits, and nobody says for what.
    public var unsaid: Bool { id.hasPrefix("blocked-") }
    public init(id: String, text: String, options: [String] = [], notes: [String] = [], best: Int? = nil, at: Date = Date(), tool: String? = nil, detail: String? = nil, late: Bool = false) {
      self.id = id; self.text = text; self.options = options; self.notes = notes; self.best = best; self.at = at; self.tool = tool; self.detail = detail; self.late = late
    }
  }
  public struct Said: Sendable, Equatable {
    public var you: Bool, text: String, at: Date
    public init(you: Bool, text: String, at: Date = Date()) { self.you = you; self.text = text; self.at = at }
  }
  /// A pull request, when GitHub could say how it's doing.
  public struct Pull: Sendable, Equatable {
    public enum State: String, Sendable { case open, landing, merged, closed }
    public enum Checks: String, Sendable { case passed, failed, running }
    public var url: String, number: Int, title: String, state: State, checks: Checks?, files: Int?, draft: Bool
    public init(url: String, number: Int, title: String = "", state: State = .open, checks: Checks? = nil, files: Int? = nil, draft: Bool = false) {
      self.url = url; self.number = number; self.title = title; self.state = state; self.checks = checks; self.files = files; self.draft = draft
    }
    /// It can be asked to go in. Not while a check says that something's wrong with it.
    public var canMerge: Bool { state == .open && !draft && checks != .failed }
  }
  /// Something it made. A file has no address of its own, so it opens in its thread.
  public struct Made: Sendable, Equatable {
    public enum Kind: String, Sendable { case file, page, link }
    public var kind: Kind, title: String, url: String?, at: Date
    public init(kind: Kind, title: String, url: String? = nil, at: Date = Date()) { self.kind = kind; self.title = title; self.url = url; self.at = at }
  }

  public var id: String
  public var title: String
  public var state: State
  /// What it's on, asks or said last, in a few words.
  public var note: String
  public var steps: [PlanItem] = []
  public var ask: Ask?
  public var said: [Said] = []
  public var pull: Pull?
  /// Why it can't go on without you.
  public var stopped: String?
  public var stoppedAt: Date?
  /// When it goes on by itself.
  public var until: Date?
  public var made: [Made] = []
  /// In the Claude app.
  public var url: URL?
  /// Its session, when it runs on their computer.
  public var session: String?
  /// Your words can reach it from here.
  public var hears = true
  /// It has never reported here, so its answers are only in the Claude app.
  public var silent = false
  /// Since when it's at work, this time. An older helper doesn't say.
  public var began: Date?
  public var since = Date(), at = Date()

  public init(id: String, title: String, state: State, note: String = "") { self.id = id; self.title = title; self.state = state; self.note = note }

  public var onTheMac: Bool { session != nil }
  public var stepsDone: Int { steps.filter { $0.state == .done }.count }
  /// How far it is, for the ring around it. Something always shows, so it doesn't look like it hasn't begun.
  public var progress: Double { steps.isEmpty ? 0.12 : max(0.08, Double(stepsDone) / Double(steps.count)) }
  /// What Claude said last.
  public var last: Said? { said.last { !$0.you } }
}

public struct ProjectBoard: Sendable, Equatable, Identifiable {
  /// One Claude to another. The orchestrator is `ProjectBoard.lead`.
  public struct Told: Sendable, Equatable {
    public var from: String, to: String, text: String, at: Date
    public init(from: String, to: String, text: String, at: Date = Date()) { self.from = from; self.to = to; self.text = text; self.at = at }
  }
  /// A thread the orchestrator proposes and doesn't start by itself.
  public struct Idea: Sendable, Equatable {
    public var title: String, note: String
    public init(title: String, note: String = "") { self.title = title; self.note = note }
  }
  /// What the orchestrator is called wherever a thread's id goes.
  public static let lead = "lead"

  public var id: String
  public var name: String
  public var url: URL?
  public var lead: ProjectThread
  public var threads: [ProjectThread]
  public var told: [Told] = []
  public var ideas: [Idea] = []
  public var at = Date()

  public init(id: String, name: String, lead: ProjectThread = ProjectThread(id: ProjectBoard.lead, title: "Orchestrator", state: .idle), threads: [ProjectThread] = []) {
    self.id = id; self.name = name; self.lead = lead; self.threads = threads
  }

  public func thread(_ id: String) -> ProjectThread? { id == Self.lead ? lead : threads.first { $0.id == id } }

  /// What needs you first, then by group, and the newest first in each. Those at work report every few seconds, so what counts there is who
  /// started last, or they'd keep trading places.
  public var sorted: [ProjectThread] {
    let order = ProjectThread.State.allCases
    return threads.sorted { a, b in
      let x = order.firstIndex(of: a.state)!, y = order.firstIndex(of: b.state)!, p = a.state == .working ? a.began ?? a.since : a.at, q = b.state == .working ? b.began ?? b.since : b.at
      return x != y ? x < y : p != q ? p > q : a.id < b.id
    }
  }
  /// The orchestrator can need something too.
  public var waiting: [ProjectThread] { (lead.state == .needs ? [lead] : []) + sorted.filter { $0.state == .needs } }
  /// All of its threads that are at work wait for the plan's limit.
  public var resting: ProjectThread? {
    let on = threads.filter { ![.finished, .idle, .done].contains($0.state) }
    return on.isEmpty || !on.allSatisfy { $0.state == .resting } ? nil : on.max { ($0.until ?? .distantPast) < ($1.until ?? .distantPast) }
  }
}

/// Whether the threads in the cloud can report here yet.
public struct ProjectSetup: Sendable, Equatable {
  /// The address for them is open.
  public var open = false
  /// What that address is called, for the network settings in the Claude app.
  public var host: String?
  /// When one of them last reported in.
  public var heard: Date?
  /// Where the computer is from now on, when that isn't where the app found it.
  public var address: String?
  /// The way there that needs no name. See `Tunnel`.
  public var tunnel: String?
  public init(open: Bool = false, host: String? = nil, heard: Date? = nil, address: String? = nil, tunnel: String? = nil) {
    self.open = open; self.host = host; self.heard = heard; self.address = address; self.tunnel = tunnel
  }
}

// MARK: From the helper

/// Zero is how "never" can look.
private func date(_ j: JSON?) -> Date? { j?.double.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil } }

extension ProjectThread {
  init?(_ j: JSON) {
    guard let id = j["id"]?.string, let title = j["title"]?.string else { return nil }
    // A state this version doesn't know is one that needs nothing.
    self.init(id: id, title: title, state: j["state"]?.string.flatMap(State.init) ?? .idle, note: j["note"]?.string ?? "")
    steps = (j["steps"]?.array ?? []).compactMap { s in s["text"]?.string.map { PlanItem($0, s["state"]?.string.flatMap(PlanItem.State.init) ?? .todo) } }
    if let a = j["ask"], let id = a["id"]?.string {
      ask = Ask(id: id, text: a["text"]?.string ?? "", options: (a["options"]?.array ?? []).compactMap(\.string), notes: (a["notes"]?.array ?? []).compactMap(\.string), best: a["best"]?.int, at: date(a["at"]) ?? Date(),
                tool: a["tool"]?.string, detail: a["detail"]?.string, late: a["late"]?.bool ?? false)
    }
    said = (j["said"]?.array ?? []).compactMap { s in s["text"]?.string.map { Said(you: s["who"]?.string == "you", text: $0, at: date(s["at"]) ?? Date()) } }
    if let p = j["pull"], let url = p["url"]?.string, let n = p["number"]?.int {
      pull = Pull(url: url, number: n, title: p["title"]?.string ?? "", state: p["state"]?.string.flatMap(Pull.State.init) ?? .open, checks: p["checks"]?.string.flatMap(Pull.Checks.init),
                  files: p["files"]?.int, draft: p["draft"]?.bool ?? false)
    } else if let url = j["pr"]?.string, let n = url.split(separator: "/").last.flatMap({ Int($0) }) { pull = Pull(url: url, number: n) }
    stopped = j["stopped"]?["text"]?.string
    stoppedAt = date(j["stopped"]?["at"])
    until = date(j["until"])
    made = (j["made"]?.array ?? []).compactMap { m in m["title"]?.string.map { Made(kind: m["kind"]?.string.flatMap(Made.Kind.init) ?? .file, title: $0, url: m["url"]?.string, at: date(m["at"]) ?? Date()) } }
    url = j["url"]?.string.flatMap(URL.init(string:))
    session = j["session"]?.string
    hears = j["hears"]?.bool ?? false
    silent = j["silent"]?.bool ?? false
    if state == .review, j["finished"]?.bool == true { state = .finished }
    began = date(j["began"])
    since = date(j["since"]) ?? Date()
    at = date(j["at"]) ?? Date()
  }
}

extension ProjectBoard {
  init?(_ j: JSON) {
    guard let id = j["id"]?.string, let name = j["name"]?.string, let lead = j["lead"].flatMap(ProjectThread.init) else { return nil }
    self.init(id: id, name: name, lead: lead, threads: (j["threads"]?.array ?? []).compactMap(ProjectThread.init))
    url = j["url"]?.string.flatMap(URL.init(string:))
    told = (j["told"]?.array ?? []).compactMap { t in
      guard let from = t["from"]?.string, let to = t["to"]?.string, let text = t["text"]?.string else { return nil }
      return Told(from: from, to: to, text: text, at: date(t["at"]) ?? Date())
    }
    ideas = (j["ideas"]?.array ?? []).compactMap { i in i["title"]?.string.map { Idea(title: $0, note: i["note"]?.string ?? "") } }
    at = date(j["at"]) ?? Date()
  }
}

extension CodeServerClient {
  /// Every project with news in the last two weeks, and whether the cloud can report here.
  public func boards() async throws -> (boards: [ProjectBoard], setup: ProjectSetup) {
    let r = try await send("GET", "/v1/boards", timeout: 15), s = r["setup"]
    return ((r["data"]?.array ?? []).compactMap(ProjectBoard.init),
            ProjectSetup(open: s?["open"]?.bool ?? false, host: s?["host"]?.string, heard: date(s?["heard"]), address: s?["address"]?.string, tunnel: s?["tunnel"]?.string))
  }

  public func board(_ id: String) async throws -> ProjectBoard {
    guard let b = ProjectBoard(try await send("GET", "/v1/boards/\(id)")) else { throw CodeModeError("That project isn't there anymore.") }
    return b
  }

  /// Your words, for the orchestrator or a thread. `now` is false when it gets them as soon as it stops for a moment.
  public func tell(_ project: String, _ thread: String, _ text: String) async throws -> (board: ProjectBoard, now: Bool) {
    // Claude Code on the computer starts up for this, and has a minute before the words take another way.
    let r = try await send("POST", "/v1/boards/\(project)/messages", body: ["to": .string(thread), "text": .string(text)], timeout: 120)
    guard let b = r["board"].flatMap(ProjectBoard.init) else { throw CodeModeError("That didn't reach it. Try again.") }
    return (b, r["when"]?.string != "later")
  }

  /// Yes or no to what a thread wants to do. `ask` is the one that was on the display, so a yes never goes to another one.
  public func decide(_ project: String, _ thread: String, ask: String, allow: Bool) async throws -> ProjectBoard {
    let r = try await send("POST", "/v1/boards/\(project)/decisions", body: ["to": .string(thread), "ask": .string(ask), "allow": .bool(allow)])
    guard let b = r["board"].flatMap(ProjectBoard.init) else { throw CodeModeError("That didn't reach it. Try again.") }
    return b
  }

  public func rename(_ project: String, to name: String) async throws { _ = try await send("PUT", "/v1/boards/\(project)", body: ["name": .string(name)]) }

  /// Off the glasses, until something happens in it again.
  public func forget(_ project: String) async throws { _ = try await send("DELETE", "/v1/boards/\(project)") }
}

// MARK: In a few words

extension ProjectThread.State {
  /// The Claude app's own names for its groups.
  public var group: String {
    switch self {
    case .needs: "Waiting on you"
    case .review: "Ready for review"
    case .working: "Working"
    case .landing: "Merging"
    case .resting: "Resting"
    case .finished: "Finished"
    case .idle: "Idle"
    case .done: "Resolved"
    }
  }
}

/// "3 PM", "3:45 PM", or "Mon 3 PM" when it isn't today.
public func clock(_ d: Date, now: Date = Date(), zone: TimeZone = .current) -> String {
  var cal = Calendar(identifier: .gregorian)
  cal.timeZone = zone
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.timeZone = zone
  f.dateFormat = (cal.isDate(d, inSameDayAs: now) ? "" : "EEE ") + (cal.component(.minute, from: d) == 0 ? "h a" : "h:mm a")
  return f.string(from: d)
}

/// The same in a sentence: "at 3 PM", or "on Mon at 3 PM".
public func atClock(_ d: Date, now: Date = Date(), zone: TimeZone = .current) -> String {
  let c = clock(d, now: now, zone: zone), day = c.prefix { $0 != " " }
  return day.contains { $0.isNumber } ? "at \(c)" : "on \(day) at \(c.dropFirst(day.count + 1))"
}

extension ProjectThread {
  /// Under its name in a list: its group, and what's most useful to know about that.
  public func status(now: Date = Date(), zone: TimeZone = .current) -> String {
    switch state {
    case .needs:
      if stopped != nil { return "Stopped: \(plainInline(stopped!))" }
      if ask?.unsaid == true { return "Waits for you in the Claude app" }
      return asks.map { "\(ask!.late ? "Asks in the Claude app" : "Asks you"): \($0)" } ?? "Waiting on you · \(plainInline(note))"
    case .review:
      guard let p = pull else { return "Ready for review" }
      let how = switch p.state {
      case .merged: "is merged"
      case .closed: "is closed"
      case .open, .landing: p.checks == .failed ? "but a check failed" : p.checks == .running ? "checks are running" : p.draft ? "is a draft" : p.checks == .passed ? "can go in" : "is open"
      }
      return "Finished, \(how.hasPrefix("but") || how.hasPrefix("checks") ? how : "pull request \(p.number) \(how)")"
    case .working:
      if let s = steps.first(where: { $0.state == .doing }) { return "Working: \(Self.small(plainInline(s.now ?? s.text)))" }
      return "Working" + (steps.isEmpty ? "" : ", \(stepsDone) of \(steps.count) steps done")
    case .landing: return pull?.checks == .failed ? "Merging, but a check failed" : pull?.checks == .passed ? "Merging now" : "Merging when the checks pass"
    case .resting: return until.map { "Resting until \(clock($0, now: now, zone: zone))" } ?? "Resting until your plan resets"
    case .finished: return "Finished"
    case .idle: return pull?.state == .merged ? "Merged · #\(pull!.number)" : "Idle"
    case .done: return "Resolved"
    }
  }

  /// "Running the tests" in the middle of a sentence. A name at the start stays as it is.
  static func small(_ s: String) -> String { s.prefix { $0.isLetter }.hasSuffix("ing") ? s.prefix(1).lowercased() + s.dropFirst() : s }

  /// What it wants to know or do, as a question to them: "Which day?", or "Delete the artifact “Trip plan”?"
  public var asks: String? {
    guard stopped == nil, let ask else { return nil }
    let t = plainInline(ask.text).trimmingCharacters(in: .whitespacesAndNewlines)
    return t.isEmpty ? nil : ask.tool == nil || t.hasSuffix("?") ? t : "\(t.hasSuffix(".") ? String(t.dropLast()) : t)?"
  }

  /// What's going on with it, after its project's name: "has a question".
  public var why: String {
    guard state == .needs, stopped == nil, let ask else { return state == .review ? "ready for review" : state == .finished ? "finished" : stopped != nil ? "stopped" : "needs you" }
    return ask.unsaid ? "waits in the Claude app" : ask.tool != nil ? "wants your OK" : "has a question"
  }
}

extension ProjectBoard {
  /// Under its name in the list of projects.
  public func status(now: Date = Date(), zone: TimeZone = .current) -> String {
    let w = waiting
    if !w.isEmpty {
      let stopped = w.filter { $0.stopped != nil }.count, yes = w.filter { $0.stopped == nil && $0.ask?.tool != nil }.count, there = w.filter { $0.stopped == nil && $0.ask?.unsaid == true }.count
      let asks = w.count - stopped - yes - there
      let parts = [asks == 0 ? "" : asks == 1 ? "Has a question" : "\(asks) questions", yes == 0 ? "" : yes == 1 ? "Wants your OK" : "\(yes) want your OK", stopped == 0 ? "" : "\(stopped) stopped",
                   there == 0 ? "" : there == 1 ? "1 waits in the Claude app" : "\(there) wait in the Claude app"].filter { !$0.isEmpty }
      return ([parts[0]] + parts.dropFirst().map { $0.prefix(1).lowercased() + $0.dropFirst() }).joined(separator: ", ")
    }
    if let r = resting { return r.status(now: now, zone: zone) }
    if threads.count == 1 { return threads[0].status(now: now, zone: zone) }
    func count(_ s: ProjectThread.State) -> Int { threads.filter { $0.state == s }.count }
    let review = count(.review), working = count(.working) + (lead.state == .working ? 1 : 0), landing = count(.landing)
    if review > 0 { return review == 1 ? "1 ready for review" : "\(review) ready for review" }
    if count(.working) > 0 { return "\(count(.working)) working" }
    if working > 0 { return "Working" }
    if landing > 0 { return "\(landing) merging" }
    return threads.isEmpty ? "No threads yet" : "Nothing needs you"
  }
  /// The same where there's only room for a few words.
  public func brief(now: Date = Date(), zone: TimeZone = .current) -> String { waiting.count > 1 ? "\(waiting.count) need you" : status(now: now, zone: zone) }
}

// MARK: A picture for each thread

/// What a thread is about, for the icon in its circle. Found in its title, so it's the same everywhere and takes no time.
public enum ThreadTopic: String, Sendable, CaseIterable {
  case bug, test, speed, upload, calendar, image, page, text, number, link, key, money, cart, map, chat, search, chart, paint, data, cloud, phone, sound, bell, list, tool, code

  private static let words: [(ThreadTopic, String)] = [
    (.key, "sign[- ]?in|log[- ]?in|auth\\w*|passkeys?|passwords?|security|permissions?|token|privacy|private|encrypt\\w*"),
    (.calendar, "calendars?|dates?|days?|schedul\\w*|weeks?|months?|deadlines?|timers?|remind\\w*"),
    (.money, "pay\\w*|prices?|pricing|billing|cards?|invoices?|refunds?|budgets?|costs?|subscriptions?|tax\\w*"),
    (.cart, "cart|checkout|shop\\w*|(?<!\\bin |\\bthis |\\bthat )orders?|store|products?"),
    (.upload, "upload\\w*|import\\w*|export\\w*|downloads?|sync\\w*|back ?ups?"),
    (.link, "links?|shar(e|ing)|urls?|invite\\w*|connect\\w*"),
    (.paint, "design\\w*|colou?rs?|themes?|styles?|dark mode|layout|fonts?|css|ui|mock\\w*"),
    (.image, "photos?|images?|pictures?|icons?|logos?|gallery|thumbnails?|camera|video"),
    (.number, "numbers?|index|count\\w*"),
    (.page, "pages?|book|print\\w*|preview|pdf|readme|docs?|documents?|documentation|guide|slides?|cover"),
    (.map, "maps?|routes?|trails?|locations?|places?|gps|travel"),
    (.phone, "phone|iphone|ios|android|mobile|app"),
    (.bell, "notif\\w*|alerts?|alarms?"),
    (.chat, "chat|messages?|emails?|mail|comments?|voice|feedback"),
    (.sound, "sounds?|audio|music|speech"),
    (.search, "search\\w*|find\\w*|filters?|look\\w*|research|investigate|compare"),
    (.chart, "charts?|graphs?|reports?|stats|statistics|analytics|dashboards?|metrics"),
    (.data, "database|data|sql|migrat\\w*|schema|cache|storage|memory|table"),
    (.speed, "fast\\w*|slow\\w*|speed|performance|quick\\w*|latency"),
    (.cloud, "cloud|deploy\\w*|servers?|hosting|release|ship|publish"),
    (.test, "tests?|testing|ci|checks?|qa"),
    (.bug, "bugs?|fix\\w*|crash\\w*|errors?|broken|wrong|fails?|failing"),
    (.text, "titles?|text|words?|write|writing|copy|names?|rename\\w*|translat\\w*|language"),
    (.list, "lists?|queue|tasks?|plan(?:s|ned|ning)?|backlog|issues?|order"),
    (.tool, "set ?up|install\\w*|config\\w*|settings?|build\\w*|refactor\\w*|clean\\w*|update\\w*|upgrade\\w*"),
  ]

  public static func of(_ title: String) -> ThreadTopic {
    let t = title.lowercased()
    return words.first { t.range(of: "\\b(\($0.1))\\b", options: .regularExpression) != nil }?.0 ?? .code
  }

  /// Its SF Symbol.
  public var symbol: String {
    switch self {
    case .bug: "ladybug"
    case .test: "checklist"
    case .speed: "gauge.with.dots.needle.67percent"
    case .upload: "square.and.arrow.up"
    case .calendar: "calendar"
    case .image: "photo"
    case .page: "book"
    case .text: "textformat"
    case .number: "number"
    case .link: "link"
    case .key: "key"
    case .money: "creditcard"
    case .cart: "cart"
    case .map: "map"
    case .chat: "bubble.left"
    case .search: "magnifyingglass"
    case .chart: "chart.bar"
    case .paint: "paintbrush"
    case .data: "cylinder.split.1x2"
    case .cloud: "cloud"
    case .phone: "iphone"
    case .sound: "waveform"
    case .bell: "bell"
    case .list: "list.bullet"
    case .tool: "wrench.adjustable"
    case .code: "chevron.left.forwardslash.chevron.right"
    }
  }
}

// MARK: What to say, and when

/// Something in a project worth a word: on the glasses, or on the lock screen.
public struct ProjectNews: Sendable, Equatable, Identifiable {
  public enum Kind: String, Sendable, Codable {
    case question, approval, stopped
    /// It waits in the Claude app, and nobody says for what. Worth a word, but nothing they could do about it here.
    case elsewhere
    case review, finished, message, turn
  }
  /// The same for as long as it's the same thing.
  public var id: String
  public var kind: Kind
  public var project: String, projectName: String
  public var thread: String, title: String
  public var text: String
  public var at: Date
  /// It was said before, and nobody did anything about it.
  public var again = false

  /// It can't go on without them.
  public var waits: Bool { [.question, .approval, .stopped].contains(kind) }

  public var headline: String {
    let who = thread == ProjectBoard.lead ? projectName : title
    return switch kind {
    case .question: again ? "\(who) still needs you" : "\(who) needs you"
    case .approval: again ? "\(who) still waits for your OK" : "\(who) wants your OK"
    case .elsewhere: "\(who) waits for you in the Claude app"
    case .stopped: "\(who) stopped"
    case .review: "\(who) is ready for review"
    case .finished: "\(who) is done"
    case .message: "\(projectName) wrote to you"
    case .turn: "\(who) finished a turn"
    }
  }
}

/// Which news they want. Resting at the plan's limit never is one.
public struct ProjectAlerts: Sendable, Equatable, Codable {
  public var needs = true, review = true, messages = true, turns = false
  public init() {}
  public init(from d: Decoder) throws {
    let c = try d.container(keyedBy: CodingKeys.self)
    needs = try c.decodeIfPresent(Bool.self, forKey: .needs) ?? true
    review = try c.decodeIfPresent(Bool.self, forKey: .review) ?? true
    messages = try c.decodeIfPresent(Bool.self, forKey: .messages) ?? true
    turns = try c.decodeIfPresent(Bool.self, forKey: .turns) ?? false
  }
}

/// Remembers what they've been told, so each thing is said once, and once more after ten minutes when it still waits.
public struct ProjectWatch: Sendable, Equatable, Codable {
  struct Told: Sendable, Equatable, Codable { var at: Date, again = false }
  var told: [String: Told] = [:]
  /// How long something can wait before it's said again.
  public static let patience = 600.0
  /// What needs nothing from them is old news after this.
  static let fresh = 1800.0

  public init() {}

  static func news(in b: ProjectBoard) -> [ProjectNews] {
    ([b.lead] + b.threads).flatMap { t -> [ProjectNews] in
      func one(_ kind: ProjectNews.Kind, _ key: String, _ text: String, _ at: Date) -> ProjectNews {
        ProjectNews(id: "\(b.id)/\(t.id)/\(kind.rawValue)/\(key)", kind: kind, project: b.id, projectName: b.name, thread: t.id, title: t.title, text: plainInline(text), at: at)
      }
      let when = Int((t.last?.at ?? t.at).timeIntervalSince1970)
      switch t.state {
      case .needs:
        // A session on their computer that waits for an OK says so itself.
        if let a = t.ask { return [one(a.unsaid ? .elsewhere : a.tool == nil ? .question : .approval, a.id, t.asks ?? a.text, a.at)] }
        if let s = t.stopped { return [one(.stopped, String(Int((t.stoppedAt ?? t.at).timeIntervalSince1970)), s, t.stoppedAt ?? t.at)] }
        return []
      // The orchestrator only writes to them, also when its message is a result.
      case .review where t.id == ProjectBoard.lead, .finished where t.id == ProjectBoard.lead: return t.last.map { [one(.message, String(when), $0.text, $0.at)] } ?? []
      case .review: return [one(.review, t.pull.map { "#\($0.number)" } ?? String(when), t.last?.text ?? t.note, t.last?.at ?? t.at)]
      case .finished: return [one(.finished, String(when), t.last?.text ?? t.note, t.last?.at ?? t.at)]
      case .idle:
        guard let l = t.last else { return [] }
        return [one(t.id == ProjectBoard.lead ? .message : .turn, String(when), l.text, l.at)]
      case .working where t.id == ProjectBoard.lead: return t.last.map { [one(.message, String(when), $0.text, $0.at)] } ?? []
      default: return []
      }
    }
  }

  /// What to say now. `looking` is the project that's open on their iPhone, which needs no alert. One that's up on the glasses only
  /// needs one when a thread waits: a card that changes in the corner of an eye is easy to miss.
  public mutating func take(_ boards: [ProjectBoard], now: Date = Date(), looking: String? = nil, wearing: String? = nil, wants: ProjectAlerts = ProjectAlerts()) -> [ProjectNews] {
    let all = boards.flatMap(Self.news)
    var say: [ProjectNews] = []
    for var n in all {
      let wanted = switch n.kind { case .question, .approval, .stopped, .elsewhere: wants.needs; case .review, .finished: wants.review; case .message: wants.messages; case .turn: wants.turns }
      if let before = told[n.id] {
        guard n.waits, wanted, !before.again, n.project != looking, now.timeIntervalSince(before.at) >= Self.patience else { continue }
        told[n.id] = Told(at: now, again: true)
        n.again = true
        say.append(n)
      } else {
        told[n.id] = Told(at: now)
        if wanted, n.project != looking, n.waits || n.project != wearing, n.waits || now.timeIntervalSince(n.at) < Self.fresh { say.append(n) }
      }
    }
    // What's gone is forgotten, but a project that's only missing for a moment isn't.
    let here = Set(all.map(\.id)), seen = Set(boards.map { $0.id + "/" })
    told = told.filter { id, t in here.contains(id) || !seen.contains { id.hasPrefix($0) } && now.timeIntervalSince(t.at) < 14 * 86400 }
    return say.sorted { ($0.waits ? 0 : 1, $0.at) < ($1.waits ? 0 : 1, $1.at) }
  }

  /// When something that's waiting should be said again, with the same `looking` and `wants` as `take`. The project they're looking at
  /// has its turn once they look away, so that's checked every minute.
  public func next(_ boards: [ProjectBoard], now: Date = Date(), looking: String? = nil, wants: ProjectAlerts = ProjectAlerts()) -> Date? {
    guard wants.needs else { return nil }
    return boards.flatMap(Self.news).filter(\.waits).compactMap { n in
      guard let t = told[n.id], !t.again else { return nil }
      return n.project == looking ? max(t.at + Self.patience, now + 60) : t.at + Self.patience
    }.min()
  }
}

/// What changed since they said something: threads that weren't there, and the ones that were told.
public struct ProjectAnswer: Sendable, Equatable {
  public var new: [ProjectThread], told: [ProjectThread], says: String?

  /// By what's new, so it doesn't matter whose clock is right.
  public init(from old: ProjectBoard, to now: ProjectBoard, for thread: String = ProjectBoard.lead) {
    func last(_ b: ProjectBoard) -> ProjectThread.Said? { b.thread(thread)?.last }
    says = last(now) == last(old) ? nil : last(now)?.text
    guard thread == ProjectBoard.lead else { new = []; told = []; return }
    let before = Set(old.threads.map(\.id)), to = Set(now.told.filter { $0.from == ProjectBoard.lead && !old.told.contains($0) }.map(\.to))
    new = now.threads.filter { !before.contains($0.id) }
    told = now.threads.filter { before.contains($0.id) && to.contains($0.id) }
  }

  /// "1 new thread, 1 told". Nil while there's nothing yet.
  public var headline: String? {
    let parts = [new.isEmpty ? "" : new.count == 1 ? "1 new thread" : "\(new.count) new threads", told.isEmpty ? "" : "\(told.count) told"].filter { !$0.isEmpty }
    return parts.isEmpty ? nil : parts.joined(separator: ", ")
  }
}
