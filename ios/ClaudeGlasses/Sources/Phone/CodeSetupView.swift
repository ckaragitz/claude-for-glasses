import ClaudeKit
import SwiftUI

/// Code mode's destinations: set up as many as you like, one is active, switching is one tap.
struct CodeSetupView: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    List {
      if !model.settings.code.targets.isEmpty {
        Section {
          ForEach(model.settings.code.targets) { t in
            HStack(spacing: 12) {
              Button { model.useTarget(t.id) } label: {
                SwiftUI.Image(systemName: t.id == model.settings.code.active?.id ? "checkmark.circle.fill" : "circle")
                  .font(.title3).foregroundStyle(Theme.green)
              }
              .buttonStyle(.plain).accessibilityLabel("Use \(t.name)")
              NavigationLink { TargetEditor(target: t, isNew: false) } label: {
                VStack(alignment: .leading, spacing: 2) {
                  SwiftUI.Text(t.name).font(.body.weight(.semibold))
                  SwiftUI.Text(model.detail(of: t)).font(.footnote).foregroundStyle(Theme.secondary)
                }
              }
            }
          }
          .onDelete { offsets in offsets.map { model.settings.code.targets[$0].id }.forEach { model.removeTarget($0) } }
        } header: { SwiftUI.Text("Send code to") } footer: {
          SwiftUI.Text("The checked one is used until you switch. On the glasses, say “Claude, switch to” and its name.")
        }
      }
      Section {
        NavigationLink {
          TargetEditor(target: CodeTarget(id: newId, name: "Coding agent", backend: .agent), isNew: true)
        } label: {
          BackendCard(icon: "sparkles", title: "Claude coding agent", badge: "Easiest",
                      detail: "Works in your GitHub repos from Anthropic's cloud: branches, tests and pull requests. Nothing to install. Uses your API key.")
        }
        NavigationLink {
          TargetEditor(target: CodeTarget(id: newId, name: "My Mac", backend: .server), isNew: true)
        } label: {
          BackendCard(icon: "terminal.fill", title: "My Mac or cloud VM", badge: nil,
                      detail: "Claude Code on your own computer and Claude plan. Talk to the terminal you left open, and get its questions on the glasses.")
        }
      } header: { SwiftUI.Text(model.settings.code.targets.isEmpty ? "Where should code run?" : "Add another") } footer: {
        SwiftUI.Text("You can have all of them and switch whenever you like.")
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Where code runs").navigationBarTitleDisplayMode(.inline)
  }

  private var newId: String { UUID().uuidString }
}

/// One place code can run.
struct TargetEditor: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State var target: CodeTarget
  var isNew: Bool

  @State private var account = AccountLoader()
  @State private var newRepo = ""
  @State private var githubToken = ""
  @State private var serverToken = ""
  @State private var testing = false
  @State private var testResult: String?
  @State private var testOK = false
  @State private var choosing: ConnectedAgent?
  @State private var confirming = false

  var body: some View {
    Form {
      Section { TextField("Name", text: $target.name) } footer: { SwiftUI.Text("What you'll call it out loud.") }
      if target.backend == .agent { agentSection } else { serverSection }
      Section {
        Button { save() } label: { SwiftUI.Text(isNew ? "Add" : "Save").frame(maxWidth: .infinity).bold() }.disabled(!canSave)
        if !isNew {
          Button("Remove", role: .destructive) { confirming = true }
            .confirmationDialog("Remove \(target.name)?", isPresented: $confirming, titleVisibility: .visible) {
              Button("Remove", role: .destructive) { model.removeTarget(target.id); dismiss() }
            } message: { SwiftUI.Text("Its token is deleted from this iPhone, and so is anything this app made for it in your Anthropic account.") }
        }
      } footer: { SwiftUI.Text("Tokens are saved only in this iPhone's Keychain (never iCloud).") }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle(target.backend == .agent ? "Coding agent" : "My Mac").navigationBarTitleDisplayMode(.inline)
    .task { if target.backend == .agent { await account.load() } }
    .sheet(item: $choosing) { a in ConnectAgentSheet(agent: a, account: account) { target.ownAgent = $0 } }
  }

  // MARK: Coding agent

  @ViewBuilder private var agentSection: some View {
    if model.hasKey {
      Section {
        Picker("Agent", selection: Binding(
          get: { target.ownAgent?.id ?? "" },
          set: { id in
            guard let item = account.agents.first(where: { $0.id == id }) else { target.ownAgent = nil; return }
            let a = account.connect(item)
            if a.environmentId.isEmpty { choosing = a } else { target.ownAgent = a }
          })) {
          SwiftUI.Text("Make one for me").tag("")
          if let own = target.ownAgent, !account.agents.contains(where: { $0.id == own.id }) { SwiftUI.Text(own.name).tag(own.id) }
          ForEach(account.agents.filter { !model.ownAgentIds.contains($0.id) }) { SwiftUI.Text($0.name).tag($0.id) }
        }
      } footer: {
        SwiftUI.Text("Already deployed your own, like the one in this project's agents folder? Pick it here and it uses its own repos and sign-ins.")
      }
    }
    if target.ownAgent == nil {
      Section {
        ForEach(target.repos, id: \.self) { repo in
          Label(repo, systemImage: "book.closed").font(.system(.body, design: .monospaced))
        }
        .onDelete { target.repos.remove(atOffsets: $0) }
        HStack {
          TextField("owner/repo", text: $newRepo)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .font(.system(.body, design: .monospaced))
            .onSubmit(addRepo)
          Button("Add", action: addRepo).disabled(cleanRepo == nil)
        }
      } header: { SwiftUI.Text("Repositories") } footer: {
        SwiftUI.Text("Say the repo's name in your task (\"in family-photos, …\"). Otherwise the first one is used.")
      }

      Section {
        SecureField(model.hasGitHubToken ? "Saved: enter a new one to replace it" : "github_pat_…", text: $githubToken)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
        Toggle(isOn: $target.pullRequests) { Label("Open pull requests", systemImage: "arrow.triangle.pull") }
      } header: { SwiftUI.Text("GitHub access") } footer: {
        SwiftUI.Text("Create a fine-grained token on GitHub for just these repos, with Contents: read and write (and Pull requests: read and write to open PRs). Anthropic adds it to git and GitHub requests for the agent. The agent's sandbox never sees it.")
      }
    }
  }

  // MARK: Your Claude Code

  @ViewBuilder private var serverSection: some View {
    Section {
      VStack(alignment: .leading, spacing: 10) {
        Label("Scan to connect", systemImage: "qrcode.viewfinder").font(.headline).foregroundStyle(Theme.green)
        SwiftUI.Text("On the Mac or VM, run the installer from this project's code-server folder, then:").font(.footnote).foregroundStyle(Theme.secondary)
        PromptLine(text: "npm run pair")
        SwiftUI.Text("Point the iPhone's Camera at the code it shows. For slides and docs in Cowork, run this too and reopen the Claude app:").font(.footnote).foregroundStyle(Theme.secondary)
        PromptLine(text: "npm run cowork")
      }
      .padding(.vertical, 4)
    }
    Section {
      TextField("https://my-mac.tailnet.ts.net", text: $target.serverURL)
        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
      SecureField(model.hasServerToken(target.id) ? "Saved: enter a new one to replace it" : "Pairing token", text: $serverToken)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
      Button {
        Task {
          testing = true
          testResult = await model.testCodeServer(target, token: serverToken)
          testOK = testResult == nil
          if testOK { testResult = "Connected." }
          testing = false
        }
      } label: {
        HStack {
          SwiftUI.Text("Test connection")
          Spacer()
          if testing { ProgressView() }
          else if testResult != nil {
            SwiftUI.Image(systemName: testOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
              .foregroundStyle(testOK ? Theme.green : .orange)
          }
        }
      }
      .disabled(target.serverURL.isEmpty || testing)
      if let testResult {
        SwiftUI.Text(testResult).font(.footnote).foregroundStyle(testOK ? Theme.secondary : .orange)
      }
    } header: { SwiftUI.Text("Or type it in") } footer: {
      SwiftUI.Text("Your Claude sign-in stays on that computer. The phone only holds the pairing token.")
    }

    Section("What you get") {
      PrivacyRow(icon: "rectangle.on.rectangle", title: "Slides and docs in Cowork",
                 detail: "On a Mac, “Claude, let's make a presentation” starts a Cowork session in the Claude app. No Claude Code needed. Mac asleep or locked? An agent makes the file.")
      PrivacyRow(icon: "figure.walk", title: "Use Claude Code? Walk away from it",
                 detail: "Start Claude Code with claude-glasses. What you say lands in that terminal, and its questions come to your glasses.")
      PrivacyRow(icon: "moon.zzz", title: "Laptop closed?",
                 detail: "You'll see it's asleep and can switch in one tap. A cloud VM never sleeps.")
      PrivacyRow(icon: "checkmark.shield", title: "Same rules as your terminal",
                 detail: "Anything Claude Code would ask you about shows up as Allow or Deny on the glasses, unless auto mode is on.")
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
    guard parts.count == 2, !target.repos.contains(r) else { return nil }
    return r
  }

  private func addRepo() {
    guard let r = cleanRepo else { return }
    withAnimation { target.repos.append(r) }
    newRepo = ""
  }

  private var canSave: Bool {
    guard !target.name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
    switch target.backend {
    case .agent: return target.ownAgent != nil || (!target.repos.isEmpty || cleanRepo != nil) && (model.hasGitHubToken || !githubToken.isEmpty)
    case .server: return !target.serverURL.isEmpty && (model.hasServerToken(target.id) || !serverToken.isEmpty)
    }
  }

  private func save() {
    if let r = cleanRepo { target.repos.append(r) }
    model.saveTarget(target, githubToken: githubToken, serverToken: serverToken)
    githubToken = ""
    serverToken = ""
    dismiss()
  }
}

private struct BackendCard: View {
  var icon: String
  var title: String
  var badge: String?
  var detail: String

  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      SwiftUI.Image(systemName: icon).font(.title2).foregroundStyle(Theme.green).frame(width: 34)
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          SwiftUI.Text(title).font(.headline)
          if let badge { Pill(text: badge, color: Theme.green) }
        }
        SwiftUI.Text(detail).font(.footnote).foregroundStyle(Theme.secondary)
      }
    }
    .padding(.vertical, 6)
  }
}
