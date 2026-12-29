// Temporary: which way does Apple's networking really take? Removed before the merge.
import Foundation
import XCTest

@testable import ClaudeKit

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

#if canImport(Network)
  final class WaysExperiment: XCTestCase {
    func testWhichWayItTakes() async throws {
      let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../code-server").standardized
      let p = Process(), out = Pipe()
      p.executableURL = dir.appendingPathComponent("node_modules/.bin/tsx")
      p.arguments = ["test/ways-experiment.ts"]
      p.currentDirectoryURL = dir
      p.standardOutput = out
      p.standardInput = Pipe()
      try p.run()
      defer { p.terminate() }
      let said = try JSON.parse(out.fileHandleForReading.availableData)
      print("WAYS \(said)")
      func n(_ k: String) -> Int { said[k]?.int ?? 0 }
      let ip = said["ip"]?.string ?? "", host = said["host"]?.string ?? "", port = n("port")
      let ways: [(String, Tunnel)] = [
        ("good", Tunnel(host: "127.0.0.1", port: n("good"))), ("good-by-ip", Tunnel(host: ip, port: n("good"))),
        ("refused", Tunnel(host: "127.0.0.1", port: 9)), ("refused-by-ip", Tunnel(host: ip, port: 9)),
        ("hang", Tunnel(host: ip, port: n("hang"))), ("deny", Tunnel(host: ip, port: n("deny"))),
        ("192.0.2.1", Tunnel(host: "192.0.2.1", port: 8786)), ("100.64.0.7", Tunnel(host: "100.64.0.7", port: 8786)),
        ("10.255.255.1", Tunnel(host: "10.255.255.1", port: 8786)),
      ]
      for name in ["127.0.0.1", "localhost", ip, host, "my-mac.invalid"] {
        guard let url = URL(string: "http://\(name):\(port)/") else { continue }
        for (called, way) in ways {
          for alone in [true, false] {
            let s = URLSession(configuration: Ways.settings(way, alone: alone))
            var line = "WAYS \(name) through \(called) \(alone ? "alone" : "failover"):"
            for _ in 0..<2 {
              var req = URLRequest(url: url)
              req.timeoutInterval = 4
              let began = ContinuousClock.now
              do {
                let (d, r) = try await s.data(for: req)
                line += " \(String(decoding: d, as: UTF8.self).prefix(12)) \((r as? HTTPURLResponse)?.statusCode ?? 0)"
              } catch { line += " error \((error as? URLError)?.code.rawValue ?? 0)" }
              line += " \(ContinuousClock.now - began);"
            }
            s.invalidateAndCancel()
            print(line)
          }
        }
      }
    }
  }
#endif
