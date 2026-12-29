import Foundation
import XCTest

@testable import ClaudeKit

#if canImport(Glibc)
  import Glibc
#endif

final class RetryTests: XCTestCase {
  override func tearDown() { Retry.looking = false }

  private func waited(_ pause: UInt64, _ meanwhile: @escaping @Sendable () async -> Void = {}) async -> (took: Duration, whole: Bool) {
    let began = ContinuousClock.now
    async let other: Void = meanwhile()
    let whole = await Retry.wait(pause, soon: 150_000_000)
    let took = ContinuousClock.now - began
    await other
    return (took, whole)
  }

  func testALongPauseIsShortWhileTheyAreLooking() async {
    let away = await waited(600_000_000)
    XCTAssertGreaterThanOrEqual(away.took, .milliseconds(600))
    XCTAssertTrue(away.whole)
    Retry.looking = true
    let looking = await waited(60_000_000_000)
    XCTAssertGreaterThanOrEqual(looking.took, .milliseconds(150))
    XCTAssertLessThan(looking.took, .seconds(5))
    // So the next one doesn't get longer for a pause that never was.
    XCTAssertFalse(looking.whole)
    // A pause that's short anyway stays as it is.
    let short = await waited(20_000_000)
    XCTAssertLessThan(short.took, .milliseconds(150))
    XCTAssertTrue(short.whole)
  }

  func testOpeningTheAppCutsAPauseShort() async {
    let pause = await waited(60_000_000_000) {
      try? await Task.sleep(for: .milliseconds(300))
      Retry.looking = true
    }
    XCTAssertGreaterThanOrEqual(pause.took, .milliseconds(300))
    XCTAssertLessThan(pause.took, .seconds(5))
    XCTAssertFalse(pause.whole)
  }

  func testItEndsWhenItIsCancelled() async {
    let task = Task { await Retry.wait(60_000_000_000) }
    task.cancel()
    let began = ContinuousClock.now
    _ = await task.value
    XCTAssertLessThan(ContinuousClock.now - began, .seconds(5))
  }

  func testACheckGetsMoreTimeWhenItNeedsIt() async {
    let given = Given()
    let ask: @Sendable (Double) async -> Bool = { await given.add($0); return false }
    _ = await Retry.reaches(failed: false, ask)
    Retry.looking = true
    _ = await Retry.reaches(failed: false, ask)
    // The connection may be slow.
    _ = await Retry.reaches(failed: true, ask)
    let all = await given.all
    XCTAssertEqual(all, [20, 5, 10])
  }

  private actor Given {
    var all: [Double] = []
    func add(_ s: Double) { all.append(s) }
  }

  /// A Mac that's asleep doesn't refuse, it says nothing. That may not hold up the next try for a minute.
  func testAComputerThatSaysNothingIsGivenUpOnSoon() async throws {
    let (mute, port) = try XCTUnwrap(silentComputer())
    defer { close(mute) }
    let client = try XCTUnwrap(CodeServerClient(url: "http://127.0.0.1:\(port)", token: "test"))
    // The first check begins in a pocket, where it may take long. Opening the app starts it over.
    async let opened: Void = {
      try? await Task.sleep(for: .milliseconds(500))
      Retry.looking = true
    }()
    let began = ContinuousClock.now
    var first: CodeAlert?
    for await a in client.alerts() {
      first = a
      break
    }
    guard case .online(false)? = first else { return XCTFail("\(String(describing: first))") }
    XCTAssertLessThan(ContinuousClock.now - began, .seconds(15))
    await opened
  }
}

/// A port here that takes a connection and never answers. The system picks a free one. Not in the class above: on a Mac, `bind` means
/// something else there.
private func silentComputer() -> (socket: Int32, port: UInt16)? {
  #if canImport(Glibc)
    let mute = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
  #else
    let mute = socket(AF_INET, SOCK_STREAM, 0)
  #endif
  var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
  address.sin_family = sa_family_t(AF_INET)
  address.sin_addr.s_addr = inet_addr("127.0.0.1")
  let ready = withUnsafeMutablePointer(to: &address) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(mute, $0, size) == 0 && listen(mute, 8) == 0 && getsockname(mute, $0, &size) == 0 }
  }
  guard ready else { close(mute); return nil }
  return (mute, UInt16(bigEndian: address.sin_port))
}
