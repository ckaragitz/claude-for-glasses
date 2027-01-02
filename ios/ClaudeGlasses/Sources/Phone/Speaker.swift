import AVFAudio
import ClaudeKit
import Foundation
import Observation
import OSLog

/// Says things in the wearer's ear, in the voice they picked at ElevenLabs. The sound plays while it's still being made.
@MainActor
@Observable
final class Speaker {
  /// Something is being said, or about to be.
  private(set) var speaking = false
  /// How long it took to hear the last one, and where it came out.
  private(set) var last: (seconds: Double, output: String)?
  /// Why nothing was heard, until it works again.
  private(set) var problem: String?
  /// Only called for a problem that's new.
  @ObservationIgnored var onProblem: ((String) -> Void)?

  @ObservationIgnored private var queue: [String] = []
  @ObservationIgnored private var work: Task<Void, Never>?
  /// Which go this is. Whatever belongs to an earlier one has nothing more to say.
  @ObservationIgnored private var go = 0
  @ObservationIgnored private var anywhere = false
  @ObservationIgnored private var engine: AVAudioEngine?
  @ObservationIgnored private var node: AVAudioPlayerNode?
  /// When the sound that's there so far runs out.
  @ObservationIgnored private var endsAt = ContinuousClock.now
  @ObservationIgnored private var spoken: [(text: String, until: ContinuousClock.Instant)] = []
  /// What the microphone may still be hearing of Claude, to go back to that after Claude has said something that doesn't count.
  var trace: (spoken: [(text: String, until: ContinuousClock.Instant)], stoppedAt: ContinuousClock.Instant) {
    get { (spoken, stoppedAt) }
    set { (spoken, stoppedAt) = newValue }
  }
  private let log = Logger(subsystem: "ClaudeGlasses", category: "voice")

  private static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: ElevenLabs.rate, channels: 1, interleaved: false)!
  private static var session: AVAudioSession { .sharedInstance() }
  private static var outputs: [AVAudioSessionPortDescription] { session.currentRoute.outputs }
  /// What Claude says is for one person, so never through the phone's own speaker, a car or a TV. A Bluetooth or USB speaker
  /// can't be told from glasses or headphones here.
  private static var inEar: Bool { !outputs.isEmpty && outputs.allSatisfy { [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .headphones, .usbAudio].contains($0.portType) } }

  init() {
    let center = NotificationCenter.default
    // The glasses came off, so the sound would move to the phone.
    center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.moved() }
    }
    // iOS stops the engine when the sound changes over, like from music to a call. What's left can still be said.
    center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.resume() }
    }
    center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
      guard let kind = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, kind == AVAudioSession.InterruptionType.began.rawValue else { return }
      MainActor.assumeIsolated { self?.stop() }
    }
  }

  /// Says these after whatever is being said now. `anywhere` is for trying it out, also without the glasses.
  /// `next` when they go before what's still waiting to be said.
  func say(_ lines: [String], as voice: String, with client: ElevenLabs, anywhere: Bool = false, next: Bool = false) {
    guard !lines.isEmpty else { return }
    queue.insert(contentsOf: lines, at: next ? 0 : queue.count)
    guard work == nil else { return }
    self.anywhere = anywhere
    speaking = true
    go += 1
    let mine = go
    work = Task { await run(mine, voice, client) }
  }

  func stop() {
    guard speaking else { return }
    log.notice("Stopped talking")
    work?.cancel()
    finish()
  }

  /// What the microphone may still be hearing of Claude itself. Nil when it can only be people.
  var echo: String? {
    let recent = spoken.filter { ContinuousClock.now - $0.until < Self.lingers }
    return recent.isEmpty ? nil : recent.map(\.text).joined(separator: " ")
  }

  /// Since when they hear what it's saying now, or since when they heard what it said last.
  @ObservationIgnored private(set) var audible: ContinuousClock.Instant?

  /// Claude stopped talking a few seconds ago, so a new sentence isn't its own.
  var silentAgain: Bool { wasSilent(by: .now) }
  func wasSilent(by t: ContinuousClock.Instant) -> Bool { !speaking && t - stoppedAt > .seconds(3) }
  @ObservationIgnored private var stoppedAt = ContinuousClock.now

  /// They may have cut in halfway through what the microphone was hearing, and gone on for a while.
  private static let lingers = Duration.seconds(20)

  /// The microphone is done with what it heard. `soon` when it's starting over, and only what was said in the last two seconds may still come.
  func forgetEcho(soon: Bool = false) {
    guard !speaking else { return }
    if soon { for i in spoken.indices { spoken[i].until = spoken[i].until - (Self.lingers - .seconds(2)) } } else { spoken = [] }
  }

  private func run(_ mine: Int, _ voice: String, _ client: ElevenLabs) async {
    let asked = ContinuousClock.now
    var first = true
    do {
      try getReady()
      while !queue.isEmpty {
        // The first sentence goes alone, so it's heard soon. Later ones go together, which sounds more natural.
        var text = queue.removeFirst()
        while !first, let next = queue.first, text.count + next.count < 300 { text += " " + queue.removeFirst() }
        spoken = spoken.filter { ContinuousClock.now - $0.until < Self.lingers } + [(text, ContinuousClock.now + .seconds(60))]
        let sound = client.speak(text, voice: voice)
        if engine == nil { try start() }
        var waiting: [Float] = []
        for try await more in sound {
          guard mine == go else { return }
          waiting += more
          // A little in hand before it starts, so it doesn't stutter.
          if first, Double(waiting.count) < ElevenLabs.rate * 0.12 { continue }
          if first { started(asked); first = false }
          play(waiting)
          waiting = []
        }
        guard mine == go, !Task.isCancelled else { return }
        if first, !waiting.isEmpty { started(asked); first = false }
        play(waiting)
        if let i = spoken.indices.last { spoken[i].until = endsAt }
        // Not far ahead: what's never heard still costs. And more may come while the last of it is playing.
        let tail = Duration.seconds(0.3 + Self.session.outputLatency)
        while ContinuousClock.now < endsAt + (queue.isEmpty ? tail : .seconds(-3)) {
          try? await Task.sleep(for: .milliseconds(100))
          guard mine == go else { return }
        }
      }
    } catch {
      guard mine == go, !(error is CancellationError) else { return }
      failed((error as? SpeechError)?.description ?? (error as? Nowhere)?.description ?? "Can't play sound: \(error.localizedDescription)")
    }
    guard mine == go else { return }
    finish()
  }

  private func finish() {
    go += 1
    node?.stop()
    engine?.stop()
    node = nil
    engine = nil
    work = nil
    queue = []
    speaking = false
    stoppedAt = .now
    for i in spoken.indices { spoken[i].until = min(spoken[i].until, ContinuousClock.now) }
  }

  private func started(_ asked: ContinuousClock.Instant) {
    let took = GlassesController.seconds(since: asked) + Self.session.outputLatency
    last = (took, Self.outputs.first?.portName ?? "this iPhone")
    audible = .now + .seconds(Self.session.outputLatency)
    problem = nil
    log.notice("Talking after \(took, format: .fixed(precision: 2)) s, through \(Self.outputs.first?.portType.rawValue ?? "nothing", privacy: .public)")
  }

  private func failed(_ why: String) {
    log.notice("Couldn't talk: \(why, privacy: .public)")
    guard why != problem else { return }
    problem = why
    onProblem?(why)
  }

  // MARK: Sound

  private struct Nowhere: Error, CustomStringConvertible {
    var description: String { "Your glasses aren't connected for sound. Check them in the iPhone's Bluetooth settings." }
  }

  private func getReady() throws {
    // Just like the silence that keeps the app awake, so neither one stops the other. That's also why it's never turned off here.
    if Self.session.category != .playback || !Self.session.categoryOptions.contains(.mixWithOthers) { try Self.session.setCategory(.playback, options: .mixWithOthers) }
    try Self.session.setActive(true)
    guard anywhere || Self.inEar else { throw Nowhere() }
  }

  private func start() throws {
    let e = AVAudioEngine(), n = AVAudioPlayerNode()
    e.attach(n)
    e.connect(n, to: e.mainMixerNode, format: Self.format)
    e.prepare()
    try e.start()
    n.play()
    engine = e
    node = n
    endsAt = .now
  }

  private func play(_ samples: [Float]) {
    guard let node, !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(samples.count)),
          let to = buffer.floatChannelData?[0] else { return }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    for (i, s) in samples.enumerated() { to[i] = s }
    node.scheduleBuffer(buffer, completionHandler: nil)
    endsAt = max(endsAt, ContinuousClock.now) + .seconds(Double(samples.count) / ElevenLabs.rate)
  }

  private func moved() {
    if speaking, !anywhere, !Self.inEar { stop() }
  }

  private func resume() {
    guard speaking, let engine, !engine.isRunning else { return }
    guard anywhere || Self.inEar else { return stop() }
    do {
      try engine.start()
      node?.play()
      log.notice("The sound changed over, and went on")
    } catch { stop() }
  }
}
