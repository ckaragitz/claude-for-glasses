import Foundation

/// A reminder or a timer. It's kept and set off on the phone, so it works without a signal.
public struct Reminder: Codable, Sendable, Equatable, Identifiable {
  public var id: String
  /// Empty for a plain timer.
  public var text: String
  public var at: Date
  public init(id: String = UUID().uuidString, text: String, at: Date) {
    self.id = id
    self.text = text
    self.at = at
  }

  public var title: String { text.isEmpty ? "Time's up" : text }

  /// "in 10 minutes", "at 5:00 PM", "tomorrow at 9:00 AM", "Friday at 3:00 PM".
  public func when(from now: Date = Date(), calendar: Calendar = .current) -> String {
    let left = at.timeIntervalSince(now)
    if left < 3600 {
      let m = max(1, Int((left / 60).rounded()))
      return left < 60 ? "in \(max(1, Int(left.rounded()))) seconds" : "in \(m) minute\(m == 1 ? "" : "s")"
    }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    f.dateFormat = "h:mm a"
    let time = f.string(from: at)
    if calendar.isDate(at, inSameDayAs: now) { return "at \(time)" }
    if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(at, inSameDayAs: t) { return "tomorrow at \(time)" }
    f.dateFormat = left < 6 * 86400 ? "EEEE" : "MMM d"
    return "\(f.string(from: at)) at \(time)"
  }

  /// What someone asked for, worked out on the phone. `at` is nil when they didn't say when.
  /// Nil when it isn't a reminder at all.
  public static func parse(_ said: String, now: Date = Date(), calendar: Calendar = .current) -> (text: String, at: Date?)? {
    let t = spokenNumbers(said.lowercased().replacingOccurrences(of: "’", with: "'")
      .replacingOccurrences(of: #"\b([ap])\.\s?m\b\.?"#, with: "$1m", options: .regularExpression)
      .replacingOccurrences(of: #"[,!?;“”"]"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #"\.(?=\s|$)"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespaces))
      .replacingOccurrences(of: #"^(please |can you |could you |would you )+"#, with: "", options: .regularExpression)

    if t.range(of: #"^((set|start) )?(a |an |my )?([\d.]+ (second|minute|hour)s?( and [\d.]+ (minute|second)s?)? )?timer\b"#, options: .regularExpression) != nil {
      guard let hit = duration(in: t) else { return ("", nil) }
      return ("", now.addingTimeInterval(hit.seconds))
    }
    guard let r = t.range(of: #"^(remind me|set a reminder|reminder)\b"#, options: .regularExpression) else { return nil }
    var rest = String(t[r.upperBound...])
    var at: Date?
    if let hit = duration(in: rest, needing: "in ") {
      at = now.addingTimeInterval(hit.seconds)
      rest.removeSubrange(hit.range)
    } else if let hit = clock(in: rest, now: now, calendar: calendar) {
      at = hit.at
      rest = hit.rest
    }
    rest = rest.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
      .replacingOccurrences(of: #"^(to|that|about|for) "#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #" (to|at|on|please)$"#, with: "", options: .regularExpression)
    return (original(rest, in: said), at)
  }

  // MARK: Pieces

  private static func duration(in t: String, needing lead: String = "") -> (seconds: Double, range: Range<String.Index>)? {
    let unit = "(seconds?|minutes?|hours?|days?|weeks?)"
    let pattern = "\\b\(lead)([\\d.]+) \(unit)( and ([\\d.]+) \(unit))?( and a half)?\\b"
    guard let re = try? NSRegularExpression(pattern: pattern),
          let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)), let whole = Range(m.range, in: t) else { return nil }
    func part(_ i: Int) -> String? { Range(m.range(at: i), in: t).map { String(t[$0]) } }
    func size(_ u: String?) -> Double {
      switch u?.prefix(2) { case "se": 1; case "mi": 60; case "ho": 3600; case "da": 86400; case "we": 604_800; default: 0 }
    }
    var s = (Double(part(1) ?? "") ?? 0) * size(part(2)) + (Double(part(4) ?? "") ?? 0) * size(part(5))
    if part(6) != nil { s += size(part(2)) / 2 }
    // A year is plenty, and a typo shouldn't make a reminder nobody ever sees.
    return s > 0 && s < 366 * 86400 ? (s, whole) : nil
  }

  private static func clock(in t: String, now: Date, calendar: Calendar) -> (at: Date, rest: String)? {
    var rest = t
    func take(_ pattern: String) -> [String]? {
      guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
            let whole = Range(m.range, in: rest) else { return nil }
      let parts = (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: rest).map { String(rest[$0]) } ?? "" }
      rest.removeSubrange(whole)
      return parts
    }
    let today = calendar.startOfDay(for: now)
    var day: Date?
    var part: String?
    if let d = take(#"\b(on |this |next )?(tomorrow|today|tonight|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#) {
      switch d[2] {
      case "today": day = today
      case "tonight": day = today; part = "tonight"
      case "tomorrow": day = calendar.date(byAdding: .day, value: 1, to: today)
      default:
        let want = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"].firstIndex(of: d[2])! + 1
        let ahead = (want - calendar.component(.weekday, from: now) + 7) % 7
        day = calendar.date(byAdding: .day, value: ahead == 0 ? 7 : ahead, to: today)
      }
    }
    if let p = take(#"\b(this |in the |at )?(morning|afternoon|evening|night)\b"#) { part = p[2] }

    var hour: Int?, minute = 0
    if let c = take(#"\b(at |by )?(noon|midday|midnight)\b"#) {
      hour = c[2] == "midnight" ? 24 : 12
    } else if let c = take(#"\b(at|by) (\d{1,2})(?:[: ](\d{2}))?(?: ?(am|pm))?( o'clock)?\b"#) ?? take(#"\b()(\d{1,2})(?::(\d{2}))?(?: ?(am|pm))( o'clock)?\b"#), let h = Int(c[2]), h < 24 {
      minute = Int(c[3]) ?? 0
      guard minute < 60 else { return nil }
      let evening = c[4] == "pm" || c[4].isEmpty && ["afternoon", "evening", "night", "tonight"].contains(part ?? "")
      var x = h
      if evening, h < 12 { x += 12 } else if c[4] == "am", h == 12 { x = 0 }
      // "At 5" with nothing else means the next 5 that a person would be up for.
      if c[4].isEmpty, part == nil, h >= 1, h <= 12 {
        if day == nil || day == today {
          let am = h % 12, options = [am, am + 12]
          x = options.first { calendar.date(byAdding: DateComponents(hour: $0, minute: minute), to: today)! > now } ?? h
          if day == nil, x == h, calendar.date(byAdding: DateComponents(hour: x, minute: minute), to: today)! <= now { x = h < 7 ? h + 12 : h }
        } else if h < 7 { x = h + 12 }
      }
      hour = x
    } else if let part {
      hour = ["morning": 9, "afternoon": 14, "evening": 18, "night": 20, "tonight": 20][part]
    } else if day != nil { hour = 9 }

    guard let hour else { return nil }
    let base = day ?? today
    guard var at = calendar.date(byAdding: DateComponents(hour: hour, minute: minute), to: base) else { return nil }
    if at <= now {
      guard day == nil || day == today, let later = calendar.date(byAdding: .day, value: 1, to: at) else { return nil }
      at = later
    }
    return (at, rest)
  }

  /// "twenty five minutes" → "25 minutes", "half an hour" → "30 minutes", "an hour" → "1 hour".
  static func spokenNumbers(_ t: String) -> String {
    let small = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
                 "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19]
    let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "ninety": 90, "sixty": 60]
    let units = ["second", "minute", "hour", "day", "week", "timer", "am", "pm", "a.m", "p.m", "o'clock"]
    var s = t.replacingOccurrences(of: #"\bhalf an hour\b"#, with: "30 minutes", options: .regularExpression)
      .replacingOccurrences(of: #"\b(three quarters of an hour)\b"#, with: "45 minutes", options: .regularExpression)
      .replacingOccurrences(of: #"\b(a )?quarter of an hour\b"#, with: "15 minutes", options: .regularExpression)
      .replacingOccurrences(of: #"\b(an|a) (hour|minute|day|week|second)\b"#, with: "1 $2", options: .regularExpression)
      .replacingOccurrences(of: #"\b(\d+)-(second|minute|hour)\b"#, with: "$1 $2", options: .regularExpression)
      .replacingOccurrences(of: #"\b(twenty|thirty|forty|fifty)-(\w+)"#, with: "$1 $2", options: .regularExpression)
    var out: [String] = [], words = s.components(separatedBy: " ")[...]
    while let w = words.popFirst() {
      // Only numbers that are clearly a time or a length, so "call one of the twins" stays as it is.
      let timely = out.last.map { ["at", "by", "in", "and", "for", "a"].contains($0) || Int($0) != nil } ?? true
      if let ten = tens[w] {
        if let next = words.first, let one = small[next], one < 10 { words.removeFirst(); out.append(String(ten + one)) } else { out.append(String(ten)) }
      } else if let n = small[w], timely || units.contains(where: { words.first?.hasPrefix($0) == true }) {
        out.append(String(n))
      } else { out.append(w) }
    }
    s = out.joined(separator: " ")
    return s
  }

  /// Their own capitals ("call Priya", not "call priya"), when the words are still theirs.
  private static func original(_ words: String, in said: String) -> String {
    guard let r = said.range(of: words, options: .caseInsensitive) else { return words }
    return String(said[r])
  }
}
