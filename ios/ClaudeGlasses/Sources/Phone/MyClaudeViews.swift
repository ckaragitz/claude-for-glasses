import AuthenticationServices
import ClaudeKit
import CryptoKit
import SwiftUI
import UIKit

// Settings → My Claude: the key, the Mac and Google Drive, each on its own screen.

/// A switch that needs a permission somewhere else. It says why when it won't stay on.
struct AskingToggle: View {
  var title: String
  var icon: String
  var isOn: Bool
  var refused: String
  /// iOS only asks once, so after a no it has to be changed in its Settings.
  var inSettings = false
  var turn: (Bool) async -> Bool
  @State private var failed = false

  var body: some View {
    Toggle(isOn: Binding(get: { isOn }, set: { on in Task { failed = await !turn(on) } })) { Label(title, systemImage: icon) }
    if failed, !isOn {
      if inSettings {
        Button { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } } label: { SwiftUI.Text(refused).font(.footnote) }.tint(Color.orange)
      } else { SwiftUI.Text(refused).font(.footnote).foregroundStyle(.orange) }
    }
  }

  static let camera = "Look didn't turn on. With your glasses connected, allow the camera for Claude in the Meta AI app, then try again."
  static let microphone = "Voice didn't turn on. With your glasses connected, allow the microphone for Claude in the Meta AI app, then try again."
}

/// Where a key comes from, and an easy way to put it in.
struct KeyHelp: View {
  @Binding var key: String
  var body: some View {
    HStack {
      Link("Get a key", destination: URL(string: "https://platform.claude.com/settings/keys")!).font(.subheadline.weight(.semibold))
      Spacer()
      PasteButton(payloadType: String.self) { s in Task { @MainActor in key = (s.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines) } }
        .buttonBorderShape(.capsule).tint(Theme.raised)
    }
  }
}

struct KeySetupView: View {
  @Environment(AppModel.self) private var model
  @State private var draft = ""
  @State private var checking = false
  @State private var problem: String?
  @State private var confirming = false

  var body: some View {
    Form {
      Section {
        if model.hasKey {
          Label("Key saved in this iPhone's Keychain", systemImage: "key.fill").foregroundStyle(Theme.accent)
          Button("Remove key", role: .destructive) { confirming = true }
            .confirmationDialog("Remove the key from this iPhone?", isPresented: $confirming, titleVisibility: .visible) {
              Button("Remove key", role: .destructive) { model.removeKey(); problem = nil }
            } message: { SwiftUI.Text("Your Mac answers from then on, if it's connected. Agents and files in your Anthropic account stay there. To delete those too, use Erase everything in Settings.") }
        } else {
          SecureField("sk-ant-…", text: $draft).textInputAutocapitalization(.never).autocorrectionDisabled()
          KeyHelp(key: $draft)
          Button(checking ? "Checking…" : "Save key") {
            checking = true
            Task {
              problem = await model.saveKey(draft)
              checking = false
              if model.hasKey { draft = "" }
            }
          }
          .disabled(draft.isEmpty || checking)
        }
        if let problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
      } footer: {
        SwiftUI.Text("Create one at platform.claude.com. It stays on this phone (never iCloud) and is only sent to api.anthropic.com.")
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Claude API key").navigationBarTitleDisplayMode(.inline)
  }
}

/// Who they are, where, and their calendar: what makes "what's next?" and "do I need a coat?" just work.
struct AboutYouView: View {
  @Environment(AppModel.self) private var model
  @State private var copied = false
  @State private var me = Situation()

  var body: some View {
    Form {
      Section {
        TextField("Your name", text: $me.name).textContentType(.givenName)
        TextField("What you do, your family, and anything Claude should know", text: $me.about, axis: .vertical).lineLimit(2...12)
        TextField("City", text: $me.city).textContentType(.addressCity)
      } footer: {
        if !me.away.isEmpty { Button("You're in \(me.away) for now. Tap when you're home") { me.away = "" }.font(.footnote) }
        SwiftUI.Text("Kept on this iPhone and sent to Claude with your questions. Your city also helps web searches. The app never looks up where you are.")
      }
      Section {
        Button(copied ? "Copied. Paste it in a chat in the Claude app" : "Copy a question for the Claude app", systemImage: copied ? "checkmark" : "doc.on.doc") {
          UIPasteboard.general.string = "Write a short profile of me from what you remember about me: who I am, my family, my work and projects, where I live, and what I like. Plain sentences, under 300 words. Leave out anything you're not sure of."
          copied = true
        }
      } header: {
        SwiftUI.Text("Bring what Claude knows about you")
      } footer: {
        SwiftUI.Text("This app can't read the Claude app's memory. Ask Claude there with this question, copy the answer, and paste it above.")
      }
      Section {
        AskingToggle(title: "Use my calendar", icon: "calendar", isOn: model.settings.calendar,
                     refused: "Calendar access is off. Turn it on in iOS Settings", inSettings: true) { await model.setCalendar($0) }
      } footer: {
        SwiftUI.Text("Then you can say “Claude, brief me” or “prep me for my next meeting”. The next week goes to Claude only with a question about your schedule. Assistant gets the name of the meeting you're in and who's invited.")
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("About you").navigationBarTitleDisplayMode(.inline)
    .onAppear { me = model.settings.situation }
    .onDisappear { model.settings.situation = me }
  }
}

/// Everything this app keeps, here and in the wearer's Anthropic account.
struct EraseView: View {
  @Environment(AppModel.self) private var model
  @State private var confirming = false
  @State private var working = false
  @State private var left: [String]?
  @AppStorage("onboarded") private var onboarded = false

  var body: some View {
    Form {
      Section {
        PrivacyRow(icon: "iphone", title: "On this iPhone", detail: "Notes, memory, reminders, chats, settings, your brand kits, and every key and sign-in.")
        PrivacyRow(icon: "cloud", title: "In your Anthropic account", detail: "The agents this app made, their history and files, the design skills with your brand kits' files, and the GitHub token.")
        PrivacyRow(icon: "folder", title: "Not erased", detail: "Finished files in the Files app or your Google Drive, agents you built yourself, and anything on your own computer. Anthropic keeps API messages for a limited time under its own policy.")
      }
      Section {
        Button(role: .destructive) { confirming = true } label: { if working { HStack { ProgressView(); SwiftUI.Text("Erasing…") } } else { SwiftUI.Text("Erase everything") } }
          .disabled(working)
        if let left {
          if left.isEmpty {
            Label("All erased", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.green)
            Button("Start over") { onboarded = false }
          } else {
            SwiftUI.Text("This iPhone is clear, but these are left: \(left.joined(separator: ", ")). \(model.hasKey ? "Your key is still here so you can try again." : "If any are in your Anthropic account, deleting them takes your key, so add it back and try again.") You can also delete those at platform.claude.com.")
              .font(.footnote).foregroundStyle(.orange)
          }
        }
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Erase everything").navigationBarTitleDisplayMode(.inline)
    .confirmationDialog("Erase everything? This can't be undone.", isPresented: $confirming, titleVisibility: .visible) {
      Button("Erase everything", role: .destructive) {
        working = true
        Task { left = await model.eraseEverything(); working = false }
      }
    }
  }
}

/// The wearer's own computers: for slides and docs in Cowork, and for Claude Code if they use it.
struct MacSetupView: View {
  @Environment(AppModel.self) private var model
  private var computers: [CodeTarget] { model.settings.code.targets.filter { $0.backend == .server } }

  var body: some View {
    if computers.isEmpty {
      TargetEditor(target: CodeTarget(id: UUID().uuidString, name: "My Mac", backend: .server), isNew: true)
    } else {
      List {
        Section {
          ForEach(computers) { t in
            NavigationLink { TargetEditor(target: t, isNew: false) } label: {
              VStack(alignment: .leading, spacing: 2) {
                SwiftUI.Text(t.name).font(.body.weight(.semibold))
                SwiftUI.Text(model.detail(of: t)).font(.footnote).foregroundStyle(Theme.secondary)
              }
            }
          }
          NavigationLink { TargetEditor(target: CodeTarget(id: UUID().uuidString, name: "My other Mac", backend: .server), isNew: true) } label: {
            Label("Connect another", systemImage: "plus")
          }
        } footer: {
          SwiftUI.Text("Slides and docs open in Cowork here. When it's asleep or locked, a Claude agent makes them instead.")
        }
      }
      .scrollContentBackground(.hidden).background(Theme.background)
      .navigationTitle("My Mac").navigationBarTitleDisplayMode(.inline)
    }
  }
}

struct DriveSetupView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.webAuthenticationSession) private var signIn
  @State private var clientId = ""
  @State private var problem: String?
  @State private var busy = false

  var body: some View {
    Form {
      if model.driveConnected {
        Section {
          Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.green)
          Button("Disconnect", role: .destructive) { Task { if await !model.disconnectDrive() { problem = "Signed out here, but Google couldn't be told. You can remove Claude at myaccount.google.com/permissions." } } }
        } footer: {
          SwiftUI.Text("Files your agents make are saved in your Drive. This app can only see files it put there.")
        }
      } else {
        Section {
          TextField("…apps.googleusercontent.com", text: $clientId)
            .textInputAutocapitalization(.never).autocorrectionDisabled().font(.system(.footnote, design: .monospaced))
          Button(busy ? "Connecting…" : "Connect Google Drive") { Task { await connect() } }.disabled(busy || GoogleDrive(clientId: clientId) == nil)
          if let problem { SwiftUI.Text(problem).font(.footnote).foregroundStyle(.orange) }
        } header: { SwiftUI.Text("Google client ID") } footer: {
          SwiftUI.Text("Optional. Without it, finished files stay on this iPhone, and Share sends them anywhere.")
        }
        Section("Get a client ID (once)") {
          PrivacyRow(icon: "1.circle.fill", title: "Make a project", detail: "At console.cloud.google.com, then turn on the Google Drive API for it.")
          PrivacyRow(icon: "2.circle.fill", title: "Make an iOS client", detail: "Under Google Auth Platform, Clients. The bundle ID is \(Bundle.main.bundleIdentifier ?? "this app's").")
          PrivacyRow(icon: "3.circle.fill", title: "Publish it", detail: "Under Audience. Left in testing, Google signs you out every week.")
          PrivacyRow(icon: "4.circle.fill", title: "Paste the client ID above", detail: "It isn't a secret. Your sign-in stays in this iPhone's Keychain.")
        }
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Google Drive").navigationBarTitleDisplayMode(.inline)
    .onAppear { clientId = model.settings.googleClientId }
  }

  private func connect() async {
    guard let drive = GoogleDrive(clientId: clientId) else { return }
    busy = true
    problem = nil
    defer { busy = false }
    let verifier = Self.random(), state = Self.random()
    let challenge = Self.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    do {
      let back = try await signIn.authenticate(using: drive.signInURL(state: state, challenge: challenge), callbackURLScheme: drive.scheme)
      model.connectedDrive(clientId: drive.clientId, refreshToken: try await drive.finish(back, state: state, verifier: verifier))
      if !model.driveConnected { problem = "Couldn't save the sign-in on this iPhone." }
    } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
    } catch { problem = error.localizedDescription }
  }

  private static func random() -> String {
    var g = SystemRandomNumberGenerator()
    return base64url(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &g) }))
  }
  private static func base64url(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }
}
