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
  /// With Claude Projects, Home is for those. This has everything else.
  case more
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
  /// A task that isn't running yet: Claude's questions, the plan, or its place in the queue.
  case plan(String)
  /// A bug or an idea about this app: what it is, what goes on GitHub, and back to what they were doing.
  case feedback(String)
  /// Claude Projects: all of them, one with its threads, or a thread.
  case projects(ProjectView)
  /// A longer message for Claude Code, as a short list to check before it goes.
  case check
  /// It was sent, and its session is on the way.
  case starting
  /// A job, the way Claude Code shows it on the computer.
  case desktop(String)
  /// All of an answer, a page at a time: a job's, or Chat's when there's no id.
  case full(String?)
  /// What they could ask for next.
  case ideas(String)
  /// Something from a session that isn't open here yet, like a terminal you walked away from.
  case alert
  /// The bell's list: everything that needs them, and what's new.
  case notices
  /// A job that didn't finish, by its notice.
  case failed(String)
  /// What you can say.
  case help
  /// A reminder or a timer that just went off.
  case reminder
  /// A meeting is about to start, and there's something open with who's in it.
  case headsUp
  /// Nothing to see, and nothing is heard, until they press the button.
  case quiet
  /// Trying out the microphones, from Settings.
  case micTest
}

extension GlassesScreen {
  /// The job this screen is about.
  var runId: String? {
    switch self {
    case .run(let id), .approval(let id), .question(let id), .desktop(let id), .ideas(let id): id
    case .full(let id): id
    default: nil
    }
  }

  /// The task it's about, when that isn't running yet.
  var planId: String? { if case .plan(let id) = self { id } else { nil } }

  var feedbackId: String? { if case .feedback(let id) = self { id } else { nil } }

  /// The job that didn't finish, by its notice.
  var failedId: String? { if case .failed(let id) = self { id } else { nil } }

  var projectView: ProjectView? { if case .projects(let v) = self { v } else { nil } }

  /// What this screen is called in a report, which anyone can read. So nothing of what's on it.
  var called: String {
    switch self {
    case .home: "Home"
    case .more: "The rest of Home"
    case .listening: "Listening"
    case .chat: "An answer in Chat"
    case .assistant: "Assistant"
    case .wrapUp: "Assistant's notes"
    case .agents: "The list of jobs"
    case .code: "The Code board"
    case .destinations: "Where code runs"
    case .run: "A job"
    case .approval: "A job that asks for a yes"
    case .question: "A job's question"
    case .plan: "The plan for a job"
    case .feedback: "Feedback"
    case .projects(let v): v.called
    case .check: "A longer message, before it's sent"
    case .starting: "A job that's starting"
    case .desktop: "A job, the way it looks on the computer"
    case .full: "A whole answer"
    case .ideas: "What to do next in a job"
    case .alert: "A session that needs them"
    case .notices: "Notifications"
    case .failed: "A job that didn't finish"
    case .help: "What you can say"
    case .reminder: "A reminder"
    case .headsUp: "A word before a meeting"
    case .quiet: "Quiet"
    case .micTest: "The microphone test"
    }
  }

  /// The same as one of the last things they did: "saw an answer in Chat".
  var seen: String {
    let c = called, small = ["A ", "An ", "The ", "What ", "Where "].contains { c.hasPrefix($0) }
    return self == .home ? "went home" : "saw \(small ? c.prefix(1).lowercased() + c.dropFirst() : c)"
  }
}

/// A longer message for Claude Code. Pausing doesn't send it: they do.
struct Draft: Equatable, Sendable {
  var intent: ListenIntent
  /// Everything they've finished saying. It goes to Claude Code word for word.
  var words = ""
  /// What it comes down to, once Claude has read it.
  var title: String?
  var steps: [String] = []
  var project: String?
  /// Claude is still reading it.
  var reading = false
}

/// Something that was just sent, until its session answers.
struct Sending: Equatable, Sendable, Identifiable {
  /// What it's called until it has a session, which brings a name of its own.
  var id: String { "sending-\(since.timeIntervalSinceReferenceDate)" }
  var title: String
  var project: String?
  var since = Date()
  var mode = Mode.code
  /// An agent does it, on Claude's servers.
  var remote = false
  /// They pressed Stop before there was anything to stop.
  var stop = false
  /// Given to an agent, though Claude Code will do it.
  var handed = false
}

/// What they do about something on the bell, by its notice's id.
enum NoticePress: Equatable, Sendable {
  /// Everything that needs them, one after the other.
  case catchUp
  case open(String)
  case retry(String), say(String)
  /// The job itself, with all it said.
  case job(String)
  /// They know, and nothing has to happen.
  case dismiss(String)
}

/// A job that didn't finish, as it's shown on the glasses.
struct FailedJob: Equatable, Sendable {
  var id: String
  var title: String
  /// Where it's from: "Agents", or its project.
  var from: String
  var mode = Mode.agents
  var why: String
  var at: Date
  var canRetry = true
  /// The job is here, so they can tell it something and read what it did say.
  var hasJob = true
  /// It can still be told something.
  var hears = true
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
  /// An answer to a question about a task, a change to its plan, or a yes.
  case plan(String)
  /// What's wrong with the app, or what they say to the report about it. `asks` is what they were asked.
  case feedback(String, asks: String)
  /// Something for a project's orchestrator, or for one of its threads. `name` is what that's called.
  case project(ProjectSpot, name: String)
  /// The answer to what it asked, and only to that.
  case answerThread(ProjectSpot, name: String, ask: String, asks: String)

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
    case .plan: "What should be different?"
    case .feedback(_, let asks): asks
    case .project(let spot, let name): spot.isLead ? "What should \(name) do?" : "What should “\(name)” know or do?"
    case .answerThread(_, _, _, let asks): plainInline(asks)
    }
  }

  /// The task it's about, when that isn't running yet.
  var planned: String? { if case .plan(let id) = self { id } else { nil } }
  var feedback: String? { if case .feedback(let id, _) = self { id } else { nil } }
  var project: ProjectSpot? { switch self { case .project(let spot, _), .answerThread(let spot, _, _, _): spot; default: nil } }

  var mode: Mode {
    switch self {
    case .agentTask: .agents
    case .codeTask, .codePickup, .project, .answerThread: .code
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
  /// Claude does it on their computer and says what it's doing as it goes, wherever it was asked for.
  var onComputer = false
  var detailed: Bool { (isCode || onComputer) && planned == nil }
  /// What they said to it last, in a few words. Nil for one that was only opened.
  var asked: String? = nil
  /// When that was, by the clock here.
  var sent: Date? = nil
  /// They saw that nothing's new, and chose to wait.
  var patient = false
  /// Its computer isn't answering.
  var unreachable = false
  /// They gave it to an agent, and it went to Claude Code because it's about a project. It's on both lists.
  var handed = false
  /// Finished, and they haven't looked at what came out.
  var fresh = false
  var ended: Date? = nil
  /// Names of what it made, once that's on the iPhone.
  var files: [String] = []
  /// Only just sent, and nobody has taken it on yet. It's on the list all the same.
  var starting: Sending? = nil
  /// It isn't running: Claude and they are still working out the plan, or it's in the queue.
  var planned: PlanPanel? = nil
  /// It's in the queue, so nobody has to do anything.
  var waits: Bool { planned?.waits == true }

  func state(at now: Date) -> JobState { feed.state(at: now, patient: patient, unreachable: unreachable) }

  static func starting(_ s: Sending) -> RunSummary {
    RunSummary(id: s.id, title: s.project.map { "\($0): \(s.title)" } ?? s.title, feed: Feed(phase: .thinking, phaseLabel: s.stop ? "Stopping" : "Starting"),
               mode: s.mode, asked: s.title, sent: s.since, handed: s.handed, starting: s)
  }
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
  /// It was stopped, or ended with an error, so it doesn't get a tick.
  var cut = false
  /// It waits for the computer to be back.
  var queued = false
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
  var micTest: MicTest.Going?
  /// Animation frame, advanced only while something is in progress.
  var tick: Int = 0
  /// What the clocks on it go by.
  var now = Date()
  /// The longer message they're saying or checking.
  var draft: Draft? = nil
  var sending: Sending? = nil
  /// They've pressed the button to send it, and it goes as soon as their last words are there.
  var goesOut = false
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
  /// The report that's up.
  var feedback: FeedbackPanel? = nil
  /// Claude Projects and their threads. Nil until there are any, or they've been set up.
  var projects: ProjectsPanel? = nil
  /// Everything that needs them, and what's new.
  var bell = NoticeBook()
  /// They came from its list, so that's where the way back goes.
  var fromBell = false
  /// "2 of 3", while they go through what needs them.
  var nth: String? = nil
  /// And there's another one after this.
  var goesOn = false
  var failed: FailedJob? = nil
  /// The first look of the day: "Good morning, Sam", and what's first.
  var greeting: String? = nil
  var greetingLine: String? = nil

  /// Something is waiting for the wearer while they're busy with something else. Work that's stuck without them goes first.
  /// A plan can wait, and they may have put it off on purpose.
  var waiting: RunSummary? {
    let all = runs.filter(\.feed.needsYou)
    if let stuck = all.first(where: { $0.planned == nil }) { return stuck }
    return alert.map { $0.kind != .finished } == true ? nil : all.first
  }

  /// Everything they handed over: agents' jobs, documents, and work on a project that was given to an agent.
  var agentRuns: [RunSummary] { runs.filter { $0.mode != .code || $0.handed } }
  var codeRuns: [RunSummary] { runs.filter(\.isCode) }

  func run(_ id: String) -> RunSummary? { runs.first { $0.id == id } }

  var mode: Mode {
    switch screen {
    case .home, .more, .chat, .help, .reminder, .quiet, .feedback, .notices, .micTest: .chat
    case .failed: failed?.mode ?? .agents
    case .listening: draft != nil ? .code : listenIntent.planned.flatMap(run)?.mode ?? (listenIntent == .command && assistant != nil ? .assistant : listenIntent.mode)
    case .assistant, .wrapUp, .headsUp: .assistant
    case .agents: .agents
    case .starting: sending?.mode ?? .code
    case .code, .destinations, .alert, .check, .projects: .code
    case .full(nil): .chat
    case .plan(let id): run(id)?.mode ?? .agents
    case .run, .approval, .question, .desktop, .ideas, .full: screen.runId.flatMap(run)?.mode ?? .agents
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
  /// Up to a screen they came from, on the page where they left it.
  var backTo: @Sendable @MainActor (GlassesScreen) -> Void = { _ in }
  var stopChat: @Sendable @MainActor () -> Void = {}
  /// Puts a card away for now. It stays on the bell until it's settled.
  var later: @Sendable @MainActor () -> Void = {}
  var offer: @Sendable @MainActor (Bool) -> Void = { _ in }
  /// Send, start over, add more or cancel, for a longer message.
  var draft: @Sendable @MainActor (DraftCommand) -> Void = { _ in }
  /// Asks a job for one of the things it suggested. Always the one that was drawn.
  var idea: @Sendable @MainActor (_ runId: String, _ idea: String) -> Void = { _, _ in }
  /// Nothing new for a while, and that's fine.
  var keepWaiting: @Sendable @MainActor (String) -> Void = { _ in }
  /// Tries the computer again right away.
  var reach: @Sendable @MainActor (String) -> Void = { _ in }
  /// Stops what was sent before its session is there.
  var stopSending: @Sendable @MainActor () -> Void = {}
  /// Answers, changes, starts or drops a task that's being planned.
  var plan: @Sendable @MainActor (_ id: String, PlanPress) -> Void = { _, _ in }
  /// Answers, changes, logs or drops a report about this app, or goes on with what they were doing.
  var feedback: @Sendable @MainActor (_ id: String, FeedbackPress) -> Void = { _, _ in }
  /// Opens something from the bell, or does something about it.
  var notice: @Sendable @MainActor (NoticePress) -> Void = { _ in }
  /// Tells, answers, stops or starts something in a project.
  var project: @Sendable @MainActor (ProjectPress) -> Void = { _ in }
}
