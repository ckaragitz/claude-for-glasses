import Foundation

/// A reminder or a timer. It's kept and set off on the phone, so it works without a signal.
public struct Reminder: Codable, Sendable, Equatable, Identifiable {
  public enum Repeat: Codable, Sendable, Equatable {
    case daily, weekdays
    /// 1 is Sunday, as in Calendar.
    case weekly(Int)
  }
  public var id: String
  /// Empty for a plain timer.
  public var text: String
  public var at: Date
  public var every: Repeat?
  /// A timer, even one with a name ("pasta").
  public var timer: Bool?
  public init(id: String = UUID().uuidString, text: String, at: Date, every: Repeat? = nil, timer: Bool = false) {
    self.id = id
    self.text = text
    self.at = at
    self.every = every
    self.timer = timer
  }

  public var isTimer: Bool { timer == true || text.isEmpty }
  public var title: String { text.isEmpty ? "Time's up" : isTimer ? "\(text.prefix(1).uppercased() + text.dropFirst()): time's up" : text }

  /// The one after this, for one that repeats.
  public func next(after now: Date = Date(), calendar: Calendar = .current) -> Date? {
    guard let every else { return nil }
    var d = at
    repeat {
      guard let n = calendar.date(byAdding: .day, value: 1, to: d) else { return nil }
      d = n
    } while d <= now || !Self.falls(d, every, calendar)
    return d
  }

  static func falls(_ d: Date, _ every: Repeat, _ calendar: Calendar) -> Bool {
    let day = calendar.component(.weekday, from: d)
    return switch every { case .daily: true; case .weekdays: (2...6).contains(day); case .weekly(let w): day == w }
  }

  /// "in 10 minutes", "at 5:00 PM", "tomorrow at 9:00 AM", "Friday at 3:00 PM".
  public func when(from now: Date = Date(), calendar: Calendar = .current) -> String {
    if let every {
      let f = DateFormatter()
      f.locale = Locale(identifier: "en_US_POSIX")
      f.calendar = calendar
      f.timeZone = calendar.timeZone
      f.dateFormat = "h:mm a"
      let time = f.string(from: at)
      switch every {
      case .daily: return "every day at \(time)"
      case .weekdays: return "every weekday at \(time)"
      case .weekly(let d): return "every \(f.weekdaySymbols[d - 1]) at \(time)"
      }
    }
    let left = at.timeIntervalSince(now)
    if left < 3600 {
      let m = max(1, Int((left / 60).rounded()))
      return left < 1.5 ? "in 1 second" : left < 59.5 ? "in \(Int(left.rounded())) seconds" : "in \(m) minute\(m == 1 ? "" : "s")"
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

  public struct Parsed: Sendable, Equatable {
    public var text: String
    public var at: Date?
    public var every: Repeat? = nil
    public var timer = false
  }

  /// What someone asked for, worked out on the phone. `at` is nil when they didn't say when.
  /// Nil when it isn't a reminder at all.
  public static func parse(_ said: String, now: Date = Date(), calendar: Calendar = .current) -> Parsed? {
    var t = spokenNumbers(said.lowercased().replacingOccurrences(of: "’", with: "'")
      .replacingOccurrences(of: #"\b([ap])\.\s?m\b\.?"#, with: "$1m", options: .regularExpression)
      .replacingOccurrences(of: #"[,!?;“”"]"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #"\.(?=\s|$)"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespaces))
      .replacingOccurrences(of: #"^(um |uh |okay |ok |so |hey |please |can you |could you |would you |will you |well |actually |yeah |yes |and |now |i need you to |i want you to )+"#, with: "", options: .regularExpression)

    // "In twenty minutes, remind me to call Sam"
    t = t.replacingOccurrences(of: #"^((?:in|at|on|tomorrow|tonight|today|next|this) ?[^?]{0,30}?) remind me\b(?! (what|who|how|where|why|which))"#, with: "remind me $1", options: .regularExpression)
      .replacingOccurrences(of: #"^(?:set|create|make|add|give me|i need) (?:a |an |my |the )?(reminder|alarm)\b"#, with: "set a $1", options: .regularExpression)
      .replacingOccurrences(of: #"^(?:give me|put on) (?=.*\btimer\b)"#, with: "set ", options: .regularExpression)
    if t.range(of: #"^((set|start) )?(a |an |my |the |another )?([\d.]+ (second|minute|hour)s?( (and )?[\d.]+ (minute|second)s?)? )?timer\b|^(set|start) (a |an |my |the )?(\w+ ){0,2}timer\b"#, options: .regularExpression) != nil {
      // "Set a pasta timer": its name, unless it's how long.
      let name = t.firstMatch(of: /^(?:set|start) (?:a |an |my |the )((?:[a-z]+ ){1,2})timer\b/).map { String($0.1).trimmingCharacters(in: .whitespaces) }
        ?? t.firstMatch(of: /\btimer .*?\bfor (?:the |my )([a-z]+(?: [a-z]+)?)$/).map { String($0.1) }
      let called = name.flatMap { n in ["new", "another", "quick", "minute", "hour", "second"].contains(n) || n.contains("minute") || n.contains("hour") ? nil : n } ?? ""
      guard let hit = duration(in: t) else { return Parsed(text: called, at: nil, timer: true) }
      return Parsed(text: called, at: now.addingTimeInterval(hit.seconds), timer: true)
    }
    // "Remind me what Sam said" is a question. "Remind me when I get home" isn't, though it can't be timed.
    guard let r = t.range(of: #"^(remind me|set a reminder|reminder|set an? alarm|wake me up|wake me)\b(?! (what|who|how|when(?! (i|we) (get|arrive|leave|reach|see|finish|go|pass|start|wake|land)\b)|where|why|which|of|whether|if)\b)"#, options: .regularExpression) else { return nil }
    var rest = String(t[r.upperBound...])
    // Alarms are for mornings unless they say otherwise.
    if t[r].contains("wake") || t[r].contains("alarm"), rest.range(of: #"(\b|\d)[ap]m\b|noon|midnight|tonight|afternoon|evening|night|morning|^ in "#, options: .regularExpression) == nil { rest += " in the morning" }
    // "Every day at 8", "every weekday", "every Monday"
    var every: Repeat?
    let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    if let e = rest.range(of: #"\b(every ?day|daily|each day|every (single )?day|every (morning|afternoon|evening|night)|(every |on )?week ?days?|every (mon|tues|wednes|thurs|fri|satur|sun)day|(on )?(mon|tues|wednes|thurs|fri|satur|sun)days)\b"#, options: .regularExpression) {
      let said = String(rest[e])
      every = said.contains("week") ? .weekdays : names.firstIndex { said.contains($0) }.map { .weekly($0 + 1) } ?? .daily
      let part = ["morning", "afternoon", "evening", "night"].first { said.contains($0) }
      rest.replaceSubrange(e, with: part.map { "in the \($0)" } ?? "")
    }
    // "At 5, no wait, 6" means 6.
    let when = #"(\d{1,2}(:\d{2})?( ?[ap]m| minutes?| hours?)?|tomorrow|today|tonight|(mon|tues|wednes|thurs|fri|satur|sun)day)"#
    rest = rest.replacingOccurrences(of: when + #" (no wait|wait no|wait|no|i mean|sorry|actually|make that)( no)? (at |in )?(?="# + when + ")", with: "", options: .regularExpression)
    // Two days a week can't be kept as one, so ask again instead of dropping the second.
    if every != nil, rest.range(of: #"^ +(and|or) (every |on )?(mon|tues|wednes|thurs|fri|satur|sun)day"#, options: .regularExpression) != nil { return Parsed(text: "every " + rest.trimmingCharacters(in: .whitespaces), at: nil) }
    // "5 PM Pacific"
    var calendar = calendar
    let zones = ["pacific": "America/Los_Angeles", "mountain": "America/Denver", "central": "America/Chicago", "eastern": "America/New_York", "london": "Europe/London"]
    for (word, id) in zones {
      if let z = rest.range(of: "(?<=\\d|[ap]m|noon) \(word)( standard| daylight)?( time)?\\b", options: .regularExpression), let zone = TimeZone(identifier: id) {
        rest.removeSubrange(z)
        calendar.timeZone = zone
      }
    }
    let sure = rest.range(of: #"(\b|\d)[ap]m\b|noon|midnight|morning|afternoon|evening|night"#, options: .regularExpression) != nil
    var at: Date?
    rest = rest.replacingOccurrences(of: #"^ for (?=\d|noon)"#, with: " at ", options: .regularExpression)
    if let hit = duration(in: rest, needing: "in ") ?? duration(in: rest, after: " from now") {
      at = now.addingTimeInterval(hit.seconds)
      rest.removeSubrange(hit.range)
      // "In two days at nine"
      if hit.seconds >= 86400, let day = clock(in: rest, now: calendar.startOfDay(for: at!), calendar: calendar) { at = day.at; rest = day.rest }
    } else if let hit = clock(in: rest, now: now, calendar: calendar) {
      at = hit.at
      rest = hit.rest
    }
    rest = rest.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
      .replacingOccurrences(of: #"^(for )?(to|that|about|for) "#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #" (to|at|on|please)$"#, with: "", options: .regularExpression)
    // The first one that falls on a day it should. Without a time, nine in the morning.
    if let e = every {
      // "Every day at 8" is 8 in the morning, whenever they say it.
      if !sure, let t = at, (19...23).contains(calendar.component(.hour, from: t)), let am = calendar.date(byAdding: .hour, value: -12, to: t) { at = am > now ? am : calendar.date(byAdding: .day, value: 1, to: am) }
      var first = at ?? calendar.nextDate(after: now, matching: DateComponents(hour: 9, minute: 0), matchingPolicy: .nextTime)
      while let f = first, !falls(f, e, calendar) { first = calendar.date(byAdding: .day, value: 1, to: f) }
      at = first
    }
    // An alarm with no name isn't a timer: "cancel the alarm" has to find it.
    if rest.isEmpty, at != nil { rest = t[r].contains("wake") || t[r].contains("alarm") ? "Alarm" : "Reminder" }
    return Parsed(text: original(rest, in: said), at: at, every: every)
  }

  /// A day or time in someone's own words ("Friday", "October 14"), at nine if they gave no time. Nil when it isn't clear.
  public static func date(in words: String, now: Date = Date(), calendar: Calendar = .current) -> Date? {
    let t = spokenNumbers(words.lowercased().replacingOccurrences(of: #"[,.]"#, with: " ", options: .regularExpression)
      .replacingOccurrences(of: #"\b20\d\d\b"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces))
    // "Friday, October 14": the date says it, the day only repeats it.
    let bare = t.replacingOccurrences(of: #"^(mon|tues|wednes|thurs|fri|satur|sun)day (?=[a-z]+ \d)"#, with: "", options: .regularExpression)
    return clock(in: bare.replacingOccurrences(of: #"\b(by |before )?(the )?end of (the )?day\b"#, with: "at 5 pm", options: .regularExpression), now: now, calendar: calendar)?.at
  }

  // MARK: Pieces

  private static func duration(in t: String, needing lead: String = "", after tail: String = "") -> (seconds: Double, range: Range<String.Index>)? {
    let unit = "(seconds?|minutes?|hours?|days?|weeks?)"
    let pattern = "\\b\(lead)([\\d.]+) \(unit)( (?:and )?([\\d.]+) \(unit))?( and a half)?\\b\(tail)"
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
    // By the clock on the wall. Adding hours to midnight is an hour off on the days the clocks change.
    func wall(_ hour: Int, _ minute: Int, _ day: Date) -> Date? {
      let d = hour >= 24 ? calendar.date(byAdding: .day, value: 1, to: day) ?? day : day
      return calendar.date(bySettingHour: hour % 24, minute: minute, second: 0, of: d)
    }
    var day: Date?
    var part: String?
    // "January 5th", "the 28th"
    let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    let dated = take("\\b(?:on )?(\(months.joined(separator: "|"))) (?:the )?(\\d{1,2})(?:st|nd|rd|th)?\\b(?!:)") ?? take(#"\bon the()\s(\d{1,2})(?:st|nd|rd|th)\b"#)
    if let dated, let n = Int(dated[2]) {
      var want = DateComponents(day: n)
      if let m = months.firstIndex(of: dated[1]) { want.month = m + 1 }
      day = calendar.nextDate(after: today.addingTimeInterval(-1), matching: want, matchingPolicy: .strict)
    } else if take(#"\b(on )?(the )?day after tomorrow\b"#) != nil {
      day = calendar.date(byAdding: .day, value: 2, to: today)
    } else if let d = take(#"\b(1 week from )(monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|today)\b"#) ?? take(#"(?<!\bthe )(?<!\ba )\b(on |by |before |this |next )?(tomorrow|today|tonight|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#) {
      switch d[2] {
      case "today": day = today
      case "tonight": day = today; part = "tonight"
      case "tomorrow": day = calendar.date(byAdding: .day, value: 1, to: today)
      default:
        let want = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"].firstIndex(of: d[2])! + 1
        let ahead = (want - calendar.component(.weekday, from: now) + 7) % 7
        day = calendar.date(byAdding: .day, value: ahead == 0 ? 7 : ahead, to: today)
      }
      // "Next Friday" is next week's, not this week's.
      if d[1] == "next ", let d = day, let week = calendar.date(byAdding: .day, value: (9 - calendar.component(.weekday, from: today)) % 7, to: today),
         d < (week == today ? calendar.date(byAdding: .day, value: 7, to: week)! : week) { day = calendar.date(byAdding: .day, value: 7, to: d) }
      if d[1] == "1 week from ", let d = day { day = calendar.date(byAdding: .day, value: 7, to: d) }
    }
    if let p = take(#"(?<!\bthe )(?<!good )\b(this |in the |at )?(morning|afternoon|evening|night)\b"#) { part = p[2] }

    var hour: Int?, minute = 0
    if let c = take(#"\b(at |by )?(noon|midday|midnight)\b"#) {
      hour = c[2] == "midnight" ? 24 : 12
    } else if let c = take(#"\b(at|by) (\d{1,2})(?:[: ](\d{2}))?(?: ?(am|pm))?( o'clock)?\b"#) ?? take(#"\b()(\d{1,2})(?::(\d{2}))?(?: ?(am|pm))( o'clock)?\b"#) ?? take(#"\b()(\d{1,2}):(\d{2})()()\b"#), let h = Int(c[2]), h < 24 {
      minute = Int(c[3]) ?? 0
      guard minute < 60 else { return nil }
      let evening = c[4] == "pm" || c[4].isEmpty && ["afternoon", "evening", "night", "tonight"].contains(part ?? "")
      var x = h
      if evening, h < 12 { x += 12 } else if c[4] == "am", h == 12 { x = 0 }
      // "At 5" with nothing else means the next 5 that a person would be up for.
      if c[4].isEmpty, part == nil, h >= 1, h <= 12 {
        if day == nil || day == today {
          let am = h % 12, options = [am, am + 12]
          x = options.first { wall($0, minute, today)! > now } ?? h
          if x == h, wall(x, minute, today)! <= now { x = h < 7 ? h + 12 : h }
        } else if h < 7 { x = h + 12 }
      }
      if c[4].isEmpty, h == 12, part == "night" || part == "tonight" { x = 24 }
      // "At 1 tonight" is after midnight.
      if c[4].isEmpty, h < 5, part == "night" || part == "tonight" {
        x = h
        day = calendar.date(byAdding: .day, value: 1, to: day ?? today)
      }
      hour = x
    } else if let part {
      hour = ["morning": 9, "afternoon": 14, "evening": 18, "night": 20, "tonight": 20][part]
      // "Tonight" said at nine: they'll have to say when.
      if part == "tonight" || part == "night", day == nil || day == today, let h = hour, let at = wall(h, 0, today), at <= now { return nil }
    } else if day != nil { hour = 9 }

    guard let hour else { return nil }
    let base = day ?? today
    guard var at = wall(hour, minute, base) else { return nil }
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
    var s = t
    let hours = "one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve"
    func hour(_ w: String) -> Int { Int(w) ?? small[w] ?? 12 }
    // "Half past five", "quarter to six", "five oh five", "530"
    for (pattern, make) in [
      ("\\bhalf past (\\d{1,2}|\(hours))\\b", { "\(hour($0)):30" }),
      ("\\b(?:a )?quarter past (\\d{1,2}|\(hours))\\b", { "\(hour($0)):15" }),
      ("\\b(?:a )?quarter (?:to|of|till?|before) (\\d{1,2}|\(hours))\\b", { "\((hour($0) + 10) % 12 + 1):45" }),
    ] as [(String, (String) -> String)] {
      while let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
            let whole = Range(m.range, in: s), let w = Range(m.range(at: 1), in: s) { s.replaceSubrange(whole, with: make(String(s[w]))) }
    }
    // "Ten to five", "twenty past five"
    let mins = ["five": 5, "ten": 10, "twenty five": 25, "twenty-five": 25, "twenty": 20]
    if let re = try? NSRegularExpression(pattern: "\\b(at|by) (twenty[ -]five|five|ten|twenty|5|10|20|25)( minutes)? (to|till|til|before|of|past|after) (\\d{1,2}|\(hours))\\b(?! ?(minutes?|hours?|people|of|or))"),
       let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let whole = Range(m.range, in: s) {
      func p(_ i: Int) -> String { Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
      let n = mins[p(2)] ?? Int(p(2)) ?? 0, h = hour(p(5))
      let time = ["past", "after"].contains(p(4)) ? "\(h):\(n < 10 ? "0" : "")\(n)" : "\((h + 10) % 12 + 1):\(60 - n)"
      s.replaceSubrange(whole, with: "\(p(1)) \(time)")
    }
    for (w, n) in small where n < 10 { s = s.replacingOccurrences(of: "\\b(at|by) (\\w+) (oh|o) \(w)\\b", with: "$1 $2 0\(n)", options: .regularExpression) }
    s = s.replacingOccurrences(of: #"\b(at|by) (\d{1,2})([0-5]\d)\b"#, with: "$1 $2:$3", options: .regularExpression)
      .replacingOccurrences(of: #"\b(in|for) (about|around|like|maybe|roughly) (?=(\d+|an?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|half)\b)"#, with: "$1 ", options: .regularExpression)
      .replacingOccurrences(of: #"\b(an|one|two|three|\d+) (hours?) (?:and )?(fifteen|twenty|thirty|forty five|forty|15|20|30|40|45)\b(?! ?(min|sec|hour))"#, with: "$1 $2 and $3 minutes", options: .regularExpression)
      .replacingOccurrences(of: #"\b([a-z]+)-(second|minute|hour)\b"#, with: "$1 $2", options: .regularExpression)
      .replacingOccurrences(of: #"\b(around|about) (?=(\d|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|noon))"#, with: "at ", options: .regularExpression)
      .replacingOccurrences(of: #"\ba couple( of)? (?=(minute|hour|day|week))"#, with: "2 ", options: .regularExpression)
      .replacingOccurrences(of: #"\ba few (?=(minute|hour|day|week))"#, with: "3 ", options: .regularExpression)
      .replacingOccurrences(of: #"\b(one|two|three|four|five|six) and a half (minute|hour|day|week)s?\b"#, with: "$1 $2s and a half", options: .regularExpression)
      .replacingOccurrences(of: #"\b(?:a )?half (?:an |a )?hour\b"#, with: "30 minutes", options: .regularExpression)
      .replacingOccurrences(of: #"\b(three quarters of an hour)\b"#, with: "45 minutes", options: .regularExpression)
      .replacingOccurrences(of: #"\b(a )?quarter of an hour\b"#, with: "15 minutes", options: .regularExpression)
      .replacingOccurrences(of: #"\b(an|a) (hour|minute|day|week|second)\b"#, with: "1 $2", options: .regularExpression)
      .replacingOccurrences(of: #"\b(\d+)-(second|minute|hour)\b"#, with: "$1 $2", options: .regularExpression)
      .replacingOccurrences(of: #"\b(twenty|thirty|forty|fifty)-(\w+)"#, with: "$1 $2", options: .regularExpression)
    var out: [String] = [], words = s.components(separatedBy: " ")[...]
    while let w = words.popFirst() {
      // Only numbers that are clearly a time or a length, so "call one of the twins" stays as it is.
      let timely = out.last.map { ["at", "by", "in", "and", "for", "a", "wait", "mean", "no", "actually", "that", "sorry"].contains($0) || Int($0) != nil } ?? true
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
