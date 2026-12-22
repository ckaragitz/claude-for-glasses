import ClaudeKit
import EventKit

/// Reads the iPhone's own calendar, only after the wearer turns it on. It never changes anything.
@MainActor
final class CalendarReader {
  private let store = EKEventStore()

  func allow() async -> Bool { (try? await store.requestFullAccessToEvents()) ?? false }

  /// Called when anything on the calendar changes.
  var onChange: (() -> Void)? {
    didSet {
      if let watch { NotificationCenter.default.removeObserver(watch) }
      watch = onChange == nil ? nil : NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.onChange?() }
      }
    }
  }
  private var watch: (any NSObjectProtocol)?

  /// From an hour ago through the coming week. Nil when it can't be read, which isn't the same as nothing on it.
  func upcoming(_ now: Date = Date()) -> [CalendarItem]? {
    guard EKEventStore.authorizationStatus(for: .event) == .fullAccess,
          let end = Calendar.current.date(byAdding: .day, value: DayPlan.days, to: Calendar.current.startOfDay(for: now)) else { return nil }
    return store.events(matching: store.predicateForEvents(withStart: now.addingTimeInterval(-3600), end: end, calendars: nil))
      .filter { e in e.status != .canceled && e.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined }
      .map { e in
        CalendarItem(title: e.title ?? "Busy", start: e.startDate, end: e.endDate, allDay: e.isAllDay, place: e.location ?? "",
                     people: (e.attendees ?? []).filter { !$0.isCurrentUser }.compactMap(\.name))
      }
  }
}
