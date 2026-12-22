import Foundation

/// What Claude costs, in dollars. Agents report their own cost. Chat and Assistant report tokens,
/// so those are an estimate from the list price.
public struct Spend: Codable, Sendable, Equatable {
  /// Dollars by day ("2026-12-22"), for the last two months.
  public private(set) var days: [String: Double] = [:]
  public init() {}

  /// Dollars per million tokens for the default model, and a dollar cent for each web search.
  static let input = 4.0, output = 20.0, cacheRead = 0.2, cacheWrite = 5.0, search = 0.01

  static func cost(of usage: JSON?) -> Double {
    guard let u = usage else { return 0 }
    func n(_ k: String) -> Double { u[k]?.double ?? 0 }
    return (n("input_tokens") * input + n("output_tokens") * output + n("cache_read_input_tokens") * cacheRead
      + n("cache_creation_input_tokens") * cacheWrite) / 1_000_000 + (u["server_tool_use"]?["web_search_requests"]?.double ?? 0) * search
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
