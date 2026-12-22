import ClaudeKit
import Observation
import UIKit

/// The wearer's choices. Every privacy-relevant switch starts off.
struct AppSettings: Codable, Equatable {
  /// Look: one photo from the glasses camera per press, sent only to Claude.
  var lookEnabled = false
  /// Lets chat answers use web search (queries go through Anthropic's search tool).
  var chatWebSearch = true
  /// Lets agents search and read the web.
  var agentWebAccess = true
  /// Agents take every step without asking. They work in the cloud, away from the wearer's own things.
  var autoApprove = false
  /// The same for the wearer's own computer, where it means their real files. Always its own choice.
  var autoApproveComputer = false
  /// The most one agent job may cost before it stops and asks, in cents. Zero is no limit.
  var budgetCents = 500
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
  /// Saying "Claude, …" works without pressing anything while the glasses are connected.
  /// Anything not said to Claude is dropped on the phone.
  var handsFree = true
  /// Assistant remembers people, projects and decisions (on this phone only).
  var memory = true
  /// The wearer's own Managed Agents, connected from their Anthropic account.
  var agents: [ConnectedAgent] = []
  /// Code mode (optional): everywhere code can run, and which one is active.
  var code = CodeSettings()
  /// The wearer's own Google client ID, for saving files to their Drive. Not a secret.
  var googleClientId = ""
  /// The look for work files. Set it once and every work deck, document and flyer uses it.
  var workBrand: Brand?

  init() {}

  // Missing keys keep their defaults, so adding a setting never resets the others.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let d = AppSettings()
    lookEnabled = try c.decodeIfPresent(Bool.self, forKey: .lookEnabled) ?? d.lookEnabled
    chatWebSearch = try c.decodeIfPresent(Bool.self, forKey: .chatWebSearch) ?? d.chatWebSearch
    agentWebAccess = try c.decodeIfPresent(Bool.self, forKey: .agentWebAccess) ?? d.agentWebAccess
    autoApprove = try c.decodeIfPresent(Bool.self, forKey: .autoApprove) ?? d.autoApprove
    autoApproveComputer = try c.decodeIfPresent(Bool.self, forKey: .autoApproveComputer) ?? d.autoApproveComputer
    budgetCents = try c.decodeIfPresent(Int.self, forKey: .budgetCents) ?? d.budgetCents
    situation = try c.decodeIfPresent(Situation.self, forKey: .situation) ?? d.situation
    calendar = try c.decodeIfPresent(Bool.self, forKey: .calendar) ?? d.calendar
    largeText = try c.decodeIfPresent(Bool.self, forKey: .largeText) ?? d.largeText
    deleteAgentSessions = try c.decodeIfPresent(Bool.self, forKey: .deleteAgentSessions) ?? d.deleteAgentSessions
    simulatedGlasses = try c.decodeIfPresent(Bool.self, forKey: .simulatedGlasses) ?? d.simulatedGlasses
    glassesAnimations = try c.decodeIfPresent(Bool.self, forKey: .glassesAnimations) ?? d.glassesAnimations
    handsFree = try c.decodeIfPresent(Bool.self, forKey: .handsFree) ?? d.handsFree
    memory = try c.decodeIfPresent(Bool.self, forKey: .memory) ?? d.memory
    agents = try c.decodeIfPresent([ConnectedAgent].self, forKey: .agents) ?? d.agents
    code = try c.decodeIfPresent(CodeSettings.self, forKey: .code) ?? d.code
    googleClientId = try c.decodeIfPresent(String.self, forKey: .googleClientId) ?? d.googleClientId
    workBrand = try c.decodeIfPresent(Brand.self, forKey: .workBrand)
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
  let run: any AgentRunning
  let mode: Mode
  var isCode: Bool { mode == .code }
  let started: Date
  /// When it was put on screen, which is later than `started` for one that was picked up again.
  let opened = Date()
  /// Where it runs, to find it again after the app closes. Nil until that's known.
  var place: RunRecord.Place?
  /// It was still going when the app closed, so its ending is news.
  var resumed = false
  var spent = 0.0
  @ObservationIgnored var recorded = false
  var feed: Feed
  /// What the agent made, once it's on this iPhone.
  var files: [RunFile] = []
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
      if settings.simulatedGlasses, !oldValue.simulatedGlasses { glasses.useSimulatedGlasses() }
      // A new engine forgets the conversation, so only rebuild for settings an engine uses.
      if settings.chatWebSearch != oldValue.chatWebSearch || settings.agentWebAccess != oldValue.agentWebAccess
          || settings.autoApprove != oldValue.autoApprove || settings.autoApproveComputer != oldValue.autoApproveComputer
          || settings.budgetCents != oldValue.budgetCents || settings.situation.city != oldValue.situation.city || settings.deleteAgentSessions != oldValue.deleteAgentSessions
          || settings.workBrand != oldValue.workBrand || settings.code != oldValue.code { rebuildEngines() }
      if settings.code.targets != oldValue.code.targets { followAlerts() }
      updateMicrophone()
      scheduleRender()
    }
  }
  var hasKey = false
  var isDemo: Bool { !hasKey }

  // Glasses
  let glasses = GlassesController()
  var glassesStatus: GlassesController.Status = .starting

  // What's on the glasses
  var screen: GlassesScreen = .home {
    didSet {
      // A new screen starts at its first page. Listening is only a visit.
      if screen != .listening, screen != pageOwner { page = 0; pageOwner = screen }
      scheduleRender()
    }
  }
  var pageOwner: GlassesScreen = .home
  /// Which request the page belongs to, so a new one always starts from the top.
  var pagedRequest: String?
  /// The request on the display when they started talking. A yes only counts for that one.
  var requestWhenAsked: String?
  var listenIntent: ListenIntent = .ask
  var partial = "" { didSet { scheduleRender() } }
  var prompt: String?
  var photo: UIImage?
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
  /// What "undo that" takes back.
  var undo: (() -> String)?
  let calendar = CalendarReader()
  /// Nil until it's known. False when iPhone notifications are switched off.
  var notificationsOn: Bool?

  // Voice
  /// The microphone may be used. Asked once, from a tap.
  var microphoneAllowed = false
  /// The screen to go back to when listening ends.
  var before: GlassesScreen = .home
  /// A phrase that was acted on before the recognizer finished with it, so it isn't acted on twice.
  var settledAt: Date?
  /// A short explanation on the glasses, like why something needs a tap.
  var hint: String? { didSet { scheduleRender() } }

  // Assistant
  var assistant: AssistantPanel? { didSet { scheduleRender() } }
  var assisting: (any Assisting)?
  var assistantClock: Task<Void, Never>?
  /// When Assistant last heard anyone, and when it asks if it's still needed.
  var lastHeard = Date()
  var checkInAt = 60
  var library = Library.load()
  /// What a new document or deck should be based on, once Assistant is done.
  var lastNote: SavedNote?
  /// The document or deck Claude is working on with the wearer.
  var draftId: String?

  // Code
  var alerts: [AlertItem] = [] { didSet { scheduleRender() } }
  /// Which computers are answering. Missing means not known yet.
  var online: [String: Bool] = [:] { didSet { scheduleRender() } }
  var alertTasks: [String: Task<Void, Never>] = [:]
  /// A task that couldn't be sent because the computer is asleep. It goes out after a switch.
  var waitingTask: String?
  /// A Mac or VM asking to be connected (from its QR code).
  var pairing: PairingLink?
  let notifier = Notifier()

  /// Sessions from your own Claude Code that the glasses can pick up.
  var codeSessions: [CodeSession] = [] { didSet { scheduleRender() } }

  // Moments the phone UI animates on (each bump triggers its animation once).
  var answerLanded = 0
  var celebrations = 0
  var approvalsRaised = 0

  /// Animation frame for the glasses, advanced only while something is in progress.
  var tick = 0
  var ticker: Task<Void, Never>?
  var introPlayed = false

  var chatEngine: any ChatAnswering = DemoChat()
  var driveConnected = KeyStore.load(.google) != nil
  var agentEngine: any AgentStarting = DemoAgents()
  /// Nil until Code mode is set up (it's optional).
  var codeEngine: (any CodeStarting)?
  var chatTask: Task<Void, Never>?
  var listenDeadline: Task<Void, Never>?
  var renderQueued = false

  init() {
    KeyStore.wipeIfNewInstall()
    if let data = UserDefaults.standard.data(forKey: "settings"),
       let s = try? JSONDecoder().decode(AppSettings.self, from: data) {
      settings = s
    } else {
      settings = AppSettings()
    }
    rebuildEngines()
    wireGlasses()
    wireNotifications()
    followAlerts()
    recoverDraft()
    reopenRuns()
    watchReminders()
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
    scheduleRender()
    return problem.map { "Saved. \($0)" }
  }

  /// Takes the key off this iPhone. What agents made in the account stays there (see `eraseEverything`).
  func removeKey() {
    KeyStore.delete()
    settings.agents = []
    rebuildEngines()
    scheduleRender()
  }

  var agentSettings: AgentSettings {
    AgentSettings(webAccess: settings.agentWebAccess, autoApprove: settings.autoApprove,
                  deleteWhenDismissed: settings.deleteAgentSessions, budgetCents: settings.budgetCents > 0 ? settings.budgetCents : nil)
  }

  func rebuildEngines() {
    if let key = KeyStore.load() {
      hasKey = true
      let config = ClaudeConfig(apiKey: key, webSearch: settings.chatWebSearch, city: settings.situation.city)
      chatEngine = ChatEngine(config: config)
      let saved = UserDefaults.standard.data(forKey: "agentSetup").flatMap { try? JSONDecoder().decode(AgentSetup.self, from: $0) }
      agentEngine = AgentEngine(config: config, settings: agentSettings, setup: saved, brand: brandKit) { setup in
        UserDefaults.standard.set(try? JSONEncoder().encode(setup), forKey: "agentSetup")
      }
    } else {
      hasKey = false
      chatEngine = DemoChat()
      agentEngine = DemoAgents(autoApprove: settings.autoApprove)
    }
    codeEngine = settings.code.active.flatMap(engine(for:))
  }

  // MARK: Glasses wiring

  func wireGlasses() {
    glasses.onStatus = { [weak self] s in
      guard let self else { return }
      self.glassesStatus = s
      guard s == .connected else { return }
      Task { @MainActor in
        self.microphoneAllowed = self.settings.simulatedGlasses ? true : await self.glasses.microphoneAllowed()
        self.updateMicrophone()
      }
    }
    glasses.onSpeechStopped = { [weak self] in
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(1))
        self?.updateMicrophone()
      }
    }
    glasses.onDisplayReady = { [weak self] in
      guard let self else { return }
      self.renderNow()
      if !self.introPlayed {
        self.introPlayed = true
        self.playMoment(.intro)
      }
    }
    glasses.onTranscript = { [weak self] text, isFinal in self?.heard(text, isFinal: isFinal) }
    glasses.onVoiceLaunch = { [weak self] in
      guard let self else { return }
      Task { @MainActor in
        if self.settings.glassesAnimations { await self.glasses.play(.intro) }
        self.listen(.command)
      }
    }
    glasses.onInput = { [weak self] input in self?.handle(input) }
    glasses.start()
    if settings.simulatedGlasses { glasses.useSimulatedGlasses() }
  }

  func handleURL(_ url: URL) {
    // Any web page can open a link, so a pairing link only ever shows a question.
    if let link = PairingLink(url) { pairing = link } else { Task { await glasses.handle(url: url) } }
  }

  /// On-display buttons handle select. The action button talks to Claude; the capture button takes a photo.
  func handle(_ input: GlassesInput) {
    switch input {
    case .action: screen == .listening ? finishListening(partial) : listen(.command)
    case .capture where !settings.lookEnabled: hint = "Turn on Look in the app to use the camera"
    case .capture where assistant?.result == nil && assistant != nil: capture()
    case .capture: look()
    case .left where hasPages: turnPage(-1)
    case .right where hasPages: turnPage(1)
    case .back: goBack()
    default: break
    }
  }

  func goBack() {
    switch screen {
    case .listening: cancelListening(); screen = before
    case .chat, .run, .approval, .question, .alert, .agents, .code: show(assistant?.result == nil && assistant != nil ? .assistant : .home)
    case .destinations: show(.code)
    case .reminder: settleReminder(again: false)
    default: show(.home)
    }
  }

  var actions: GlassesActions {
    GlassesActions(
      listen: { [weak self] in self?.listen($0) },
      look: { [weak self] in self?.look() },
      show: { [weak self] in self?.show($0) },
      decide: { [weak self] run, approval, allow in self?.decide(runId: run, approvalId: approval, allow: allow) },
      answer: { [weak self] run, question, answer in self?.answer(runId: run, questionId: question, with: answer) },
      stopRun: { [weak self] in self?.stop(runId: $0) },
      page: { [weak self] in self?.turnPage($0) },
      useTarget: { [weak self] in self?.useTarget($0) },
      startAssistant: { [weak self] in self?.startAssistant() },
      capture: { [weak self] in self?.capture() },
      wrapUp: { [weak self] in self?.wrapUp($0) },
      alert: { [weak self] in self?.settleAlert($0, allow: $1) },
      retry: { [weak self] in self?.retry() },
      reminder: { [weak self] in self?.settleReminder(again: $0) },
      keepGoing: { [weak self] in self?.keepGoing() })
  }

  var snapshot: GlassesSnapshot {
    var s = GlassesSnapshot(
      screen: screen, listenIntent: listenIntent, partialTranscript: partial, prompt: prompt, photo: photo,
      chat: chat, page: page, runs: runs.map { RunSummary(id: $0.id, title: $0.title, feed: $0.feed, mode: $0.mode) },
      visionEnabled: settings.lookEnabled, demo: isDemo, tick: tick, code: codePanel)
    s.assistant = assistant
    s.alert = alerts.first?.attention
    s.agentNames = settings.agents.map(\.name)
    s.handsFree = handsFreeOn
    s.hint = hint
    s.largeText = settings.largeText
    s.ringing = ringing
    s.canRetry = chat.retryable && again != nil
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

  func renderNow() {
    if requestInView != pagedRequest {
      pagedRequest = requestInView
      if requestInView != nil, page != 0 { page = 0 }
    }
    glasses.show(snapshot, actions)
    updateTicker()
  }

  var somethingMoving: Bool {
    switch screen {
    case .listening: true
    case .chat: chat.isBusy
    // Still while it listens: nothing should twitch in the corner of your eye during a meeting.
    case .assistant: assistant?.thinking ?? false
    case .wrapUp: assistant?.writing ?? false
    case .run(let id): runs.first { $0.id == id }?.feed.isBusy ?? false
    default: false
    }
  }

  /// Runs a slow animation clock (4 frames a second over Bluetooth) only while busy.
  func updateTicker() {
    if somethingMoving, ticker == nil {
      ticker = Task { @MainActor [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(250))
          guard let self, self.somethingMoving else { break }
          self.tick &+= 1
          self.scheduleRender()
        }
        self?.ticker = nil
      }
    }
  }

  func playMoment(_ clip: GlassesController.Clip) {
    guard settings.glassesAnimations else { return }
    Task { await glasses.play(clip) }
  }

  static func haptic(_ kind: UINotificationFeedbackGenerator.FeedbackType) {
    UINotificationFeedbackGenerator().notificationOccurred(kind)
  }

  // MARK: Navigation

  func show(_ s: GlassesScreen) {
    if screen == .listening { cancelListening() }
    if s == .code { refreshCodeSessions() }
    if s != .reminder { ringing = nil }
    hint = nil
    // Finished notes are saved, so moving on puts them away.
    if assistant?.result != nil, s != .wrapUp { assistant = nil }
    screen = s
  }

  private var hasPages: Bool { [.chat, .wrapUp, .alert].contains(screen) || requestInView != nil }

  /// The approval on the display right now, by its own id. While listening, it's the one underneath.
  var requestInView: String? {
    switch screen == .listening ? before : screen {
    case .run(let id), .approval(let id), .question(let id): runs.first { $0.id == id }?.feed.approval?.id
    case .alert: alerts.first.flatMap { $0.attention.kind == .approval ? $0.id : nil }
    default: nil
    }
  }

  /// How many screenfuls there are to turn through.
  func pageCount(of s: GlassesScreen) -> Int {
    switch s {
    case .wrapUp: paginate(parseMarkdown(assistant?.result ?? ""), budget: 300).count
    case .chat: paginate(parseMarkdown(chat.text), budget: GlassesScreens.budget(large: settings.largeText), fit: settings.largeText ? .large : .regular).count
    case .run(let id), .approval(let id): runs.first { $0.id == id }?.feed.approval.map { approvalPages($0.code, lang: codeLang(tool: $0.tool)).count } ?? 1
    case .alert: alerts.first.flatMap { $0.attention.kind == .approval ? approvalPages($0.attention.text, lang: codeLang(tool: $0.attention.tool)).count : nil } ?? 1
    default: 1
    }
  }

  func turnPage(_ delta: Int) { page = min(max(page + delta, 0), max(pageCount(of: screen), 1) - 1) }

  // MARK: Requests

  /// A request from the glasses (spoken) or the phone (typed).
  func submit(_ raw: String, intent: ListenIntent, photo phonePhoto: UIImage? = nil) {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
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
    case .agentTask:
      guard !text.isEmpty else { screen = .agents; return }
      startAgent(text)
    case .followUp(let id):
      guard !text.isEmpty, let r = runs.first(where: { $0.id == id }) else { screen = .run(id); return }
      r.feed = Feed(phase: .thinking, phaseLabel: "Sending")
      screen = .run(id)
      Task { await r.run.send(text) }
    case .codeTask:
      guard !text.isEmpty else { screen = .code; return }
      startCode(text)
    case .codePickup(let sid):
      guard !text.isEmpty, let session = codeSessions.first(where: { $0.id == sid }) else { screen = .code; return }
      pickUp(session, with: text)
    }
  }

  // MARK: Chat

  /// Puts the last question and its answer with the earlier ones.
  private func putAwayTurn() {
    chatTask?.cancel()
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
  }

  /// Something that didn't work, and how to try it again.
  func failed(_ said: String, _ message: String, again retry: (() -> Void)?) {
    putAwayTurn()
    prompt = said
    chat = Feed()
    chat.apply(.error(message, retryable: retry != nil))
    again = retry
    screen = .chat
  }

  func retry() {
    guard let again else { return }
    self.again = nil
    prompt = nil
    again()
  }

  /// The last answer, wherever they've been since.
  func showLast() {
    if chat.text.isEmpty, chat.error == nil {
      guard let last = turns.first else { return tell(nil, "There's no answer to show yet.") }
      turns.removeFirst()
      prompt = last.prompt
      photo = last.photo
      chat = last.feed
    }
    page = 0
    screen = .chat
  }

  func stopChat() {
    chatTask?.cancel()
    guard chat.isBusy else { return }
    chat.apply(.done(stopReason: "stopped", elapsedMs: 0))
    chat.apply(.phase(.done, "Stopped"))
    chat.done = true
  }

  func ask(_ text: String, photo image: UIImage? = nil) {
    putAwayTurn()
    prompt = text
    photo = image
    page = 0
    again = { [weak self] in self?.ask(text, photo: image) }
    chat = Feed(phase: .thinking, phaseLabel: image == nil ? "Thinking" : "Looking")
    screen = .chat
    let jpeg = image.flatMap { Self.jpeg($0) }
    let engine = chatEngine
    let live = assistant?.result == nil ? assisting : nil
    // What Claude remembers about this goes along with the question.
    let known = context(for: text)
    chatTask = Task { @MainActor [weak self] in
      let sofar = await live?.context()
      let context = [known, sofar].compactMap { $0 }.joined(separator: "\n\n")
      for await e in engine.ask(text, photo: jpeg, context: context.isEmpty ? nil : context) {
        guard let self, !Task.isCancelled else { return }
        let wasEmpty = self.chat.text.isEmpty
        self.chat.apply(e)
        if case .text = e, wasEmpty { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
        if case .spent(let d) = e { self.spent(d) }
        if case .done = e {
          self.answerLanded += 1
          Self.haptic(.success)
        }
      }
    }
  }

  func newConversation() {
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
    putAwayTurn()
    prompt = nil
    again = { [weak self] in self?.look(question: question) }
    chat = Feed(phase: .thinking, phaseLabel: "Taking a photo")
    screen = .chat
    Task { @MainActor in
      do {
        let data = try await glasses.capturePhoto()
        guard let image = UIImage(data: data) else { throw GlassesController.LookError.failed("Unreadable photo") }
        photo = image
        if let question { ask(question, photo: image) } else { listen(.look) }
      } catch {
        chat.apply(.error(error.localizedDescription, retryable: true))
      }
    }
  }

  /// Turn Look on (asks for the glasses camera permission once).
  func setLook(_ on: Bool) async {
    if on {
      let granted = settings.simulatedGlasses ? true : await glasses.requestCameraPermission()
      settings.lookEnabled = granted
    } else {
      settings.lookEnabled = false
    }
  }

  /// Downscaled JPEG (long side ≤ 1280 px) for Claude vision.
  static func jpeg(_ image: UIImage) -> Data? {
    let maxSide: CGFloat = 1280
    let scale = min(1, maxSide / max(image.size.width, image.size.height))
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let renderer = UIGraphicsImageRenderer(size: size)
    let resized = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    return resized.jpegData(compressionQuality: 0.8)
  }

  // MARK: Agents

  func startAgent(_ task: String, with agent: ConnectedAgent? = nil) {
    let engine = agentEngine
    screen = .agents
    Task { @MainActor in
      do {
        // The built-in agent gets who they are and where. Their own agents get exactly what was said.
        let s = settings.situation
        let told = agent != nil || s == Situation() ? task : "\(task)\n\n<context>\n\(s.text())\n</context>"
        let run = try await engine.start(told, with: agent)
        let model = RunModel(run: run, title: agent.map { "\($0.name): \(titleFor(task))" }, place: .agent)
        runs.insert(model, at: 0)
        screen = .run(model.id)
        follow(model)
      } catch {
        failed(task, "Couldn't start the agent: \((error as? ClaudeAPIError)?.description ?? error.localizedDescription)") { [weak self] in
          self?.startAgent(task, with: agent)
        }
      }
    }
  }

  /// Whether a card may take over the glasses right now. In the middle of a sentence, an answer
  /// or a meeting it waits as a line on the screen instead.
  var canInterrupt: Bool {
    // A card that's being read stays put, so nobody allows one thing and gets another.
    if requestInView != nil || screen == .alert || screen == .reminder { return false }
    if case .question(let id) = screen, runs.contains(where: { $0.id == id && $0.feed.question != nil }) { return false }
    if screen == .listening || chat.isBusy && screen == .chat { return false }
    return assistant == nil || assistant?.result != nil && screen != .wrapUp
  }

  func follow(_ model: RunModel) {
    Task { @MainActor [weak self] in
      for await e in model.run.events {
        model.feed.apply(e)
        guard let self else { continue }
        if !model.recorded { await self.record(model) }
        switch e {
        case .spent(let d):
          model.spent += d
          self.library.spend.add(d)
          await self.record(model)
        case .approval, .question: self.raise(model)
        case .files(let made): self.save(made, from: model)
        case .resolved:
          self.notifier.clear(kind: "run", id: model.id)
          if self.screen == .approval(model.id) || self.screen == .question(model.id) { self.screen = .run(model.id) }
        case .done(let reason, _):
          if self.screen == .approval(model.id) || self.screen == .question(model.id) { self.screen = .run(model.id) }
          // Opening an older session replays its past, which isn't news.
          await self.record(model)
          if reason == "end_turn", model.resumed || Date().timeIntervalSince(model.opened) > 1 {
            model.resumed = false
            self.celebrations += 1
            Self.haptic(.success)
            self.notifier.post(kind: "run", id: model.id, category: "done", title: "Done", subtitle: model.title, body: model.feed.text)
            // Celebrate on the glasses unless the wearer is in the middle of something.
            if self.canInterrupt {
              self.playMoment(.done)
              self.screen = .run(model.id)
            }
          }
        default: break
        }
        self.scheduleRender()
      }
    }
  }

  /// Brings up what a run needs, if it still needs it a moment later (an older session replays
  /// approvals that were settled long ago).
  func raise(_ model: RunModel) {
    Task { @MainActor in
      let asked = model.feed.approval?.id ?? model.feed.question?.id
      try? await Task.sleep(for: .milliseconds(350))
      guard asked != nil, asked == model.feed.approval?.id ?? model.feed.question?.id, runs.contains(where: { $0.id == model.id }) else { return }
      approvalsRaised += 1
      Self.haptic(.warning)
      if let a = model.feed.approval {
        if canInterrupt { screen = .approval(model.id) }
        notifier.post(kind: "run", id: model.id, request: a.id, category: "approval", title: a.action, subtitle: model.title, body: a.code ?? a.summary)
      } else if let q = model.feed.question {
        if canInterrupt { screen = .question(model.id) }
        notifier.post(kind: "run", id: model.id, request: q.id, category: "question", title: "Claude has a question", subtitle: model.title, body: q.text)
      }
    }
  }

  func decide(runId: String, approvalId: String, allow: Bool) {
    guard let r = runs.first(where: { $0.id == runId }) else { return }
    guard r.feed.approval?.id == approvalId else {
      // It was settled, or another one took its place. Either way this yes wasn't for what's there now.
      if screen == .listening { cancelListening() }
      screen = r.feed.approval == nil ? .run(runId) : .approval(runId)
      hint = r.feed.approval == nil ? nil : "That request changed. Check it and tap Allow."
      return
    }
    r.feed.approval = nil
    hint = nil
    notifier.clear(kind: "run", id: runId)
    afterCard(runId)
    Task { await r.run.decide(approvalId, allow: allow) }
  }

  func answer(runId: String, questionId: String, with text: String) {
    guard let r = runs.first(where: { $0.id == runId }) else { return }
    guard r.feed.question?.id == questionId else { return show(.run(runId)) }
    r.feed.question = nil
    notifier.clear(kind: "run", id: runId)
    afterCard(runId)
    Task { await r.run.answer(questionId, with: text) }
  }

  /// Back to the job, or on to the next one that's waiting.
  private func afterCard(_ runId: String) {
    if assisting != nil { return show(.assistant) }
    if let next = runs.first(where: { $0.id != runId && $0.feed.needsYou }) { return show(next.feed.approval != nil ? .approval(next.id) : .question(next.id)) }
    show(.run(runId))
  }

  func stop(runId: String) {
    guard let r = runs.first(where: { $0.id == runId }) else { return }
    Task { await r.run.interrupt() }
  }

  func dismiss(runId: String) {
    guard let i = runs.firstIndex(where: { $0.id == runId }) else { return }
    let r = runs.remove(at: i)
    notifier.clear(kind: "run", id: runId)
    putAway(r)
    if draftId == runId { draftId = nil }
    if [.run(runId), .approval(runId), .question(runId)].contains(screen) { screen = r.isCode ? .code : .agents }
  }
}
