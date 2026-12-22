import Foundation

/// Who and where the wearer is, and what time it is: what a good assistant just knows.
/// Everything here was typed in by the wearer. The app never looks up where they are.
public struct Situation: Codable, Sendable, Equatable {
  public var name = ""
  /// What they do, in their own words.
  public var about = ""
  public var city = ""
  public init(name: String = "", about: String = "", city: String = "") {
    self.name = name
    self.about = about
    self.city = city
  }

  public func text(at now: Date = Date(), zone: TimeZone = .current) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = zone
    f.dateFormat = "EEEE, MMMM d, yyyy, h:mm a"
    var lines = ["It's \(f.string(from: now)) (\(zone.identifier))."]
    if !name.isEmpty { lines.append("The wearer's name is \(name).") }
    if !about.isEmpty { lines.append("About them: \(about)") }
    if !city.isEmpty { lines.append("They're usually in \(city).") }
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

  /// What's on right now, for Assistant to know what it's sitting in on.
  public static func now(_ items: [CalendarItem], at now: Date = Date()) -> CalendarItem? {
    // People join a few minutes early.
    items.filter { !$0.allDay && $0.start <= now.addingTimeInterval(600) && $0.end > now }.max { $0.start < $1.start }
  }

  public static func text(_ items: [CalendarItem], zone: TimeZone = .current) -> String {
    guard !items.isEmpty else { return "Their calendar: nothing coming up in the next two days." }
    let day = DateFormatter(), time = DateFormatter()
    for f in [day, time] { f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone }
    day.dateFormat = "EEEE, MMM d"
    time.dateFormat = "h:mm a"
    return "Their calendar:\n" + items.sorted { $0.start < $1.start }.prefix(30).map { i in
      let when = i.allDay ? "all day" : "\(time.string(from: i.start)) to \(time.string(from: i.end))"
      return "- \(day.string(from: i.start)), \(when): \(i.title)" + (i.place.isEmpty ? "" : ", at \(i.place)")
        + (i.people.isEmpty ? "" : ", with \(i.people.prefix(8).joined(separator: ", "))")
    }.joined(separator: "\n")
  }
}
