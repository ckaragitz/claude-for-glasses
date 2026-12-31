import ClaudeKit
import SwiftUI

/// Which projects are on the glasses, what's worth an alert, and how the cloud is connected.
struct ProjectSettingsView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    @Bindable var model = model
    let all = model.everyBoard
    Form {
      if !all.isEmpty {
        Section {
          ForEach(all) { b in
            Toggle(isOn: Binding(get: { !model.settings.hiddenProjects.contains(b.id) }, set: { model.onGlasses(b.id, $0) })) {
              HStack(spacing: 12) { ArtView(art: Art.tile(b), width: 32); SwiftUI.Text(b.name) }
            }
          }
        } header: { SwiftUI.Text("On your glasses") } footer: { SwiftUI.Text("One that's off sends no alerts either.") }
      }
      Section {
        Toggle(isOn: $model.settings.projectAlerts.needs) { two("A thread needs me or stops", "Then again after 10 minutes") }
        Toggle("Something is finished or ready for review", isOn: $model.settings.projectAlerts.review)
        Toggle("A project writes to me", isOn: $model.settings.projectAlerts.messages)
        Toggle("Any thread finishes a turn", isOn: $model.settings.projectAlerts.turns)
      } header: { SwiftUI.Text("Tell me when") } footer: {
        SwiftUI.Text("Never about the project you're looking at. When your plan's limit is reached, threads wait and go on by themselves, so you don't hear about that.")
      }
      Section { Toggle(isOn: $model.settings.mergeFromGlasses) { two("Merge from the glasses", "Always asks once more") } }
      Section {
        NavigationLink { CloudThreadsView() } label: { two("Cloud threads", CloudThreadsView.status(model.projectHelp)) }
      }
    }
    .tint(Theme.accent)
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Projects").navigationBarTitleDisplayMode(.inline)
  }

  private func two(_ title: String, _ sub: String) -> some View {
    VStack(alignment: .leading, spacing: 2) { SwiftUI.Text(title); SwiftUI.Text(sub).font(.footnote).foregroundStyle(Theme.secondary) }
  }
}

/// What it takes for threads in the cloud to report here. Once, and then never again.
struct CloudThreadsView: View {
  @Environment(AppModel.self) private var model
  static let plugins = URL(string: "https://claude.ai/customize/plugins")!

  static func status(_ s: ProjectSetup?) -> String {
    guard let s else { return "Needs a newer helper on your Mac" }
    if let at = s.heard, s.open { return at.timeIntervalSinceNow > -60 ? "Connected, heard from one just now" : "Connected, last heard \(ago(at))" + (ago(at).hasSuffix("min") || ago(at).hasSuffix("h") ? " ago" : "") }
    return s.open ? "Waiting for the first thread" : "Not connected yet"
  }

  var body: some View {
    let help = model.projectHelp, open = help?.open == true, heard = open && help?.heard != nil
    Form {
      Section {
        step(1, done: open, "Open a locked address on your Mac", "Only reports from your threads can come in." + (open ? "" : " In Terminal on your Mac, in the folder that Claude for Glasses is in:")) {
          SwiftUI.Text("cd code-server && npm run projects").font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
        }
        step(2, done: heard, "Add the Glasses plugin", "It makes your threads report what they're doing. The file is on your Mac, in Downloads, so it's easiest there. If you added one before, remove that first.") {
          Link("Open plugins", destination: Self.plugins).buttonStyle(.bordered)
        }
        step(3, done: heard, "Let its threads reach your Mac", "Their network blocks that by itself. In the Claude app, open the project's settings, then Environment. Under Cloud environment, pick or add one, leave its network access at Limited, and put your Mac under Allowed domains" + (help?.host == nil ? "." : ":")) {
          if let host = help?.host { SwiftUI.Text(host).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled) }
        }
        step(4, done: heard, "Start a new thread there", "Threads that already run don't report.") {}
      } header: { SwiftUI.Text("Once, and it stays") } footer: {
        SwiftUI.Text("For another project, only pick the same cloud environment in its settings.")
      }
      Section {
        HStack(spacing: 12) {
          if heard { SwiftUI.Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green) } else if open { ProgressView() } else { SwiftUI.Image(systemName: "circle.dashed").foregroundStyle(Theme.secondary) }
          SwiftUI.Text(Self.status(help))
        }
      }
      Section {
        sends("Steps, messages, questions, and the name of its folder", true)
        sends("What it would do, when it needs your yes: a command, or the change to a file", true)
        sends("No other code or files", false)
      } header: { SwiftUI.Text("What a thread sends") } footer: {
        SwiftUI.Text("It goes from Claude to your own Mac, and from there to this iPhone. Close it again with “npm run projects off”.")
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Cloud threads").navigationBarTitleDisplayMode(.inline)
    // It changes while they're doing it.
    .task {
      while !Task.isCancelled {
        model.loadProjects()
        try? await Task.sleep(for: .seconds(heard ? 30 : 5))
      }
    }
  }

  private func sends(_ what: String, _ yes: Bool) -> some View {
    Label { SwiftUI.Text(what) } icon: { SwiftUI.Image(systemName: yes ? "checkmark" : "xmark").foregroundStyle(yes ? Theme.green : Theme.secondary) }
  }

  private func step(_ n: Int, done: Bool, _ title: String, _ sub: String, @ViewBuilder _ more: () -> some View) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Group { if done { SwiftUI.Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green) } else { SwiftUI.Image(systemName: "\(n).circle").foregroundStyle(Theme.secondary) } }.font(.title2)
      VStack(alignment: .leading, spacing: 5) {
        SwiftUI.Text(title).font(.body.weight(.semibold))
        SwiftUI.Text(sub).font(.subheadline).foregroundStyle(Theme.secondary)
        if !done { more() }
      }
    }
    .padding(.vertical, 4)
  }
}
