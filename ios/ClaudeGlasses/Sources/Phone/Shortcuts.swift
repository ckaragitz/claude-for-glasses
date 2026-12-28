import AppIntents

/// "Hey Siri, open Claude on my glasses". An iPhone app has no icon on the glasses, so this and
/// "Hey Meta, open the Claude app" are how to come back without taking the phone out.
struct OpenOnGlasses: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Open on my glasses"
  static let description = IntentDescription("Opens Claude on your glasses again after you've left it.")

  @MainActor
  func perform() async throws -> some IntentResult & ProvidesDialog {
    .result(dialog: IntentDialog(stringLiteral: await AppModel.shared.openForSiri()))
  }
}

struct GlassesShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: OpenOnGlasses(), phrases: [
      "Open \(.applicationName) on my glasses", "Open \(.applicationName) on the glasses", "Put \(.applicationName) on my glasses", "Start \(.applicationName) on my glasses",
    ], shortTitle: "Open on my glasses", systemImageName: "eyeglasses")
  }
}
