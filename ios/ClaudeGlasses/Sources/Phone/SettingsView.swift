import ClaudeKit
import SwiftUI

struct SettingsView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var voiceRefused = false

  var body: some View {
    @Bindable var model = model
    NavigationStack {
      Form {
        Section {
          NavigationLink { KeySetupView() } label: { iconRow("key.fill", Theme.accent, "Claude API key", model.hasKey ? "Saved on this iPhone" : model.computers.isEmpty ? "Or connect your Mac to use your plan" : "Optional. Your Mac does the work on your plan") }
          NavigationLink { AboutYouView() } label: {
            iconRow("person.crop.circle", Theme.accent, "About you", model.settings.situation.name.isEmpty ? "Name, city and calendar, so answers fit" : aboutStatus)
          }
          NavigationLink { MacSetupView() } label: { iconRow("laptopcomputer", Theme.ice, "My Mac", macStatus) }
          NavigationLink { PlacesView() } label: { iconRow("arrow.triangle.2.circlepath", Theme.accent, "Local or Remote", placesStatus) }
          NavigationLink { DriveSetupView() } label: {
            iconRow("externaldrive.fill", Theme.green, "Google Drive", model.driveConnected ? "Finished files are saved there" : "Optional. Finished files stay on this iPhone")
          }
          NavigationLink { BrandKitsView() } label: {
            iconRow("paintpalette.fill", Theme.ice, "Brand kits", model.settings.brands.isEmpty ? "Optional. Files in your company's look, or anyone's" : model.settings.brands.map(\.name).joined(separator: ", "))
          }
          NavigationLink { AgentsSetupView() } label: {
            setupRow(.agents, "My agents", model.settings.agents.isEmpty ? "Connect the ones you've built" : model.settings.agents.map(\.name).joined(separator: ", "))
          }
          NavigationLink { MemoryView() } label: {
            setupRow(.assistant, "Memory", !model.memoryOffers.isEmpty ? "\(model.memoryOffers.count) new from your computer" : model.library.memory.nodes.isEmpty ? "Bring in what Claude knows about you" : "\(model.library.memory.nodes.count) things, on this iPhone" + (model.settings.shareMemory ? " and your computer" : ""))
          }
          Toggle(isOn: $model.settings.memory) { Label("Remember people and projects", systemImage: "point.3.connected.trianglepath.dotted") }
          NavigationLink { CodeSetupView() } label: { setupRow(.code, "Code", codeStatus) }
          NavigationLink { ProjectSettingsView() } label: { iconRow("square.stack.3d.up.fill", Theme.accent, "Projects", model.everyBoard.isEmpty ? CloudThreadsView.status(model.projectHelp) : model.everyBoard.map(\.name).joined(separator: ", ")) }
        } header: {
          SwiftUI.Text("My Claude")
        }

        Section {
          if model.microphoneAllowed {
            Toggle(isOn: $model.settings.handsFree) { Label("“Claude, …” hands-free", systemImage: "waveform") }
            NavigationLink { NameView() } label: {
              iconRow("character.bubble.fill", Theme.accent, "How the glasses hear “Claude”", model.settings.learnedNames.isEmpty ? "Try it here if they don't react" : "Also as " + model.settings.learnedNames.map { "“\($0)”" }.joined(separator: ", "))
            }
          } else {
            Button { Task { voiceRefused = await !model.allowMicrophone() } } label: { Label("Turn on voice", systemImage: "waveform") }
            if voiceRefused { SwiftUI.Text(AskingToggle.microphone).font(.footnote).foregroundStyle(.orange) }
          }
          NavigationLink { ClaudeVoiceView() } label: { iconRow("speaker.wave.2.fill", Theme.accent, "Claude's voice", voiceStatus) }
          Toggle(isOn: $model.settings.headsUps) { Label("Heads-ups", systemImage: "sparkles") }
          if model.notificationsOn == false {
            Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: {
              Label("Notifications are off. Turn them on in iOS Settings", systemImage: "bell.slash").foregroundStyle(.orange)
            }
          } else if model.notificationsOn == true {
            Label("Notifications are on", systemImage: "bell.badge").foregroundStyle(Theme.secondary)
          } else {
            Button { Task { model.notificationsOn = await model.notifier.requestPermission() } } label: { Label("Allow notifications", systemImage: "bell.badge") }
          }
        } header: {
          SwiftUI.Text("Voice and alerts")
        } footer: {
          SwiftUI.Text("Heads-ups are a good morning, a word before you meet someone you owe something, and an offer to remind you of what you promised. They're worked out on this iPhone. " + (model.settings.handsFree
            ? "The glasses' microphone stays on while they're connected to this app, which uses more battery. Anything that doesn't start with “Claude” is thrown away on this phone."
            : "The microphone is off until you press the action button or tap Talk."))
        }

        Section {
          LabeledContent("Status", value: model.glassesStatus.label)
          if model.glassesStatus == .needsRegistration {
            Button("Connect glasses") { Task { await model.glasses.register() } }
          }
          if model.glassesStatus != .connected, model.glassesStatus != .needsRegistration { Button(model.glassesStatus == .closed ? "Open on the glasses" : "Try to connect again") { model.glasses.reopen() } }
          Toggle("Bigger text in answers", isOn: $model.settings.largeText)
          Toggle("Intro and celebration animations", isOn: $model.settings.glassesAnimations)
          Toggle("Keep working when the iPhone is locked", isOn: $model.settings.stayAwake)
          NavigationLink("Try it without glasses") { SimulatedGlassesView() }
          NavigationLink("Microphone test") { MicTestView() }
        } header: {
          SwiftUI.Text("Glasses")
        } footer: {
          SwiftUI.Text("iOS pauses this app when the iPhone is locked, and then buttons on the glasses don't respond. Keeping it working uses more battery.")
        }

        Section {
          AskingToggle(title: "Look", icon: "eye", isOn: model.settings.lookEnabled, refused: AskingToggle.camera) { await model.setLook($0) }
          Toggle(isOn: $model.settings.chatWebSearch) { Label("Web search in answers", systemImage: "globe") }
          Toggle(isOn: $model.settings.agentWebAccess) { Label("Agents can use the web", systemImage: "network") }
          Toggle(isOn: $model.settings.deleteAgentSessions) { Label("Delete agent history when dismissed", systemImage: "trash") }
        } header: {
          SwiftUI.Text("Privacy")
        } footer: {
          SwiftUI.Text("Look takes one photo when you press it or ask Claude to look, and sends it only to Claude. The camera is off the rest of the time, except in the microphone test under Glasses. With the web on, agents can search and open any site.")
        }

        Section {
          Toggle(isOn: $model.settings.autoApprove) { Label("Auto mode for agents", systemImage: "bolt.fill") }
          Toggle(isOn: $model.settings.autoApproveComputer) { Label("Auto mode on my computer", systemImage: "laptopcomputer.trianglebadge.exclamationmark") }
        } header: {
          SwiftUI.Text("Auto mode")
        } footer: {
          SwiftUI.Text("Off, agents ask before steps Anthropic's safety check flags as risky, and Claude Code asks whatever your own rules say it should. On, they carry on without asking. Agents work in the cloud, away from your things. Your computer has your real files, so it has its own switch.")
        }

        Section {
          Picker(selection: $model.settings.budgetCents) {
            ForEach([200, 500, 1000, 2500], id: \.self) { SwiftUI.Text("$\($0 / 100)").tag($0) }
            SwiftUI.Text("No limit").tag(0)
          } label: { Label("Most one agent job can cost", systemImage: "dollarsign.circle") }
          Picker(selection: $model.settings.dailyCents) {
            SwiftUI.Text("No limit").tag(0)
            ForEach([100, 200, 500, 1000, 2500], id: \.self) { SwiftUI.Text("$\($0 / 100)").tag($0) }
          } label: { Label("Most a day can cost", systemImage: "calendar.badge.clock") }
          LabeledContent("Today", value: "About \(Spend.dollars(model.library.spend.today()))")
          LabeledContent("This month", value: "About \(Spend.dollars(model.library.spend.month()))")
        } header: {
          SwiftUI.Text("Spending")
        } footer: {
          SwiftUI.Text("At its limit a job stops and asks if it can spend more. At the day's limit, Claude tells you instead of answering. These totals are an estimate for this iPhone. platform.claude.com has the real bill, and is where to set a monthly limit. Work on your own computer uses your Claude plan and isn't counted.")
        }

        Section("What leaves this phone") {
          PrivacyRow(icon: "lock.shield", title: "Your questions and Look photos",
                     detail: "Go straight from this iPhone to Anthropic with your key. Anthropic doesn't train on API data by default. If you connect your own computer, they go through it while it's awake, on your Claude account, and that account's privacy settings apply. You can change that under Local or Remote.")
          PrivacyRow(icon: "waveform", title: "Your voice",
                     detail: "Turned into text by Meta's speech feature on the glasses side. This app only gets the text. What you say to Claude goes to Claude, a question already when you pause, and so does what Assistant hears while it's on. Everything else is thrown away on this phone.")
          PrivacyRow(icon: "mic", title: "The microphone test",
                     detail: "Records only while you run it, for a few seconds each time, and can pick up people near you. The recordings stay on this iPhone, which also turns them into text, until you delete them.")
          PrivacyRow(icon: "speaker.wave.2", title: "Claude's voice",
                     detail: "Off until you add an ElevenLabs key. Then what Claude says out loud goes to ElevenLabs to become sound: answers or their first line, what it asks and plans for a job, its question about a report, the report if you have it read out, heads-ups, what your Projects ask and answer, and names of jobs, threads, reminders and meetings. Never code or commands. ElevenLabs keeps it, under your account's settings there.")
          PrivacyRow(icon: "note.text", title: "Notes and memory",
                     detail: "Saved on this iPhone, encrypted, and left out of backups. What relates to a question or an agent's job goes to Claude with it. If you turn on Use on my computer in Memory, your computer keeps a copy that Claude there can look things up in. Asking for slides or a document from a note sends that note.")
          PrivacyRow(icon: "person.crop.circle", title: "About you and your calendar",
                     detail: "Your name, city and what you do go to Claude with your questions. If you turn the calendar on, the next week goes with questions about your schedule, and Assistant gets the name of the meeting you're in. The app only reads it. What you type in About you is part of your iPhone backup.")
          PrivacyRow(icon: "envelope", title: "Your email",
                     detail: "Only if you turn it on on your own computer. Claude there searches and reads your Gmail when you ask about it, and can't send or change anything. With Claude's voice on, what it says about an email goes to ElevenLabs like any other answer.")
          PrivacyRow(icon: "laptopcomputer", title: "Your own computer",
                     detail: "If you connect one, what you send there goes over your private network, and Cowork and Claude Code there use your Claude account.")
          PrivacyRow(icon: "square.stack.3d.up", title: "Your Claude projects",
                     detail: "Only if you connect them. Their threads report to your own computer: titles, steps, messages, questions and links to what they made. When one needs your yes, also exactly what it would do, like a command or the change to a file. No other code or files. Your computer keeps the last two weeks, and this iPhone keeps none of it.")
          PrivacyRow(icon: "externaldrive", title: "Files agents make",
                     detail: "Saved on this iPhone. They go to your Google Drive only if you connect it, and this app can only see files it put there.")
          PrivacyRow(icon: "paintpalette", title: "Brand kits",
                     detail: "Each kit's logo and template stay on this iPhone until an agent makes something with that kit. Then they're added to your own Anthropic account. Removing them here removes them there.")
          PrivacyRow(icon: "chevron.left.forwardslash.chevron.right", title: "GitHub",
                     detail: "If you add a token, it's kept in the iPhone's Keychain and in a vault in your own Anthropic account. Anthropic uses it to reach the repositories you list. The agent never sees it.")
          PrivacyRow(icon: "ladybug", title: "Feedback you log",
                     detail: "Goes on a GitHub page that everyone can read, logged by your own computer with the account signed in there. Claude leaves out names, projects and what you talked about, this iPhone checks again, and you read the exact text before it goes. What you said yourself only goes to Claude, and is deleted here once the report is logged.")
          PrivacyRow(icon: "chart.bar.xaxis", title: "Meta toolkit analytics",
                     detail: "Turned off in this app (no usage or crash reports from the toolkit).")
          PrivacyRow(icon: "eyeglasses", title: "Your glasses themselves",
                     detail: "Still run Meta's software. Check privacy settings in the Meta AI app, and say “Hey Meta, open Claude” to use Claude instead of Meta AI.")
        }

        Section {
          NavigationLink { FeedbackView() } label: {
            iconRow("ladybug.fill", Theme.accent, "Feedback", model.reports.contains(where: \.needsYou) ? "A report is waiting for you" : "Say “Claude, I found a bug”, or write it here")
          }
        }

        Section { NavigationLink { EraseView() } label: { Label("Erase everything", systemImage: "trash").foregroundStyle(.red) } }

        Section {
          Button("Start a fresh conversation") { model.newConversation() }
        } footer: {
          SwiftUI.Text("Chats are never saved. They're gone when the app closes, and Claude starts fresh after 15 quiet minutes.")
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
  var voiceStatus: String {
    guard model.voice != nil else { return "Optional. Hear answers on the glasses" }
    let name = SpeakingVoice.british.first { $0.id == model.settings.voiceId }?.name ?? "Your own voice"
    return switch model.settings.speech {
    case .off: "Off"
    case .short: "\(name), one short line"
    case .everything: "\(name), whole answers"
    }
  }

  var aboutStatus: String { [model.settings.situation.name, model.settings.situation.city].filter { !$0.isEmpty }.joined(separator: ", ") + (model.settings.calendar ? " · Calendar on" : "") }

  var codeStatus: String {
    let names = model.settings.code.targets.map(\.name)
    if names.isEmpty { return "Optional. For building software" }
    return model.codeReady ? "On \(model.codeLabel)" + (names.count > 1 ? " · \(names.count) set up" : "") : "Needs setup"
  }

  var placesStatus: String {
    if !model.isSetUp { return "Your Mac on your Claude plan, or an API key" }
    return switch model.placeForAll {
    case .local: "Local. Your Mac does everything, on your plan"
    case .remote: "Remote. Your API key does everything"
    case nil: "Your defaults: " + Work.allCases.map { "\($0 == .files ? "Documents" : $0 == .web ? "Web questions" : $0.name) \(model.settings.places.place(for: $0).name)" }.joined(separator: ", ")
    }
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
        SwiftUI.Text(detail).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
      }
    }
  }

  func setupRow(_ mode: Mode, _ title: String, _ detail: String) -> some View {
    HStack(spacing: 12) {
      ModeMark(mode: mode, size: 28)
      VStack(alignment: .leading, spacing: 2) {
        SwiftUI.Text(title).font(.body.weight(.semibold))
        SwiftUI.Text(detail).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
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

/// The app without a pair of glasses in hand.
struct SimulatedGlassesView: View {
  @Environment(AppModel.self) private var model
  var body: some View {
    @Bindable var model = model
    Form {
      Section {
        Toggle("Use simulated glasses", isOn: $model.settings.simulatedGlasses)
        if model.settings.simulatedGlasses {
          SimulatedGlassesPreview(controller: model.glasses).aspectRatio(1, contentMode: .fit).listRowInsets(EdgeInsets())
          Button("Say “what's the weather”") { model.glasses.simulateSpeech("Claude, what's the weather today") }
        }
      } footer: { SwiftUI.Text("Shows what the glasses would show, right here. Turn it off to use real ones.") }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Try it without glasses").navigationBarTitleDisplayMode(.inline)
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
