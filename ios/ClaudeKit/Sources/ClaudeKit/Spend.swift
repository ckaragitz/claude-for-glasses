import Foundation

/// What Claude costs, in dollars. Agents report their own cost. Chat and Assistant report tokens,
/// so those are an estimate from the list price.
public struct Spend: Codable, Sendable, Equatable {
  /// Dollars by day ("2026-12-22"), for the last two months.
  public private(set) var days: [String: Double] = [:]
  public init() {}

  /// Dollars per million tokens: input, output, cache read. The first name that fits wins.
  /// From platform.claude.com/docs/en/about-claude/pricing. A cent for each web search.
  static let prices: [(name: String, input: Double, output: Double, read: Double)] = [
    ("claude-haiku-5-5", 0.1, 0.5, 0.01), ("claude-sonnet-5-", 2, 10, 0.1), ("claude-sonnet-5", 2, 10, 0.2),
    ("claude-opus-5-", 4, 20, 0.2), ("claude-opus-", 5, 25, 0.5),
    ("claude-sonnet-", 3, 15, 0.3), ("claude-haiku-", 1, 5, 0.1), ("claude-fable-5-2", 8, 40, 0.2), ("claude-fable-", 10, 50, 1),
  ]
  static let search = 0.01

  static func cost(of usage: JSON?, model: String? = nil) -> Double {
    guard let u = usage else { return 0 }
    // When Claude hands a question to another model, both tries are listed here and the totals leave the first out.
    let tries = u["iterations"]?.array ?? []
    let handedOver = tries.contains { $0["type"]?.string == "fallback_message" }
    let tokens = handedOver ? tries.reduce(0) { $0 + Self.tokens($1, $1["model"]?.string ?? model) } : Self.tokens(u, model)
    return tokens + (u["server_tool_use"]?["web_search_requests"]?.double ?? 0) * search
  }

  private static func tokens(_ u: JSON, _ model: String?) -> Double {
    func n(_ j: JSON?, _ k: String) -> Double { j?[k]?.double ?? 0 }
    let p = prices.first { model?.hasPrefix($0.name) == true } ?? ("", 4, 20, 0.2)
    let hour = n(u["cache_creation"], "ephemeral_1h_input_tokens"), written = n(u, "cache_creation_input_tokens")
    return (n(u, "input_tokens") * p.input + n(u, "output_tokens") * p.output + n(u, "cache_read_input_tokens") * p.read
      + max(0, written - hour) * p.input * 1.25 + hour * p.input * 2) / 1_000_000
  }

  static func key(_ d: Date, _ cal: Calendar) -> String {
    let c = cal.dateComponents([.year, .month, .day], from: d)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }

  public mutating func add(_ dollars: Double, at now: Date = Date(), calendar: Calendar = .current) {
    guard dollars > 0 else { return }
    days[Self.key(now, calendar), default: 0] += dollars
    if days.count > 62 { for k in days.keys.sorted().dropLast(62) { days[k] = nil } }
  }

  public func today(_ now: Date = Date(), calendar: Calendar = .current) -> Double { days[Self.key(now, calendar)] ?? 0 }
  public func month(_ now: Date = Date(), calendar: Calendar = .current) -> Double {
    let m = String(Self.key(now, calendar).prefix(7))
    return days.filter { $0.key.hasPrefix(m) }.values.reduce(0, +)
  }

  /// "$5", or "$2.50".
  static func round(_ cents: Int) -> String { cents % 100 == 0 ? "$\(cents / 100)" : String(format: "$%.2f", Double(cents) / 100) }

  /// "$1.20", or "under 1¢".
  public static func dollars(_ d: Double) -> String {
    d <= 0 ? "$0" : d < 0.01 ? "under 1¢" : String(format: "$%.2f", d)
  }
}
