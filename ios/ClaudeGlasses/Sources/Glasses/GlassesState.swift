import ClaudeKit
import UIKit

// Plain state shared by the glasses display and the phone UI.
// (No SwiftUI or Display DSL imports here, so both sides can use it.)

/// Each mode has its own look on the glasses and the phone.
enum Mode: String, Equatable, Sendable, CaseIterable {
  case chat, assistant, agents, code
}

enum GlassesScreen: Equatable, Sendable {
  case home
  case listening
  case chat
  case assistant
  /// Assistant's finished notes, and where to send them.
  case wrapUp
  case agents
  case code
  /// Pick where code runs.
  case destinations
  case run(String)
  case approval(String)
  case question(String)
  /// Something from a session that isn't open here yet, like a terminal you walked away from.
  case alert
  /// What you can say.
  case help
  /// A reminder or a timer that just went off.
  case reminder
  /// A meeting is about to start, and there's something open with who's in it.
  case headsUp
  /// Nothing to see, and nothing is heard, until they press the button.
  case quiet
}

/// Something the app can do for them, one tap or a "yes" away.
struct Offer: Equatable, Sendable {
  var text: String
  var yes: String
}

/// What a spoken request is for.
enum ListenIntent: Equatable, Sendable {
  /// Anything: Claude works out what it is.
  case command
  case ask
  case look
  case agentTask
  case followUp(runId: String)
  case codeTask
  case codePickup(sessionId: String)
  case answer(runId: String, questionId: String)

  var prompt: String {
    switch self {
    case .command: "I'm listening"
    case .ask: "Ask me anything"
    case .look: "What do you want to know?"
    case .agentTask: "What should the agent do?"
    case .followUp: "What should change?"
    case .codeTask: "What should Claude Code build or fix?"
    case .codePickup: "What should it look into?"
    case .answer: "What's your answer?"
    }
  }

  var mode: Mode {
    switch self {
    case .agentTask: .agents
    case .codeTask, .codePickup: .code
    default: .chat
    }
  }
}

/// A button press, tap or swipe from the glasses or Neural Band.
enum GlassesInput: Sendable {
  case select, back, left, right, up, down
  /// The capture button takes a photo; the action button talks to Claude.
  case capture, action
}

struct RunSummary: Equatable, Sendable, Identifiable {
  var id: String
  var title: String
  var feed: Feed
  /// Which mode started it: an agent, code, or a document made with Assistant.
  var mode: Mode = .agents
  var isCode: Bool { mode == .code }
}

/// Code mode on the glasses: shown only once it's set up on the phone.
struct CodePanel: Equatable, Sendable {
  /// Where code runs right now ("My Mac").
  var label: String
  /// Every session on your own Claude Code, however it was started.
  var sessions: [CodeRow]
  /// Only these, while they pick one.
  var only: [String]? = nil
  var targets: [TargetRow] = []
  /// The active computer isn't answering (laptop closed, for example).
  var offline = false
}

struct CodeRow: Equatable, Sendable, Identifiable {
  var id: String
  var title: String
  var detail: String
  var state: CodeSession.State = .done
  /// What it needs can only be answered at the computer.
  var answerThere = false
  /// Open in the Claude app or a terminal on the computer, where it can't be stopped or told anything from here.
  var watchOnly = false
}

struct TargetRow: Equatable, Sendable, Identifiable {
  var id: String
  var name: String
  var detail: String
  var active: Bool
  var kind: Kind = .computer

  /// What it is, for its picture.
  enum Kind: Sendable { case agent, computer, cloud }
}

struct AssistantPanel: Equatable, Sendable {
  var board = AssistantBoard()
  /// The last thing heard, so it's plain that it's listening and to what.
  var hearing = ""
  var thinking = false
  var minutes = 0
  /// Set when Claude can't be reached. Nothing said is lost.
  var problem: String?
  /// The finished notes.
  var result: String?
  var writing = false
  /// Stopped for now. Nothing is heard or sent until they say so.
  var checkingIn = false
  /// Why it stopped.
  var pause = Pause.unsure
  enum Pause: Sendable { case unsure, asked, glassesOff, call }
  /// Making sure before it ends the session, since a stray pinch could do it.
  var confirmingWrap = false
  /// How many things from this session were remembered.
  var remembered = 0
  /// Where the notes can go from here.
  var handoffs: [Handoff] = []
}

/// Everything a glasses screen needs to draw itself.
struct GlassesSnapshot: Sendable {
  var screen: GlassesScreen
  var listenIntent: ListenIntent
  var partialTranscript: String
  var prompt: String?
  var photo: UIImage?
  var chat: Feed
  var page: Int
  var runs: [RunSummary]
  var visionEnabled: Bool
  var demo: Bool
  /// Nobody can answer until their Mac is connected, or there's a key.
  var notSetUp = false
  /// Where Claude works: Local, Remote or Defaults. Nil when nothing is set up.
  var place: String? = nil
  /// Agents run in their Anthropic account, which takes a key.
  var agentsOff = false
  /// Animation frame, advanced only while something is in progress.
  var tick: Int = 0
  /// Code mode, when it's set up.
  var code: CodePanel? = nil
  /// Assistant, while it's on or its notes are up.
  var assistant: AssistantPanel? = nil
  var alert: Attention? = nil
  /// Names of the wearer's own connected agents.
  var agentNames: [String] = []
  /// Saying "Claude, …" works right now.
  var handsFree = false
  /// A short explanation, like why something needs a tap.
  var hint: String? = nil
  /// Bigger words in answers.
  var largeText = false
  /// The reminder that just went off.
  var ringing: Reminder? = nil
  /// Something went wrong that trying again could fix.
  var canRetry = false
  var offer: Offer? = nil
  var headsUp: DayPlan.HeadsUp? = nil
  /// The first look of the day: "Good morning, Sam", and what's first.
  var greeting: String? = nil
  var greetingLine: String? = nil

  /// Something is waiting for the wearer while they're busy with something else.
  var waiting: RunSummary? { runs.first { $0.feed.needsYou } }

  var agentRuns: [RunSummary] { runs.filter { $0.mode != .code } }
  var codeRuns: [RunSummary] { runs.filter(\.isCode) }

  func run(_ id: String) -> RunSummary? { runs.first { $0.id == id } }

  var mode: Mode {
    switch screen {
    case .home, .chat, .help, .reminder, .quiet: .chat
    case .listening: listenIntent == .command && assistant != nil ? .assistant : listenIntent.mode
    case .assistant, .wrapUp, .headsUp: .assistant
    case .agents: .agents
    case .code, .destinations, .alert: .code
    case .run(let id), .approval(let id), .question(let id): run(id)?.mode ?? .agents
    }
  }
}

/// What the glasses can ask the app to do (from on-display buttons).
struct GlassesActions: Sendable {
  var listen: @Sendable @MainActor (ListenIntent) -> Void
  var look: @Sendable @MainActor () -> Void
  var show: @Sendable @MainActor (GlassesScreen) -> Void
  var decide: @Sendable @MainActor (_ runId: String, _ approvalId: String, _ allow: Bool) -> Void
  var answer: @Sendable @MainActor (_ runId: String, _ questionId: String, _ answer: String) -> Void = { _, _, _ in }
  var stopRun: @Sendable @MainActor (String) -> Void
  /// Opens a session from the board.
  var openSession: @Sendable @MainActor (String) -> Void = { _ in }
  /// Goes to the next session that needs them.
  var nextSession: @Sendable @MainActor () -> Void = {}
  var page: @Sendable @MainActor (Int) -> Void
  var useTarget: @Sendable @MainActor (String) -> Void = { _ in }
  var startAssistant: @Sendable @MainActor () -> Void = {}
  /// Local, Remote, or each kind of work in its own place.
  var nextPlace: @Sendable @MainActor () -> Void = {}
  var capture: @Sendable @MainActor () -> Void = {}
  /// Writes up the notes, and sends them somewhere if a place is given.
  var wrapUp: @Sendable @MainActor (Handoff?) -> Void = { _ in }
  /// Opens the session an alert is about, or answers it on the spot. Always the one that was drawn.
  var alert: @Sendable @MainActor (_ id: String, _ allow: Bool?) -> Void = { _, _ in }
  /// Asks the last question again.
  var retry: @Sendable @MainActor () -> Void = {}
  /// Puts a reminder away, or brings it back in ten minutes.
  var reminder: @Sendable @MainActor (_ again: Bool) -> Void = { _ in }
  /// Assistant carries on after asking.
  var keepGoing: @Sendable @MainActor () -> Void = {}
  /// Asks before ending an Assistant session.
  var askToWrapUp: @Sendable @MainActor () -> Void = {}
  /// Keeps the board as the notes when they can't be written up.
  var saveAsIs: @Sendable @MainActor () -> Void = {}
  /// Back to wherever they were.
  var back: @Sendable @MainActor () -> Void = {}
  var stopChat: @Sendable @MainActor () -> Void = {}
  /// Puts a card away for now. It stays on Home until it's settled.
  var later: @Sendable @MainActor () -> Void = {}
  var offer: @Sendable @MainActor (Bool) -> Void = { _ in }
}
