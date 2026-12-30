import AVFAudio
import CallKit
import Network
import OSLog
import UIKit

/// Knows when the wearer is on a phone call, and nothing about it. The microphone stays off until it ends.
@MainActor
final class CallWatcher: NSObject, CXCallObserverDelegate {
  var onChange: ((_ onCall: Bool) -> Void)?
  private let observer = CXCallObserver()

  func start() { observer.setDelegate(self, queue: nil) }

  nonisolated func callObserver(_ observer: CXCallObserver, callChanged call: CXCall) {
    let on = observer.calls.contains { !$0.hasEnded }
    Task { @MainActor in self.onChange?(on) }
  }
}

/// Knows whether the iPhone has a connection, to answer a question once it's back.
@MainActor
final class SignalWatcher {
  private(set) var online = true
  var onBack: (() -> Void)?
  private let monitor = NWPathMonitor()

  func start() {
    monitor.pathUpdateHandler = { [weak self] path in
      let on = path.status == .satisfied
      Task { @MainActor in self?.changed(on) }
    }
    monitor.start(queue: .main)
  }

  private func changed(_ on: Bool) {
    let was = online
    online = on
    if on, !was { onBack?() }
  }
}

/// Asks iOS to stay awake until something that matters has been sent. The phone is usually locked in a pocket.
@MainActor
func finishing(_ work: @escaping @MainActor () async -> Void) {
  let hold = Hold()
  hold.begin()
  Task { @MainActor in
    await work()
    hold.end()
  }
}

@MainActor
private final class Hold {
  private var id = UIBackgroundTaskIdentifier.invalid
  func begin() {
    id = UIApplication.shared.beginBackgroundTask(withName: "Claude") { MainActor.assumeIsolated { self.end() } }
  }
  func end() {
    guard id != .invalid else { return }
    UIApplication.shared.endBackgroundTask(id)
    id = .invalid
  }
}

/// Keeps the app running while the phone is locked or another app is open. iOS pauses it otherwise, and then a press on
/// the glasses goes unanswered. Bluetooth alone doesn't prevent that, so this plays silence, mixed with whatever else is on.
@MainActor
final class StayAwake {
  private var player: AVAudioPlayer?
  private var wanted = false
  private var ending: Task<Void, Never>?
  /// It stops by itself after a while.
  var isEnding: Bool { ending != nil }
  private let log = Logger(subsystem: "ClaudeGlasses", category: "awake")

  init() {
    // A call stops it, and iOS doesn't start it again.
    NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
      guard let kind = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, kind == AVAudioSession.InterruptionType.ended.rawValue else { return }
      MainActor.assumeIsolated { self?.play() }
    }
    NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.player = nil
        self?.play()
      }
    }
  }

  /// iOS only lets this start while the app is open on the phone.
  func start() {
    ending?.cancel()
    ending = nil
    wanted = true
    play()
  }

  func stop() {
    ending?.cancel()
    ending = nil
    wanted = false
    guard let player else { return }
    player.stop()
    self.player = nil
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    log.notice("Letting the app sleep")
  }

  /// Folded or out of range: they may be back any minute, and by then it couldn't start again.
  /// While a job of theirs is `going` it stays on for longer, or nothing could tell them that it's done or needs an OK.
  func stopLater(after wait: Duration, while going: @escaping @MainActor () -> Bool) {
    guard wanted else { return }
    // It may not have been able to start yet, like while the phone was locked.
    play()
    ending?.cancel()
    ending = Task { [weak self] in
      try? await Task.sleep(for: wait)
      let latest = ContinuousClock.now + .seconds(4 * 3600)
      while !Task.isCancelled, going(), ContinuousClock.now < latest { try? await Task.sleep(for: .seconds(30)) }
      if !Task.isCancelled { self?.stop() }
    }
  }

  private func play() {
    guard wanted, player?.isPlaying != true else { return }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, options: .mixWithOthers)
      try session.setActive(true)
      let p = try player ?? AVAudioPlayer(data: Self.silence)
      p.numberOfLoops = -1
      player = p
      let on = p.play()
      log.notice("Staying awake: \(on)")
    } catch {
      log.notice("Can't stay awake: \(String(describing: error), privacy: .public)")
    }
  }

  /// One second of nothing, as a WAV file.
  private static let silence: Data = {
    let bytes: UInt32 = 16_000
    func le(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * UInt32($0))) } }
    var d = Data("RIFF".utf8)
    d.append(contentsOf: le(36 + bytes))
    d += Data("WAVEfmt ".utf8)
    d.append(contentsOf: le(16))
    d.append(contentsOf: [1, 0, 1, 0] as [UInt8])  // plain samples, one channel
    d.append(contentsOf: le(8000))
    d.append(contentsOf: le(16_000))
    d.append(contentsOf: [2, 0, 16, 0] as [UInt8])  // two bytes each
    d += Data("data".utf8)
    d.append(contentsOf: le(bytes))
    return d + Data(count: Int(bytes))
  }()
}

/// Nothing this app fetches should be left on disk by the web cache iOS shares between requests.
func emptyWebCache() { URLCache.shared.removeAllCachedResponses() }
