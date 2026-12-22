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
  var agentWebAccess = false
  /// Agents take every step without asking.
  var autoApprove = false
  /// Delete an agent's session on Anthropic's side when it is dismissed.
  var deleteAgentSessions = true
  /// Use Meta's simulated glasses instead of real hardware.
  var simulatedGlasses = false
  /// Full-screen intro and celebration animations on the glasses.
  var glassesAnimations = true
  /// Code mode (optional): the coding agent, or your own Claude Code.
  var code = CodeSettings()

  init() {}

  // Missing keys keep their defaults, so adding a setting never resets the others.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let d = AppSettings()
    lookEnabled = try c.decodeIfPresent(Bool.self, forKey: .lookEnabled) ?? d.lookEnabled
    chatWebSearch = try c.decodeIfPresent(Bool.self, forKey: .chatWebSearch) ?? d.chatWebSearch
    agentWebAccess = try c.decodeIfPresent(Bool.self, forKey: .agentWebAccess) ?? d.agentWebAccess
    autoApprove = try c.decodeIfPresent(Bool.self, forKey: .autoApprove) ?? d.autoApprove
    deleteAgentSessions = try c.decodeIfPresent(Bool.self, forKey: .deleteAgentSessions) ?? d.deleteAgentSessions
    simulatedGlasses = try c.decodeIfPresent(Bool.self, forKey: .simulatedGlasses) ?? d.simulatedGlasses
    glassesAnimations = try c.decodeIfPresent(Bool.self, forKey: .glassesAnimations) ?? d.glassesAnimations
    code = try c.decodeIfPresent(CodeSettings.self, forKey: .code) ?? d.code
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
  let isCode: Bool
  let started = Date()
  var feed: Feed

  init(run: any AgentRunning, isCode: Bool = false) {
    self.run = run
    self.id = run.id
    self.title = run.title
    self.isCode = isCode
    self.feed = Feed(phase: .thinking, phaseLabel: isCode ? "Starting Claude Code" : "Starting agent")
  }
}

@MainActor
@Observable
final class AppModel {
  // Settings and key
  var settings: AppSettings {
    didSet {
      guard settings != oldValue else { return }
      UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: "settings")
      if settings.simulatedGlasses, !oldValue.simulatedGlasses { glasses.useSimulatedGlasses() }
      rebuildEngines()
      scheduleRender()
    }
  }
  private(set) var hasKey = false
  var isDemo: Bool { !hasKey }

  // Glasses
  let glasses = GlassesController()
  private(set) var glassesStatus: GlassesController.Status = .starting

  // What's on the glasses
  var screen: GlassesScreen = .home { didSet { scheduleRender() } }
  private(set) var listenIntent: ListenIntent = .ask
  private(set) var partial = "" { didSet { scheduleRender() } }
  private(set) var prompt: String?
  private(set) var photo: UIImage?
  private(set) var chat = Feed() { didSet { scheduleRender() } }
  private(set) var page = 0 { didSet { scheduleRender() } }
  private(set) var turns: [ChatTurn] = []
  private(set) var runs: [RunModel] = []
  /// Sessions from your own Claude Code that the glasses can pick up.
  private(set) var codeSessions: [CodeSession] = [] { didSet { scheduleRender() } }

  // Moments the phone UI animates on (each bump triggers its animation once).
  private(set) var answerLanded = 0
  private(set) var celebrations = 0
  private(set) var approvalsRaised = 0

  /// Animation frame for the glasses, advanced only while something is in progress.
  private(set) var tick = 0
  private var ticker: Task<Void, Never>?
  private var introPlayed = false

  private var chatEngine: any ChatAnswering = DemoChat()
  private var agentEngine: any AgentStarting = DemoAgents()
  /// Nil until Code mode is set up (it's optional).
  private var codeEngine: (any CodeStarting)?
  private var chatTask: Task<Void, Never>?
  private var listenDeadline: Task<Void, Never>?
  private var renderQueued = false

  init() {
    if let data = UserDefaults.standard.data(forKey: "settings"),
       let s = try? JSONDecoder().decode(AppSettings.self, from: data) {
      settings = s
    } else {
      settings = AppSettings()
    }
    rebuildEngines()
    wireGlasses()
  }

  // MARK: Key and engines

  func saveKey(_ key: String) {
    let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !k.isEmpty, KeyStore.save(k) else { return }
    rebuildEngines()
    scheduleRender()
  }

  func removeKey() {
    KeyStore.delete()
    UserDefaults.standard.removeObject(forKey: "agentSetup")
    UserDefaults.standard.removeObject(forKey: "codeSetup")
    rebuildEngines()
    scheduleRender()
  }

  private var agentSettings: AgentSettings {
    AgentSettings(webAccess: settings.agentWebAccess, autoApprove: settings.autoApprove,
                  deleteWhenDismissed: settings.deleteAgentSessions)
  }

  private func rebuildEngines() {
    if let key = KeyStore.load() {
      hasKey = true
      let config = ClaudeConfig(apiKey: key, webSearch: settings.chatWebSearch)
      chatEngine = ChatEngine(config: config)
      let saved = UserDefaults.standard.data(forKey: "agentSetup").flatMap { try? JSONDecoder().decode(AgentSetup.self, from: $0) }
      agentEngine = AgentEngine(config: config, settings: agentSettings, setup: saved) { setup in
        UserDefaults.standard.set(try? JSONEncoder().encode(setup), forKey: "agentSetup")
      }
    } else {
      hasKey = false
      chatEngine = DemoChat()
      agentEngine = DemoAgents(autoApprove: settings.autoApprove)
    }
    codeEngine = makeCodeEngine()
  }

  // MARK: Code mode setup

  /// Whether Code mode is on and has what it needs.
  var codeReady: Bool { codeEngine != nil }

  var codeLabel: String {
    settings.code.backend == .agent ? "Coding agent" : "Your Claude Code"
  }

  private func makeCodeEngine() -> (any CodeStarting)? {
    let code = settings.code
    guard code.enabled else { return nil }
    switch code.backend {
    case .agent:
      guard let key = KeyStore.load() else { return DemoCode(autoApprove: settings.autoApprove, backend: .agent) }
      guard let gh = KeyStore.load(.github), !code.repos.isEmpty else { return nil }
      let saved = UserDefaults.standard.data(forKey: "codeSetup").flatMap { try? JSONDecoder().decode(CodeSetup.self, from: $0) }
      return CodeAgentEngine(
        config: ClaudeConfig(apiKey: key), settings: agentSettings, code: code, githubToken: gh, setup: saved
      ) { setup in UserDefaults.standard.set(try? JSONEncoder().encode(setup), forKey: "codeSetup") }
    case .server:
      // Your own Claude Code: runs on your Claude plan, no API key needed here.
      if code.serverURL == "demo" { return DemoCode(autoApprove: settings.autoApprove, backend: .server) }
      guard let token = KeyStore.load(.codeServer), let client = CodeServerClient(url: code.serverURL, token: token) else { return nil }
      return CodeServerEngine(client: client, autoApprove: settings.autoApprove)
    }
  }

  /// Saves Code mode's setup from the phone. Tokens go to the Keychain; nil leaves a saved token as it is.
  func saveCodeSetup(_ code: CodeSettings, githubToken: String?, serverToken: String?) {
    if let gh = githubToken?.trimmingCharacters(in: .whitespacesAndNewlines), !gh.isEmpty { KeyStore.save(gh, .github) }
    if let t = serverToken?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { KeyStore.save(t, .codeServer) }
    settings.code = code
    rebuildEngines()
    refreshCodeSessions()
    scheduleRender()
  }

  /// Turns Code mode off and forgets its tokens.
  func removeCodeSetup() {
    KeyStore.delete(.github)
    KeyStore.delete(.codeServer)
    UserDefaults.standard.removeObject(forKey: "codeSetup")
    settings.code = CodeSettings()
    codeSessions = []
    rebuildEngines()
    if screen == .code { screen = .home }
  }

  var hasGitHubToken: Bool { KeyStore.load(.github) != nil }
  var hasCodeServerToken: Bool { KeyStore.load(.codeServer) != nil }

  /// Checks the Claude Code server before saving. Returns nil on success, or what went wrong.
  func testCodeServer(url: String, token: String?) async -> String? {
    guard let t = (token?.isEmpty == false ? token : KeyStore.load(.codeServer)),
          let client = CodeServerClient(url: url, token: t) else { return "Enter the server address and pairing token." }
    do {
      _ = try await CodeServerEngine(client: client, autoApprove: false).sessions()
      return nil
    } catch {
      return String(describing: error)
    }
  }

  func refreshCodeSessions() {
    guard let engine = codeEngine else { codeSessions = []; return }
    Task { @MainActor in
      codeSessions = (try? await engine.sessions()) ?? []
    }
  }

  // MARK: Glasses wiring

  private func wireGlasses() {
    glasses.onStatus = { [weak self] s in self?.glassesStatus = s }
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
        self.listen(.ask)
      }
    }
    glasses.onInput = { [weak self] input in self?.handle(input) }
    glasses.start()
    if settings.simulatedGlasses { glasses.useSimulatedGlasses() }
  }

  func handleURL(_ url: URL) { Task { await glasses.handle(url: url) } }

  /// On-display buttons handle select; the capture button is Look (when on).
  private func handle(_ input: GlassesInput) {
    switch input {
    case .capture where settings.lookEnabled: look()
    case .left where screen == .chat: turnPage(-1)
    case .right where screen == .chat: turnPage(1)
    default: break
    }
  }

  var actions: GlassesActions {
    GlassesActions(
      listen: { [weak self] in self?.listen($0) },
      look: { [weak self] in self?.look() },
      show: { [weak self] in self?.show($0) },
      decide: { [weak self] run, approval, allow in self?.decide(runId: run, approvalId: approval, allow: allow) },
      stopRun: { [weak self] in self?.stop(runId: $0) },
      page: { [weak self] in self?.turnPage($0) })
  }

  var snapshot: GlassesSnapshot {
    GlassesSnapshot(
      screen: screen, listenIntent: listenIntent, partialTranscript: partial, prompt: prompt, photo: photo,
      chat: chat, page: page, runs: runs.map { RunSummary(id: $0.id, title: $0.title, feed: $0.feed, isCode: $0.isCode) },
      visionEnabled: settings.lookEnabled, demo: isDemo, tick: tick,
      code: codeReady ? CodePanel(label: codeLabel, pickUp: codeSessions.filter { !$0.busy }.map {
        CodeRow(id: $0.id, title: $0.title, detail: [$0.project, Self.ago($0.lastModified)].filter { !$0.isEmpty }.joined(separator: " · "))
      }) : nil)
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

  private func renderNow() {
    glasses.show(snapshot, actions)
    updateTicker()
  }

  private var somethingMoving: Bool {
    switch screen {
    case .listening: true
    case .chat: chat.isBusy
    case .run(let id): runs.first { $0.id == id }?.feed.isBusy ?? false
    default: false
    }
  }

  /// Runs a slow animation clock (about 2 frames a second over Bluetooth) only while busy.
  private func updateTicker() {
    if somethingMoving, ticker == nil {
      ticker = Task { @MainActor [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(450))
          guard let self, self.somethingMoving else { break }
          self.tick &+= 1
          self.scheduleRender()
        }
        self?.ticker = nil
      }
    }
  }

  private func playMoment(_ clip: GlassesController.Clip) {
    guard settings.glassesAnimations else { return }
    Task { await glasses.play(clip) }
  }

  private static func haptic(_ kind: UINotificationFeedbackGenerator.FeedbackType) {
    UINotificationFeedbackGenerator().notificationOccurred(kind)
  }

  // MARK: Navigation

  func show(_ s: GlassesScreen) {
    if screen == .listening { cancelListening() }
    if s == .code { refreshCodeSessions() }
    screen = s
  }

  func turnPage(_ delta: Int) {
    let pages = max(paginate(parseMarkdown(chat.text)).count, 1)
    page = min(max(page + delta, 0), pages - 1)
  }

  // MARK: Listening

  /// Start listening on the glasses for a spoken request.
  func listen(_ intent: ListenIntent) {
    listenIntent = intent
    partial = ""
    if intent != .look { photo = nil }
    screen = .listening
    glasses.startListening()
    armListenDeadline(seconds: 12)
  }

  private func armListenDeadline(seconds: Double) {
    listenDeadline?.cancel()
    listenDeadline = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(seconds))
      guard let self, !Task.isCancelled, self.screen == .listening else { return }
      if !self.partial.isEmpty || self.listenIntent == .look {
        self.finishListening(self.partial)
      } else {
        self.cancelListening()
        self.screen = .home
      }
    }
  }

  private func heard(_ text: String, isFinal: Bool) {
    guard screen == .listening else { return }
    partial = text
    if isFinal { finishListening(text) } else { armListenDeadline(seconds: 3) }
  }

  private func cancelListening() {
    listenDeadline?.cancel()
    glasses.stopListening()
  }

  private func finishListening(_ text: String) {
    cancelListening()
    submit(text, intent: listenIntent)
  }

  /// A request from the glasses (spoken) or the phone (typed).
  func submit(_ raw: String, intent: ListenIntent, photo phonePhoto: UIImage? = nil) {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    switch intent {
    case .ask, .look:
      let image = phonePhoto ?? (intent == .look ? photo : nil)
      guard !text.isEmpty || image != nil else { screen = .home; return }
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

  func ask(_ text: String, photo image: UIImage? = nil) {
    chatTask?.cancel()
    if let p = prompt, !chat.text.isEmpty || chat.error != nil {
      turns.insert(ChatTurn(prompt: p, photo: photo, feed: chat), at: 0)
    }
    prompt = text
    photo = image
    page = 0
    chat = Feed(phase: .thinking, phaseLabel: image == nil ? "Thinking" : "Looking")
    screen = .chat
    let jpeg = image.flatMap { Self.jpeg($0) }
    let engine = chatEngine
    chatTask = Task { @MainActor [weak self] in
      for await e in engine.ask(text, photo: jpeg) {
        guard let self, !Task.isCancelled else { return }
        let wasEmpty = self.chat.text.isEmpty
        self.chat.apply(e)
        if case .text = e, wasEmpty { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
        if case .done = e {
          self.answerLanded += 1
          Self.haptic(.success)
        }
      }
    }
  }

  func newConversation() {
    chatTask?.cancel()
    if let p = prompt, !chat.text.isEmpty { turns.insert(ChatTurn(prompt: p, photo: photo, feed: chat), at: 0) }
    prompt = nil
    photo = nil
    chat = Feed()
    let engine = chatEngine
    Task { await engine.reset() }
    screen = .home
  }

  // MARK: Look

  /// Takes one photo with the glasses, then listens for the question.
  func look() {
    guard settings.lookEnabled else { return }
    chatTask?.cancel()
    prompt = nil
    chat = Feed(phase: .thinking, phaseLabel: "Taking a photo")
    screen = .chat
    Task { @MainActor in
      do {
        let data = try await glasses.capturePhoto()
        guard let image = UIImage(data: data) else { throw GlassesController.LookError.failed("Unreadable photo") }
        photo = image
        listen(.look)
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

  func startAgent(_ task: String) {
    let engine = agentEngine
    screen = .agents
    Task { @MainActor in
      do {
        let run = try await engine.start(task)
        let model = RunModel(run: run)
        runs.insert(model, at: 0)
        screen = .run(model.id)
        follow(model)
      } catch {
        chat = Feed()
        prompt = task
        chat.apply(.error("Couldn't start the agent: \((error as? ClaudeAPIError)?.description ?? error.localizedDescription)", retryable: true))
        screen = .chat
      }
    }
  }

  // MARK: Code

  func startCode(_ task: String, project: String? = nil) {
    guard let engine = codeEngine else { return }
    screen = .code
    Task { @MainActor in
      do {
        let model = RunModel(run: try await engine.start(task, project: project), isCode: true)
        runs.insert(model, at: 0)
        screen = .run(model.id)
        follow(model)
      } catch {
        codeFailed(task, error)
      }
    }
  }

  /// Sends a message into one of your existing Claude Code sessions.
  func pickUp(_ session: CodeSession, with text: String) {
    guard let engine = codeEngine else { return }
    screen = .code
    Task { @MainActor in
      do {
        let model = RunModel(run: try await engine.resume(session, with: text), isCode: true)
        runs.insert(model, at: 0)
        screen = .run(model.id)
        follow(model)
        refreshCodeSessions()
      } catch {
        codeFailed(text, error)
      }
    }
  }

  private func codeFailed(_ task: String, _ error: Error) {
    chat = Feed()
    prompt = task
    let why = (error as? ClaudeAPIError)?.description ?? String(describing: error)
    chat.apply(.error("Couldn't start Claude Code: \(why)", retryable: true))
    screen = .chat
  }

  private func follow(_ model: RunModel) {
    Task { @MainActor [weak self] in
      for await e in model.run.events {
        model.feed.apply(e)
        guard let self else { continue }
        if case .approval = e, self.screen != .listening {
          // An agent needs an OK: bring the card up right away.
          self.screen = .approval(model.id)
          self.approvalsRaised += 1
          Self.haptic(.warning)
        }
        if case .done(let reason, _) = e {
          if self.screen == .approval(model.id) { self.screen = .run(model.id) }
          if reason == "end_turn" {
            self.celebrations += 1
            Self.haptic(.success)
            // Celebrate on the glasses unless the wearer is in the middle of something.
            if self.screen != .listening, !self.chat.isBusy {
              self.playMoment(.done)
              self.screen = .run(model.id)
            }
          }
        }
        self.scheduleRender()
      }
    }
  }

  func decide(runId: String, approvalId: String, allow: Bool) {
    guard let r = runs.first(where: { $0.id == runId }) else { return }
    r.feed.approval = nil
    screen = .run(runId)
    Task { await r.run.decide(approvalId, allow: allow) }
  }

  func stop(runId: String) {
    guard let r = runs.first(where: { $0.id == runId }) else { return }
    Task { await r.run.interrupt() }
  }

  func dismiss(runId: String) {
    guard let i = runs.firstIndex(where: { $0.id == runId }) else { return }
    let r = runs.remove(at: i)
    Task { await r.run.dismiss() }
    if screen == .run(runId) || screen == .approval(runId) { screen = r.isCode ? .code : .agents }
  }
}
