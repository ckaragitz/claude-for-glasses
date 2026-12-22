import ClaudeKit
import SwiftUI

struct SettingsView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var keyDraft = ""

  var body: some View {
    @Bindable var model = model
    NavigationStack {
      Form {
        Section {
          if model.hasKey {
            Label("Key saved in this iPhone's Keychain", systemImage: "key.fill").foregroundStyle(Theme.accent)
            Button("Remove key", role: .destructive) { model.removeKey() }
          } else {
            SecureField("sk-ant-…", text: $keyDraft)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
            Button("Save key") {
              model.saveKey(keyDraft)
              keyDraft = ""
            }
            .disabled(keyDraft.isEmpty)
          }
        } header: {
          SwiftUI.Text("Claude API key")
        } footer: {
          SwiftUI.Text("Create one at console.anthropic.com. It stays on this phone (never iCloud) and is only sent to api.anthropic.com.")
        }

        Section {
          LabeledContent("Status", value: model.glassesStatus.label)
          if model.glassesStatus == .needsRegistration {
            Button("Connect glasses") { Task { await model.glasses.register() } }
          }
          Toggle("Intro and celebration animations", isOn: $model.settings.glassesAnimations)
          Toggle("Use simulated glasses", isOn: $model.settings.simulatedGlasses)
          if model.settings.simulatedGlasses {
            SimulatedGlassesPreview(controller: model.glasses)
              .frame(height: 320)
              .listRowInsets(EdgeInsets())
            Button("Simulate saying “what's the weather”") { model.listen(.ask); model.glasses.simulateSpeech("what's the weather today") }
          }
        } header: {
          SwiftUI.Text("Glasses")
        }

        Section {
          Toggle(isOn: Binding(get: { model.settings.lookEnabled }, set: { on in Task { await model.setLook(on) } })) {
            Label("Look", systemImage: "eye")
          }
          Toggle(isOn: $model.settings.chatWebSearch) { Label("Web search in answers", systemImage: "globe") }
          Toggle(isOn: $model.settings.agentWebAccess) { Label("Agents can use the web", systemImage: "network") }
          Toggle(isOn: $model.settings.deleteAgentSessions) { Label("Delete agent history when dismissed", systemImage: "trash") }
        } header: {
          SwiftUI.Text("Privacy")
        } footer: {
          SwiftUI.Text("Look takes one photo only when you press it, and sends it only to Claude. The camera is off the rest of the time.")
        }

        Section {
          Toggle(isOn: $model.settings.autoApprove) { Label("Auto mode", systemImage: "bolt.fill") }
        } header: {
          SwiftUI.Text("Agents")
        } footer: {
          SwiftUI.Text(model.settings.autoApprove
            ? "Agents run every step without asking. You can still stop them at any time."
            : "Agents ask on the glasses before risky steps like running commands.")
        }

        Section {
          NavigationLink {
            CodeSetupView()
          } label: {
            HStack(spacing: 12) {
              SwiftUI.Image(systemName: "chevron.left.forwardslash.chevron.right")
                .foregroundStyle(Theme.accent).frame(width: 24)
              VStack(alignment: .leading, spacing: 2) {
                SwiftUI.Text(model.settings.code.enabled ? model.codeLabel : "Set up Code mode").font(.body.weight(.semibold))
                SwiftUI.Text(codeStatus).font(.footnote).foregroundStyle(Theme.secondary)
              }
            }
          }
        } header: {
          SwiftUI.Text("Code mode (optional)")
        } footer: {
          SwiftUI.Text("Adds a Code button on the glasses: hand Claude a coding task in your GitHub repos, or pick up your own Claude Code sessions.")
        }

        Section("What leaves this phone") {
          PrivacyRow(icon: "lock.shield", title: "Your questions and Look photos",
                     detail: "Go straight from this iPhone to Anthropic with your key. Anthropic doesn't train on API data by default.")
          PrivacyRow(icon: "waveform", title: "Your voice",
                     detail: "Turned into text by Meta's speech feature on the glasses side. This app only receives the text, and sends it only to Claude.")
          PrivacyRow(icon: "chart.bar.xaxis", title: "Meta toolkit analytics",
                     detail: "Turned off in this app (no usage or crash reports from the toolkit).")
          PrivacyRow(icon: "eyeglasses", title: "Your glasses themselves",
                     detail: "Still run Meta's software. Check privacy settings in the Meta AI app, and say “Hey Meta, open Claude” to use Claude instead of Meta AI.")
        }

        Section {
          Button("Start a fresh conversation") { model.newConversation() }
        } footer: {
          SwiftUI.Text("Conversations are kept only in this app's memory and reset after 15 quiet minutes.")
        }
      }
      .scrollContentBackground(.hidden)
      .background(Theme.background)
      .navigationTitle("Settings")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
    .tint(Theme.accent)
  }
}

extension SettingsView {
  var codeStatus: String {
    let c = model.settings.code
    guard c.enabled else { return "Off" }
    if !model.codeReady { return "Needs setup" }
    switch c.backend {
    case .agent: return c.repos.map { shortName($0) }.prefix(3).joined(separator: ", ")
    case .server: return URL(string: c.serverURL)?.host ?? c.serverURL
    }
  }
}

struct PrivacyRow: View {
  var icon: String
  var title: String
  var detail: String
  var body: some View {
    HStack(alignment: .top, spacing: 12) {
      SwiftUI.Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 24)
      VStack(alignment: .leading, spacing: 3) {
        SwiftUI.Text(title).font(.subheadline.weight(.semibold))
        SwiftUI.Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
      }
    }
    .padding(.vertical, 2)
  }
}

/// Meta's own preview of the simulated glasses display.
struct SimulatedGlassesPreview: UIViewRepresentable {
  let controller: GlassesController
  func makeUIView(context: Context) -> UIView {
    controller.simulatedPreview() ?? UIView()
  }
  func updateUIView(_ view: UIView, context: Context) {}
}
