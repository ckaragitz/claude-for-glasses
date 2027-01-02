import ClaudeKit
import Observation
import UIKit

/// The wearer's choices. Every privacy-relevant switch starts off.
struct AppSettings: Codable, Equatable {
  /// Look: one photo from the glasses camera per press, sent only to Claude.
  var lookEnabled = false
  /// Lets chat answers use web search (queries go through Anthropic's search tool).
  var chatWebSearch = true
  /// Which work goes to their own computer, on their plan, and which to Claude's API, with their key.
  var places = Places()
  /// Lets agents search and read the web.
  var agentWebAccess = true
  /// Agents take every step without asking. They work in the cloud, away from the wearer's own things.
  var autoApprove = false
  /// The same for the wearer's own computer, where it means their real files. Always its own choice.
  var autoApproveComputer = false
  /// The most one agent job may cost before it stops and asks, in cents. Zero is no limit.
  var budgetCents = 500
  /// The most all of it may cost in a day, in cents. Zero is no limit.
  var dailyCents = 0
  /// Which news from their projects are worth a notification.
  var projectAlerts = ProjectAlerts()
  /// A Merge button for a thread's pull request on the glasses. It always asks once more.
  var mergeFromGlasses = false
  /// Projects that stay off the glasses and send no alerts, and the ones that come first on the iPhone.
  var hiddenProjects: Set<String> = []
  var pinnedProjects: Set<String> = []
  /// A word before a meeting, an offer to remind them of a promise, and a good morning.
  var headsUps = true
  /// Who and where they are, if they've said.
  var situation = Situation()
  /// Reads the iPhone's calendar when a question is about it.
  var calendar = false
  /// Bigger words in answers on the glasses.
  var largeText = false
  /// Delete an agent's session on Anthropic's side when it is dismissed.
  var deleteAgentSessions = true
  /// Use Meta's simulated glasses instead of real hardware.
  var simulatedGlasses = false
  /// Full-screen intro and celebration animations on the glasses.
  var glassesAnimations = true
  /// Keeps running while the glasses are connected and the iPhone is locked, so their buttons always work.
  var stayAwake = true
  /// Saying "Claude, …" works without pressing anything while the glasses are connected.
  /// Anything not said to Claude is dropped on the phone.
  var handsFree = true
  /// Other words the glasses write when this wearer says "Claude".
  var learnedNames: [String] = []
  /// How much Claude says out loud on the glasses, once there's an ElevenLabs key, and in which voice.
  var speech = SpeechMode.usual { didSet { if speech != .off { speechWhenOn = speech } } }
  /// What "voice on" goes back to. Versions that saved one short line without anyone picking it didn't have this one.
  private(set) var speechWhenOn = SpeechMode.usual
  var voiceId = SpeakingVoice.british[0].id
  /// Assistant remembers people, projects and decisions (on this phone only).
  var memory = true
  /// Claude on their own computer may look up what's remembered here. A copy is kept there while this is on.
  var shareMemory = false
  /// What the daily task in the Claude app sends is saved without a yes, and listed so it can be taken back.
  var saveMemory = false
  /// When they last deleted everything. What a computer had sent by then isn't offered any more.
  var memoryCleared = Date.distantPast
  /// The wearer's own Managed Agents, connected from their Anthropic account.
  var agents: [ConnectedAgent] = []
  /// Code mode (optional): everywhere code can run, and which one is active.
  var code = CodeSettings()
  /// The wearer's own Google client ID, for saving files to their Drive. Not a secret.
  var googleClientId = ""
  /// Looks for decks, documents and flyers. The glasses offer the first three, and any can be asked for by name.
  var brands: [Brand] = []
  /// What was saved when there was only one.
  private enum OldKeys: String, CodingKey { case workBrand }

  init() {}

  // Missing or unreadable ones keep their defaults, so one of them never resets the others.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let d = AppSettings()
    lookEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .lookEnabled)) ?? d.lookEnabled
    chatWebSearch = (try? c.decodeIfPresent(Bool.self, forKey: .chatWebSearch)) ?? d.chatWebSearch
    places = (try? c.decodeIfPresent(Places.self, forKey: .places)) ?? d.places
    agentWebAccess = (try? c.decodeIfPresent(Bool.self, forKey: .agentWebAccess)) ?? d.agentWebAccess
    autoApprove = (try? c.decodeIfPresent(Bool.self, forKey: .autoApprove)) ?? d.autoApprove
    autoApproveComputer = (try? c.decodeIfPresent(Bool.self, forKey: .autoApproveComputer)) ?? d.autoApproveComputer
    budgetCents = (try? c.decodeIfPresent(Int.self, forKey: .budgetCents)) ?? d.budgetCents
    dailyCents = (try? c.decodeIfPresent(Int.self, forKey: .dailyCents)) ?? d.dailyCents
    projectAlerts = (try? c.decodeIfPresent(ProjectAlerts.self, forKey: .projectAlerts)) ?? d.projectAlerts
    mergeFromGlasses = (try? c.decodeIfPresent(Bool.self, forKey: .mergeFromGlasses)) ?? d.mergeFromGlasses
    hiddenProjects = (try? c.decodeIfPresent(Set<String>.self, forKey: .hiddenProjects)) ?? d.hiddenProjects
    pinnedProjects = (try? c.decodeIfPresent(Set<String>.self, forKey: .pinnedProjects)) ?? d.pinnedProjects
    headsUps = (try? c.decodeIfPresent(Bool.self, forKey: .headsUps)) ?? d.headsUps
    situation = (try? c.decodeIfPresent(Situation.self, forKey: .situation)) ?? d.situation
    calendar = (try? c.decodeIfPresent(Bool.self, forKey: .calendar)) ?? d.calendar
    largeText = (try? c.decodeIfPresent(Bool.self, forKey: .largeText)) ?? d.largeText
    deleteAgentSessions = (try? c.decodeIfPresent(Bool.self, forKey: .deleteAgentSessions)) ?? d.deleteAgentSessions
    simulatedGlasses = (try? c.decodeIfPresent(Bool.self, forKey: .simulatedGlasses)) ?? d.simulatedGlasses
    glassesAnimations = (try? c.decodeIfPresent(Bool.self, forKey: .glassesAnimations)) ?? d.glassesAnimations
    stayAwake = (try? c.decodeIfPresent(Bool.self, forKey: .stayAwake)) ?? d.stayAwake
    handsFree = (try? c.decodeIfPresent(Bool.self, forKey: .handsFree)) ?? d.handsFree
    learnedNames = (try? c.decodeIfPresent([String].self, forKey: .learnedNames)) ?? d.learnedNames
    let whenOn = try? c.decodeIfPresent(SpeechMode.self, forKey: .speechWhenOn)
    speech = SpeechMode.saved(try? c.decodeIfPresent(SpeechMode.self, forKey: .speech), pick: whenOn != nil)
    speechWhenOn = whenOn ?? d.speechWhenOn
    voiceId = (try? c.decodeIfPresent(String.self, forKey: .voiceId)) ?? d.voiceId
    memory = (try? c.decodeIfPresent(Bool.self, forKey: .memory)) ?? d.memory
    shareMemory = (try? c.decodeIfPresent(Bool.self, forKey: .shareMemory)) ?? d.shareMemory
    saveMemory = (try? c.decodeIfPresent(Bool.self, forKey: .saveMemory)) ?? d.saveMemory
    memoryCleared = (try? c.decodeIfPresent(Date.self, forKey: .memoryCleared)) ?? d.memoryCleared
    agents = (try? c.decodeIfPresent([ConnectedAgent].self, forKey: .agents)) ?? d.agents
    code = (try? c.decodeIfPresent(CodeSettings.self, forKey: .code)) ?? d.code
    googleClientId = (try? c.decodeIfPresent(String.self, forKey: .googleClientId)) ?? d.googleClientId
    let old = (try? decoder.container(keyedBy: OldKeys.self).decodeIfPresent(Brand.self, forKey: .workBrand)).map { [$0] }
    brands = (try? c.decodeIfPresent([Brand].self, forKey: .brands)) ?? old ?? d.brands
  }
}

struct ChatTurn: Identifiable {
  let id = UUID()
  var prompt: String
  var photo: UIImage?
  var feed: Feed
}

@MainActor
@Observable
final class RunModel: Identifiable {
  let id: String
  let title: String
  /// On its way out, and only its last bill is awaited.
  var leaving = false
  let run: any AgentRunning
  let mode: Mode
  var isCode: Bool { mode == .code }
  /// Claude does it on their computer and says what it's doing as it goes, wherever it was asked for.
  /// Not in Cowork, which only sends word now and then.
  var detailed: Bool {
    guard !isCode, case .target = place else { return isCode }
    return !feed.phaseLabel.contains("Cowork")
  }
  let started: Date
  /// Since when it's heard from here. A computer that's asleep can take a while to answer.
  @ObservationIgnored var followed: Date?
  /// When the work that's going on now began, as seen from here.
  @ObservationIgnored var working: Date?
  /// The same by its computer's clock.
  @ObservationIgnored var workingThere: Date?
  /// The first sign of work in a turn.
  func works() {
    guard working == nil else { return }
    working = Date()
    workingThere = feed.heard
  }
  /// Where it runs, to find it again after the app closes. Nil until that's known.
  var place: RunRecord.Place?
  /// What they said to it last, in a few words, and when. Nil for one that was only opened.
  var asked: String?
  var sent: Date?
  /// Anything its computer tells from after this says that how it ended before doesn't count any more. Words with no answer may have got there all the same.
  var over: Date? { reason == "not_sent" ? sent ?? ended : ended }
  /// They asked for something here, so its result comes up on the glasses. One that's only watched never takes the display.
  var ours = true
  /// They've seen that nothing's new, and chose to wait. Until the next step.
  var patient = false
  /// How it looked when it was last drawn.
  @ObservationIgnored var drawn: JobState?
  /// How far behind its news was since then, at most.
  @ObservationIgnored var mostLag: TimeInterval?
  /// When its suggestions came in. A pinch right after that was meant for something else.
  @ObservationIgnored var ideasAt = ContinuousClock.now
  /// It was still going when the app closed, so its ending is news.
  var resumed = false
  /// It's from before the app was opened. An ending later than the one that was written down is news.
  var reopened = false
  /// What it shows is what was written down when it ended. Its computer hasn't said anything yet.
  var fromNotes = false
  /// The approval or question that has been raised. One from long ago goes by when an older session is opened, and never is.
  @ObservationIgnored var asking: String?
  /// The requests its computer had told about before they opened it. They know those, so they don't buzz again.
  @ObservationIgnored var told: Set<String> = []
  /// What they said to it last, word for word, in case it never got there.
  @ObservationIgnored var words: String?
  /// Their last answer, and to which question, until it's known that it got there.
  @ObservationIgnored var said: (to: String, text: String)?
  /// The approval or question that was said out loud last, so it's said once.
  @ObservationIgnored var announced: String?
  /// The answer as it was written down, in case its computer has lost it.
  @ObservationIgnored var notes = ""
  /// How it ended, when they stopped it. After a restart of the helper, their computer only knows that it was cut off.
  @ObservationIgnored var reason: String?
  /// They gave it to an agent, and it went to Claude Code because it's about a project.
  var handed = false
  /// It finished, and they haven't looked at what came out.
  var fresh = false
  var spent = 0.0
  @ObservationIgnored var recorded = false
  var feed: Feed
  /// What the agent made, once it's on this iPhone.
  var files: [RunFile] = []
  /// Ones that couldn't be fetched yet. The agent's copy is kept until they are.
  var missing: [MadeFile] = []
  @ObservationIgnored var fileIds: [String] = []
  var ended: Date?
  @ObservationIgnored var saving: Task<Void, Never>?

  init(run: any AgentRunning, mode: Mode = .agents, title: String? = nil, place: RunRecord.Place? = nil, started: Date = Date()) {
    self.place = place
    self.started = started
    self.run = run
    self.id = run.id
    self.title = title ?? run.title
    self.mode = mode
    self.feed = Feed(phase: .thinking, phaseLabel: mode == .code ? "Starting Claude Code" : mode == .assistant ? "Getting started" : "Starting agent")
  }
}

/// Something a terminal or background session wants, and which computer it's on.
struct AlertItem: Identifiable, Equatable {
  var targetId: String
  var attention: Attention
  var id: String { attention.id }
}

/// The whole app's state. Voice, Assistant and Code live in their own files next to this one.
@MainActor
@Observable
final class AppModel {
  // Settings and key
  var settings: AppSettings {
    didSet {
      guard settings != oldValue else { return }
      UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: "settings")
      if settings.situation != oldValue.situation || settings.memory != oldValue.memory || settings.saveMemory != oldValue.saveMemory { memoryChanged() }
      if settings.simulatedGlasses != oldValue.simulatedGlasses {
        if settings.simulatedGlasses { glasses.useSimulatedGlasses() } else { microphoneAllowed = false; glasses.stopSimulating() }
      }
      // A new engine forgets the conversation, so only rebuild for settings an engine uses.
      if settings.simulatedGlasses != oldValue.simulatedGlasses || settings.chatWebSearch != oldValue.chatWebSearch || settings.agentWebAccess != oldValue.agentWebAccess
          || settings.autoApprove != oldValue.autoApprove || settings.autoApproveComputer != oldValue.autoApproveComputer
          || settings.budgetCents != oldValue.budgetCents || settings.situation.here != oldValue.situation.here || settings.deleteAgentSessions != oldValue.deleteAgentSessions
          || settings.places != oldValue.places || settings.brands != oldValue.brands || settings.code != oldValue.code { rebuildEngines() }
      if settings.code.targets != oldValue.code.targets { followAlerts() }
      if settings.calendar != oldValue.calendar || settings.headsUps != oldValue.headsUps || settings.memory != oldValue.memory { watchCalendar() }
      if settings.stayAwake != oldValue.stayAwake { updateAwake() }
      if settings.dailyCents != oldValue.dailyCents { thinkWithKey() }
      if settings.speech == .off, oldValue.speech != .off { hush() }
      updateMicrophone()
      scheduleRender()
    }
  }
  var hasKey = false
  /// The wearer's own computers. Kept here because their pairing lives in the Keychain.
  var computers: [CodeServerClient] = []
  /// There's someone to ask: their computer, on their plan, or Claude's API with their key.
  var isSetUp: Bool { hasKey || !computers.isEmpty }
  /// Chat can pass a request on to Claude Code on their computer.
  var canHandOver: Bool { codeReady && settings.code.active?.backend == .server && online[settings.code.active?.id ?? ""] != false }
  /// Agents live in their Anthropic account, which takes a key.
  var agentsOff: Bool { !hasKey && !isDemo }
  /// The scripted demo, only on simulated glasses with nothing set up. Real glasses never show anything made up.
  var isDemo: Bool { !isSetUp && settings.simulatedGlasses }
  private var wasDemo = false

  // Glasses
  let glasses = GlassesController()
  var glassesStatus: GlassesController.Status = .starting

  // What's on the glasses
  var screen: GlassesScreen = .home {
    didSet {
      // A new screen starts at its first page. Listening is only a visit.
      if screen != .listening, screen != pageOwner {
        pagesLeft.removeAll { $0.screen == pageOwner }
        // From Home everything starts at its first page again.
        if screen == .home { pagesLeft = [] } else if page > 0 { pagesLeft.append((pageOwner, page)) }
        page = 0
        pageOwner = screen
      }
      // Moving on from a reminder puts it down, so the next one can ring.
      if screen != .reminder, screen != .listening { ringing = nil }
      // A longer message that was put aside for something else is gone.
      if ![.check, .listening].contains(screen) { draft = nil }
      if screen != oldValue {
        screenSince = .now
        pageOpened = if case .run(let id) = screen, oldValue.runId != id { id } else { nil }
        leftTheBell()
        if oldValue == .listening { dropAhead() }
        // They opened something else, and nothing may record without saying so on the glasses.
        if oldValue == .micTest, micTest != nil { stopMicTest() }
      }
      if screen != .listening, screen.feedbackId == nil {
        didStep(screen.seen)
        // Nothing to come back to any more. A reminder over a report is only a visit.
        if held != nil, screen != .reminder { movedOn() }
        if skipped {
          skipped = false
          reportsGoOn()
        }
      }
      // Only which kind of screen: what's on it stays out of the log.
      if screen != oldValue { glasses.log.notice("Screen: \(String(describing: self.screen).prefix { $0 != "(" }, privacy: .public)") }
      scheduleRender()
    }
  }
  var pageOwner: GlassesScreen = .home
  /// Where they were when they opened something from a later page, for the way back.
  @ObservationIgnored var pagesLeft: [(screen: GlassesScreen, page: Int)] = []
  /// Which request the page belongs to, so a new one always starts from the top.
  var pagedRequest: String?
  /// The request on the display when they started talking. A yes only counts for that one.
  var requestWhenAsked: String?
  /// The same for a task that's being planned: a yes only counts for the plan they saw.
  @ObservationIgnored var planWhenAsked: (id: String, turn: Int)?
  var listenIntent: ListenIntent = .ask
  /// When what's on the display came up.
  var screenSince = ContinuousClock.now
  /// When they last did something there, or got something new to read.
  @ObservationIgnored var touched = ContinuousClock.now
  /// What's being sent was given to an agent, and turned out to be about a project.
  @ObservationIgnored var handing = false
  /// The longer message for Claude Code they're saying, or checking before it goes.
  var draft: Draft? { didSet { if draft != oldValue { scheduleRender() } } }
  /// What was just sent, until its session is there.
  var sending: Sending? {
    didSet {
      // Something else went out before that one had begun. It's still on its way.
      if let old = oldValue, let sending, old.since != sending.since { behind.append(old) }
      scheduleRender()
    }
  }
  /// Others that are still on their way.
  var behind: [Sending] = [] { didSet { scheduleRender() } }
  /// Everything that was sent and hasn't begun, the last one first. It's on the lists from the first moment.
  var starting: [Sending] { (sending.map { [$0] } ?? []) + behind.reversed() }
  /// Keeps the clocks on the glasses going.
  @ObservationIgnored var clock: Task<Void, Never>?
  @ObservationIgnored var clockEvery: Double?
  /// When the last picture was drawn, the drawing of a job's news that's waiting its turn, and the one of where it is after it told its past.
  @ObservationIgnored var newsDrawn = ContinuousClock.now
  @ObservationIgnored var newsWaiting: Task<Void, Never>?
  @ObservationIgnored var pastWaiting: Task<Void, Never>?
  /// What's on the display that can change by itself, and what everything there is doing, as they were last drawn. And the drawing of the next steps.
  @ObservationIgnored var visibleDrawn: [String] = []
  @ObservationIgnored var stepsDrawn: [String] = []
  @ObservationIgnored var stepsWaiting: Task<Void, Never>?
  /// The job whose page they just opened, until that shows what it's doing now.
  @ObservationIgnored var pageOpened: String?
  var partial = "" {
    didSet {
      // They went on, or it's written another way now.
      if ahead?.start.fits(partial) == false { dropAhead() }
      if partial != oldValue { drawWords() }
    }
  }
  /// What of that is on the glasses.
  @ObservationIgnored private var liveWords = LiveWords()
  @ObservationIgnored private var wordsWaiting: Task<Void, Never>?
  /// What the glasses wrote while the wearer tries out "Claude" in Settings, newest first. Nil when they aren't. It's never saved.
  var nameTries: [NameAttempt]?
  struct NameAttempt: Identifiable {
    let id = UUID()
    let heard: String
  }
  /// The round of the microphone test that's going on.
  var micTest: MicTest.Going? { didSet { if micTest != oldValue { scheduleRender() } } }
  /// Every round so far, newest last. The recordings are files next to it.
  var micResults: [MicTest.Result] = []
  /// Why a round can't start.
  var micProblem: String?
  var micTask: Task<Void, Never>?
  /// What's hearing them right now, for the test.
  @ObservationIgnored var micOpen: (any GlassesSound)?
  @ObservationIgnored var micScreen = ScreenWatch()
  @ObservationIgnored var micWriting = false
  @ObservationIgnored var micWriteAgain = false
  var prompt: String?
  var photo: UIImage? { didSet { photoOnGlasses = photo.map(Self.forGlasses) } }
  /// The same photo, drawn to fit the glasses.
  private var photoOnGlasses: UIImage?
  var chat = Feed() { didSet { scheduleRender() } }
  var page = 0 { didSet { scheduleRender() } }
  var turns: [ChatTurn] = []
  var runs: [RunModel] = []
  /// Does the last thing again, after it failed.
  var again: (() -> Void)?
  /// The reminder that's going off, and where to go back to after it.
  var ringing: Reminder?
  var beforeReminder: GlassesScreen = .home
  var reminderClock: Task<Void, Never>?
  var rangAt = Date.distantPast
  /// Ones that went off and weren't settled, for their notification and "what did I miss?".
  var rung: [String: Reminder] = [:]
  /// Where a card found them, to go back to.
  var beforeCard: GlassesScreen = .home
  /// The one that's up came by itself. They didn't open it.
  @ObservationIgnored var cardCame = false
  /// When the card on the display appeared or turned a page. A pinch meant for the screen before it doesn't count.
  var cardSince = ContinuousClock.now - .seconds(5)
  var offer: Offer? { didSet { scheduleRender() } }
  var offered: (() -> Void)?
  var headsUp: DayPlan.HeadsUp?
  var calendarClock: Task<Void, Never>?
  /// The day's first look, until they ask for something.
  var greeting: (title: String, line: String)? { didSet { scheduleRender() } }
  /// A question asked without a signal, to answer once it's back.
  var waitingQuestion: (text: String, photo: UIImage?, at: Date)?
  let signal = SignalWatcher()
  let calls = CallWatcher()
  let awake = StayAwake()
  private var wokeForLeft = false
  /// The app is what's open on the phone.
  @ObservationIgnored var inFront = false
  /// Goes up when everything is erased, so work that was already under way doesn't bring any of it back.
  var epoch = 0
  /// What "undo that" takes back.
  var undo: (() -> String)?
  let calendar = CalendarReader()
  /// Nil until it's known. False when iPhone notifications are switched off.
  var notificationsOn: Bool?

  // Voice
  /// The microphone may be used. Asked once, from a tap.
  var microphoneAllowed = false
  /// They asked for quiet. Only the button ends it.
  var quiet = false
  var onCall = false
  var callEnding: Task<Void, Never>?
  /// Claude's own voice. Nil without an ElevenLabs key.
  var voice: ElevenLabs?
  let speaker = Speaker()
  /// The answer that's being said while it comes in.
  @ObservationIgnored var answerVoice: SpokenAnswer?
  /// What's being done right now was asked out loud.
  @ObservationIgnored var bySpeech = false
  /// They started talking while Claude was, so "stop" is about the voice.
  @ObservationIgnored var cutOff = false
  /// The recognizer hasn't settled on whether they're talking to Claude or about Claude.
  var calledByName = false
  /// "Claude…" and nothing after it yet.
  @ObservationIgnored var namePause = NamePause()
  /// The same, with everything that can come before it: "Oh well, Claude".
  @ObservationIgnored var onlyCalled = false
  @ObservationIgnored var nameClock: Task<Void, Never>?
  /// Brings back what listening took off the screen, for when it was only a word like the name.
  @ObservationIgnored var bringBack: (() -> Void)?
  /// When this sentence began, and when a word was last added to it. Once the name has counted, how many of Claude's own words came before theirs.
  /// And what of it has been sent or closed already.
  @ObservationIgnored var sentence: (text: String, began: ContinuousClock.Instant, changed: ContinuousClock.Instant, theirs: Int?, sent: String?)?
  /// The words since the last finished phrase, so a stop halfway doesn't lose them.
  var unfinished = ""
  var micRetry: Task<Void, Never>?
  /// False when the glasses should be listening, and don't.
  var micWorks = true
  @ObservationIgnored var hearingClock: Task<Void, Never>?
  /// Why the microphone was off the last time it was decided.
  @ObservationIgnored var whyOff: String? = "just opened"
  var disconnectClock: Task<Void, Never>?
  /// What's being typed in each place, so nothing that happens on the glasses loses it.
  var drafts: [String: String] = [:]
  /// The screen to go back to when listening ends.
  var before: GlassesScreen = .home
  /// A phrase that was acted on before the recognizer finished with it, so it isn't acted on twice.
  var settledAt: Date?
  /// They've pressed the button to send it, and their last words may still come.
  var sendClock: Task<Void, Never>? { didSet { if (sendClock == nil) != (oldValue == nil) { scheduleRender() } } }
  /// Their question counted before it was sure that they're done, and they may still go on.
  @ObservationIgnored var mayGoOn: MayGoOn?
  @ObservationIgnored var takingBack: Task<Void, Never>?
  @ObservationIgnored var earlyStarts = EarlyStarts()
  /// When the last word of their last request came in.
  @ObservationIgnored var lastWord: ContinuousClock.Instant?
  /// When that went out by itself.
  @ObservationIgnored var wentOut: ContinuousClock.Instant?
  /// What they've asked, as far as they've said it, while it isn't sure yet that they're done.
  @ObservationIgnored var ahead: Ahead?
  /// A short explanation on the glasses, like why something needs a tap.
  var hint: String? {
    didSet {
      if let hint { lastHint = (hint, Date()) }
      scheduleRender()
    }
  }

  /// Tasks that aren't running yet: Claude and they are still working them out, or they wait for a computer.
  var plans: [PlannedTask] = [] {
    didSet {
      guard plans != oldValue else { return }
      library.planned = plans
      library.save()
      scheduleRender()
    }
  }
  var minds: [String: Mind] = [:]

  /// Bugs and ideas about this app that they told Claude: being written, waiting for their yes, or logged.
  var reports: [FeedbackReport] = [] {
    didSet {
      guard reports != oldValue else { return }
      library.reports = reports.filter { !$0.isEmpty }
      library.save()
      scheduleRender()
    }
  }
  /// What a report interrupted, to go on with after it.
  @ObservationIgnored var held: Held?
  /// The last things they did, for the steps before a bug. Only what kind of thing, and it's never saved.
  @ObservationIgnored var trail: [String] = []
  @ObservationIgnored var lastHint: (text: String, at: Date)?
  @ObservationIgnored var writing: [String: Task<Void, Never>] = [:]
  @ObservationIgnored var posting: Set<String> = []
  @ObservationIgnored var postClock: Task<Void, Never>?
  @ObservationIgnored var lookedForMac = Date.distantPast
  /// The one that's up could have been written again, and wasn't.
  @ObservationIgnored var skipped = false
  /// Ones they wrote on the iPhone. Those don't come up on the glasses.
  @ObservationIgnored var onPhone: Set<String> = []
  /// The text on the display when they started talking. A yes only counts for that one.
  @ObservationIgnored var reportWhenAsked: (id: String, turn: Int)?
  /// They said what they just said wasn't about this app.
  @ObservationIgnored var notFeedback = false
  /// What they've said so far, of something that takes more than one breath, or that the glasses called over in the middle.
  @ObservationIgnored var told = ""
  /// They tapped a notification about a report.
  var feedbackOpen = false

  /// Everything that needs them and what's new, for the bell. Changed with `onBell`.
  var notices = NoticeBook()
  /// What they opened from the bell, while that's up.
  var round: Round? { didSet { if round != oldValue { scheduleRender() } } }
  /// Jobs that never began. Only as long as the app is open, because what they said is gone after that.
  @ObservationIgnored var unstarted: [String: Unstarted] = [:]
  /// Why their answer to something didn't get there, by its notice, until they try again.
  var stuck: [String: String] = [:]
  /// Waits until they're free for what had to wait.
  @ObservationIgnored var heldClock: Task<Void, Never>?

  // Assistant
  var assistant: AssistantPanel? { didSet { scheduleRender() } }
  var assisting: (any Assisting)?
  var assistantClock: Task<Void, Never>?
  /// When Assistant last heard anyone, and when it asks if it's still needed.
  var lastHeard = Date()
  var checkInAt = 60
  var library = Library.load() { didSet { if library.memory != oldValue.memory { memoryChanged() } } }
  /// Facts Claude on their computer sent, waiting for a yes.
  var memoryOffers: [MemoryOffer] = []
  /// They tapped the notification about those.
  var memoryOpen = false
  @ObservationIgnored var memorySync: Task<Void, Never>?
  @ObservationIgnored var offersCheck: Task<Void, Never>?
  /// What a new document or deck should be based on, once Assistant is done.
  var lastNote: SavedNote?
  /// The document or deck Claude is working on with the wearer.
  var draftId: String?

  // Code
  var alerts: [AlertItem] = [] { didSet { scheduleRender() } }
  /// Which computers are answering. Missing means not known yet.
  var online: [String: Bool] = [:] { didSet { if online != oldValue { scheduleRender() } } }
  var alertTasks: [String: Task<Void, Never>] = [:]
  /// Replies from a notification to something that hasn't loaded yet.
  var pendingReplies: [String: (reply: Notifier.Reply, at: Date)] = [:]
  /// A Mac or VM asking to be connected (from its QR code).
  var pairing: PairingLink?
  let notifier = Notifier()

  /// Sessions from your own Claude Code that the glasses can pick up.
  var codeSessions: [CodeSession] = [] { didSet { holdsStill ? drawNews() : scheduleRender() } }
  /// They asked for Claude by voice, so it listens as soon as it's on the glasses.
  private var opening: ContinuousClock.Instant?
  /// The folders Claude Code can work in on their computer.
  var codeProjects: [CodeProject] = []
  var boardWatch: Task<Void, Never>?
  /// More than one session could be meant: the few to pick from, and what to say to the one they pick.
  var choosing: (ids: [String], task: String?)? { didSet { scheduleRender() } }

  /// Claude Projects, by the computer that hears from their threads.
  var boardsOn: [String: [ProjectBoard]] = [:]
  var projectSetup: [String: ProjectSetup] = [:]
  /// What they've been told already.
  @ObservationIgnored var projectWatch = UserDefaults.standard.data(forKey: "projectWatch").flatMap { try? JSONDecoder().decode(ProjectWatch.self, from: $0) } ?? ProjectWatch()
  @ObservationIgnored var projectLoads: [String: Task<Void, Never>] = [:]
  /// Computers whose new way in is being tried right now.
  @ObservationIgnored var moving: Set<String> = []
  @ObservationIgnored var projectClock: Task<Void, Never>?
  @ObservationIgnored var projectsAsked = ContinuousClock.now
  /// The number of the last look, the one that each computer's list is from, and the ones that single projects are from.
  @ObservationIgnored var projectLooks = 0
  @ObservationIgnored var projectsLooked: [String: Int] = [:]
  @ObservationIgnored var projectLooked: [String: [String: Int]] = [:]
  /// Notifications about something that waits for them.
  @ObservationIgnored var projectRung: Set<String> = []
  /// They're typing on the iPhone, so the app stays on the tab it's on.
  @ObservationIgnored var typing = false
  /// Then a card that would come up on another tab needs a banner, unless it's on their glasses.
  var unseen: Bool { typing && deaf }
  /// What's in a thread's field because it didn't get through, as it was put there.
  @ObservationIgnored var putBack: [String: String] = [:]
  /// What they said to a project last, how that project was before, and whether its answer is said out loud.
  var toldProject: ToldPanel?
  @ObservationIgnored var toldFrom: ProjectBoard?
  @ObservationIgnored var toldAloud = false
  /// A yes or no that's on its way.
  var deciding: Set<String> = []
  /// More than one goes by the name they said.
  var projectChoices: [ProjectSpot] = []
  /// The project that's open on the iPhone, and where a notification leads.
  @ObservationIgnored var projectOpen: String?
  var projectGo: ProjectSpot?
  /// What went wrong with the last thing they did there.
  var projectProblem: (spot: ProjectSpot, text: String)?

  // Moments the phone UI animates on (each bump triggers its animation once).
  var answerLanded = 0
  var approvalsRaised = 0
  /// The job or the task that did that last, by its id. Nil for something from a session that isn't open here.
  @ObservationIgnored var raised: String?

  /// Animation frame for the glasses, advanced only while something is in progress.
  var tick = 0
  var ticker: Task<Void, Never>?
  var introPlayed = false

  var chatEngine: any ChatAnswering = NotSetUp()
  /// What the engine was made with. It remembers the conversation, so it's only replaced when this changes.
  var chatMadeWith = ""
  var driveConnected = KeyStore.load(.google) != nil
  var agentEngine: any AgentStarting = NotSetUp()
  /// Nil until Code mode is set up (it's optional).
  var codeEngine: (any CodeStarting)?
  var chatTask: Task<Void, Never>?
  var listenDeadline: Task<Void, Never>?
  var renderQueued = false

  /// Siri can start the app without its screen, and needs the same one.
  static let shared = AppModel()

  init() {
    KeyStore.wipeIfNewInstall()
    settings = Self.savedSettings() ?? AppSettings()
    notices = library.notices
    rebuildEngines()
    wireGlasses()
    wireNotifications()
    followAlerts()
    recoverDraft()
    reopenRuns()
    reopenPlans()
    reopenReports()
    watchReminders()
    watchCalendar()
    speaker.onProblem = { [weak self] in self?.hint = "I can't talk right now. \($0)" }
    calls.onChange = { [weak self] on in self?.callChanged(on) }
    calls.start()
    signal.onBack = { [weak self] in
      self?.answerWaiting()
      self?.reportsGoOn()
    }
    signal.start()
    // Anything an older version left in the shared web cache.
    emptyWebCache()
    Task { await tidy() }
  }

  // MARK: Key and engines

  /// Checks a key and saves it. Returns what's wrong, if anything. A key that's fine is saved even
  /// if the account needs something, like credit.
  func saveKey(_ key: String) async -> String? {
    let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !k.isEmpty else { return "Paste your key first." }
    let problem = await ClaudeHTTP(config: ClaudeConfig(apiKey: k)).problemWithKey()
    if let problem, problem.contains("didn't accept") { return problem }
    guard KeyStore.save(k) else { return "Couldn't save the key on this iPhone." }
    rebuildEngines()
    thinkWithKey()
    scheduleRender()
    return problem.map { "Saved. \($0)" }
  }

  /// Nothing made up carries over into the real thing.
  private func leaveDemo() {
    if assisting is DemoAssistant { discardAssistant() }
    let made = Set(runs.filter { !$0.recorded }.map(\.id))
    runs.removeAll { !$0.recorded }
    unstarted = [:]
    onBell { $0.forget { if case .run(let id) = $0.source { made.contains(id) } else if case .unstarted = $0.source { true } else { false } } }
    newConversation()
    turns = []
    reopenRuns()
  }

  /// Takes the key off this iPhone. What agents made in the account stays there (see `eraseEverything`).
  static func savedSettings() -> AppSettings? {
    UserDefaults.standard.data(forKey: "settings").flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }
  }

  func removeKey() {
    // Nothing keeps listening on a key they've taken away. What's on the board is kept as notes.
    if assisting != nil, !(assisting is DemoAssistant) { saveAsIs() }
    KeyStore.delete()
    settings.agents = []
    rebuildEngines()
    scheduleRender()
  }

  var agentSettings: AgentSettings {
    AgentSettings(webAccess: settings.agentWebAccess, autoApprove: settings.autoApprove,
                  deleteWhenDismissed: settings.deleteAgentSessions, budgetCents: settings.budgetCents > 0 ? settings.budgetCents : nil)
  }

  /// Where this kind of work goes, first choice first. Only places that are set up count.
  func order(for w: Work) -> [Place] {
    guard !computers.isEmpty else { return hasKey ? [.remote] : [] }
    return hasKey ? settings.places.order(for: w) : [.local]
  }
  /// The computers this goes to. None when it goes to Claude's API first.
  func workers(for w: Work) -> [CodeServerClient] { order(for: w).first == .local ? computers : [] }

  /// What the switch says. Nil when each kind of work goes to its own place.
  var placeForAll: Place? { computers.isEmpty ? .remote : hasKey ? settings.places.all : .local }

  /// Everything in one place, or nil for each one's own.
  func switchPlace(_ p: Place?, on s: GlassesScreen = .home) {
    show(s)
    if p != .local, !hasKey {
      hint = "Remote isn't set up. Add an API key on your iPhone, in Claude's Settings."
    } else if p != .remote, computers.isEmpty {
      hint = "Local isn't set up. Connect your Mac on your iPhone, in Claude's Settings."
    } else {
      settings.places.all = p
      hint = switch p {
      case .local: "Everything's Local. Your Mac does the work, on your Claude plan."
      case .remote: "Everything's Remote. Claude's API does the work, with your key."
      case nil: "Back to your defaults for each kind of work."
      }
    }
  }

  /// The button on the glasses goes round: defaults, all Local, all Remote. It stays where it is, so they can press it again.
  func nextPlace() {
    let next: Place? = switch placeForAll { case nil: .local; case .local: .remote; case .remote: computers.isEmpty ? .local : nil }
    switchPlace(next, on: screen == .more ? .more : .home)
  }

  func rebuildEngines() {
    voice = KeyStore.load(.elevenLabs).map { ElevenLabs(key: $0) }
    computers = settings.code.targets.compactMap(client(for:))
    if let key = KeyStore.load() {
      hasKey = true
      let config = ClaudeConfig(apiKey: key, webSearch: settings.chatWebSearch, city: settings.situation.here)
      setChat("\(key)|\(settings.situation.here)") { ChatEngine(config: config) }
      let saved = UserDefaults.standard.data(forKey: "agentSetup").flatMap { try? JSONDecoder().decode(AgentSetup.self, from: $0) }
      let agents = AgentEngine(config: config, settings: agentSettings, setup: saved, brandKit: brandKits) { setup in
        UserDefaults.standard.set(try? JSONEncoder().encode(setup), forKey: "agentSetup")
      }
      let macs = workers(for: .files)
      agentEngine = macs.isEmpty ? agents : MacAgents(computers: macs, key: agents, standIn: order(for: .files).contains(.remote), autoApprove: settings.autoApproveComputer)
    } else {
      hasKey = false
      setChat("") { nil }
      if !computers.isEmpty { agentEngine = MacAgents(computers: computers, key: nil, autoApprove: settings.autoApproveComputer) }
      else if isDemo { agentEngine = DemoAgents(autoApprove: settings.autoApprove) } else { agentEngine = NotSetUp() }
    }
    codeEngine = settings.code.active.flatMap(engine(for:))
    let before = wasDemo
    wasDemo = isDemo
    if before, !isDemo { leaveDemo() }
  }

  /// Chat when they have their own computer connected. It asks the key too, if that's how it's set up.
  var macChat: MacChat? { chatEngine as? MacChat }

  /// A new chat engine forgets the conversation, so there's only a new one when something it uses changed.
  private func setChat(_ made: String, keyed: () -> ChatEngine?) {
    let macs = computers
    // Where questions go can change in the middle of a conversation.
    let routes = Dictionary(uniqueKeysWithValues: [Work.chat, .web, .look].map { ($0, order(for: $0)) })
    defer { if let macChat { Task { await macChat.setRoutes(routes) } } }
    let with = "\(made)|\(isDemo)|\(settings.chatWebSearch)|" + macs.map(\.way).joined(separator: ",")
    guard with != chatMadeWith else { return }
    chatMadeWith = with
    if macs.isEmpty {
      if let key = keyed() { chatEngine = key } else if isDemo { chatEngine = DemoChat() } else { chatEngine = NotSetUp() }
    } else {
      chatEngine = MacChat(computers: macs, key: keyed(), web: settings.chatWebSearch)
    }
  }

  // MARK: Glasses wiring

  func wireGlasses() {
    glasses.onStatus = { [weak self] s in
      guard let self else { return }
      let was = self.glassesStatus
      self.glassesStatus = s
      // Looking for them goes back and forth. That mustn't make it stay awake for longer each time.
      if !was.looking || !s.looking || !self.awake.isEnding { self.updateAwake() }
      guard s == .connected else {
        if was == .connected { self.glassesLeft() }
        return
      }
      if was != .connected { self.glassesBack() }
      self.watchHearing()
      Task { @MainActor in
        self.microphoneAllowed = self.settings.simulatedGlasses ? true : await self.glasses.microphoneAllowed()
        self.updateMicrophone()
      }
    }
    glasses.onSpeechStopped = { [weak self] in self?.microphoneStopped() }
    glasses.onPhotoOver = { [weak self] in self?.updateMicrophone() }
    glasses.onDisplayReady = { [weak self] in
      guard let self else { return }
      self.renderNow()
      if let asked = self.opening {
        self.opening = nil
        if ContinuousClock.now - asked < .seconds(60) { self.introPlayed = true; self.listen(.command) }
      }
      if !self.introPlayed {
        self.introPlayed = true
        self.playMoment(.intro)
      }
    }
    glasses.onTranscript = { [weak self] text, isFinal in self?.heard(text, isFinal: isFinal) }
    glasses.onVoiceLaunch = { [weak self] in
      guard let self else { return }
      if self.glasses.isDisplayReady { self.introPlayed = true; return self.listen(.command) }
      self.openOnGlasses(listening: true)
    }
    glasses.onInput = { [weak self] input in self?.handle(input) }
    if library.locked { glasses.recall(unknown: true) }
    glasses.start()
    if settings.simulatedGlasses { glasses.useSimulatedGlasses() }
  }

  func updateAwake() {
    // The whole app would wait for that. It's done again right after.
    guard !Sound.changing else { return }
    // The test is also about a locked iPhone, and it goes on when the glasses drop out.
    if micTest != nil { return awake.start() }
    if !settings.stayAwake || settings.simulatedGlasses || glassesStatus == .needsRegistration { awake.stop() }
    else if glassesStatus == .connected { awake.start() }
    // They left for another app. "Hey Meta, open the Claude app" only gets through while this one is awake.
    else {
      // Also when they left before this app was restarted.
      if glassesStatus == .closed, glasses.leftBefore, !wokeForLeft {
        wokeForLeft = true
        awake.start()
      }
      // They may put the glasses on once the phone is back in their pocket. It can't start then, and nothing would hear "Claude".
      if inFront, glassesStatus != .closed { return awake.start() }
      awake.stopLater(after: glassesStatus == .closed ? .seconds(4 * 3600) : .seconds(600)) { [weak self] in
        guard let self else { return false }
        // A task in the queue starts once their computer is back, and only while this is awake.
        return !self.starting.isEmpty || self.reportWaits || self.plans.contains { !$0.needsYou } || self.runs.contains { $0.ours && !$0.feed.done && $0.feed.error == nil }
      }
    }
  }

  /// Opens Claude on the glasses again, and starts listening there if they just asked for it by voice.
  func openOnGlasses(listening: Bool) {
    if listening { opening = .now }
    if settings.stayAwake, !settings.simulatedGlasses { awake.start() }
    glasses.reopen()
  }

  /// The same for Siri, which says how it went.
  func openForSiri() async -> String {
    if glassesStatus == .needsRegistration { return "Connect your glasses in the app first." }
    if !glasses.isDisplayReady { openOnGlasses(listening: false) }
    for _ in 0..<40 {
      if glasses.isDisplayReady { return "Claude is on your glasses." }
      try? await Task.sleep(for: .milliseconds(500))
    }
    return "Your glasses didn't answer. Check that they're on and near your iPhone."
  }

  func handleURL(_ url: URL) {
    // Any web page can open a link, so a pairing link only ever shows a question.
    if let link = PairingLink(url) { pairing = link } else { Task { await glasses.handle(url: url) } }
  }

  /// On-display buttons handle select. The action button talks to Claude; the capture button takes a photo.
  func handle(_ input: GlassesInput) {
    touched = .now
    switch input {
    case .action where micTest != nil, .capture where micTest != nil: stopMicTest()
    case .action where pressedTooLate(): break
    case .action where screen == .check: draftCommand(.more)
    // The listening screen came up by itself, just as they pressed the button for it.
    case .action where screen == .listening && bringBack != nil && partial.isEmpty: listen(.command)
    case .action: screen == .listening ? sendOnceWritten() : listen(.command)
    case .capture where assistant?.result == nil && assistant != nil: capture()
    case .capture where !settings.lookEnabled: tell(nil, Self.lookIsOff)
    case .capture: look()
    // On a request, left and right belong to the buttons. A swipe toward Deny must never bring up Allow.
    case .left where hasPages && !choosingNow, .up where hasPages: turnPage(-1)
    case .right where hasPages && !choosingNow, .down where hasPages: turnPage(1)
    case .select where screen == .quiet: wake()
    // There's nothing behind the home screen, so this is how they leave for another app.
    case .back where screen == .home: glasses.close()
    case .back: goBack()
    default: break
    }
  }

  func goBack() {
    switch screen {
    case .listening:
      // The glasses are still in the middle of that sentence, and its end must not send it after all.
      if sentence != nil, !partial.isEmpty { settled() }
      cancelListening()
      screen = before
    case .check: draftCommand(.cancel)
    case .desktop(let id), .ideas(let id), .full(.some(let id)): show(.run(id))
    case .full(nil): show(.chat)
    case .quiet: wake()
    case .micTest: stopMicTest()
    case .headsUp: endHeadsUp()
    case .approval, .question, .plan, .alert, .failed: later()
    case .notices: show(assisting == nil ? .home : .assistant)
    // They came from the bell, and that's where it leads back to.
    case .run where round != nil, .projects(.one(_)) where round != nil, .projects(.thread(_)) where round != nil && askInView == nil: goBack(to: .notices)
    case .feedback(let id): putReportAway(id)
    case .assistant where assistant?.confirmingWrap == true: assistant?.confirmingWrap = false
    case .wrapUp where assisting != nil: if assistant?.writing != true { assistant?.problem = nil; screen = .assistant }
    case .chat, .run: show(assistant?.result == nil && assistant != nil ? .assistant : .home)
    case .agents, .code: goBack(to: assistant?.result == nil && assistant != nil ? .assistant : GlassesScreens.above(snapshot))
    case .destinations: goBack(to: .code)
    case .projects(let v): backInProjects(v)
    case .reminder: settleReminder(again: false)
    default: show(.home)
    }
  }

  /// Up to a screen they came from, on the page where they left it.
  func goBack(to s: GlassesScreen, byItself: Bool = false) {
    let from = pageOwner, left = pagesLeft.last { $0.screen == s }?.page
    show(s, byItself: byItself)
    // What they went up out of starts at its first page the next time.
    pagesLeft.removeAll { $0.screen == from || $0.screen == s }
    if let left, screen == s { page = min(left, max(pageCount(of: s), 1) - 1) }
  }

  /// Something comes up by itself, over what's there now. What was said about that isn't about this: "That one was settled" over a new Allow and Deny
  /// reads as if this one were.
  func cardComes() {
    beforeCard = screen
    cardCame = true
    hint = nil
  }

  /// Puts a card away for now, back to whatever it interrupted. It stays on the bell.
  func later(byItself: Bool = false) {
    if round != nil { return laterFromBell(byItself: byItself) }
    // Leaving a card that came up is about everything that's waiting, or it would only make room for the next. One they opened is only itself.
    if !byItself, cardCame, screen != .headsUp { onBell { $0.putOff() } }
    cardCame = false
    // A thread's own screen turns into its question when it asks something, so nothing was interrupted.
    let back: GlassesScreen = if case .projects(.thread(let s)) = screen { .projects(.one(s.project)) } else { beforeCard }
    beforeCard = .home
    // A project they were looking at, but not one more card.
    if assisting == nil, let v = back.projectView, !v.isCard {
      if case .thread(let s) = v, thread(s)?.ask != nil { return goBack(to: .projects(.one(s.project)), byItself: byItself) }
      return goBack(to: back, byItself: byItself)
    }
    show(assisting != nil ? .assistant : back == .chat ? .chat : .home, byItself: byItself)
  }

  /// A card needs a moment on the display before a pinch can allow it. The pinch may have been for what was there before.
  private var tooSoon: Bool { ContinuousClock.now - cardSince < .seconds(1) }

  static let lookIsOff = "I can't see right now because Look is off. Turn it on in the app's Settings and ask me again."

  var actions: GlassesActions {
    GlassesActions(
      listen: { [weak self] in self?.listen($0) },
      look: { [weak self] in self?.look() },
      show: { [weak self] in
        self?.glasses.log.notice("Pressed a button that opens a screen")
        self?.show($0)
      },
      decide: { [weak self] run, approval, allow in
        guard let self, !(allow && self.tooSoon) else { return }
        self.decide(runId: run, approvalId: approval, allow: allow)
      },
      answer: { [weak self] run, question, answer in
        // One question may come right after another.
        guard let self, !self.tooSoon else { return }
        self.answer(runId: run, questionId: question, with: answer)
      },
      stopRun: { [weak self] in
        self?.glasses.log.notice("Pressed Stop")
        self?.stop(runId: $0)
      },
      openSession: { [weak self] in self?.openSession($0) },
      nextSession: { [weak self] in self?.nextSession() },
      page: { [weak self] in self?.turnPage($0) },
      useTarget: { [weak self] in self?.useTarget($0) },
      startAssistant: { [weak self] in self?.startAssistant() },
      nextPlace: { [weak self] in self?.nextPlace() },
      capture: { [weak self] in self?.capture() },
      wrapUp: { [weak self] in self?.wrapUp($0) },
      alert: { [weak self] id, allow in
        guard let self, !(allow == true && self.tooSoon) else { return }
        self.settleAlert(id, allow: allow)
      },
      retry: { [weak self] in self?.retry() },
      reminder: { [weak self] in self?.settleReminder(again: $0) },
      keepGoing: { [weak self] in self?.keepGoing() },
      askToWrapUp: { [weak self] in self?.assistant?.confirmingWrap = true },
      saveAsIs: { [weak self] in self?.saveAsIs() },
      back: { [weak self] in self?.goBack() },
      backTo: { [weak self] in
        self?.glasses.log.notice("Pressed a button that opens a screen")
        self?.goBack(to: $0)
      },
      stopChat: { [weak self] in
        // It counted just before they pressed Send, and that's where Stop is now.
        guard let self, !self.pressedTooLate() else { return }
        self.stopChat()
      },
      later: { [weak self] in self?.later() },
      offer: { [weak self] in self?.settleOffer($0) },
      draft: { [weak self] in
        self?.glasses.log.notice("Pressed \(String(describing: $0), privacy: .public) on what they're saying")
        guard let self else { return }
        if $0 == .send, self.pressedTooLate() { return }
        if $0 == .send, self.screen == .listening { self.sendOnceWritten() } else { self.draftCommand($0) }
      },
      idea: { [weak self] run, idea in self?.doIdea(run, idea) },
      keepWaiting: { [weak self] in self?.keepWaiting($0) },
      reach: { [weak self] in self?.reach($0) },
      stopSending: { [weak self] in self?.stopSending() },
      plan: { [weak self] id, press in
        self?.glasses.log.notice("Pressed a button on a plan")
        self?.press(id, press)
      },
      feedback: { [weak self] id, press in
        self?.glasses.log.notice("Pressed a button on a report")
        self?.press(report: id, press)
      },
      notice: { [weak self] in
        self?.glasses.log.notice("Pressed a button on a notification")
        self?.press(notice: $0)
      },
      project: { [weak self] in
        self?.glasses.log.notice("Pressed a button on a project")
        self?.press($0)
      })
  }

  var snapshot: GlassesSnapshot {
    var s = GlassesSnapshot(
      screen: screen, listenIntent: listenIntent, partialTranscript: partial, prompt: prompt, photo: photoOnGlasses,
      chat: chat, page: page,
      runs: starting.map(RunSummary.starting) + plans.filter { $0.stage != .starting }.map { RunSummary.planned(panel(for: $0)) } + runs.map(summary(of:)),
      visionEnabled: settings.lookEnabled, demo: isDemo, tick: tick, code: codePanel)
    s.draft = draft
    s.sending = sending
    s.goesOut = sendClock != nil && !(partial.isEmpty && draft?.words.isEmpty != false)
    s.notSetUp = !isSetUp && !isDemo
    s.place = isSetUp ? placeForAll?.name ?? "Defaults" : nil
    s.agentsOff = agentsOff
    s.micTest = micTest
    s.assistant = assistant
    s.alert = alerts.first?.attention
    s.agentNames = settings.agents.map(\.name)
    s.handsFree = handsFreeOn && micWorks
    s.offer = offer
    s.headsUp = headsUp
    s.greeting = greeting?.title
    s.greetingLine = greeting.flatMap { $0.line.isEmpty ? nil : $0.line }
    s.hint = hint
    s.largeText = settings.largeText
    s.ringing = ringing
    s.feedback = (screen == .listening ? before : screen).feedbackId.flatMap(report).map { panel(for: $0) }
    s.canRetry = chat.retryable && again != nil
    s.projects = projectsPanel
    s.bell = notices
    s.fromBell = round != nil
    s.nth = round.flatMap { notices.place($0.had) }
    s.goesOn = round.map { $0.all && notices.next(after: notices.passed($0.had, $0.source)) != nil } ?? false
    if case .failed(let id) = screen { s.failed = failedJob(id) }
    return s
  }

  static func ago(_ date: Date) -> String {
    let s = Int(Date().timeIntervalSince(date))
    if s < 60 { return "just now" }
    if s < 3600 { return "\(s / 60)m ago" }
    if s < 86400 { return "\(s / 3600)h ago" }
    return "\(s / 86400)d ago"
  }

  func scheduleRender() {
    guard !renderQueued else { return }
    renderQueued = true
    Task { @MainActor [weak self] in
      self?.renderQueued = false
      self?.renderNow()
    }
  }

  /// New words while they talk. They don't come up one by one, because the buttons have to stay long enough for a press.
  private func drawWords() {
    wordsWaiting?.cancel()
    guard let wait = liveWords.change(partial, pause: draft == nil ? LiveWords.pause : LiveWords.longPause, at: ProcessInfo.processInfo.systemUptime) else { return scheduleRender() }
    wordsWaiting = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(wait))
      guard let self, !Task.isCancelled, self.screen == .listening else { return }
      self.liveWords.show(self.partial, at: ProcessInfo.processInfo.systemUptime)
      self.scheduleRender()
    }
  }

  func renderNow() {
    // First, so what changes on the bell is in this picture, and doesn't need one of its own.
    let queued = renderQueued
    renderQueued = true
    updateNotices()
    leaveSettled()
    renderQueued = queued
    // Another one starts on its first page, also when it's a question: its choices alone don't say what it asks.
    let asks = requestInView ?? askInView?.ask.id
    if asks != pagedRequest {
      pagedRequest = asks
      if asks != nil {
        cardSince = .now
        if page != 0 { page = 0 }
      }
    }
    // Everything rests on its first frame, so nothing is left hanging in the air.
    if !somethingMoving, tick != 0 { tick = 0 }
    var now = snapshot
    // Once they've pressed the button, all of it is there.
    if sendClock != nil { liveWords.show(partial, at: ProcessInfo.processInfo.systemUptime) }
    if screen == .listening { now.partialTranscript = liveWords.shown }
    glasses.show(now, actions)
    visibleDrawn = GlassesScreens.visible(now)
    if let r = GlassesScreens.atWork(now), r.id == pageOpened, r.feed.isCurrent, !(r.feed.steps.isEmpty && r.feed.plan.isEmpty && r.feed.log.isEmpty) { pageOpened = nil }
    stepsDrawn = GlassesScreens.steps(now)
    newsDrawn = .now
    // The next steps count from this picture.
    stepsWaiting?.cancel()
    stepsWaiting = nil
    newsWaiting?.cancel()
    newsWaiting = nil
    pastWaiting?.cancel()
    for r in now.runs where r.detailed {
      guard let model = runs.first(where: { $0.id == r.id }) else { continue }
      model.drawn = r.state(at: now.now)
      model.mostLag = r.feed.lag
    }
    updateTicker()
    updateClock()
  }

  var somethingMoving: Bool {
    switch screen {
    case .listening: true
    case .chat: chat.isBusy
    // Still while it listens: nothing should twitch in the corner of your eye during a meeting.
    case .assistant: assistant?.thinking == true && assistant?.checkingIn == false
    case .wrapUp: assistant?.writing ?? false
    case .run(let id): runs.first { $0.id == id }?.feed.isBusy ?? false
    case .plan(let id): task(id)?.isThinking ?? false
    case .feedback(let id): report(id)?.isWriting ?? false
    default: false
    }
  }

  /// Runs the animation clock of the simulated glasses, only while something is happening. It follows the time,
  /// so a slow moment skips frames and the motion keeps its speed.
  func updateTicker() {
    // Real glasses stay still: each frame makes their buttons blink. Reduce Motion on the iPhone does the same.
    if somethingMoving, ticker == nil, settings.simulatedGlasses, !UIAccessibility.isReduceMotionEnabled {
      ticker = Task { @MainActor [weak self] in
        let began = ContinuousClock.now
        while !Task.isCancelled {
          guard let pace = self?.glasses.pace else { break }
          try? await Task.sleep(for: pace)
          guard let self, self.somethingMoving, self.settings.simulatedGlasses else { break }
          self.tick = Int((ContinuousClock.now - began) / GlassesController.smooth)
          self.scheduleRender()
        }
        self?.ticker = nil
      }
    }
  }

  func playMoment(_ clip: GlassesController.Clip) {
    guard settings.glassesAnimations, !UIAccessibility.isReduceMotionEnabled else { return }
    Task { await glasses.play(clip) }
  }

  static func haptic(_ kind: UINotificationFeedbackGenerator.FeedbackType) {
    UINotificationFeedbackGenerator().notificationOccurred(kind)
  }

  // MARK: Navigation

  /// `byItself` when a card went away without them doing anything.
  func show(_ s: GlassesScreen, byItself: Bool = false) {
    // A reminder rang over a report, and it was deleted on the iPhone meanwhile.
    if let id = s.feedbackId, report(id) == nil { return goOn() }
    // Going to a result, or on from it, takes a press. So they've seen it.
    for id in [screen.runId, s.runId] { if let id { saw(id) } }
    if !byItself {
      cardCame = false
      touched = .now
      opened(on: screen)
      opened(on: s)
    }
    if screen == .listening { cancelListening() }
    // Moving on ends what's being said, but not going from an answer to the rest of it.
    if !byItself, Self.answer(on: s) == nil || Self.answer(on: s) != Self.answer(on: screen) { hush() }
    hint = nil
    choosing = nil
    greeting = nil
    if s != .wrapUp, s != .headsUp { offer = nil; offered = nil }
    // Finished notes are saved, so moving on puts them away.
    if assistant?.result != nil, s != .wrapUp { assistant = nil }
    screen = quiet && s == .home ? .quiet : s
    if s == .code { watchBoard() }
    // What the computer said may have got lost on the way.
    switch s {
    case .projects(.all): loadProjects()
    case .home where !boards.isEmpty, .projects(.one): if ContinuousClock.now - projectsAsked > .seconds(10) { loadProjects() }
    default: break
    }
  }

  /// Whose answer a screen shows, short or in full: a job's id, or empty for Chat.
  private static func answer(on s: GlassesScreen) -> String? {
    switch s {
    case .chat, .full(nil): ""
    case .run(let id), .full(.some(let id)): id
    default: nil
    }
  }

  private var hasPages: Bool {
    switch screen {
    case .run, .full: return true
    case .plan(let id): return task(id)?.stage == .ready
    case .feedback(let id): return report(id)?.stage == .ready
    case .projects(let v): return requestInView != nil || askInView != nil && pageCount(of: screen) > 1 || { switch v { case .all, .catchUp, .one, .threads: true; default: false } }()
    default: return [.chat, .wrapUp, .alert, .code, .agents, .notices].contains(screen) || requestInView != nil
    }
  }

  /// Left and right go between the buttons of something they have to decide on.
  private var choosingNow: Bool { screen.planId != nil || screen.feedbackId != nil || requestInView != nil || askInView?.ask.late == false }

  /// The approval on the display right now, by its own id. While listening, it's the one underneath.
  var requestInView: String? {
    switch screen == .listening ? before : screen {
    // Only once it's really on the display: a yes can't be for something they haven't seen.
    case .approval(let id): runs.first { $0.id == id }?.feed.approval?.id
    case .alert: alerts.first.flatMap { $0.attention.kind == .approval ? $0.id : nil }
    case .projects: askInView.flatMap { $0.ask.tool != nil && !$0.ask.late ? $0.ask.id : nil }
    default: nil
    }
  }

  /// How many screenfuls there are to turn through.
  func pageCount(of s: GlassesScreen) -> Int {
    switch s {
    case .code: GlassesScreens.boardPages(snapshot).count
    case .agents: GlassesScreens.jobPages(snapshot).count
    case .notices: notices.pages.count
    case .wrapUp: GlassesScreens.notePages(assistant ?? AssistantPanel(), large: settings.largeText).count
    // Once it's done, a long answer shows its short version, and the pages are behind that.
    case .chat: chat.done && chat.error == nil ? 1 : GlassesScreens.report(chat.text, large: settings.largeText).count
    case .full(let id): GlassesScreens.report(id.map { id in runs.first { $0.id == id }?.feed.answer ?? "" } ?? chat.text, large: settings.largeText).count
    case .run(let id): runs.first { $0.id == id }.map { $0.detailed ? 1 : GlassesScreens.report($0.feed.text, large: settings.largeText).count } ?? 1
    case .approval(let id): runs.first { $0.id == id }?.feed.approval.map { approvalPages($0.code, lang: codeLang(tool: $0.tool)).count } ?? 1
    case .plan(let id): task(id).flatMap { $0.stage == .ready ? GlassesScreens.planPages(panel(for: $0), large: settings.largeText).steps.count : nil } ?? 1
    case .feedback(let id): report(id).flatMap { $0.stage == .ready ? GlassesScreens.feedbackPages($0.text, large: settings.largeText).count : nil } ?? 1
    case .projects(let v):
      switch v {
      case .all: projectsPanel.map(GlassesScreens.projectPages) ?? 1
      case .one(let p): board(p).map { max(1, GlassesScreens.rowPages($0).count) } ?? 1
      case .threads(let p): board(p).map(GlassesScreens.quietPages) ?? 1
      case .catchUp: max(1, boards.catchUp.count)
      case .ask(let s), .thread(let s): thread(s)?.ask.map { a in a.tool.map { max(1, approvalPages(a.detail, lang: codeLang(tool: $0)).count) } ?? a.pages.count } ?? 1
      default: 1
      }
    case .alert: alerts.first.flatMap { $0.attention.kind == .approval ? approvalPages($0.attention.text, lang: codeLang(tool: $0.attention.tool)).count : nil } ?? 1
    default: 1
    }
  }

  func turnPage(_ delta: Int) {
    if let to = beside(delta) { return show(to) }
    let to = min(max(page + delta, 0), max(pageCount(of: screen), 1) - 1)
    guard to != page else { return }
    page = to
    touched = .now
    // Allow and Go ahead only appear on the last page. Give them a moment to see it.
    if choosingNow { cardSince = .now }
  }

  /// A long answer goes on behind its short version, and back again.
  private func beside(_ delta: Int) -> GlassesScreen? {
    func long(_ f: Feed, _ text: String) -> Bool { f.done && f.error == nil && GlassesScreens.report(text, large: settings.largeText).count > 1 }
    switch screen {
    case .chat where delta > 0 && long(chat, chat.text): return .full(nil)
    case .run(let id) where delta > 0:
      guard let r = runs.first(where: { $0.id == id }), r.detailed, long(r.feed, r.feed.answer) else { return nil }
      return .full(id)
    case .full(let id) where delta < 0 && page == 0: return id.map { .run($0) } ?? .chat
    default: return nil
    }
  }

  // MARK: Requests

  /// A request from the glasses (spoken) or the phone (typed).
  /// `titled` when a longer one already has a short name.
  func submit(_ raw: String, intent: ListenIntent, photo phonePhoto: UIImage? = nil, titled: String? = nil) {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if case .followUp = intent {} else { handing = false }
    switch intent {
    case .command:
      guard !text.isEmpty else { screen = before; return }
      command(text)
    case .answer(let run, let question):
      guard !text.isEmpty else { screen = .question(run); return }
      answer(runId: run, questionId: question, with: text)
    case .ask, .look:
      let image = phonePhoto ?? (intent == .look ? photo : nil)
      guard !text.isEmpty || image != nil else { screen = before; return }
      ask(text.isEmpty ? "What am I looking at?" : text, photo: image)
    case .plan(let id):
      guard !text.isEmpty, let t = task(id) else { screen = task(id) == nil ? .home : .plan(id); return }
      let options = t.question?.asked.options
      follow(VoiceRouter.plan(text, question: options) ?? (options == nil ? .change(text) : .answer(text)), id)
    case .feedback(let id, _):
      guard let r = report(id) else { screen = .home; return }
      guard !text.isEmpty else { screen = .feedback(id); return }
      follow(VoiceRouter.feedback(text, at: r) ?? (r.stage == .ready ? .change(text) : .answer(text)), report: id)
    case .project(let spot, _):
      guard !text.isEmpty else { screen = before; return }
      tellProject(spot, text)
    case .answerThread(let spot, _, let ask, _):
      guard !text.isEmpty else { screen = .projects(.ask(spot)); return }
      let options = thread(spot)?.ask?.options ?? []
      answerThread(spot, ask: ask, with: VoiceRouter.picked(text, from: options) ?? text)
    case .agentTask:
      guard !text.isEmpty else { screen = .agents; return }
      startAgent(text)
    case .followUp(let id):
      guard !text.isEmpty, let r = runs.first(where: { $0.id == id }) else { screen = .run(id); return }
      // It's waiting on an answer, and this isn't one.
      if r.feed.needsYou { screen = r.feed.approval != nil ? .approval(id) : .question(id); return }
      if let over = overToday, usesKey(r) { return tell(text, over) }
      send(text, to: r, titled: titled)
      screen = .run(id)
    case .codeTask:
      guard !text.isEmpty else { screen = .code; return }
      sendTask(text, titled: titled)
    case .codePickup(let sid):
      guard !text.isEmpty, let session = codeSessions.first(where: { $0.id == sid }) else { screen = .code; return }
      pickUp(session, with: text, titled: titled)
    }
  }

  /// More to do for a job that's here.
  func send(_ text: String, to r: RunModel, titled: String? = nil) {
    // If it hadn't finished, that's what they did about it.
    settled(.run(r.id), Self.youSaid(text))
    r.words = text
    r.feed = Feed(phase: .thinking, phaseLabel: "Sending")
    given(r, titled ?? Self.brief(text))
    finishing {
      // Written down first, so it's picked up again if the app closes now.
      await self.record(r)
      await r.run.send(text)
    }
  }

  /// It got something new to do, and what came out before isn't news any more.
  func given(_ r: RunModel, _ asked: String) {
    r.asked = asked
    r.sent = Date()
    onBell { $0.begin(.run(r.id)) }
    r.ours = true
    r.patient = false
    r.fresh = false
    r.reason = nil
  }

  // MARK: Chat

  /// Puts the last question and its answer with the earlier ones.
  private func putAwayTurn() {
    hush()
    chatTask?.cancel()
    greeting = nil
    if let p = prompt, !chat.text.isEmpty { turns.insert(ChatTurn(prompt: p, photo: photo, feed: chat), at: 0) }
  }

  /// Something the app itself has to say, shown the same way as an answer.
  func tell(_ said: String?, _ answer: String) {
    putAwayTurn()
    prompt = said
    photo = nil
    chat = Feed()
    chat.apply(.text(answer))
    chat.apply(.done(stopReason: "app", elapsedMs: 0))
    chat.apply(.phase(.done, "Done"))
    chat.done = true
    page = 0
    screen = .chat
    if bySpeech, talks { sayAll(answer) }
  }

  /// What to say when something didn't start.
  static func why(_ error: Error, _ couldnt: String) -> String {
    if let e = error as? Unavailable { return e.description }
    return "\(couldnt): \((error as? ClaudeAPIError)?.description ?? (error as? CodeModeError)?.description ?? error.localizedDescription)"
  }

  /// Something that didn't work, and how to try it again.
  func failed(_ said: String, _ message: String, again retry: (() -> Void)?) {
    putAwayTurn()
    prompt = said
    chat = Feed()
    chat.apply(.error(message, retryable: retry != nil))
    again = retry
    screen = .chat
    if bySpeech, talks { sayAll(message) }
  }

  /// A job that didn't start. If they've moved on since, it doesn't take the display back: it's on the bell, and comes up once they're free.
  /// `askedFrom` is nil when they've sent something else since.
  func couldnt(_ said: String, _ message: String, askedFrom: GlassesScreen?, mode: Mode = .agents, paid: Bool = false, again retry: ((_ quietly: Bool) -> Void)?) {
    guard screen != askedFrom else { return failed(said, message, again: retry.map { r in { r(false) } }) }
    unstarted[UUID().uuidString] = Unstarted(said: said, why: message, mode: mode, paid: paid, again: retry)
    Self.haptic(.warning)
    updateNotices()
    notifier.post(kind: "app", id: "failed", category: "done", banner: deaf, title: "That didn't start", subtitle: titleFor(said), body: message)
  }

  func retry() {
    guard let again else { return }
    self.again = nil
    prompt = nil
    again()
  }

  /// The last answer, wherever they've been since. False when there's none, and that's what it says.
  @discardableResult
  func showLast() -> Bool {
    if chat.text.isEmpty, chat.error == nil, !chat.isBusy {
      guard let last = turns.first else { tell(nil, "There's no answer to show yet."); return false }
      turns.removeFirst()
      prompt = last.prompt
      photo = last.photo
      chat = last.feed
    }
    page = 0
    screen = .chat
    return true
  }

  /// Whether a job is paid for with the key, rather than the plan on their own computer.
  func usesKey(_ r: RunModel) -> Bool {
    r.place == .agent || settings.code.targets.contains { r.place == .target($0.id) && $0.backend == .agent }
  }

  func stopChat() {
    hush()
    chatTask?.cancel()
    // They don't want it, so nothing that's said now brings it back.
    if mayGoOn != nil { mayGoOn = nil; updateMicrophone() }
    guard chat.isBusy else { return }
    chat.apply(.done(stopReason: "stopped", elapsedMs: 0))
    chat.apply(.phase(.done, "Stopped"))
    chat.done = true
  }

  /// What today's limit has to say about it, if it's been reached.
  var overToday: String? {
    guard hasKey, settings.dailyCents > 0, library.spend.today() * 100 >= Double(settings.dailyCents) else { return nil }
    return "You've reached the \(Spend.dollars(Double(settings.dailyCents) / 100)) you set for a day. You can raise it in the app's Settings, or ask me tomorrow. Timers, reminders and your list still work."
  }

  /// `quietly` is for one that was waiting for a signal: they've moved on, so it doesn't take the display.
  /// `forCode` is for work on their computer that didn't say where: Chat finds the project or session, or asks.
  func ask(_ text: String, photo image: UIImage? = nil, quietly: Bool = false, forCode: Bool = false, seeing: String? = nil, titled: String? = nil) {
    waitingQuestion = nil
    // Their plan can still answer after the day's limit. Only the key can't.
    let over = overToday
    if let over, !order(for: Work.of(text, photo: image != nil, web: settings.chatWebSearch)).contains(.local) {
      return forCode ? say(text, cloud: false, choosing: false, titled: titled) : tell(text, over)
    }
    putAwayTurn()
    prompt = text
    photo = image
    page = 0
    let aloud = bySpeech
    if aloud, talks { answerVoice = SpokenAnswer(settings.speech) }
    again = { [weak self] in self?.asSpoken(aloud) { self?.ask(text, photo: image, forCode: forCode, seeing: seeing, titled: titled) } }
    chat = Feed(phase: .thinking, phaseLabel: forCode ? "Finding the project" : image == nil ? "Thinking" : "Looking")
    if !quietly { screen = .chat }
    let jpeg = image.flatMap { Self.jpeg($0) }
    let engine = chatEngine
    let live = assistant?.result == nil ? assisting : nil
    // It may be on its way already, with the same things to go by.
    let head = image == nil && !forCode && seeing == nil && over == nil && live == nil ? takeAhead(text) : nil
    // Another question that goes out now would end it: one conversation answers one at a time.
    if head == nil { dropAhead() }
    if let head { glasses.log.notice("It had a head start of \(GlassesController.seconds(since: head.at), format: .fixed(precision: 1)) s") }
    // What Claude remembers about this goes along with the question.
    let known = head == nil ? context(for: text) : ""
    let asked = ContinuousClock.now, spoke = aloud ? lastWord : nil
    lastWord = nil
    // The list as Chat sees it now. It answers with a number.
    let listed = head?.listed ?? pointable, mayPass = head?.mayPass ?? (image == nil && canHandOver), up = listed.firstIndex { $0.id == seeing }.map { $0 + 1 }
    let takingBack = takingBack
    let task = Task { @MainActor [weak self] in
      await takingBack?.value
      let sofar = await live?.context()
      if head == nil { await (engine as? MacChat)?.setPlanOnly(over != nil) }
      let context = [known, sofar, forCode && mayPass ? HandOver.mustPass(seeing: up) : nil].compactMap { $0 }.joined(separator: "\n\n")
      var passing = mayPass ? HandOver() : nil
      for await event in head?.start.answer ?? engine.ask(text, photo: jpeg, context: context.isEmpty ? nil : context) {
        guard let self, !Task.isCancelled else { return }
        var e = event
        if case .text(let piece) = event, passing != nil {
          guard let show = passing?.take(piece) else { continue }
          e = .text(show)
        }
        if case .done = event {
          if let r = passing?.request {
            await self.surelyDone()
            await self.reportDone()
            guard !Task.isCancelled else { return }
            self.glasses.log.notice("Chat passed it on after \(GlassesController.seconds(since: asked), format: .fixed(precision: 1)) s")
            self.chat = Feed()
            self.answerVoice = nil
            return self.asSpoken(aloud) { self.passOn(r, said: text, listed: listed, titled: titled) }
          }
          if let rest = passing?.rest, !rest.isEmpty { self.chat.apply(.text(rest)) }
        }
        let wasEmpty = self.chat.text.isEmpty
        self.chat.apply(e)
        if case .text = e, wasEmpty {
          UIImpactFeedbackGenerator(style: .soft).impactOccurred()
          self.glasses.log.notice("First words after \(GlassesController.seconds(since: asked), format: .fixed(precision: 1)) s, photo: \(image != nil)")
          if let spoke { self.glasses.log.notice("That's \(GlassesController.seconds(since: spoke), format: .fixed(precision: 2)) s after the last word") }
        }
        // It looks something up first, so what it said until now wasn't the answer.
        if case .step = e, self.chat.answer.isEmpty { self.sayBeforeStep() }
        if case .text = e { self.sayAnswer(done: false) }
        if case .spent(let d) = e { self.spent(d) }
        if case .done = e {
          self.sayAnswer(done: true)
          self.glasses.log.notice("Answered after \(GlassesController.seconds(since: asked), format: .fixed(precision: 1)) s")
          self.answerLanded += 1
          self.touched = .now
          // They'd already gone on to a later page.
          if self.screen == .chat, self.page > 0 { let at = self.page; self.screen = .full(nil); self.page = at }
          Self.haptic(.success)
          if quietly { self.answerIsReady(text) }
        }
      }
      guard let self, !Task.isCancelled else { return }
      // Without Chat to say where, it goes the way it's worded.
      if forCode, self.chat.error != nil, self.chat.text.isEmpty {
        await self.reportDone()
        guard !Task.isCancelled else { return }
        return self.say(text, cloud: false, choosing: false, titled: titled)
      }
      if self.chat.error == Unavailable.notConnected.description, self.hasKey, self.settings.places.all == .local { self.chat.error? += " Say “Claude, switch to Remote” to use your API key." }
      // Without a signal, the question waits for one instead of being asked twice.
      if self.chat.error != nil, self.chat.retryable, !self.signal.online {
        self.waitingQuestion = (text, image, Date())
        self.chat.error = "No signal. I'll answer when you're back online. Timers, reminders and your list still work."
      }
      if let why = self.chat.error, self.answerVoice != nil { self.answerVoice = nil; self.sayAll(why) }
    }
    chatTask = task
    finishing { await task.value }
  }

  /// The signal's back: answers the question that was waiting, unless it's old news by now.
  func answerWaiting() {
    guard let q = waitingQuestion, Date().timeIntervalSince(q.at) < 1800 else { waitingQuestion = nil; return }
    let stillThere = screen == .chat && prompt == q.text
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(2))
      guard waitingQuestion?.at == q.at else { return }
      ask(q.text, photo: q.photo, quietly: !stillThere)
    }
  }

  private func answerIsReady(_ question: String) {
    guard ![.chat, .full(nil)].contains(screen) else { return }
    hint = "Your answer's ready. Say “Claude, show me that again.”"
    notifier.post(kind: "answer", id: "later", category: "done", title: "Your answer's ready", subtitle: question, body: chat.text)
  }

  func newConversation() {
    waitingQuestion = nil
    draftId = nil
    putAwayTurn()
    prompt = nil
    photo = nil
    chat = Feed()
    let engine = chatEngine
    Task { await engine.reset() }
    show(.home)
  }

  // MARK: Look

  /// Takes one photo with the glasses, then listens for the question (unless it was already asked).
  func look(question: String? = nil) {
    guard settings.lookEnabled else { return }
    stopMicTest()
    putAwayTurn()
    prompt = nil
    let aloud = bySpeech
    again = { [weak self] in self?.asSpoken(aloud) { self?.look(question: question) } }
    chat = Feed(phase: .thinking, phaseLabel: "Taking a photo")
    screen = .chat
    chatTask = Task { @MainActor in
      // It can take a while. If they've asked something else or gone home by then, it's dropped.
      do {
        let data = try await glasses.capturePhoto()
        guard !Task.isCancelled else { return }
        guard screen == .chat else { chat = Feed(); return }
        guard let image = UIImage(data: data) else { throw GlassesController.LookError.failed("Unreadable photo") }
        photo = image
        if let question { asSpoken(aloud) { ask(question, photo: image) } } else { chat = Feed(); screen = .home; listen(.look) }
      } catch {
        guard !Task.isCancelled else { return }
        guard screen == .chat else { chat = Feed(); return }
        chat.apply(.error(error.localizedDescription, retryable: true))
      }
    }
  }

  /// Turn Look on (asks for the glasses camera permission once).
  @discardableResult
  func setLook(_ on: Bool) async -> Bool {
    settings.lookEnabled = on ? (settings.simulatedGlasses ? true : await glasses.requestCameraPermission()) : false
    return settings.lookEnabled == on
  }

  /// Downscaled JPEG (long side ≤ 1280 px) for Claude vision.
  static func jpeg(_ image: UIImage) -> Data? {
    let maxSide: CGFloat = 1280
    let scale = min(1, maxSide / max(image.size.width, image.size.height))
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    // Pixels, not points: the default would make it three times as big.
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: size, format: format)
    let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    return resized.jpegData(compressionQuality: 0.8)
  }

  /// The whole photo at one height, whatever its shape, so there's room for their words under it.
  /// The rest is empty: the display adds light, so nothing shows there.
  static func forGlasses(_ image: UIImage) -> UIImage {
    let canvas = CGSize(width: 552, height: 232)
    let scale = min(canvas.width / max(image.size.width, 1), canvas.height / max(image.size.height, 1))
    let rect = CGRect(origin: .zero, size: CGSize(width: image.size.width * scale, height: image.size.height * scale))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = false
    return UIGraphicsImageRenderer(size: canvas, format: format).image { _ in
      UIBezierPath(roundedRect: rect, cornerRadius: 18).addClip()
      image.draw(in: rect)
    }
  }

  // MARK: Agents

  static let stopping = "I'll stop it as soon as it starts."

  /// It has begun, or it won't. Says whether they pressed Stop meanwhile, and whether they're still looking at it.
  @discardableResult
  func settle(_ mark: Sending?) -> (stop: Bool, inView: Bool) {
    guard let mark else { return (false, false) }
    let stop = starting.first { $0.since == mark.since }?.stop == true, front = sending?.since == mark.since
    if stop, hint == Self.stopping { hint = nil }
    if front { sending = nil }
    behind.removeAll { $0.since == mark.since }
    return (stop, front && screen == .starting)
  }

  /// A job for an agent. Their own agents get exactly what was said, and anything else is planned first.
  func startAgent(_ task: String, with agent: ConnectedAgent? = nil, quietly: Bool = false) {
    if agent == nil, codeReady, settings.code.active?.backend == .server, VoiceRouter.belongsToCode(task, projects: codeProjects.map(\.name)) {
      handing = true
      return say(task, cloud: false)
    }
    if agent == nil, !isDemo { return plan(task, as: .job(.agent)) }
    if let over = overToday { return tell(task, over) }
    let engine = agentEngine, mine = epoch
    let title = titleFor(task), mark = Sending(title: agent.map { "\($0.name): \(title)" } ?? title, mode: .agents, remote: true)
    if quietly { behind.append(mark) } else {
      sending = mark
      screen = .starting
      hint = nil
    }
    finishing { [self] in
      do {
        let run = try await engine.start(task, with: agent)
        guard epoch == mine else { _ = await run.dismiss(); return }
        let model = RunModel(run: run, title: agent.map { "\($0.name): \(titleFor(task))" }, place: .agent)
        model.words = task
        runs.insert(model, at: 0)
        let was = settle(mark)
        if was.stop { await run.interrupt() }
        // Only if they're still waiting for it.
        if was.inView { screen = .run(model.id) }
        follow(model)
      } catch {
        guard epoch == mine else { return }
        couldnt(task, Self.why(error, "Couldn't start the agent"), askedFrom: settle(mark).inView ? .starting : nil, paid: true) { [weak self] in
          self?.startAgent(task, with: agent, quietly: $0)
        }
      }
    }
  }

  /// Whether a card may take over the glasses right now. In the middle of a sentence, an answer
  /// or a meeting it waits as a line on the screen instead.
  var canInterrupt: Bool {
    if micTest != nil { return false }
    // A card that's being read stays put, so nobody allows one thing and gets another.
    if requestInView != nil || [.alert, .reminder, .headsUp, .check, .starting].contains(screen) { return false }
    if case .question(let id) = screen, runs.contains(where: { $0.id == id && $0.feed.question != nil }) { return false }
    if askInView != nil || screen.projectView?.isCard == true { return false }
    // The list, or why something didn't finish. Nobody looks at either for long, and what's there stays on the bell.
    if screen == .notices || screen.failedId != nil, ContinuousClock.now - max(screenSince, touched) < .seconds(120) { return false }
    if case .plan(let id) = screen, task(id)?.needsYou == true { return false }
    // They're telling Claude about something else. After that, "Continue?" may stay up for as long as it likes.
    if let r = screen.feedbackId.flatMap(report), !(r.isSettled || r.isParked) || ContinuousClock.now - screenSince < .seconds(120) { return false }
    if screen == .listening || chat.isBusy && screen == .chat { return false }
    return assistant == nil || assistant?.result != nil && screen != .wrapUp
  }

  /// There's an answer up, and they may be in the middle of it.
  var reading: Bool {
    switch screen {
    case .chat, .full, .ideas, .quiet: true
    case .run(let id): runs.first { $0.id == id }?.feed.isBusy == false
    default: false
    }
  }

  func follow(_ model: RunModel) {
    // The computer may have got another address while this one began.
    findComputer(model)
    Task { @MainActor [weak self] in
      for await all in model.run.events.together() { for (n, e) in all.enumerated() {
        // Its session was opened again, and that one is being followed now.
        guard let self else { return }
        guard self.runs.contains(where: { $0 === model }) else {
          // Dismissed: all that still matters is what it cost.
          guard model.leaving else { return }
          if case .spent(let d) = e { self.library.spend.add(d); self.library.save() }
          continue
        }
        // It had finished, was stopped or went on somewhere else, and what it said is here. That its computer doesn't have it any more
        // changes nothing about that. For one that was cut off it's the reason, so that one says it.
        if case .error(CodeServerRun.gone, _) = e, model.feed.done, GlassesScreens.stopped(model.feed) || ["end_turn", "handed_off"].contains(model.feed.stopReason ?? "end_turn") { continue }
        if model.fromNotes {
          // It's too old for its computer to have it, but how it ended is known.
          if case .error = e { continue }
          // It tells all of it again, so that takes the place of the notes.
          model.fromNotes = false
          model.feed = Feed(phase: .thinking, phaseLabel: "Opening it")
        }
        // A job heard from its computer, so that's awake, whatever the other line to it still thinks.
        if case .heard = e, case .target(let id)? = model.place, self.online[id] == false {
          self.online[id] = nil
          self.followAlerts(restart: id)
        }
        let waited = model.feed.needsYou
        model.feed.contact = Date()
        if model.followed == nil { model.followed = model.feed.contact }
        switch e {
        case .step:
          model.works()
          model.patient = false
        case .text, .thinking: model.works()
        case .next: model.ideasAt = .now
        case .phase(let p, _) where p != .done:
          model.works()
          // It got more to do, here or at the computer. How it ended before doesn't matter any more.
          if p == .thinking || p == .working, let at = model.feed.heard, let over = model.over, at > over { model.reason = nil }
        default: break
        }
        model.feed.apply(e)
        // It answered itself, or ran out of time. Its notification can't do anything any more.
        if waited, !model.feed.needsYou { self.notifier.clear(kind: "run", id: model.id) }
        if !model.recorded { await self.record(model) }
        switch e {
        case .spent(let d):
          model.spent += d
          self.library.spend.add(d)
          await self.record(model)
        case .approval, .question: self.raise(model)
        case .files(let made): self.save(made, from: model)
        case .resolved:
          if self.screen == .approval(model.id) || self.screen == .question(model.id) {
            if self.round != nil, !model.feed.needsYou { self.goOnFromBell("That one was settled.") } else { self.screen = .run(model.id) }
          }
          // It may have more than one thing to ask.
          if model.feed.needsYou { self.raise(model) }
        case .done(let reason, _):
          if model.feed.answer.isEmpty, !model.notes.isEmpty { model.feed.apply(.text(model.notes)) }
          model.notes = ""
          // Its computer says when that was. It may have been while this app was closed.
          let at = model.feed.heard ?? Date()
          let later = at > (model.ended.map { $0 + 30 } ?? model.started - 5), missed = model.reopened && later
          let latest = at >= model.ended ?? at
          let before = model.over.map { at <= $0 } == true
          model.ended = max(model.ended ?? at, at)
          // Its computer only knows that it was cut off, or not even that. That they stopped it is known here.
          if reason == "closed" || reason == "end_turn" && !later, let known = model.reason, known != "not_sent" || reason == "closed" || before { model.feed.stopReason = known }
          let ending = model.feed.stopReason
          // When all of it is told again, how an earlier turn ended says nothing about the last one.
          if latest { model.reason = GlassesScreens.stopped(model.feed) || ending == "not_sent" ? ending : nil }
          if model.feed.error == nil { model.feed.phaseLabel = GlassesScreens.outcome(model.feed) }
          if [.approval(model.id), .question(model.id), .desktop(model.id)].contains(self.screen) { self.screen = .run(model.id) }
          self.suggest(model)
          // Opening an older session, or the computer starting again, replays the past all at once. That isn't news.
          let seen = model.working.map { Date().timeIntervalSince($0) } ?? 0, there = model.workingThere.map { at.timeIntervalSince($0) } ?? 0
          let last = !all.dropFirst(n + 1).contains { if case .done = $0 { true } else { $0 == .began } }
          let live = Feed.endedLive(seen: seen, there: there, ago: Date().timeIntervalSince(at), later: later, followed: model.followed.map { Date().timeIntervalSince($0) } ?? 0,
                                    sent: model.sent.map { Date().timeIntervalSince($0) }, last: last)
          model.working = nil
          model.workingThere = nil
          let news = model.resumed || missed || live || reason == "not_sent"
          let watched = self.screen == .run(model.id) && self.glassesStatus == .connected
          if watched { self.touched = .now }
          if news, !watched, model.ours || model.handed, !GlassesScreens.stopped(model.feed) { model.fresh = true }
          await self.record(model)
          if ending == "end_turn", news {
            model.resumed = false
            Self.haptic(.success)
            self.notifier.post(kind: "run", id: model.id, category: "done", title: "Done", subtitle: model.title, body: model.detailed ? model.feed.answer : model.feed.text)
            // One that ended a while ago, like while the app was closed, is in the list. Hearing about it out of the blue would only confuse.
            if model.ours, live, Date().timeIntervalSince(at) < 120 { self.announce(Spoken.done(self.spokenName(model), model.feed.answer, self.settings.speech)) { model.feed.done } }
            // It never takes the display: a dot on the bell says that it's there. Only on its own screen there's something to celebrate.
            if self.screen == .run(model.id) { self.playMoment(.done) } else if model.ours, self.screen.runId != nil {
              self.hint = "“\(splitTitle(model.title).project ?? titleFor(model.title))” is done."
            }
          } else if news, model.ours || model.handed, GlassesScreens.failed(model.feed) {
            model.resumed = false
            // One that ended while the app was closed is on the list, and that's enough.
            if Date().timeIntervalSince(at) < 600 { self.didntFinish(model) }
          }
        case .error(CodeServerRun.gone, _) where !model.feed.done:
          // Its computer doesn't have it any more, so no end will come. Without one it'd be back as running the next time.
          model.feed.apply(.done(stopReason: "closed", elapsedMs: 0))
          model.ended = model.ended ?? Date()
          await self.record(model)
          if model.ours || model.handed { self.didntFinish(model) }
        default: break
        }
        switch e {
        // Also when nothing about the job is on the display.
        case .approval, .question, .resolved, .done, .error: self.updateNotices()
        default: break
        }
        self.draw(e, of: model)
      } }
    }
  }

  /// Brings up what a run needs, if it still needs it a moment later (an older session replays
  /// approvals that were settled long ago).
  func raise(_ model: RunModel) {
    // Which one, before anything else is taken in: with the past of a session come requests that were settled, right behind each other.
    let asked = model.feed.approval?.id ?? model.feed.question?.id
    Task { @MainActor in
      try? await Task.sleep(for: .milliseconds(350))
      guard asked != nil, asked == model.feed.approval?.id ?? model.feed.question?.id, runs.contains(where: { $0.id == model.id }) else { return }
      // Answered from the notification before it had loaded.
      if let asked, let early = pendingReplies.removeValue(forKey: asked), Date().timeIntervalSince(early.at) < 120 {
        return reply(early.reply, to: model, request: asked)
      }
      // They answered, and it asks the same again: that never got there.
      let again = asked.map { notices.isAnswered("run/\(model.id)/\($0)") } == true
      // They heard of it before they opened its session, so it only has to come up. When it can't, it buzzes like any other.
      let free = self.free || screen == .run(model.id), up = free || [.approval(model.id), .question(model.id)].contains(screen)
      let known = asked.map { model.told.contains($0) } == true && !again && up
      raised = model.id
      approvalsRaised += 1
      if !known { Self.haptic(.warning) }
      let banner = !known && (unseen || deaf && !free)
      if free { cardComes() }
      if again {
        unsettled(.run(model.id), model.feed.note ?? "That didn't get through.")
        // Their own words are back where they can send them again.
        if model.feed.approval == nil, let q = model.feed.question, let said = model.said, said.to == q.id, !q.options.contains(said.text), (drafts[model.id] ?? "").isEmpty { drafts[model.id] = said.text }
      }
      model.asking = asked
      defer {
        updateNotices()
        if again, free { hint = model.feed.note }
      }
      if let a = model.feed.approval {
        if free { screen = .approval(model.id) }
        let notice = approvalNotice(a.code)
        notifier.post(kind: "run", id: model.id, request: a.id, category: "approval", banner: banner, quiet: known, title: fullAction(a.action, tool: a.tool), subtitle: model.title, body: notice)
        if !known, model.announced != a.id { announce(Spoken.needsOK(spokenName(model), a.action)) { model.feed.approval?.id == a.id } }
        model.announced = a.id
      } else if let q = model.feed.question {
        if free { screen = .question(model.id) }
        notifier.post(kind: "run", id: model.id, request: q.id, category: "question", banner: banner, quiet: known, title: "Claude has a question", subtitle: model.title, body: q.text)
        if !known, model.announced != q.id { announce(Spoken.question(spokenName(model), q.text, choices: !q.options.isEmpty)) { model.feed.question?.id == q.id } }
        model.announced = q.id
      }
    }
  }

  /// An answer that came in from a notification.
  func reply(_ r: Notifier.Reply, to model: RunModel, request: String) {
    switch r {
    case .open: show(model.feed.approval != nil ? .approval(model.id) : model.feed.question != nil ? .question(model.id) : .run(model.id))
    // Only the request in the notification, in case a newer one has taken its place.
    case .allow: if model.feed.approval?.id == request { decide(runId: model.id, approvalId: request, allow: true) }
    case .deny: if model.feed.approval?.id == request { decide(runId: model.id, approvalId: request, allow: false) }
    case .say(let t): if model.feed.question?.id == request { answer(runId: model.id, questionId: request, with: t) }
    }
  }

  /// `quietly` from the list on the iPhone: the glasses stay where they are, unless it's what's up there.
  func decide(runId: String, approvalId: String, allow: Bool, quietly: Bool = false) {
    guard let r = runs.first(where: { $0.id == runId }) else { return }
    guard r.feed.approval?.id == approvalId else {
      // It was settled, or another one took its place. Either way this yes wasn't for what's there now.
      if quietly { return updateNotices() }
      if screen == .listening { cancelListening() }
      screen = r.feed.approval == nil ? .run(runId) : .approval(runId)
      hint = r.feed.approval == nil ? nil : "That request changed. Check it and tap Allow."
      return
    }
    settled(.run(runId), allow ? "You allowed it" : "You said no")
    r.feed.approval = nil
    notifier.clear(kind: "run", id: runId)
    if !quietly || screen == .approval(runId) {
      afterCard(runId, allow ? "Allowed." : "Denied.")
    }
    finishing { await r.run.decide(approvalId, allow: allow) }
  }

  /// False when that's not what it asks any more, so nothing was sent.
  @discardableResult
  func answer(runId: String, questionId: String, with text: String, quietly: Bool = false) -> Bool {
    guard let r = runs.first(where: { $0.id == runId }) else { return false }
    guard r.feed.question?.id == questionId else {
      if quietly { updateNotices() } else { show(.run(runId)) }
      return false
    }
    settled(.run(runId), Self.youSaid(text))
    r.said = (questionId, text)
    r.feed.question = nil
    notifier.clear(kind: "run", id: runId)
    if !quietly || screen == .question(runId) { afterCard(runId, "Answered.") }
    finishing { await r.run.answer(questionId, with: text) }
    return true
  }

  /// Back to the job, or on to the next one when they came from the bell. Anything else that's waiting comes up by itself, unless they've put it off.
  private func afterCard(_ runId: String, _ did: String) {
    // They answered it somewhere else, like in its notification. The one that's up is still theirs to answer.
    guard round == nil || isUp(inRound: runId) else { return }
    hint = nil
    if assisting != nil { return show(.assistant) }
    if round != nil { return goOnFromBell(did) }
    if let r = runs.first(where: { $0.id == runId }), r.feed.needsYou {
      // It asks the next thing, on the same card.
      let came = cardCame
      show(r.feed.approval != nil ? .approval(runId) : .question(runId))
      cardCame = came
      return
    }
    let back = beforeCard
    beforeCard = .home
    // It came up over an answer they were reading.
    show(back == .chat ? .chat : .run(runId))
  }

  func stop(runId: String) {
    guard let r = runs.first(where: { $0.id == runId }) else { return }
    Task { await r.run.interrupt() }
  }

  func dismiss(runId: String) {
    guard let i = runs.firstIndex(where: { $0.id == runId }) else { return }
    let r = runs.remove(at: i)
    notifier.clear(kind: "run", id: runId)
    onBell { $0.forget { $0.source == .run(runId) } }
    putAway(r)
    if draftId == runId { draftId = nil }
    if screen.runId == runId || screen.failedId.map({ notices[$0] == nil }) == true { screen = r.isCode ? .code : .agents }
  }
}
