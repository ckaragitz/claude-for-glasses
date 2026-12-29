import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif
#if canImport(Network)
  import Network
#endif

/// The way to their computer that needs no name (code-server/src/tunnel.ts).
///
/// While the address for their Projects is open, the computer's Tailscale name also stands for a server on the internet, and the
/// iPhone remembers that one. So the app goes to the computer's own Tailscale address and is led to its helper from there. The
/// connection is still encrypted for the computer's name, so nothing on the way can read it or pose as it.
public struct Tunnel: Sendable, Hashable {
  public let host: String
  public let port: Int

  /// "100.64.0.7:8786" or "[fd7a:115c:a1e0::7]:8786". Only an address that Tailscale gives out counts, because this can come from a link.
  public init?(_ s: String) {
    guard let colon = s.lastIndex(of: ":"), let port = Int(s[s.index(after: colon)...]), (1...65535).contains(port) else { return nil }
    var host = String(s[..<colon])
    if host.hasPrefix("["), host.hasSuffix("]") {
      host = String(host.dropFirst().dropLast())
      guard host.lowercased().hasPrefix("fd7a:115c:a1e0:"), host.allSatisfy({ $0.isHexDigit || $0 == ":" }) else { return nil }
    } else {
      let parts = host.split(separator: ".", omittingEmptySubsequences: false).map { p in p.count <= 3 && (p.count == 1 || p.first != "0") && p.allSatisfy { $0.isASCII && $0.isNumber } ? Int(p) : nil }
      guard parts.count == 4, parts.allSatisfy({ ($0 ?? 256) < 256 }), parts[0] == 100, (64...127).contains(parts[1]!) else { return nil }
    }
    self.init(host: host, port: port)
  }

  init(host: String, port: Int) {
    self.host = host
    self.port = port
  }
}

/// Connections to their computer. Nothing is written to disk, as everywhere in this app.
enum Ways {
  /// `alone`: only through the tunnel, to find out whether it works.
  static func settings(_ tunnel: Tunnel?, alone: Bool = false) -> URLSessionConfiguration {
    let c = URLSessionConfiguration.ephemeral
    #if canImport(Network)
      if let tunnel, let port = NWEndpoint.Port(rawValue: UInt16(tunnel.port)) {
        var way = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: .init(tunnel.host), port: port))
        // The computer can get another address. Then its name may still do. Apple's networking goes on to that by itself only when
        // something there says no, and not when nothing answers. That's what `now` is for.
        way.allowFailover = !alone
        c.proxyConfigurations = [way]
      }
    #endif
    return c
  }

  private static let lock = NSLock()
  nonisolated(unsafe) private static var open: [Tunnel: URLSession] = [:]
  nonisolated(unsafe) private static var silent: [Tunnel: Date] = [:]

  /// The way to take right now. When the tunnel didn't answer the last time, that's by the computer's name. Only for a minute, because
  /// the tunnel may just have been slow, and the name can lead to the wrong place any time.
  static func now(_ tunnel: Tunnel?, at time: Date = Date()) -> Tunnel? {
    guard let tunnel, let since = lock.withLock({ silent[tunnel] }) else { return tunnel }
    return time.timeIntervalSince(since) < 60 ? nil : tunnel
  }
  static func found(_ tunnel: Tunnel, works: Bool) { lock.withLock { silent[tunnel] = works ? nil : Date() } }

  /// One for each, because it keeps its connections for the next request.
  static func quiet(_ tunnel: Tunnel?) -> URLSession {
    guard let tunnel else { return quietSession }
    return lock.withLock {
      if let s = open[tunnel] { return s }
      let s = URLSession(configuration: quietly(settings(tunnel)))
      open[tunnel] = s
      return s
    }
  }
}
