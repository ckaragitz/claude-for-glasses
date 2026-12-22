import ClaudeKit
import SwiftUI

/// Optional Code mode, set up once. Pick how Claude codes for you:
/// the coding agent (easy, needs a GitHub token) or your own Claude Code
/// running on your Mac or an always-on server.
struct CodeSetupView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  @State private var backend: CodeBackend = .agent
  @State private var repos: [String] = []
  @State private var newRepo = ""
  @State private var pullRequests = true
  @State private var githubToken = ""
  @State private var serverURL = ""
  @State private var serverToken = ""
  @State private var testing = false
  @State private var testResult: String?
  @State private var testOK = false

  var body: some View {
    Form {
      Section {
        BackendCard(
          selected: backend == .agent, icon: "sparkles", title: "Claude coding agent",
          badge: "Easiest",
          detail: "A developer agent in Anthropic's cloud that works in your GitHub repos: branches, tests and pull requests. Uses your Claude API key.")
          .onTapGesture { withAnimation(.spring(duration: 0.3)) { backend = .agent } }
        BackendCard(
          selected: backend == .server, icon: "laptopcomputer.and.iphone", title: "My Claude Code",
          badge: nil,
          detail: "Your own Claude Code on your Claude plan, running on your Mac (pick up the sessions you left at your desk) or an always-on server.")
          .onTapGesture { withAnimation(.spring(duration: 0.3)) { backend = .server } }
      } header: {
        SwiftUI.Text("How should Claude code for you?")
      }
      .listRowBackground(Color.clear)
      .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))

      if backend == .agent { agentSection } else { serverSection }

      Section {
        Button {
          save()
        } label: {
          SwiftUI.Text(model.settings.code.enabled ? "Save changes" : "Turn on Code mode").frame(maxWidth: .infinity).bold()
        }
        .disabled(!canSave)
        if model.settings.code.enabled {
          Button("Turn off Code mode", role: .destructive) {
            model.removeCodeSetup()
            dismiss()
          }
        }
      } footer: {
        SwiftUI.Text("Tokens are saved only in this iPhone's Keychain (never iCloud).")
      }
    }
    .scrollContentBackground(.hidden)
    .background(Theme.background)
    .navigationTitle("Code mode")
    .navigationBarTitleDisplayMode(.inline)
    .onAppear(perform: load)
  }

  // MARK: Coding agent

  @ViewBuilder private var agentSection: some View {
    Section {
      ForEach(repos, id: \.self) { repo in
        Label(repo, systemImage: "book.closed").font(.system(.body, design: .monospaced))
      }
      .onDelete { repos.remove(atOffsets: $0) }
      HStack {
        TextField("owner/repo", text: $newRepo)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
          .font(.system(.body, design: .monospaced))
          .onSubmit(addRepo)
        Button("Add", action: addRepo).disabled(cleanRepo == nil)
      }
    } header: {
      SwiftUI.Text("Repositories")
    } footer: {
      SwiftUI.Text("Say the repo's name in your task (\"in family-photos, …\"). Otherwise the first one is used.")
    }

    Section {
      SecureField(model.hasGitHubToken ? "Saved: enter a new one to replace it" : "github_pat_…", text: $githubToken)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
      Toggle(isOn: $pullRequests) { Label("Open pull requests", systemImage: "arrow.triangle.pull") }
    } header: {
      SwiftUI.Text("GitHub access")
    } footer: {
      SwiftUI.Text("Create a fine-grained token on GitHub for just these repos, with Contents: read and write (and Pull requests: read and write to open PRs). Anthropic adds it to git and GitHub requests for the agent. The agent's sandbox never sees it.")
    }
  }

  // MARK: Your Claude Code

  @ViewBuilder private var serverSection: some View {
    Section {
      TextField("https://my-mac.tailnet.ts.net", text: $serverURL)
        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
      SecureField(model.hasCodeServerToken ? "Saved: enter a new one to replace it" : "Pairing token", text: $serverToken)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
      Button {
        Task {
          testing = true
          testResult = await model.testCodeServer(url: serverURL, token: serverToken)
          testOK = testResult == nil
          if testOK { testResult = "Connected. Claude Code is ready." }
          testing = false
        }
      } label: {
        HStack {
          SwiftUI.Text("Test connection")
          Spacer()
          if testing { ProgressView() }
          else if testResult != nil {
            SwiftUI.Image(systemName: testOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
              .foregroundStyle(testOK ? Theme.accent : .orange)
          }
        }
      }
      .disabled(serverURL.isEmpty || testing)
      if let testResult {
        SwiftUI.Text(testResult).font(.footnote).foregroundStyle(testOK ? Theme.secondary : .orange)
      }
    } header: {
      SwiftUI.Text("Your Claude Code server")
    } footer: {
      SwiftUI.Text("Run the Claude Code server from this project's code-server folder on your Mac (deploy/mac/install.sh) or on a cloud VM (deploy/gcp). It prints the address and pairing token. Your Claude sign-in stays on that machine.")
    }

    Section("What you get") {
      PrivacyRow(icon: "figure.walk", title: "Walked away from your desk?",
                 detail: "Your recent Claude Code sessions show up on the glasses. Pick one and say what to look into.")
      PrivacyRow(icon: "moon.zzz", title: "Laptop closed?",
                 detail: "Run the server on an always-on VM and start new sessions any time.")
      PrivacyRow(icon: "checkmark.shield", title: "Same rules as your terminal",
                 detail: "Anything Claude Code would ask you about shows up as Allow / Deny on the glasses, unless auto mode is on.")
    }
  }

  // MARK: Logic

  private var cleanRepo: String? {
    var r = newRepo.trimmingCharacters(in: .whitespacesAndNewlines)
    for prefix in ["https://github.com/", "http://github.com/", "github.com/"] where r.lowercased().hasPrefix(prefix) {
      r = String(r.dropFirst(prefix.count))
    }
    if r.hasSuffix(".git") { r = String(r.dropLast(4)) }
    let parts = r.split(separator: "/")
    guard parts.count == 2, !repos.contains(r) else { return nil }
    return r
  }

  private func addRepo() {
    guard let r = cleanRepo else { return }
    withAnimation { repos.append(r) }
    newRepo = ""
  }

  private var canSave: Bool {
    switch backend {
    case .agent: !repos.isEmpty && (model.hasGitHubToken || !githubToken.isEmpty)
    case .server: !serverURL.isEmpty && (model.hasCodeServerToken || !serverToken.isEmpty)
    }
  }

  private func load() {
    let c = model.settings.code
    backend = c.backend
    repos = c.repos
    pullRequests = c.pullRequests
    serverURL = c.serverURL
  }

  private func save() {
    if let r = cleanRepo { repos.append(r) }
    let settings = CodeSettings(enabled: true, backend: backend, repos: repos, serverURL: serverURL, pullRequests: pullRequests)
    model.saveCodeSetup(settings, githubToken: githubToken, serverToken: serverToken)
    githubToken = ""
    serverToken = ""
    dismiss()
  }
}

private struct BackendCard: View {
  var selected: Bool
  var icon: String
  var title: String
  var badge: String?
  var detail: String

  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      SwiftUI.Image(systemName: icon)
        .font(.title2)
        .foregroundStyle(selected ? Theme.accent : Theme.secondary)
        .frame(width: 34)
        .symbolEffect(.bounce, value: selected)
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          SwiftUI.Text(title).font(.headline)
          if let badge { Pill(text: badge, color: Theme.accent) }
        }
        SwiftUI.Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
      }
      Spacer(minLength: 0)
      SwiftUI.Image(systemName: selected ? "checkmark.circle.fill" : "circle")
        .foregroundStyle(selected ? Theme.accent : Theme.secondary)
    }
    .padding(16)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18))
    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(selected ? Theme.accent : Theme.hairline, lineWidth: selected ? 1.5 : 1))
    .contentShape(Rectangle())
  }
}
