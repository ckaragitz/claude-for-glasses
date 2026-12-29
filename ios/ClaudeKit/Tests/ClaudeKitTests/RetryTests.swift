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

  /// A Mac that's asleep doesn't refuse, it says nothing. That may not hold up the next try for a minute.
  func testAComputerThatSaysNothingIsGivenUpOnSoon() async throws {
    #if canImport(Glibc)
      let mute = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
    #else
      let mute = socket(AF_INET, SOCK_STREAM, 0)
    #endif
    defer { close(mute) }
    var address = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    // It takes the connection and never answers. The system picks a free port.
    let port: UInt16? = withUnsafeMutablePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(mute, $0, size) == 0 && listen(mute, 8) == 0 && getsockname(mute, $0, &size) == 0
      } ? UInt16(bigEndian: $0.pointee.sin_port) : nil
    }
    let client = try XCTUnwrap(CodeServerClient(url: "http://127.0.0.1:\(try XCTUnwrap(port))", token: "test"))
    XCTAssertGreaterThanOrEqual(Retry.patience, 15)
    Retry.looking = true
    let began = ContinuousClock.now
    var first: CodeAlert?
    for await a in client.alerts() {
      first = a
      break
    }
    guard case .online(false)? = first else { return XCTFail("\(String(describing: first))") }
    XCTAssertLessThan(ContinuousClock.now - began, .seconds(15))
  }
}
