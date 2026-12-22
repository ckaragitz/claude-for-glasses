import ClaudeKit
import SwiftUI

/// Loads what's in the wearer's Anthropic account: agents, environments and vaults.
@MainActor
@Observable
final class AccountLoader {
  var agents: [AccountItem] = []
  var environments: [AccountItem] = []
  var vaults: [AccountItem] = []
  var loading = false
  var problem: String?

  func load() async {
    guard let key = KeyStore.load() else { return }
    loading = true
    defer { loading = false }
    let d = AccountDirectory(config: ClaudeConfig(apiKey: key))
    do {
      async let a = d.agents()
      async let e = d.environments()
      async let v = d.vaults()
      (agents, environments, vaults) = try await (a, e, v)
      problem = nil
    } catch {
      problem = (error as? ClaudeAPIError)?.description ?? error.localizedDescription
    }
  }

  func connect(_ item: AccountItem) -> ConnectedAgent {
    let match = AccountDirectory.bestMatch(for: item, environments: environments, vaults: vaults)
    return ConnectedAgent(id: item.id, name: item.name, detail: item.detail, environmentId: match.environment ?? "", vaultIds: match.vaults)
  }
}

/// Connect your own agents. Deploy one, pull to refresh, tap it, and call it by name.
struct AgentsSetupView: View {
  @Environment(AppModel.self) private var model
  @State private var account = AccountLoader()
  @State private var editing: ConnectedAgent?

  private var others: [AccountItem] {
    // The two agents this app made for itself aren't something to connect.
    account.agents.filter { a in !model.settings.agents.contains { $0.id == a.id } && !model.ownAgentIds.contains(a.id) }
  }

  var body: some View {
    List {
      if !model.hasKey {
        SwiftUI.Text("Add your Claude API key in Settings first. Your agents live in that Anthropic account.").foregroundStyle(Theme.secondary)
      }
      if !model.settings.agents.isEmpty {
        Section {
          ForEach(model.settings.agents) { a in
            Button { editing = a } label: {
              HStack(spacing: 12) {
                ClawdView(mood: .happy, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                  SwiftUI.Text(a.name).font(.body.weight(.semibold))
                  SwiftUI.Text("“Claude, ask \(a.name) to…”").font(.caption).foregroundStyle(Theme.accent)
                }
              }
            }
            .buttonStyle(.plain)
          }
          .onDelete { model.settings.agents.remove(atOffsets: $0) }
        } header: { SwiftUI.Text("Connected") }
      }
      if model.hasKey {
        Section {
          if account.loading && account.agents.isEmpty { ProgressView() }
          if let p = account.problem { SwiftUI.Text(p).font(.footnote).foregroundStyle(.orange) }
          ForEach(others) { a in
            Button { connect(a) } label: {
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  SwiftUI.Text(a.name).font(.body.weight(.semibold))
                  if !a.detail.isEmpty { SwiftUI.Text(a.detail).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2) }
                }
                Spacer()
                SwiftUI.Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(Theme.accent)
              }
            }
            .buttonStyle(.plain)
          }
          if !account.loading, account.problem == nil, others.isEmpty {
            SwiftUI.Text("No other agents in your account yet.").font(.footnote).foregroundStyle(Theme.secondary)
          }
        } header: { SwiftUI.Text("In your Anthropic account") } footer: {
          SwiftUI.Text("Just deployed one? Pull down to refresh.")
        }
      }
    }
    .scrollContentBackground(.hidden).background(Theme.background)
    .navigationTitle("Your agents").navigationBarTitleDisplayMode(.inline)
    .refreshable { await account.load() }
    .task { await account.load() }
    .sheet(item: $editing) { a in
      ConnectAgentSheet(agent: a, account: account) { saved in
        model.settings.agents.removeAll { $0.id == saved.id }
        model.settings.agents.append(saved)
      }
    }
  }

  /// One tap when it's clear where the agent runs. Otherwise ask.
  private func connect(_ item: AccountItem) {
    let a = account.connect(item)
    if a.environmentId.isEmpty || (!item.servers.isEmpty && a.vaultIds.isEmpty && !account.vaults.isEmpty) { editing = a } else {
      withAnimation { model.settings.agents.append(a) }
    }
  }
}

struct ConnectAgentSheet: View {
  @Environment(\.dismiss) private var dismiss
  @State var agent: ConnectedAgent
  var account: AccountLoader
  var save: (ConnectedAgent) -> Void

  var body: some View {
    NavigationStack {
      Form {
        Section {
          TextField("Name", text: $agent.name)
        } header: { SwiftUI.Text("What you'll call it") } footer: { SwiftUI.Text("Short and easy to say.") }
        Section {
          if account.environments.isEmpty {
            SwiftUI.Text("No environments found. Create one in the Claude Console, then come back.").foregroundStyle(Theme.secondary)
          }
          Picker("Environment", selection: $agent.environmentId) {
            if agent.environmentId.isEmpty { SwiftUI.Text("Choose…").tag("") }
            ForEach(account.environments) { SwiftUI.Text($0.name).tag($0.id) }
          }
        } header: { SwiftUI.Text("Where it runs") }
        if !account.vaults.isEmpty {
          Section {
            ForEach(account.vaults) { v in
              Toggle(v.name, isOn: Binding(
                get: { agent.vaultIds.contains(v.id) },
                set: { on in if on { agent.vaultIds.append(v.id) } else { agent.vaultIds.removeAll { $0 == v.id } } }))
            }
          } header: { SwiftUI.Text("Sign-ins it can use") } footer: {
            SwiftUI.Text("Vaults hold the tokens for the services it connects to.")
          }
        }
      }
      .scrollContentBackground(.hidden).background(Theme.background)
      .navigationTitle("Connect agent").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { save(agent); dismiss() }
            .disabled(agent.environmentId.isEmpty || agent.name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
      }
    }
  }
}
