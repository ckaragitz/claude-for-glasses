import AVFAudio
import ClaudeKit
import Foundation
import MWDATCamera
import MWDATCore
import OSLog

// The sound of the glasses' microphones. Their speech recognition only hands over words, and for a faster Talk the sound itself would help.
// So far it's only for the microphone test in Settings.

/// The whole app shares one sound session, so how it's set is decided here.
@MainActor
enum Sound {
  /// The call microphone is on. Claude's voice then goes the same way, and nothing may switch the session back underneath it.
  static var calling = false
  /// iOS is changing over to it, on another thread. That takes as long as the glasses need, and whatever sets the session meanwhile waits for it.
  static var changing = false

  /// For Claude's voice, and the silence that keeps the app awake. Both use this, so neither one stops the other.
  static func forPlaying() throws {
    let s = AVAudioSession.sharedInstance()
    if !calling, s.category != .playback || !s.categoryOptions.contains(.mixWithOthers) { try s.setCategory(.playback, options: .mixWithOthers) }
    try s.setActive(true)
  }
}

/// One way to get the sound, for as long as it's on.
@MainActor
protocol GlassesSound: AnyObject {
  /// It's the glasses that are heard, and not the iPhone.
  var isOn: Bool { get }
  /// What the iPhone calls it.
  var device: String? { get }
  var problem: String? { get }
  /// Doing it twice does no harm.
  func close()
}

/// The glasses as a headset on a call. The microphone is aimed at the wearer, and what they hear drops to the quality of a call.
@MainActor
final class CallMicrophone: GlassesSound {
  private let log: SoundLog
  /// Also the iPhone's own microphone, for simulated glasses.
  private let anywhere: Bool
  private var engine: AVAudioEngine?
  private var watching: [any NSObjectProtocol] = []
  /// Not before the change is done: an engine that starts in the middle of it can take the app down.
  private var changed = false
  private(set) var device: String?
  private(set) var problem: String?

  struct Failed: LocalizedError { let errorDescription: String? }

  static func allowed() async -> Bool { await AVAudioApplication.requestRecordPermission() }

  init(into log: SoundLog, anywhere: Bool) {
    self.log = log
    self.anywhere = anywhere
  }

  var isOn: Bool { anywhere || device != nil && AVAudioSession.sharedInstance().currentRoute.inputs.contains { $0.portType == .bluetoothHFP && $0.portName == device } }

  func open() async throws {
    Sound.calling = true
    // It takes a moment until the glasses have changed over, and the engine stops each time.
    for name in [AVAudioSession.routeChangeNotification, .AVAudioEngineConfigurationChange] {
      watching.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.listen() }
      })
    }
    Sound.changing = true
    do { device = try await Self.changeOver(anywhere: anywhere) } catch {
      Sound.changing = false
      if !Sound.calling { Self.changeBack() }
      throw error
    }
    Sound.changing = false
    // They stopped it meanwhile, and this changed over after all.
    guard Sound.calling else {
      Self.changeBack()
      throw CancellationError()
    }
    changed = true
    listen()
  }

  /// Not on the main thread, because it waits for the glasses. Gives the name of what it changed over to.
  private nonisolated static func changeOver(anywhere: Bool) async throws -> String? {
    let s = AVAudioSession.sharedInstance()
    let playing = s.currentRoute.outputs.first { $0.portType == .bluetoothA2DP }?.portName
    try s.setCategory(.playAndRecord, options: [.allowBluetoothHFP, .mixWithOthers])
    try s.setActive(true)
    // There may be earbuds or a car too.
    let headsets = (s.availableInputs ?? []).filter { $0.portType == .bluetoothHFP }
    guard let i = MicTest.glasses(among: headsets.map(\.portName), playing: playing) else {
      if anywhere { return nil }
      throw Failed(errorDescription: "The glasses aren't there as a headset. Check them in the iPhone's Bluetooth settings")
    }
    try s.setPreferredInput(headsets[i])
    return headsets[i].portName
  }

  private func listen() {
    guard Sound.calling, changed else { return }
    let on = isOn
    log.hears(on)
    if on { problem = nil } else if log.firstAt != nil { problem = "The glasses dropped out as a headset" }
    guard engine?.isRunning != true else { return }
    engine?.inputNode.removeTap(onBus: 0)
    let e = AVAudioEngine()
    let format = e.inputNode.outputFormat(forBus: 0)
    // Between two routes there's none. The next change brings it back here.
    guard format.sampleRate > 0, format.channelCount > 0 else { engine = nil; return }
    Self.tap(e.inputNode, into: log)
    do {
      e.prepare()
      try e.start()
      engine = e
    } catch {
      e.inputNode.removeTap(onBus: 0)
      engine = nil
      problem = Self.words(for: error)
    }
  }

  /// The sound comes in on a thread of its own, so this can't belong to the main one. No format, because one that's just been replaced isn't an error
  /// but a crash. Each piece says what it's in.
  private nonisolated static func tap(_ node: AVAudioInputNode, into log: SoundLog) {
    node.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in log.add(Samples.of(buffer), rate: buffer.format.sampleRate) }
  }

  func close() {
    for w in watching { NotificationCenter.default.removeObserver(w) }
    watching = []
    engine?.inputNode.removeTap(onBus: 0)
    engine?.stop()
    engine = nil
    guard Sound.calling else { return }
    Sound.calling = false
    // In the middle of changing over, the whole app would wait for that. `open` does it once that's done.
    if !Sound.changing { Self.changeBack() }
  }

  private static func changeBack() {
    try? AVAudioSession.sharedInstance().setPreferredInput(nil)
    // Never off, or the silence that keeps the app awake would end with it.
    try? Sound.forPlaying()
  }

  nonisolated static func words(for error: any Error) -> String {
    let code = (error as NSError).code
    if code == AVAudioSession.ErrorCode.cannotStartRecording.rawValue { return "iOS didn't let the app start the microphone from the lock screen" }
    return error is any LocalizedError ? error.localizedDescription : "It didn't start: \(error.localizedDescription) (\(code))"
  }
}

/// The sound that comes with the camera's video. There's no way to get it without.
@MainActor
final class CameraSound: GlassesSound {
  private let camera: Camera
  private let bag = ListenerTokenBag()
  let isOn = true
  let device: String? = nil
  private(set) var problem: String?

  /// Small and slow, because nobody looks at it. Not raw video: that stops while the iPhone is locked.
  static let config = StreamConfiguration(videoCodec: .hvc1, audioCodec: .pcm(sampleRate: .rate16000, numberOfChannels: 1), resolution: .low, frameRate: 7)

  init(_ camera: Camera, into log: SoundLog) {
    self.camera = camera
    camera.stream.audioFramePublisher.listen { frame in
      let sound = Samples.withRate(frame.pcmBuffer)
      log.add(sound.samples, rate: sound.rate)
    }.store(in: bag)
    camera.stream.errorPublisher.listen { [weak self] error in
      Task { @MainActor in self?.problem = "The camera stopped: \(String(describing: error))" }
    }.store(in: bag)
    camera.stream.start()
  }

  func close() {
    bag.clear()
    camera.stop()
  }
}

/// The first channel, whatever it comes in.
enum Samples {
  static func of(_ b: AVAudioPCMBuffer) -> [Float] {
    let n = Int(b.frameLength), step = b.stride
    if let f = b.floatChannelData { return (0..<n).map { f[0][$0 * step] } }
    if let i = b.int16ChannelData { return (0..<n).map { Float(i[0][$0 * step]) / 32768 } }
    return []
  }

  static func withRate(_ b: AVAudioPCMBuffer) -> (samples: [Float], rate: Double) { (of(b), b.format.sampleRate) }
}
