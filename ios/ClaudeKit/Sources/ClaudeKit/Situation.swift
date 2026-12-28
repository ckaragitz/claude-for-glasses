import Foundation

/// Who and where the wearer is, and what time it is: what a good assistant just knows.
/// Everything here was typed in by the wearer. The app never looks up where they are.
public struct Situation: Codable, Sendable, Equatable {
  public var name = ""
  /// What they do, in their own words.
  public var about = ""
  public var city = ""
  /// Where they said they are for now, when it isn't home.
  public var away = ""
  public var here: String { away.isEmpty ? city : away }
  public init(name: String = "", about: String = "", city: String = "") {
    self.name = name
    self.about = about
    self.city = city
  }

  // Settings saved before a field existed still open.
  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
    about = try c.decodeIfPresent(String.self, forKey: .about) ?? ""
    city = try c.decodeIfPresent(String.self, forKey: .city) ?? ""
    away = try c.decodeIfPresent(String.self, forKey: .away) ?? ""
  }

  /// Who they are, without the time or where they are right now.
  public var known: String {
    [name.isEmpty ? nil : "Their name is \(name).", about.isEmpty ? nil : "About them: \(about)", city.isEmpty ? nil : "They live in \(city)."].compactMap { $0 }.joined(separator: "\n")
  }

  public func text(at now: Date = Date(), zone: TimeZone = .current) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = zone
    f.dateFormat = "EEEE, MMMM d, yyyy, h:mm a"
    var lines = ["It's \(f.string(from: now)) (\(zone.identifier))."]
    if !name.isEmpty { lines.append("The wearer's name is \(name).") }
    if !about.isEmpty { lines.append("About them: \(about)") }
    if !away.isEmpty { lines.append("They're in \(away) right now." + (city.isEmpty ? "" : " Home is \(city).")) }
    else if !city.isEmpty { lines.append("They're usually in \(city).") }
    // Without this it takes the time zone's name for their city.
    else { lines.append("Where they are isn't known, and a time zone isn't a place. If the answer depends on it, don't guess: say they can tell you “Claude, I'm in…”, or add their city under About you in the app's Settings.") }
    return lines.joined(separator: "\n")
  }
}

/// Something on the wearer's calendar.
public struct CalendarItem: Sendable, Equatable {
  public var title: String
  public var start: Date
  public var end: Date
  public var allDay: Bool
  public var place: String
  public var people: [String]
  public init(title: String, start: Date, end: Date, allDay: Bool = false, place: String = "", people: [String] = []) {
    self.title = title
    self.start = start
    self.end = end
    self.allDay = allDay
    self.place = place
    self.people = people
  }
}

/// The wearer's day, and when a question is about it. Matching happens on the phone, so the
/// calendar goes to Claude only with a question that needs it.
public enum DayPlan {
  public static func isAbout(_ said: String) -> Bool {
    let t = VoiceRouter.normalize(said)
    return t.range(of: #"\b(calendar|agenda|schedule|meetings?|appointments?|my (day|morning|afternoon|evening|week)|am i (free|busy)|what's next|what is next|brief me|prep me|prepare me|next (call|one on one|1 on 1))\b"#,
                   options: .regularExpression) != nil
  }

  /// The one that's on now, or else the next to start.
  public static func next(_ items: [CalendarItem], at now: Date = Date()) -> CalendarItem? {
    let timed = items.filter { !$0.allDay && $0.end > now }.sorted { $0.start < $1.start }
    return timed.first { $0.start > now } ?? timed.first
  }

  /// Before they walk in: a meeting that's about to start with someone there's something open with.
  public struct HeadsUp: Sendable, Equatable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    /// "Priya" or "Priya and Sam"
    public var with: String
    /// "You owe Priya: send the pricing sheet, by Friday"
    public var lines: [String]
  }

  /// Nil unless something open bears on who's coming. Most meetings need no heads-up, and get none.
  public static func headsUp(_ items: [CalendarItem], memory: MemoryGraph, at now: Date = Date(), within: Double = 600) -> HeadsUp? {
    for m in items.filter({ !$0.allDay && $0.start > now && $0.start <= now.addingTimeInterval(within) }).sorted(by: { $0.start < $1.start }) {
      var lines: [String] = [], met: [String] = []
      for person in m.people {
        let open = memory.open(with: person)
        guard !open.isEmpty else { continue }
        met.append(first(person))
        for t in open.prefix(2) {
          let due = t.due.map { ", due \($0)" } ?? ""
          let owner = t.owner?.lowercased() ?? "me"
          lines.append(owner == "me" || owner.isEmpty ? "You owe \(first(person)): \(t.name)\(due)" : "Waiting on \(first(person)): \(t.name)\(due)")
        }
      }
      guard !lines.isEmpty else { continue }
      return HeadsUp(id: "\(m.title)|\(Int(m.start.timeIntervalSince1970))", title: m.title, start: m.start, end: m.end,
                     with: met.count < 3 ? met.joined(separator: " and ") : "\(met[0]), \(met[1]) and \(met.count - 2) more", lines: Array(lines.prefix(3)))
    }
    return nil
  }

  private static func first(_ name: String) -> String { name.split(separator: " ").first.map(String.init) ?? name }

  /// One line for the start of the day: what's first, and what's due. Titles only, since others can see a screen.
  public static func morning(_ items: [CalendarItem], todos: [MemoryNode], reminders: [Reminder], at now: Date = Date(), calendar: Calendar = .current) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.calendar = calendar
    f.timeZone = calendar.timeZone
    f.dateFormat = "h:mm"
    let today = items.filter { !$0.allDay && $0.start > now && calendar.isDate($0.start, inSameDayAs: now) }.sorted { $0.start < $1.start }
    var said: [String] = []
    if let one = today.first { said.append("\(one.title) at \(f.string(from: one.start))" + (today.count > 1 ? ", then \(today.count - 1) more" : "")) }
    let due = todos.filter { t in (t.owner ?? "me").lowercased() == "me" && t.due.flatMap { Reminder.date(in: $0, now: calendar.startOfDay(for: now), calendar: calendar) }.map { calendar.isDate($0, inSameDayAs: now) } == true }
    if let d = due.first { said.append("Due today: \(d.name)") }
    else if let r = reminders.filter({ !$0.isTimer && $0.at > now && calendar.isDate($0.at, inSameDayAs: now) }).min(by: { $0.at < $1.at }) { said.append("\(r.text) at \(f.string(from: r.at))") }
    return said.joined(separator: ". ") + (said.isEmpty ? "" : ".")
  }

  /// What's on right now, for Assistant to know what it's sitting in on.
  public static func now(_ items: [CalendarItem], at now: Date = Date()) -> CalendarItem? {
    // People join a few minutes early.
    items.filter { !$0.allDay && $0.start <= now.addingTimeInterval(600) && $0.end > now }.max { $0.start < $1.start }
  }

  /// How far ahead the calendar is read. Claude is told, so it never says they're free on a day it can't see.
  public static let days = 8

  public static func text(_ items: [CalendarItem], from now: Date = Date(), zone: TimeZone = .current) -> String {
    let day = DateFormatter(), time = DateFormatter()
    for f in [day, time] { f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone }
    day.dateFormat = "EEEE, MMM d"
    time.dateFormat = "h:mm a"
    let shown = items.sorted { $0.start < $1.start }.prefix(60)
    // With a very full week, only as far as what's listed.
    let last = shown.count < items.count ? shown.last!.start : now.addingTimeInterval(Double(days - 1) * 86400)
    let span = "from \(day.string(from: now)) through \(day.string(from: last))"
    guard !items.isEmpty else { return "Their calendar \(span): nothing. You can't see past that." }
    return "Their calendar \(span). You can't see past that:\n" + shown.map { i in
      let when = i.allDay ? "all day" : "\(time.string(from: i.start)) to \(time.string(from: i.end))"
      return "- \(day.string(from: i.start)), \(when): \(i.title)" + (i.place.isEmpty ? "" : ", at \(i.place)")
        + (i.people.isEmpty ? "" : ", with \(i.people.prefix(8).joined(separator: ", "))")
    }.joined(separator: "\n")
  }
}
