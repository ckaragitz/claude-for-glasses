import ClaudeKit
import SwiftUI

struct SettingsView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    @Bindable var model = model
    NavigationStack {
      Form {
        Section {
          NavigationLink { KeySetupView() } label: { iconRow("key.fill", Theme.accent, "Claude API key", model.hasKey ? "Saved on this iPhone" : "Needed to leave demo mode") }
          NavigationLink { MacSetupView() } label: { iconRow("laptopcomputer", Theme.ice, "My Mac", macStatus) }
          NavigationLink { DriveSetupView() } label: {
            iconRow("externaldrive.fill", Theme.green, "Google Drive", model.driveConnected ? "Finished files are saved there" : "Optional. Finished files stay on this iPhone")
          }
          NavigationLink { WorkBrandView() } label: {
            iconRow("briefcase.fill", Theme.ice, "Work brand", model.settings.workBrand.map { "\($0.name) colors, logo and template" } ?? "Optional. Work files in your company's look")
          }
          NavigationLink { AgentsSetupView() } label: {
            setupRow(.agents, "My agents", model.settings.agents.isEmpty ? "Connect the ones you've built" : model.settings.agents.map(\.name).joined(separator: ", "))
          }
          NavigationLink { CodeSetupView() } label: { setupRow(.code, "Where code runs", codeStatus) }
          NavigationLink { MemoryView() } label: {
            setupRow(.assistant, "Memory", model.library.memory.nodes.isEmpty ? "Nothing yet" : "\(model.library.memory.nodes.count) things, on this iPhone")
          }
          Toggle(isOn: $model.settings.memory) { Label("Remember people and projects", systemImage: "point.3.connected.trianglepath.dotted") }
        } header: {
          SwiftUI.Text("My Claude")
        }

        Section {
          if model.microphoneAllowed {
            Toggle(isOn: $model.settings.handsFree) { Label("“Claude, …” hands-free", systemImage: "waveform") }
          } else {
            Button { Task { await model.allowMicrophone() } } label: { Label("Turn on voice", systemImage: "waveform") }
          }
          Button { Task { _ = await model.notifier.requestPermission() } } label: { Label("Allow notifications", systemImage: "bell.badge") }
        } header: {
          SwiftUI.Text("Voice and alerts")
        } footer: {
          SwiftUI.Text(model.settings.handsFree
            ? "The glasses' microphone stays on while they're connected to this app, which uses more battery. Anything that doesn't start with “Claude” is thrown away on this phone."
            : "The microphone is off until you press the action button or tap Talk.")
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
            Button("Simulate saying “what's the weather”") { model.glasses.simulateSpeech("Claude, what's the weather today") }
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
          SwiftUI.Text("Look takes one photo only when you press it, and sends it only to Claude. The camera is off the rest of the time. With the web on, agents can search and open any site. Risky steps still ask you first.")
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

        Section("What leaves this phone") {
          PrivacyRow(icon: "lock.shield", title: "Your questions and Look photos",
                     detail: "Go straight from this iPhone to Anthropic with your key. Anthropic doesn't train on API data by default.")
          PrivacyRow(icon: "waveform", title: "Your voice",
                     detail: "Turned into text by Meta's speech feature on the glasses side. This app only gets the text. What you say to Claude goes to Claude, and so does what Assistant hears while it's on. Everything else is thrown away on this phone.")
          PrivacyRow(icon: "note.text", title: "Notes and memory",
                     detail: "Saved only on this iPhone, encrypted, and left out of backups. The parts that relate to a question go to Claude with it.")
          PrivacyRow(icon: "laptopcomputer", title: "Your own computer",
                     detail: "If you connect one, what you send there goes over your private network, and Cowork and Claude Code there use your Claude account.")
          PrivacyRow(icon: "externaldrive", title: "Files agents make",
                     detail: "Saved on this iPhone. They go to your Google Drive only if you connect it, and this app can only see files it put there.")
          PrivacyRow(icon: "chart.bar.xaxis", title: "Meta toolkit analytics",
                     detail: "Turned off in this app (no usage or crash reports from the toolkit).")
          PrivacyRow(icon: "eyeglasses", title: "Your glasses themselves",
                     detail: "Still run Meta's software. Check privacy settings in the Meta AI app, and say “Hey Meta, open Claude” to use Claude instead of Meta AI.")
        }

        Section {
          Button("Start a fresh conversation") { model.newConversation() }
        } footer: {
          SwiftUI.Text("Chats are kept only while the app is running and reset after 15 quiet minutes.")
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
    let names = model.settings.code.targets.map(\.name)
    if names.isEmpty { return "Optional. Send coding work to an agent or your own computer" }
    return model.codeReady ? "On \(model.codeLabel)" + (names.count > 1 ? " · \(names.count) set up" : "") : "Needs setup"
  }

  var macStatus: String {
    let macs = model.settings.code.targets.filter { $0.backend == .server }
    return macs.isEmpty ? "Slides and docs in Cowork, and Claude Code" : macs.map(\.name).joined(separator: ", ")
  }

  func iconRow(_ icon: String, _ color: Color, _ title: String, _ detail: String) -> some View {
    HStack(spacing: 12) {
      SwiftUI.Image(systemName: icon).foregroundStyle(color).frame(width: 28)
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(title).font(.body.weight(.semibold))
        SwiftUI.Text(detail).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1)
      }
    }
  }

  func setupRow(_ mode: Mode, _ title: String, _ detail: String) -> some View {
    HStack(spacing: 12) {
      ModeMark(mode: mode, size: 28)
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(title).font(.body.weight(.semibold))
        SwiftUI.Text(detail).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(1)
      }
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
