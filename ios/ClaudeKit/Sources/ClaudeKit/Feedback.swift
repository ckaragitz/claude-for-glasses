import Foundation

// "Claude, I found a bug", said on any screen. What they were doing waits, Claude asks what happened, writes a short report
// without anything private in it, and logs it as a GitHub issue once they've read it and said so. This is where one stands;
// `FeedbackWriter` does the writing, and `PrivateDetails` looks it over.

public enum FeedbackKind: String, Codable, Sendable {
  case bug, idea
}

/// What was going on when they said it. It's about the app, not about them: which screen, and what kind of thing they did.
public struct FeedbackScene: Codable, Sendable, Equatable {
  /// "An answer in Chat"
  public var screen: String
  /// What they did before that, the last thing at the end: "Asked Claude something". Never what they asked.
  public var steps: [String]
  /// The message that was up, as it was. It can have anything in it, so only Claude's words about it go in the report.
  public var error: String?
  /// "App 1.0 (1), iOS 27.3.1, real glasses, Claude on their computer"
  public var setup: String
  public init(screen: String, steps: [String] = [], error: String? = nil, setup: String = "") {
    self.screen = screen
    self.steps = steps
    self.error = error
    self.setup = setup
  }
}

/// The report, exactly as everyone will be able to read it.
public struct FeedbackText: Codable, Sendable, Equatable {
  public struct Part: Codable, Sendable, Equatable {
    public var head: String
    public var text: String
    public init(_ head: String, _ text: String) { self.head = head; self.text = text }
  }
  public var title: String
  public var parts: [Part]
  /// They wanted it logged as the other kind.
  public var kind: FeedbackKind?
  public init(title: String, parts: [Part], kind: FeedbackKind? = nil) { self.title = title; self.parts = parts; self.kind = kind }

  /// The same headings as the forms on GitHub.
  public var markdown: String { parts.map { "### \($0.head)\n\n\($0.text)" }.joined(separator: "\n\n") }
}

public struct FeedbackReport: Codable, Sendable, Equatable, Identifiable {
  public enum Stage: String, Codable, Sendable {
    /// It could also be about the job on the display, so that comes first.
    case sorting
    /// It's their turn to say what's wrong, or what they'd like.
    case telling
    /// Claude is writing it up.
    case writing
    /// One more thing Claude has to know.
    case asking
    /// They can read exactly what goes out. Only a yes to this very text sends it.
    case ready
    /// They said yes, and it isn't on GitHub yet.
    case approved
    case posted
    /// It may be about security, which doesn't go on a page that everyone can read before it's fixed.
    case held
  }

  public let id: String
  public private(set) var kind: FeedbackKind
  public let at: Date
  public var scene: FeedbackScene
  /// The job that was up. When it turns out to be about that one, it gets what they said.
  public var over: String?
  /// Exactly what they said. It never leaves the iPhone, except to Claude for the writing.
  public private(set) var said: [String]
  public private(set) var stage: Stage
  public private(set) var question: Asked?
  public private(set) var text: FeedbackText?
  /// What they wanted different, in order.
  public private(set) var changes: [String] = []
  /// Why it isn't written, or isn't on GitHub.
  public private(set) var problem: String?
  /// Nobody could write it when they told it. It's written up as soon as someone can.
  public private(set) var isParked = false
  /// How often Claude made nothing of it, or wouldn't try. Asking again and again costs money, and changes nothing.
  public private(set) var tries = 0
  /// No computer can log it for them, so they do it themselves on the iPhone.
  public private(set) var byHand = false
  /// They opened GitHub's own page with it. It may be there now, so nothing else may log it a second time.
  public private(set) var opened = false
  public private(set) var number: Int?
  public private(set) var link: String?
  /// Goes up whenever there's something new to write or to read. What was written for an earlier turn is dropped,
  /// and a yes only counts for the text it was said to.
  public private(set) var turn = 0

  /// `told` when it's all they want to say, however it's worded.
  public init(_ kind: FeedbackKind, said: String? = nil, sure: Bool = true, told: Bool = false, scene: FeedbackScene, id: String = UUID().uuidString.lowercased(), at: Date = Date()) {
    self.id = id
    self.kind = kind
    self.at = at
    self.scene = scene
    let words = said?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    self.said = words.isEmpty ? [] : [words]
    stage = words.isEmpty ? .telling : !sure ? .sorting : !told && VoiceRouter.onlyOpens(words) ? .telling : .writing
  }

  /// What it's called on a list.
  public var title: String { text?.title ?? (said.first.map(titleFor) ?? (kind == .bug ? "A bug" : "An idea")) }
  /// The end of its text has this, so that the same report can be found on GitHub instead of being logged twice.
  public var mark: String { String(id.filter(\.isHexDigit).prefix(8)) }
  public var isWriting: Bool { stage == .writing && !isParked }
  public var canGoOn: Bool { isParked && tries < 3 }
  /// It's their turn.
  public var needsYou: Bool { [.sorting, .telling, .asking, .ready].contains(stage) || stage == .approved && byHand }
  /// They're done with it.
  public var isSettled: Bool { [.approved, .posted, .held].contains(stage) }
  /// Nobody has it yet, and nobody has to say anything first.
  public var goesOut: Bool { stage == .approved && !opened }

  // MARK: What happens to it

  /// It's about this app, not about the job on the display.
  public mutating func isAboutThis() {
    guard stage == .sorting else { return }
    stage = said.first.map(VoiceRouter.onlyOpens) == true ? .telling : .writing
    turn += 1
  }

  /// What happened, or what they'd like.
  public mutating func tell(_ words: String) {
    let t = words.trimmingCharacters(in: .whitespacesAndNewlines)
    guard stage == .telling, !t.isEmpty else { return }
    said.append(t)
    stage = .writing
    turn += 1
  }

  /// Claude has to know one more thing. It gets to ask once: with "What went wrong?", that makes two.
  public mutating func ask(_ q: Asked, for turn: Int) {
    guard stage == .writing, turn == self.turn, question == nil else { return }
    question = q
    isParked = false
    stage = .asking
    self.turn += 1
  }

  /// The answer to that. Empty when they don't know, or want to leave it at this.
  public mutating func answer(_ words: String) {
    guard stage == .asking else { return }
    question?.answer = words.trimmingCharacters(in: .whitespacesAndNewlines)
    stage = .writing
    turn += 1
  }

  public mutating func wrote(_ t: FeedbackText, for turn: Int) {
    guard stage == .writing, turn == self.turn else { return }
    text = t
    kind = t.kind ?? kind
    problem = nil
    isParked = false
    stage = .ready
    self.turn += 1
  }

  /// It may be about security.
  public mutating func hold(for turn: Int) {
    guard stage == .writing, turn == self.turn else { return }
    text = nil
    problem = nil
    isParked = false
    stage = .held
    self.turn += 1
  }

  /// Nobody could write it. What they said is kept, and it's tried again, unless waiting doesn't help.
  public mutating func park(_ why: String?, for turn: Int, waitingHelps: Bool = true) {
    guard stage == .writing, turn == self.turn else { return }
    if !waitingHelps { tries += 1 }
    problem = why
    isParked = true
    self.turn += 1
  }

  /// `fresh` when something's different now: another computer, a new key, or they want it.
  public mutating func unpark(fresh: Bool = false) {
    guard isParked, fresh || canGoOn else { return }
    if fresh { tries = 0 }
    isParked = false
    problem = nil
    turn += 1
  }

  /// Something should be different, so it's written again and needs a new yes. Not once it may be on GitHub.
  public mutating func change(_ words: String) {
    let t = words.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, [.writing, .asking, .ready].contains(stage) else { return }
    if stage == .asking { question?.answer = "" }
    changes.append(t)
    tries = 0
    problem = nil
    isParked = false
    stage = .writing
    turn += 1
  }

  /// Their yes to the text of this `turn`. Nothing goes out without it. False when it was for another text, or there's none up.
  public mutating func approve(turn seen: Int) -> Bool {
    guard stage == .ready, text != nil, seen == turn else { return false }
    problem = nil
    stage = .approved
    turn += 1
    return true
  }

  /// It's on GitHub.
  public mutating func posted(_ number: Int?, _ link: String?) {
    guard stage == .approved else { return }
    self.number = number
    self.link = link
    problem = nil
    byHand = false
    stage = .posted
    // What they said has done its work. What's left is what everyone can read.
    said = []
    changes = []
    question = nil
    scene.error = nil
    turn += 1
  }

  /// It isn't there yet. `byHand` when waiting won't help.
  public mutating func notPosted(_ why: String?, byHand: Bool = false) {
    guard stage == .approved, problem != why || self.byHand != byHand else { return }
    problem = why
    self.byHand = byHand
    turn += 1
  }

  /// They're logging it themselves.
  public mutating func openedOnGitHub() {
    guard stage == .approved else { return }
    opened = true
    byHand = true
    turn += 1
  }

  /// They closed that page without logging it.
  public mutating func notOpened() {
    guard stage == .approved, opened else { return }
    opened = false
    turn += 1
  }

  /// The app was closed. Someone who only got as far as "I found a bug" has nothing here to come back to.
  public var isEmpty: Bool { stage == .telling && said.isEmpty }
}

// MARK: - Getting it onto GitHub

public enum FeedbackPost {
  /// Where reports go: the project this app comes from.
  public static let repo = "ckaragitz/claude-for-glasses"

  /// GitHub's own page for a new issue, filled in. They press Submit there, signed in as themselves.
  /// No label goes along: GitHub shows an error page to anyone who may not set one.
  public static func page(_ t: FeedbackText) -> URL? {
    var c = URLComponents(string: "https://github.com/\(repo)/issues/new")
    // A plus means a space there, so a real one has to be written out.
    func escaped(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? "" }
    c?.percentEncodedQuery = "title=\(escaped(t.title))&body=\(escaped(t.markdown))"
    return c?.url
  }

  /// Why a computer couldn't log it.
  public enum Refused: Error, Sendable, Equatable {
    /// Waiting won't change anything there, so it's for them to log it, with why.
    case byHand(String)
    /// It may work the next time.
    case later(String)
  }
}

extension CodeServerClient {
  public struct Logged: Sendable, Equatable {
    public var number: Int?
    public var link: String?
  }

  /// Has the computer log it on GitHub, as whoever is signed in there. The same report is never logged twice.
  public func log(_ r: FeedbackReport) async throws -> Logged {
    guard let t = r.text else { throw FeedbackPost.Refused.later("There's no report yet.") }
    let ask: JSON = ["id": .string(r.mark), "kind": .string(r.kind.rawValue), "title": .string(t.title), "body": .string(t.markdown)]
    do {
      let r = try await send("POST", "/v1/feedback", body: ask, timeout: 60)
      return Logged(number: r["number"]?.int, link: r["url"]?.string)
    } catch let e as CodeModeError {
      switch e.status {
      // An older helper doesn't know this yet.
      case 404: throw FeedbackPost.Refused.byHand("Your computer needs the newer helper to log this for you.")
      case 409: throw FeedbackPost.Refused.byHand(e.description)
      default: throw FeedbackPost.Refused.later(e.description)
      }
    }
  }
}
