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
    /// code-server/test/tunnel-for-swift.ts, and where it is.
    private func other(_ args: String...) throws -> (host: String, port: Int, process: Process) {
      let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../code-server").standardized
      let p = Process(), out = Pipe()
      p.executableURL = dir.appendingPathComponent("node_modules/.bin/tsx")
      p.arguments = ["test/tunnel-for-swift.ts"] + args
      p.currentDirectoryURL = dir
      p.standardOutput = out
      p.standardInput = Pipe()
      try p.run()
      let said = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
      return (String(try XCTUnwrap(said.first)), try XCTUnwrap(said.last.flatMap { Int($0) }), p)
    }

    func testEverythingGoesThroughItByAnotherName() async throws {
      let port = try XCTUnwrap(CodeServer.url().port), name = "my-mac.invalid", led = try other(name, String(port))
      defer { led.process.terminate() }
      let way = Tunnel(host: led.host, port: led.port)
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
      let another = try XCTUnwrap(CodeServerClient(url: "http://other.invalid:\(port)", token: CodeServer.token, through: way))
      let leads = await another.awake()
      XCTAssertFalse(leads)
    }

    func testANameThatLeadsToTheWrongPlaceDoesntMatter() async throws {
      let port = try XCTUnwrap(CodeServer.url().port), wrong = try other("wrong", String(port))
      defer { wrong.process.terminate() }
      let led = try other(wrong.host, String(port)), url = "http://\(wrong.host):\(port)"
      defer { led.process.terminate() }
      let straight = try XCTUnwrap(CodeServerClient(url: url, token: CodeServer.token))
      let mac = try XCTUnwrap(CodeServerClient(url: url, token: CodeServer.token, through: Tunnel(host: led.host, port: led.port)))
      let there = await straight.awake(), awake = await mac.awake(), works = await mac.works()
      XCTAssertFalse(there)
      XCTAssertTrue(awake)
      XCTAssertTrue(works)
      _ = try await mac.boards()
    }

    func testWithoutItTheNameStillDoes() async throws {
      let door = try other("door", String(try XCTUnwrap(CodeServer.url().port)))
      defer { door.process.terminate() }
      let clock = ContinuousClock()
      // One says no at once. The other one never says a word, and then Apple's networking doesn't go on to the name by itself.
      for way in [Tunnel(host: "127.0.0.1", port: 9), Tunnel(host: "192.0.2.1", port: 8786)] {
        let mac = try XCTUnwrap(CodeServerClient(url: "http://\(door.host):\(door.port)", token: CodeServer.token, through: way))
        let works = await mac.works(within: 3)
        XCTAssertFalse(works, "\(way): the app doesn't take a way that doesn't work")
        var awake = false
        let looked = await clock.measure { awake = await mac.awake() }
        XCTAssertTrue(awake, "\(way)")
        XCTAssertLessThan(looked, .seconds(3), "\(way)")
        let next = try await clock.measure { _ = try await mac.boards() }
        XCTAssertLessThan(next, .seconds(2), "\(way): what comes next goes by the name")
        // When nobody has looked, the first one may fail, and the second one doesn't.
        Ways.found(way, works: true)
        _ = try? await mac.send("GET", "/v1/projects", timeout: 2)
        let second = try await clock.measure { _ = try await mac.send("GET", "/v1/projects", timeout: 2) }
        XCTAssertLessThan(second, .seconds(2), "\(way)")
      }
    }
  #endif
}
