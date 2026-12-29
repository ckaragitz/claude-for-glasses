import XCTest

@testable import ClaudeKit

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// The way to their computer that needs no name.
final class TunnelTests: XCTestCase {
  func testOnlyAnAddressFromTailscaleCounts() {
    XCTAssertEqual(Tunnel("100.64.0.7:8786"), Tunnel(host: "100.64.0.7", port: 8786))
    XCTAssertEqual(Tunnel("[fd7a:115c:a1e0::7]:8786"), Tunnel(host: "fd7a:115c:a1e0::7", port: 8786))
    for bad in ["", "100.64.0.7", "100.64.0.7:0", "100.64.0.7:99999", "100.128.0.7:8786", "100.64.0.777:8786", "100.64.0:8786", "192.168.1.4:8786", "8.8.8.8:8786", "evil.example:8786", "[::1]:8786",
                "[fd7a:115c:a1e0::7%en0]:8786", "100.64.0.7.evil.example:8786", ":8786", "1e2.64.0.7:8786", "100.064.0.7:8786"] { XCTAssertNil(Tunnel(bad), bad) }
  }

  func testTheCodeOnTheComputerBringsIt() throws {
    let link = "claudeglasses://pair?url=https%3A%2F%2Fmac.example.ts.net%3A8443&token=0123456789abcdef0123&name=Mac"
    XCTAssertNil(try XCTUnwrap(PairingLink(URL(string: link)!)).tunnel, "an older helper has none")
    XCTAssertEqual(try XCTUnwrap(PairingLink(URL(string: link + "&tunnel=100.64.0.7%3A8786")!)).tunnel, "100.64.0.7:8786")
    XCTAssertNil(try XCTUnwrap(PairingLink(URL(string: link + "&tunnel=evil.example%3A8786")!)).tunnel, "any web page can open a link like this")
  }

  func testItBelongsToOneComputer() throws {
    var mac = CodeTarget(name: "Mac", backend: .server, serverURL: "https://mac.example.ts.net:8443", tunnel: "100.64.0.7:8786")
    XCTAssertTrue(mac.needsTailscale)
    for typed in ["https://mac.example.ts.net:844", "https://mac.example.ts.net:8443", "Mac.example.ts.net:8443/ "] {
      mac.serverURL = typed
      XCTAssertEqual(mac.tunnel, typed.hasSuffix("844") ? nil : "100.64.0.7:8786", "typed over and put back: \(typed)")
    }
    XCTAssertEqual(try JSONDecoder().decode(CodeTarget.self, from: JSONEncoder().encode(mac)), mac)
    mac.serverURL = "https://other.example.com"
    XCTAssertNil(mac.tunnel)
    XCTAssertFalse(mac.needsTailscale)
    // Saved before there were any.
    let old = #"{"id":"a","name":"Mac","backend":"server","repos":[],"serverURL":"https://mac.example.ts.net","pullRequests":true}"#
    XCTAssertNil(try JSONDecoder().decode(CodeTarget.self, from: Data(old.utf8)).tunnel)
  }

  func testItWorksOnlyForTheOneItKnows() async throws {
    let url = try CodeServer.url().absoluteString
    let known = try XCTUnwrap(CodeServerClient(url: url, token: CodeServer.token)), other = try XCTUnwrap(CodeServerClient(url: url, token: "wrong-token-000000000000"))
    let yes = await known.works(), no = await other.works()
    XCTAssertTrue(yes)
    XCTAssertFalse(no)
  }

  func testWhatComesNextGoesTheWayThatAnswered() {
    let one = Tunnel(host: "100.64.0.7", port: 1), other = Tunnel(host: "100.64.0.8", port: 1)
    XCTAssertEqual(Ways.now(one), one)
    Ways.found(one, works: false)
    XCTAssertEqual([Ways.now(one), Ways.now(other), Ways.now(nil)], [nil, other, nil])
    XCTAssertEqual(Ways.now(one, at: Date() + 61), one, "it may only have been slow")
    Ways.found(one, works: true)
    XCTAssertEqual(Ways.now(one), one)
  }

  // Only Apple's own networking knows ways like this, so the rest runs on a Mac.
  #if canImport(Network)
    /// The helper's own tunnel (code-server/src/tunnel.ts), to a port here.
    private func tunnel(to port: Int, called name: String) throws -> (Tunnel, Process) {
      let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../code-server").standardized
      let p = Process(), out = Pipe()
      p.executableURL = dir.appendingPathComponent("node_modules/.bin/tsx")
      p.arguments = ["test/tunnel-for-swift.ts", name, String(port)]
      p.currentDirectoryURL = dir
      p.standardOutput = out
      p.standardInput = Pipe()
      try p.run()
      let said = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
      return (Tunnel(host: "127.0.0.1", port: try XCTUnwrap(Int(said))), p)
    }

    func testEverythingGoesThroughItByAnotherName() async throws {
      let port = try XCTUnwrap(CodeServer.url().port), name = "my-mac.invalid", (way, process) = try tunnel(to: port, called: name)
      defer { process.terminate() }
      let straight = try XCTUnwrap(CodeServerClient(url: "http://\(name):\(port)", token: CodeServer.token))
      let there = await straight.awake()
      XCTAssertFalse(there, "nobody else knows that name")

      let mac = try XCTUnwrap(CodeServerClient(url: "http://\(name):\(port)", token: CodeServer.token, through: way))
      let awake = await mac.awake(), works = await mac.works()
      XCTAssertTrue(awake)
      XCTAssertTrue(works)
      let boards = try await mac.boards().boards
      XCTAssertFalse(boards.isEmpty)
      // And what comes bit by bit.
      let run = try await CodeServerEngine(client: mac, autoApprove: false).start("fix the date bug", project: nil)
      var feed = Feed()
      for await e in run.events {
        feed.apply(e)
        if case .approval(let a) = e { await run.decide(a.id, allow: true) }
        if case .done = e { break }
      }
      XCTAssertTrue(feed.text.contains("Fixed it"))
      await run.dismiss()

      // It leads to that one place only.
      let other = try XCTUnwrap(CodeServerClient(url: "http://other.invalid:\(port)", token: CodeServer.token, through: way))
      let led = await other.awake()
      XCTAssertFalse(led)
    }

    func testWithoutItTheNameStillDoes() async throws {
      // Nobody listens there anymore.
      let mac = try XCTUnwrap(CodeServerClient(url: try CodeServer.url().absoluteString, token: CodeServer.token, through: Tunnel(host: "127.0.0.1", port: 9)))
      let awake = await mac.awake(), works = await mac.works(within: 3)
      XCTAssertTrue(awake)
      XCTAssertFalse(works, "the app doesn't take a way that doesn't work")
      let boards = try await mac.boards().boards
      XCTAssertFalse(boards.isEmpty, "everything else goes on by the name too")
    }
  #endif
}
