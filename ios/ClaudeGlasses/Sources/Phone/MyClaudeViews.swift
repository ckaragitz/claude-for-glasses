import AuthenticationServices
import ClaudeKit
import CryptoKit
import SwiftUI

// Settings → My Claude: the key, the Mac and Google Drive, each on its own screen.

struct KeySetupView: View {
  @Environment(AppModel.self) private var model
  @State private var draft = ""

  var body: some View {
    Form {
      Section {
        if model.hasKey {
          Label("Key saved in this iPhone's Keychain", systemImage: "key.fill").foregroundStyle(Theme.accent)
          Button("Remove key", role: .destructive) { model.removeKey() }
        } else {
          SecureField("sk-ant-…", text: $draft).textInputAutocapitalization(.never).autocorrectionDisabled()
          Button("Save key") { model.saveKey(draft); draft = "" }.disabled(draft.isEmpty)
        }
      } footer: {
        SwiftUI.Text("Create one at console.anthropic.com. It stays on this phone (never iCloud) and is only sent to api.anthropic.com.")
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Claude API key").navigationBarTitleDisplayMode(.inline)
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
          Button("Disconnect", role: .destructive) { model.disconnectDrive() }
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
