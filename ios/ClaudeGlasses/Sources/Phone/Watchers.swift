import CallKit
import Network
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

/// Nothing this app fetches should be left on disk by the web cache iOS shares between requests.
func emptyWebCache() { URLCache.shared.removeAllCachedResponses() }
