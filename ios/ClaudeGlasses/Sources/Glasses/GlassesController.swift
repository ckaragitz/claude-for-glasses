import ClaudeKit
import MWDATCamera
import MWDATCore
import MWDATDisplay
import MWDATInputs
import MWDATMockDevice
import MWDATSpeech
import OSLog
import UIKit

/// Owns the connection to the glasses through Meta's Wearables Device Access Toolkit.
///
/// Privacy: this talks to the glasses over Bluetooth on the phone. Speech is
/// transcribed on the glasses/phone by the toolkit. The camera is only opened for a single photo
/// when the wearer asks for one, or for a round of the microphone test, and is closed right after.
/// Analytics are opted out in Info.plist.
@MainActor
final class GlassesController {
  enum Status: Equatable {
    case starting
    case needsRegistration
    case registering
    case waitingForGlasses
    case connecting
    case connected
    /// The wearer left Claude on the glasses. It stays that way until they open it again.
    case closed
    case failed(String)

    static let outdated = Status.failed("Update your glasses. Tap to open the Meta AI app")

    /// Not connected, but it may be any moment.
    var looking: Bool {
      switch self {
      case .starting, .waitingForGlasses, .connecting, .failed: true
      case .needsRegistration, .registering, .connected, .closed: false
      }
    }

    var label: String {
      switch self {
      case .starting: "Starting"
      case .needsRegistration: "Connect your glasses"
      case .registering: "Approve in the Meta AI app"
      case .waitingForGlasses: "Waiting for glasses"
      case .connecting: "Connecting"
      case .connected: "Connected"
      case .closed: "Closed on your glasses. Tap to open"
      case .failed(let m): m
      }
    }

    /// The same for the line at the top of the iPhone. The bell and the gear are next to it, and iOS puts them away when it gets too long.
    /// Settings has all of it.
    var short: String {
      switch self {
      case .needsRegistration: return "Connect glasses"
      case .registering: return "Approve in Meta AI"
      case .closed: return "Closed. Tap to open"
      case .outdated: return "Update in Meta AI"
      // "Could not connect: …", without what the toolkit adds to it.
      case .failed(let m):
        let first = m.components(separatedBy: ": ")[0].components(separatedBy: ". ")[0]
        return first.count > 24 ? "Couldn't connect" : first
      case .starting, .waitingForGlasses, .connecting, .connected: return label
      }
    }
  }

  private(set) var status: Status = .starting { didSet { if status != oldValue { onStatus?(status) } } }
  var onStatus: ((Status) -> Void)?
  var onInput: ((GlassesInput) -> Void)?
  var onTranscript: ((_ text: String, _ isFinal: Bool) -> Void)?
  /// The microphone stopped on its own (a call came in, the glasses came off).
  var onSpeechStopped: (() -> Void)?
  /// The microphone was off for the photo, and nothing else turns it on again.
  var onPhotoOver: (() -> Void)?
  var onVoiceLaunch: (() -> Void)?
  /// Called when the display is ready, so the app can draw the current screen.
  var onDisplayReady: (() -> Void)?

  private var wearables: (any WearablesInterface)?
  private var session: DeviceSession?
  private var display: Display?
  private var speech: Speech?
  private var inputs: Inputs?
  /// "Hey Meta, open the Claude app". It needs no session, so it also works after Claude was closed on the glasses,
  /// where voice is the only way to open an app like this one.
  private var voice: VoiceInvocationsStream?
  private let voiceBag = ListenerTokenBag()
  private var voiceFrom: DeviceIdentifier?
  private var voiceRetry: Task<Void, Never>?
  private var voiceTries = 0
  private var displayReady = false
  private let bag = ListenerTokenBag()
  private var tasks: [Task<Void, Never>] = []
  private var retry: Task<Void, Never>?
  private var deadline: Task<Void, Never>?
  private var tries = 0
  /// When this session was asked for.
  private var began = ContinuousClock.now
  /// This session got as far as the display.
  private var shown = false
  /// The wearer left, so nothing here may take the display back on its own.
  private var closed = GlassesController.leftLately {
    didSet { if !closed { UserDefaults.standard.removeObject(forKey: Self.leftKey) } }
  }
  private static let leftKey = "leftGlasses"
  /// iOS can end this app at any time, and the wearer doesn't see that. So when they left is written down.
  /// It counts for 8 hours: on another day, Claude is there again when the app opens.
  private static var leftLately: Bool {
    (UserDefaults.standard.object(forKey: leftKey) as? Date).map { Date().timeIntervalSince($0) < 8 * 3600 } ?? false
  }
  /// They had left when this app started.
  private(set) var leftBefore = GlassesController.leftLately
  /// What happened, never what was said.
  let log = Logger(subsystem: "ClaudeGlasses", category: "glasses")

  /// Finds the glasses on its own, a moment after it's made. One made while connecting is still empty, and connecting fails.
  private var selector: AutoDeviceSelector?

  // Rendering is coalesced: the latest view wins, one at a time, at `pace`.
  private var pendingView: FlexBox?
  private var sending = false
  /// Every frame replaces the whole screen, and on real glasses the buttons blink each time. So those get two a second
  /// at most, which also leaves the link to the microphone. Simulated ones get twelve.
  private(set) var pace = GlassesController.smooth
  static let smooth: Duration = .milliseconds(80)
  private var quickest: Duration { mock == nil ? .milliseconds(500) : Self.smooth }
  /// What should be on the display, to draw it again after a full-screen moment.
  private var lastView: FlexBox?
  /// The glasses need an update before they can connect. Kept until they do.
  private(set) var needsUpdate = false

  // Simulated glasses (Meta's MockDeviceKit), for trying the app without hardware.
  private(set) var mock: (any MockGlasses)?

  // MARK: Setup

  func start() {
    do {
      try Wearables.configure()
    } catch {
      status = .failed("Glasses toolkit failed to start: \(error.localizedDescription)")
      return
    }
    let w = Wearables.shared
    wearables = w
    let picker = AutoDeviceSelector(wearables: w) { $0.supportsDisplay() }
    selector = picker
    tasks.append(Task { [weak self] in
      for await state in w.registrationStateStream() {
        guard let self else { return }
        switch state {
        case .registered:
          guard self.session == nil else { continue }
          self.status = self.closed ? .closed : .waitingForGlasses
          // The glasses may have turned up before this, when it couldn't connect yet.
          if !self.closed, picker.activeDevice != nil { self.connect() }
        case .registering: self.status = .registering
        case .available, .unavailable: self.status = .needsRegistration
        @unknown default: break
        }
      }
    })
    tasks.append(Task { [weak self] in
      for await device in picker.activeDeviceStream() {
        guard let self else { return }
        self.takeVoiceLaunches(from: device)
        if device != nil, self.session == nil { self.connect() }
      }
    })
  }

  /// Opens the Meta AI app so the wearer can allow this app to use the glasses.
  func register() async {
    closed = false
    do {
      try await wearables?.startRegistration()
    } catch {
      status = .failed("Registration failed: \(error.localizedDescription)")
    }
  }

  func handle(url: URL) async {
    _ = try? await wearables?.handleUrl(url)
  }

  /// Turns on Meta's simulated Ray-Ban Display glasses (no hardware needed).
  func useSimulatedGlasses() {
    let kit = MockDeviceKit.shared
    if !kit.isEnabled { kit.enable() }
    guard mock == nil else { return }
    do {
      let g = try kit.pairGlasses(model: .metaRayBanDisplay)
      g.powerOn()
      g.unfold()
      g.don()
      mock = g
      closed = false
    } catch {
      status = .failed("Simulated glasses failed: \(error.localizedDescription)")
    }
  }

  /// Back to real glasses.
  func stopSimulating() {
    guard mock != nil else { return }
    mock = nil
    MockDeviceKit.shared.disable()
    drop()
    status = .waitingForGlasses
    reopen()
  }

  func simulatedPreview() -> UIView? { mock?.services.display.createPreviewView() }

  /// Feeds a phrase to the simulated glasses' microphone.
  func simulateSpeech(_ text: String) {
    guard let speech = mock?.services.speech else { return }
    let words = text.split(separator: " ")
    for i in words.indices {
      speech.simulateTranscription(text: words[...i].joined(separator: " "), isFinal: i == words.count - 1, confidence: 0.95)
    }
  }

  // MARK: Session

  /// After the iPhone was restarted nothing can be read until it's unlocked, so it isn't known whether they had left.
  /// `unknown` keeps Claude off the glasses until then, unless they ask for it.
  func recall(unknown: Bool) {
    guard session == nil, unknown || closed else { return }
    leftBefore = !unknown && Self.leftLately
    closed = unknown || leftBefore
    if [.closed, .waitingForGlasses].contains(status) { status = closed ? .closed : .waitingForGlasses }
  }

  /// Back on the home screen: gives the display back, and leaves it that way.
  func close() {
    guard session != nil else { return }
    log.notice("Left from the home screen")
    retry?.cancel()
    drop()
    leave()
  }

  private func leave() {
    closed = true
    status = .closed
    if mock == nil { UserDefaults.standard.set(Date(), forKey: Self.leftKey) }
  }

  /// Opens Claude on the glasses, because the wearer asked for it. An attempt that's stuck gives way to a new one.
  func reopen() {
    closed = false
    // One that's only just begun gets its chance, so tapping twice doesn't hold it up.
    if let s = session, !displayReady || s.state != .started, ContinuousClock.now - began > .seconds(4) {
      log.notice("Starting over. Session: \(String(describing: s.state), privacy: .public)")
      drop()
    }
    reconnect()
  }

  /// Lets go of this session. The glasses only take a new one once it has really stopped.
  private func drop() {
    let s = session
    teardown()
    s?.stop()
  }

  /// Tries again right now, like when the app comes to the front. Leaves it closed if the wearer closed it.
  func reconnect() {
    guard !closed else { return }
    if needsUpdate, let w = wearables {
      needsUpdate = false
      Task { try? await w.openDATGlassesAppUpdate() }
    }
    tries = 0
    retry?.cancel()
    if session == nil, status != .needsRegistration, status != .registering, status != .starting { connect() }
  }

  /// Glasses go to sleep, get folded and wander out of range. Keep trying, less and less often, up to once a minute.
  private func reconnectLater() {
    retry?.cancel()
    tries += 1
    let wait = min(60, 2 * pow(2, Double(min(tries, 6) - 1)))
    retry = Task { [weak self] in
      try? await Task.sleep(for: .seconds(wait))
      guard let self, !Task.isCancelled, self.session == nil, self.status != .needsRegistration else { return }
      self.connect()
    }
  }

  /// An attempt can hang without an error. Then it starts over, and waits a little longer each time.
  private func watch(_ s: DeviceSession) {
    deadline?.cancel()
    let wait = min(60, 20 + 10 * tries)
    deadline = Task { [weak self] in
      while true {
        try? await Task.sleep(for: .seconds(wait))
        guard let self, !Task.isCancelled, self.session === s, !self.shown, !self.needsUpdate else { return }
        // The glasses paused it, so they decide when it goes on.
        if s.state == .paused { continue }
        self.log.notice("Gave up after \(wait) s. Session: \(String(describing: s.state), privacy: .public)")
        self.drop()
        self.status = .waitingForGlasses
        return self.reconnectLater()
      }
    }
  }

  /// The glasses don't say why a session ended. If they're still connected and being worn, the wearer
  /// left Claude or opened something else. If not, they were folded, taken off or out of range.
  /// When it can't tell, it counts as leaving: having to open Claude again beats being stuck in it.
  private func ended(on device: DeviceIdentifier) {
    // Closed until it's known otherwise, so nothing reconnects in the meantime.
    closed = true
    retry?.cancel()
    retry = Task { [weak self] in
      // The connection and the hinges can take a moment to report.
      try? await Task.sleep(for: .seconds(2))
      guard let self, !Task.isCancelled, self.session == nil else { return }
      let d = self.wearables?.deviceForIdentifier(device)
      let link = d?.linkState ?? .disconnected, worn = d?.donState ?? .unknown, hinge = d?.hingeState ?? .unknown
      self.log.notice("Session ended. Link: \(String(describing: link), privacy: .public), worn: \(String(describing: worn), privacy: .public), hinge: \(String(describing: hinge), privacy: .public)")
      if link == .connected, worn != .doffed, hinge != .closed {
        self.leave()
      } else {
        self.closed = false
        self.reconnectLater()
      }
    }
  }

  private func connect() {
    guard let w = wearables, let selector, session == nil, !closed else { return }
    // Out of reach or in their case. activeDeviceStream() comes back here when they turn up.
    guard selector.activeDevice != nil else {
      status = .waitingForGlasses
      return reconnectLater()
    }
    status = .connecting
    shown = false
    began = .now
    do {
      let s = try w.createSession(deviceSelector: selector)
      session = s
      // Made before it starts. A task runs too late, and would miss how it began.
      let states = s.stateStream(), errors = s.errorStream()
      tasks.append(Task { [weak self] in
        for await state in states {
          // An old session ending late mustn't touch the new one.
          guard let self, self.session === s else { return }
          self.log.notice("Session: \(String(describing: state), privacy: .public)")
          switch state {
          // The glasses can pause a session and carry on with it, so what's already attached stays.
          case .started:
            if self.display == nil { self.attachCapabilities(s) }
            else if self.displayReady { self.status = .connected; self.onDisplayReady?() }
          case .stopped:
            let left = self.shown && !self.needsUpdate
            self.teardown()
            if !self.needsUpdate { self.status = .waitingForGlasses }
            if left { self.ended(on: s.deviceId) } else { self.reconnectLater() }
          default: break
          }
        }
      })
      tasks.append(Task { [weak self] in
        for await error in errors {
          guard let self else { return }
          self.log.notice("Session error: \(String(describing: error), privacy: .public)")
          if case .datAppOnTheGlassesUpdateRequired = error {
            self.needsUpdate = true
            self.status = .outdated
          } else if !self.closed, self.session == nil || self.session === s {
            self.status = .failed(error.localizedDescription)
          }
        }
      })
      try s.start()
      watch(s)
    } catch {
      log.notice("Could not connect: \(String(describing: error), privacy: .public)")
      // One that never started still counts as open until it's stopped.
      drop()
      // The one before is still stopping, which only takes a moment.
      if case DeviceSessionError.sessionAlreadyExists = error, tries < 3 { return reconnectLater() }
      status = tries > 0 ? .waitingForGlasses : .failed("Could not connect: \(error.localizedDescription)")
      reconnectLater()
    }
  }

  private func attachCapabilities(_ s: DeviceSession) {
    do {
      let d = try s.addDisplay()
      display = d
      d.statePublisher.listen { [weak self] state in
        Task { @MainActor in
          guard let self, self.session === s else { return }
          self.log.notice("Display: \(String(describing: state), privacy: .public)")
          self.displayReady = state == .started
          if self.displayReady {
            self.shown = true
            self.status = .connected
            self.tries = 0
            self.needsUpdate = false
            self.onDisplayReady?()
          } else if state == .stopped { s.stop() }  // start over with a new one
        }
      }.store(in: bag)
      d.start()
    } catch {
      status = .failed("Display unavailable: \(error.localizedDescription)")
      return
    }

    // Only the two physical buttons. Asking for the touchpad and Neural Band too takes their swipes and
    // pinches away from the display, and then nothing moves between its buttons or presses them.
    if let i = try? s.addInputs(configuration: InputsConfiguration(sources: [.actionButton, .captureButton], consumeBack: true)) {
      inputs = i
      i.errorPublisher.listen { [weak self] error in
        Task { @MainActor in self?.log.notice("Inputs: \(String(describing: error), privacy: .public)") }
      }.store(in: bag)
      tasks.append(Task { [weak self] in
        for await event in i.events {
          guard let self else { return }
          self.log.notice("Input: \(String(describing: event).prefix(80), privacy: .public)")
          if let input = Self.map(event) { self.onInput?(input) }
        }
      })
    }

    attachSpeech(s)
  }

  private func takeVoiceLaunches(from device: DeviceIdentifier?) {
    guard let w = wearables, voiceFrom != device else { return }
    voiceRetry?.cancel()
    voiceTries = 0
    if voiceFrom != nil { voice?.stop() }
    voiceFrom = nil
    guard let device else { return }
    openVoice(w, device)
  }

  private func openVoice(_ w: any WearablesInterface, _ device: DeviceIdentifier) {
    do {
      if voice == nil {
        let v = try VoiceInvocationsStream(wearables: w)
        voice = v
        v.invocationsPublisher.listen { [weak self] invocation in
          guard let launch = invocation as? LaunchApp else { return }
          Task { _ = await launch.responseHandle.sendSuccess(actionOutput: "Opening Claude") }
          Task { @MainActor in
            self?.log.notice("Opened with Hey Meta")
            self?.onVoiceLaunch?()
          }
        }.store(in: voiceBag)
        v.errorPublisher.listen { [weak self] error in
          Task { @MainActor in self?.voiceFailed(String(describing: error), w, device) }
        }.store(in: voiceBag)
      }
      try voice?.start(deviceIdentifier: device)
      voiceFrom = device
      log.notice("Ready for Hey Meta")
    } catch {
      voiceFailed(String(describing: error), w, device)
    }
  }

  /// A dropped channel is only reported, never reopened. Without Meta's go-ahead it never opens, so this doesn't go on forever.
  private func voiceFailed(_ why: String, _ w: any WearablesInterface, _ device: DeviceIdentifier) {
    log.notice("Hey Meta can't open this app right now: \(why, privacy: .public)")
    voice?.stop()
    voice = nil
    voiceBag.clear()
    voiceFrom = nil
    voiceTries += 1
    voiceRetry?.cancel()
    guard voiceTries < 8 else { return }
    let wait = 5 * pow(2, Double(voiceTries - 1))
    voiceRetry = Task { [weak self] in
      try? await Task.sleep(for: .seconds(wait))
      guard let self, !Task.isCancelled, self.voiceFrom == nil, self.selector?.activeDevice == device else { return }
      self.openVoice(w, device)
    }
  }

  private func attachSpeech(_ s: DeviceSession) {
    do {
      guard let sp = try s.addSpeech() else { return log.notice("No speech. Session: \(String(describing: s.state), privacy: .public)") }
      speech = sp
      speeches += 1
      let mine = speeches
      sp.transcriptionPublisher.listen { [weak self] r in
        Task { @MainActor in
          guard let self, self.speeches == mine else { return }
          self.results += 1
          self.resultAt = .now
          // One or two can come just before it goes silent again.
          if self.results > 10 { self.silences = 0 }
          // Silence comes through as results without words. They'd wipe the words before them.
          guard !r.text.isEmpty else { return }
          self.heardAt = .now
          if r.isFinal { self.log.notice("Words are final. Confidence: \(r.confidence, format: .fixed(precision: 2))") }
          self.onTranscript?(r.text, r.isFinal)
        }
      }.store(in: bag)
      sp.statePublisher.listen { [weak self] state in
        Task { @MainActor in
          // One that was replaced may still say that it has stopped.
          guard let self, self.speeches == mine else { return }
          self.log.notice("Speech: \(String(describing: state), privacy: .public)")
          if state == .started {
            self.log.notice("Listening for: \(self.speech?.locale ?? "unknown", privacy: .public)")
            self.renewSpeechInTime()
          }
          if state == .stopped { self.renewal?.cancel(); self.onSpeechStopped?() }
        }
      }.store(in: bag)
      sp.errorPublisher.listen { [weak self] error in
        Task { @MainActor in self?.log.notice("Speech error: \(String(describing: error), privacy: .public)") }
      }.store(in: bag)
    } catch {
      log.notice("No speech: \(String(describing: error), privacy: .public)")
    }
  }

  private static func map(_ e: InputEvent) -> GlassesInput? {
    switch e {
    case .select: .select
    case .back: .back
    case .nav(let dir, _, _):
      switch dir {
      case .left: .left
      case .right: .right
      case .up: .up
      case .down: .down
      @unknown default: nil
      }
    case .capture(let press, _, _): press == .shortPress ? .capture : nil
    case .button: .action
    default: nil
    }
  }

  private func teardown() {
    deadline?.cancel()
    renewal?.cancel()
    speech?.stop()
    speech = nil
    inputs = nil
    display?.stop()
    display = nil
    displayReady = false
    session = nil
    // A send that hung when the glasses went away mustn't block drawing on the next ones.
    sending = false
    playingClip = false
    pendingView = nil
    lastView = nil
    drawn = nil
    rest?.cancel()
    drawing += 1
    bag.clear()
  }

  // MARK: Display

  var isDisplayReady: Bool { displayReady }

  /// Draw the screen for this state (coalesced).
  func show(_ snapshot: GlassesSnapshot, _ actions: GlassesActions) {
    guard displayReady else { return }
    let new = snapshot.screen != drawn
    drawn = snapshot.screen
    render(GlassesScreens.view(snapshot, actions), now: new)
  }
  /// The screen that was drawn last, whatever was on it.
  private var drawn: GlassesScreen?
  /// The wait between two frames. A new screen cuts it short, so a press shows right away.
  private var rest: Task<Void, Never>?
  private var hurry = false
  /// When a new screen was asked for, until it's there.
  private var asked: ContinuousClock.Instant?

  func render(_ view: FlexBox, now: Bool = false) {
    lastView = view
    // The photo needs the link, so only a new screen is worth it.
    if takingPhoto, !now { return }
    pendingView = view
    if now {
      hurry = true
      asked = .now
      rest?.cancel()
    }
    guard !sending, !playingClip, displayReady else { return }
    sending = true
    let mine = drawing
    Task { [weak self] in
      while let self, self.drawing == mine, !self.playingClip, let next = self.pendingView {
        self.pendingView = nil
        self.hurry = false
        let asked = self.asked, began = ContinuousClock.now
        self.asked = nil
        await self.deliver(next)
        if let asked, self.drawing == mine { self.log.notice("New screen after \(Self.seconds(since: asked), format: .fixed(precision: 2)) s") }
        // The wait includes the time it took, so a slow link doesn't get slower.
        let took = ContinuousClock.now - began
        // At most two thirds of the time goes to sending. On a slower link it eases off, so frames never pile up.
        self.pace = min(max(self.quickest, (self.pace + took * 1.5) / 2), .milliseconds(800))
        if took < self.pace, !self.hurry {
          let left = self.pace - took
          let rest = Task { _ = try? await Task.sleep(for: left) }
          self.rest = rest
          _ = await rest.value
        }
      }
      if let self, self.drawing == mine { self.sending = false }
    }
  }
  /// How many in a row the display didn't take.
  private var lost = 0

  /// A frame can hang when the link hiccups, and nothing else would be drawn while it's waited for: the screen
  /// freezes, buttons and all. So it gets a few seconds, and after three of those the connection starts over.
  private func deliver(_ view: FlexBox) async {
    guard let d = display, let s = session else { return }
    let arrived = try? await withCheckedThrowingContinuation { (c: CheckedContinuation<Bool, Error>) in
      let once = OnceBox(c)
      Task { @MainActor in
        do {
          try await d.send(view)
          once.resume(.success(true))
        } catch { once.resume(.failure(error)) }
      }
      Task {
        try? await Task.sleep(for: .seconds(4))
        once.resume(.success(false))
      }
    }
    guard session === s else { return }
    if arrived == true { lost = 0; return }
    lost += 1
    log.notice("The display didn't take a frame. In a row: \(self.lost)")
    // What it missed is drawn again, unless there's something newer.
    if pendingView == nil { pendingView = lastView }
    guard lost >= 3 else { return }
    lost = 0
    drop()
    status = .waitingForGlasses
    reconnectLater()
  }

  /// Counts connections, so a loop left over from the last one stops.
  private var drawing = 0

  // MARK: Full-screen moments

  enum Clip: String { case intro, done }
  private var playingClip = false

  /// Steps through a short full-screen animation (black is see-through), then lets the latest screen
  /// draw again. Frames are sent as images because the display's video player only takes web addresses.
  func play(_ clip: Clip) async {
    guard displayReady, !playingClip, let d = display else { return }
    playingClip = true
    var i = 0
    while displayReady, let frame = UIImage(named: "\(clip.rawValue)-\(i).jpg") {
      let began = ContinuousClock.now
      do {
        try await d.send(FlexBox(alignment: .center, crossAlignment: .center) { Image(image: frame, sizePreset: .fill) })
      } catch { break }
      // A slow link skips frames instead of dragging the moment out.
      let step = Self.smooth
      let took = ContinuousClock.now - began
      if took < step { try? await Task.sleep(for: step - took) }
      i += max(1, Int((took / step).rounded()))
    }
    guard display === d else { return }
    playingClip = false
    if let lastView { render(lastView) }
  }

  // MARK: Speech

  // The glasses listen for about a minute at a time. After that no words come, while the toolkit still says it's
  // listening (github.com/facebook/meta-wearables-dat-ios/issues/360). So it's started again before that.
  private var renewal: Task<Void, Never>?
  private var listeningSince = ContinuousClock.now
  private var heardAt = ContinuousClock.now
  /// Results since it started, to tell from the log whether any came.
  private var results = 0
  private var resultAt = ContinuousClock.now
  /// How many times in a row it went silent and was started again.
  private var silences = 0

  /// Which one this is, counting from the first.
  private var speeches = 0

  func startListening() {
    guard !takingPhoto else { return }
    if speech == nil, displayReady, let session { attachSpeech(session) }
    guard let speech, speech.state == .stopped else { return }
    speech.start()
  }

  /// Enough time to talk, for when they've just pressed Talk. Starting again takes a moment, so only when it's needed.
  /// `now` when it's in the middle of hearing something that isn't theirs, like Claude's own voice.
  func listenAfresh(now: Bool = false) {
    if now || ContinuousClock.now - listeningSince > .seconds(30) { restartSpeech() }
  }

  private func renewSpeechInTime() {
    listeningSince = .now
    resultAt = .now
    results = 0
    renewal?.cancel()
    renewal = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(300))
        guard let self, !Task.isCancelled else { return }
        let now = ContinuousClock.now
        // Even silence brings a result several times a second. When none come at all, nothing would be heard.
        // It waits longer each time, in case something else has the microphone.
        if now - self.resultAt > .seconds(min(30, 3 * pow(2, Double(self.silences)))) {
          self.silences += 1
          self.log.notice("No results for \(Self.seconds(since: self.resultAt), format: .fixed(precision: 1)) s")
          return self.restartSpeech()
        }
        guard now - self.listeningSince > .seconds(45) else { continue }
        // Between two sentences if there's a gap, so no words are lost.
        if now - self.heardAt > .seconds(1.5) || now - self.listeningSince > .seconds(56) { return self.restartSpeech() }
      }
    }
  }

  /// Only stops it. onSpeechStopped starts it again if the microphone is still wanted.
  private func restartSpeech() {
    guard let speech, speech.state == .started else { return }
    log.notice("Listening again. Results so far: \(self.results)")
    speech.stop()
  }

  func stopListening() {
    guard let speech, speech.state != .stopped else { return }
    speech.stop()
  }

  func microphoneAllowed() async -> Bool {
    guard let w = wearables else { return false }
    return (try? await w.checkPermissionStatus(.microphone)) == .granted
  }

  /// Opens the Meta AI app to ask, so it's only called after the wearer taps or presses something.
  func requestMicrophonePermission() async -> Bool {
    if await microphoneAllowed() { return true }
    guard let w = wearables else { return false }
    return (try? await w.requestPermission(.microphone)) == .granted
  }
  /// The microphone is really on, not just asked for.
  var isListening: Bool { speech?.state == .started }

  /// Whether it hears, and if not, what it's doing.
  var speechNow: HearingWatch.Speech {
    guard let speech, speech.state != .stopped else { return .off }
    guard speech.state == .started else { return .stuck }
    // Simulated glasses send nothing at all while nobody talks.
    if mock != nil { return .hears }
    // By then it would have been started again, if that still went on.
    if ContinuousClock.now - resultAt > .seconds(40) { return .stuck }
    return silences < 2 ? .hears : .silent
  }

  /// For when it hangs. Stopping and starting that one does nothing then.
  func replaceSpeech() {
    guard let session, session.state == .started, displayReady, !takingPhoto else { return }
    log.notice("New speech. Was: \(String(describing: self.speech?.state), privacy: .public)")
    renewal?.cancel()
    do { try session.removeSpeech() } catch {
      log.notice("Couldn't take speech off: \(String(describing: error), privacy: .public)")
      guard case DeviceSessionError.capabilityNotFound = error else { return }
    }
    speech = nil
    startListening()
  }

  // MARK: Microphone test

  /// Turns the speech recognition off, and waits until it is. Only one thing can have the microphone.
  func speechOff() async {
    guard let speech, speech.state != .stopped else { return }
    speech.stop()
    for _ in 0..<20 where speech.state != .stopped { try? await Task.sleep(for: .milliseconds(50)) }
  }

  func cameraSound(into log: SoundLog) throws -> CameraSound {
    guard let session else { throw LookError.notConnected }
    guard let camera = try session.addCamera(config: CameraSound.config) else { throw LookError.failed("The camera isn't available") }
    return CameraSound(camera, into: log)
  }

  // MARK: Camera (Look)

  enum LookError: LocalizedError {
    case notConnected, timedOut, failed(String)
    var errorDescription: String? {
      switch self {
      case .notConnected: "Glasses aren't connected"
      case .timedOut: "The photo took too long. Try again."
      case .failed(let m): m
      }
    }
  }

  /// Camera permission is asked only when the wearer turns Look on.
  func requestCameraPermission() async -> Bool {
    guard let w = wearables else { return false }
    if (try? await w.checkPermissionStatus(.camera)) == .granted { return true }
    return (try? await w.requestPermission(.camera)) == .granted
  }

  /// The camera and the microphone can't be on together, so listening waits.
  var takingPhoto: Bool { photos > 0 }
  /// A second press can begin one before the first is over.
  private var photos = 0

  /// Takes one photo with the glasses camera and closes the camera again.
  /// The photo stays on the phone until it's sent to Claude with the question.
  func capturePhoto() async throws -> Data {
    guard let s = session else { throw LookError.notConnected }
    let began = ContinuousClock.now
    photos += 1
    defer {
      photos -= 1
      if !takingPhoto {
        // Whatever was held back meanwhile.
        if let lastView { render(lastView, now: true) }
        onPhotoOver?()
      }
    }
    // Also when it's only just starting, like right after the photo before.
    await speechOff()
    let data = mock == nil ? try await still(from: s) : try await simulatedPhoto(from: s)
    log.notice("Photo after \(Self.seconds(since: began), format: .fixed(precision: 1)) s, \(data.count / 1024) KB")
    // Taking one can put the display away for a moment.
    for _ in 0..<30 where !displayReady && session != nil && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
    return data
  }

  static func seconds(since: ContinuousClock.Instant) -> Double { (ContinuousClock.now - since) / .seconds(1) }

  /// A still out of a small video stream. The toolkit's own way of taking a photo starts, then sends nothing when the
  /// glasses are on Bluetooth (github.com/meta/meta-wearables-dat-ios/issues/432). This one works there and on Wi-Fi.
  private func still(from s: DeviceSession) async throws -> Data {
    let camera: Camera
    do {
      // Not raw video: that stops while the iPhone is locked.
      guard let c = try s.addCamera(config: StreamConfiguration(videoCodec: .hvc1, resolution: .low, frameRate: 7)) else { throw LookError.failed("The camera isn't available") }
      camera = c
    } catch let e as LookError {
      throw e
    } catch {
      log.notice("No camera: \(String(describing: error), privacy: .public)")
      throw LookError.failed(error.localizedDescription)
    }
    let localBag = ListenerTokenBag()
    defer {
      localBag.clear()
      camera.stop()
    }
    let (photos, out) = AsyncThrowingStream<Data, Error>.makeStream()
    camera.stream.photoDataPublisher.listen { out.yield($0.data) }.store(in: localBag)
    camera.stream.errorPublisher.listen { [log] error in
      log.notice("Camera error: \(String(describing: error), privacy: .public)")
      out.finish(throwing: LookError.failed(Self.words(for: error)))
    }.store(in: localBag)
    camera.stream.statePublisher.listen { [weak self, log] state in
      log.notice("Camera: \(String(describing: state), privacy: .public)")
      if state == .streaming { Task { @MainActor in self?.press(camera, out) } }
    }.store(in: localBag)
    pressed = false
    camera.stream.start()
    let deadline = Task {
      try await Task.sleep(for: .seconds(20))
      out.finish(throwing: LookError.timedOut)
    }
    defer { deadline.cancel() }
    // It ends without a photo when they stop it.
    for try await data in photos { return data }
    throw CancellationError()
  }

  /// The video carries on after the photo, which mustn't take another.
  private var pressed = false
  private func press(_ camera: Camera, _ out: AsyncThrowingStream<Data, Error>.Continuation) {
    guard !pressed else { return }
    pressed = true
    Task { [log] in
      // It can say no for a moment while the link settles.
      for _ in 0..<6 {
        if camera.stream.capturePhoto(format: .jpeg) { return }
        try? await Task.sleep(for: .milliseconds(500))
      }
      log.notice("The camera didn't start on a photo")
      out.finish(throwing: LookError.failed("The camera didn't start. Try again."))
    }
  }

  private nonisolated static func words(for error: StreamError) -> String {
    switch error {
    case .hingesClosed: "Open your glasses to take a photo."
    case .thermalHot: "Your glasses are too warm for a photo. Try again in a few minutes."
    case .batteryLow, .peakPowerLimit: "Your glasses' battery is too low for a photo."
    case .permissionDenied: "The camera isn't allowed. Turn Look off and on again in the app's Settings."
    case .localNetworkPermissionDenied: "Allow Local Network for Claude in the iPhone's Settings, then try again."
    default: "The photo didn't come through. Try again."
    }
  }

  private func simulatedPhoto(from s: DeviceSession) async throws -> Data {
    guard let camera = try s.addCamera() else { throw LookError.failed("Camera unavailable") }
    defer { camera.stop() }
    let localBag = ListenerTokenBag()
    defer { localBag.clear() }
    return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
      let once = OnceBox(cont)
      camera.photo.photoDataPublisher.listen { data in once.resume(.success(data.imageData)) }.store(in: localBag)
      camera.photo.errorPublisher.listen { err in once.resume(.failure(LookError.failed(err.description))) }.store(in: localBag)
      camera.photo.statePublisher.listen { state in
        if state == .started { camera.photo.capturePhoto(resolution: .medium, quality: .high) }
      }.store(in: localBag)
      camera.photo.start()
      Task {
        try? await Task.sleep(for: .seconds(20))
        once.resume(.failure(LookError.timedOut))
      }
    }
  }
}

/// Resumes a continuation exactly once, from any thread.
final class OnceBox<T: Sendable>: @unchecked Sendable {
  private var cont: CheckedContinuation<T, Error>?
  private let lock = NSLock()
  init(_ c: CheckedContinuation<T, Error>) { cont = c }
  func resume(_ r: Result<T, Error>) {
    let c: CheckedContinuation<T, Error>? = lock.withLock { defer { cont = nil }; return cont }
    c?.resume(with: r)
  }
}
