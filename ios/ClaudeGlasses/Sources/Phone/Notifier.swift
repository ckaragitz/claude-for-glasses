import ClaudeKit
import UserNotifications

/// iPhone notifications for when the phone is locked or another app is open. They're made on the
/// phone (no push server). iOS only delivers them while it lets this app run in the background,
/// which it does while the glasses are connected.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
  enum Reply: Sendable { case open, allow, deny, say(String) }
  /// `kind` is "run" or "alert"; `id` names which one.
  var onReply: ((_ kind: String, _ id: String, _ request: String, _ reply: Reply) -> Void)?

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
  func allowed() async -> Bool? {
    switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
    case .denied: false
    case .notDetermined: nil
    default: true
    }
  }

  /// iOS rings at the time, whether or not the app is open.
  func schedule(_ r: Reminder) {
    let c = UNMutableNotificationContent()
    c.title = r.text.isEmpty ? "Timer" : "Reminder"
    c.body = r.title
    c.categoryIdentifier = "reminder"
    c.sound = .default
    c.interruptionLevel = .timeSensitive
    c.userInfo = ["kind": "reminder", "id": r.id]
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, r.at.timeIntervalSinceNow), repeats: false)
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "reminder.\(r.id)", content: c, trigger: trigger))
  }

  func post(kind: String, id: String, request: String = "", category: String, title: String, subtitle: String = "", body: String) {
    let c = UNMutableNotificationContent()
    c.title = title
    c.subtitle = subtitle
    c.body = String(body.prefix(240))
    c.categoryIdentifier = category
    c.threadIdentifier = id
    c.sound = .default
    if category != "done" { c.interruptionLevel = .timeSensitive }
    c.userInfo = ["kind": kind, "id": id, "request": request]
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "\(kind).\(id)", content: c, trigger: nil))
  }

  func clear(kind: String, id: String) {
    let c = UNUserNotificationCenter.current()
    c.removePendingNotificationRequests(withIdentifiers: ["\(kind).\(id)"])
    c.removeDeliveredNotifications(withIdentifiers: ["\(kind).\(id)"])
  }

  nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    let info = response.notification.request.content.userInfo
    guard let kind = info["kind"] as? String, let id = info["id"] as? String else { return }
    let request = info["request"] as? String ?? ""
    let reply: Reply = switch response.actionIdentifier {
    case "allow": .allow
    case "deny", "again": .deny
    case "reminded": .allow
    case "say": .say((response as? UNTextInputNotificationResponse)?.userText ?? "")
    default: .open
    }
    await MainActor.run { onReply?(kind, id, request, reply) }
  }

  // With the app open, the card on the glasses and in the app is enough. A reminder still makes its sound.
  nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
    notification.request.content.categoryIdentifier == "reminder" ? [.banner, .sound] : []
  }
}
