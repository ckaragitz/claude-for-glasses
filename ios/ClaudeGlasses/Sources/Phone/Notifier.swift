import ClaudeKit
import UserNotifications

/// iPhone notifications for when the phone is locked or another app is open. They're made on the
/// phone (no push server). iOS only delivers them while it lets this app run in the background,
/// which it does while the glasses are connected.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
  enum Reply: Sendable { case open, allow, deny, say(String) }
  /// `kind` is "run" or "alert"; `id` names which one.
  /// iOS keeps the app awake until this returns, so it waits for the answer to be sent.
  var onReply: (@MainActor (_ kind: String, _ id: String, _ request: String, _ reply: Reply) async -> Void)?

  func start() {
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    // Allowing something needs the phone unlocked. Denying doesn't.
    let allow = UNNotificationAction(identifier: "allow", title: "Allow", options: [.authenticationRequired])
    let deny = UNNotificationAction(identifier: "deny", title: "Deny", options: [.destructive])
    let say = UNTextInputNotificationAction(identifier: "say", title: "Reply", options: [.authenticationRequired],
                                            textInputButtonTitle: "Send", textInputPlaceholder: "Your answer")
    center.setNotificationCategories([
      UNNotificationCategory(identifier: "approval", actions: [allow, deny], intentIdentifiers: []),
      UNNotificationCategory(identifier: "question", actions: [say], intentIdentifiers: []),
      UNNotificationCategory(identifier: "reminder", actions: [
        UNNotificationAction(identifier: "reminded", title: "Done", options: []),
        UNNotificationAction(identifier: "again", title: "In 10 minutes", options: []),
      ], intentIdentifiers: []),
      UNNotificationCategory(identifier: "done", actions: [], intentIdentifiers: []),
    ])
  }

  func requestPermission() async -> Bool {
    (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
  }

  /// False when they're switched off in iOS Settings. Nil if never asked.
  nonisolated func allowed() async -> Bool? {
    switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
    case .denied: false
    case .notDetermined: nil
    default: true
    }
  }

  /// iOS rings at the time, whether or not the app is open.
  func schedule(_ r: Reminder) {
    let c = UNMutableNotificationContent()
    c.title = r.isTimer ? "Timer" : "Reminder"
    c.body = r.title
    c.categoryIdentifier = "reminder"
    c.sound = .default
    c.interruptionLevel = .timeSensitive
    c.userInfo = ["kind": "reminder", "id": r.id]
    let center = UNUserNotificationCenter.current()
    guard let every = r.every else {
      let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, r.at.timeIntervalSinceNow), repeats: false)
      return center.add(UNNotificationRequest(identifier: "reminder.\(r.id)", content: c, trigger: trigger))
    }
    var time = Calendar.current.dateComponents([.hour, .minute], from: r.at)
    let days: [Int?] = switch every { case .daily: [nil]; case .weekdays: [2, 3, 4, 5, 6]; case .weekly(let d): [d] }
    for (i, day) in days.enumerated() {
      time.weekday = day
      center.add(UNNotificationRequest(identifier: i == 0 ? "reminder.\(r.id)" : "reminder.\(r.id).\(i)", content: c,
                                       trigger: UNCalendarNotificationTrigger(dateMatching: time, repeats: true)))
    }
  }

  /// Takes a repeating one off the lock screen without ending it.
  func seen(reminder id: String) {
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: Self.ids("reminder", id))
  }

  /// `quiet` when it only takes the place of one they've seen: it's on the list, without a sound.
  func post(kind: String, id: String, request: String = "", category: String, urgent: Bool? = nil, banner: Bool = false, quiet: Bool = false, title: String, subtitle: String = "", body: String) {
    let c = UNMutableNotificationContent()
    c.title = title
    c.subtitle = subtitle
    c.body = String(body.prefix(400))
    c.categoryIdentifier = category
    c.threadIdentifier = id
    if quiet { c.interruptionLevel = .passive } else {
      c.sound = .default
      if urgent ?? (category != "done") { c.interruptionLevel = .timeSensitive }
    }
    c.userInfo = ["kind": kind, "id": id, "request": request, "banner": banner, "quiet": quiet]
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "\(kind).\(id)", content: c, trigger: nil))
  }

  func clear(kind: String, id: String) {
    let c = UNUserNotificationCenter.current()
    c.removePendingNotificationRequests(withIdentifiers: Self.ids(kind, id))
    c.removeDeliveredNotifications(withIdentifiers: Self.ids(kind, id))
  }

  func clearAll() {
    let c = UNUserNotificationCenter.current()
    c.removeAllPendingNotificationRequests()
    c.removeAllDeliveredNotifications()
  }

  private static func ids(_ kind: String, _ id: String) -> [String] { ["\(kind).\(id)"] + (kind == "reminder" ? (1...4).map { "reminder.\(id).\($0)" } : []) }

  // These use the completion handler on purpose: iOS wants it called on the main thread, which the
  // async versions don't promise.
  nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                          withCompletionHandler done: @escaping () -> Void) {
    let info = response.notification.request.content.userInfo
    guard let kind = info["kind"] as? String, let id = info["id"] as? String else { return done() }
    let request = info["request"] as? String ?? ""
    let reply: Reply = switch response.actionIdentifier {
    case "allow": .allow
    case "deny", "again": .deny
    case "reminded": .allow
    case "say": .say((response as? UNTextInputNotificationResponse)?.userText ?? "")
    default: .open
    }
    nonisolated(unsafe) let finish = done
    Task { @MainActor in
      await onReply?(kind, id, request, reply)
      finish()
    }
  }

  // With the app open, the card on the glasses and in the app is enough. A reminder still makes its sound, and `banner` says when there's
  // no card, so it's kept in the list too. One that takes the place of another goes on the list and nothing else.
  nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                          withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
    let c = notification.request.content
    if c.userInfo["quiet"] as? Bool == true { return done(.list) }
    done(c.categoryIdentifier == "reminder" ? [.banner, .sound] : c.userInfo["banner"] as? Bool == true ? [.banner, .sound, .list] : [])
  }
}
