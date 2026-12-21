import ClaudeKit
import PhotosUI
import SwiftUI

struct HomeView: View {
  @Environment(AppModel.self) private var model
  @State private var draft = ""
  @State private var agentDraft = ""
  @State private var showSettings = false
  @State private var pickedPhoto: PhotosPickerItem?
  @FocusState private var typing: Bool

  private let suggestions = [
    "What's the weather this afternoon?",
    "Explain how a heat pump works",
    "How do I say “where's the station” in Spanish?",
    "A shell one-liner to find big files",
  ]

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          topBar
          if model.isDemo { demoBanner }
          HudMirror(snap: model.snapshot, act: model.actions)
          composer
          if model.chat.done && !model.chat.text.isEmpty { answerActions }
          agentsSection
          if !model.turns.isEmpty { earlier }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 40)
      }
      .scrollDismissesKeyboard(.interactively)
      .background(Theme.background.ignoresSafeArea())
      .sheet(isPresented: $showSettings) { SettingsView() }
      .onChange(of: pickedPhoto) { _, item in
        guard let item else { return }
        Task {
          if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
            model.submit(draft.isEmpty ? "What's in this photo?" : draft, intent: .ask, photo: image)
            draft = ""
          }
          pickedPhoto = nil
        }
      }
    }
  }

  private var topBar: some View {
    HStack(spacing: 10) {
      StarburstView(active: model.chat.isBusy || model.runs.contains { $0.feed.isBusy }, size: 26)
      SwiftUI.Text("Claude").font(Theme.title(26))
      Spacer()
      Pill(text: model.glassesStatus.label, dot: statusColor)
      Button { showSettings = true } label: {
        SwiftUI.Image(systemName: "gearshape.fill").font(.title3).foregroundStyle(Theme.secondary)
      }
      .accessibilityLabel("Settings")
    }
    .padding(.top, 8)
  }

  private var statusColor: Color {
    switch model.glassesStatus {
    case .connected: .green
    case .failed: .red
    case .needsRegistration: Theme.secondary
    default: .yellow
    }
  }

  private var demoBanner: some View {
    Button { showSettings = true } label: {
      HStack(spacing: 12) {
        ClawdView(mood: .idle, size: 34)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text("You're in demo mode").font(.subheadline.weight(.semibold))
          SwiftUI.Text("Add your Claude API key to get real answers.").font(.caption).foregroundStyle(Theme.secondary)
        }
        Spacer()
        SwiftUI.Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
      }
      .padding(14)
      .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    .buttonStyle(.plain)
  }

  private var composer: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        TextField("Ask Claude anything", text: $draft, axis: .vertical)
          .lineLimit(1...4)
          .focused($typing)
          .submitLabel(.send)
          .onSubmit(send)
        PhotosPicker(selection: $pickedPhoto, matching: .images) {
          SwiftUI.Image(systemName: "photo").font(.title3).foregroundStyle(Theme.secondary)
        }
        .accessibilityLabel("Ask about a photo")
        if draft.isEmpty {
          Button { model.listen(.ask) } label: {
            SwiftUI.Image(systemName: "eyeglasses").font(.title3.weight(.semibold))
              .foregroundStyle(.black).padding(9).background(Theme.accent, in: Circle())
          }
          .accessibilityLabel("Talk on the glasses")
        } else {
          Button(action: send) {
            SwiftUI.Image(systemName: "arrow.up").font(.title3.weight(.bold))
              .foregroundStyle(.black).padding(9).background(Theme.accent, in: Circle())
          }
          .accessibilityLabel("Send")
        }
      }
      .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
      .background(Theme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.hairline))

      if model.prompt == nil {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(suggestions, id: \.self) { s in
              Button { model.ask(s) } label: {
                SwiftUI.Text(s).font(.footnote).padding(.horizontal, 12).padding(.vertical, 8)
                  .background(Theme.surface, in: Capsule())
                  .overlay(Capsule().strokeBorder(Theme.hairline))
              }
              .buttonStyle(.plain)
            }
          }
        }
      }
    }
  }

  private var answerActions: some View {
    HStack(spacing: 10) {
      Button { UIPasteboard.general.string = model.chat.text } label: {
        Label("Copy", systemImage: "doc.on.doc")
      }
      Button { model.newConversation() } label: {
        Label("New chat", systemImage: "plus.bubble")
      }
      Spacer()
      if let ms = model.chat.elapsedMs {
        SwiftUI.Text(String(format: "%.1fs", Double(ms) / 1000)).font(.caption).foregroundStyle(Theme.secondary)
      }
    }
    .font(.footnote.weight(.semibold))
    .tint(Theme.accent)
  }

  private func send() {
    let text = draft
    draft = ""
    typing = false
    model.submit(text, intent: .ask)
  }

  // MARK: Agents

  private var agentsSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        SwiftUI.Text("Agents").font(Theme.title(22))
        Spacer()
        if model.settings.autoApprove { Pill(text: "Auto mode", color: Theme.accent) }
      }
      HStack(spacing: 10) {
        TextField("Give an agent a task…", text: $agentDraft)
          .submitLabel(.go)
          .onSubmit(startAgent)
        Button(action: startAgent) {
          SwiftUI.Image(systemName: "wand.and.stars").foregroundStyle(agentDraft.isEmpty ? Theme.secondary : Theme.accent)
        }
        .disabled(agentDraft.isEmpty)
      }
      .padding(14)
      .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

      if model.runs.isEmpty {
        SwiftUI.Text("Agents work in a cloud sandbox on your Anthropic account: research, write files, run code. Long jobs keep going while you do.")
          .font(.footnote).foregroundStyle(Theme.secondary)
      }
      ForEach(model.runs) { run in
        RunCard(run: run)
      }
    }
  }

  private func startAgent() {
    let t = agentDraft.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return }
    agentDraft = ""
    model.startAgent(t)
  }

  private var earlier: some View {
    VStack(alignment: .leading, spacing: 12) {
      SwiftUI.Text("Earlier").font(Theme.title(22))
      ForEach(model.turns) { turn in
        VStack(alignment: .leading, spacing: 8) {
          HStack(spacing: 8) {
            if let p = turn.photo {
              SwiftUI.Image(uiImage: p).resizable().scaledToFill().frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            SwiftUI.Text(turn.prompt).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
          }
          MarkdownText(text: turn.feed.text, size: 15)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
      }
    }
  }
}

struct RunCard: View {
  @Environment(AppModel.self) private var model
  var run: RunModel
  @State private var reply = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 10) {
        ClawdView(mood: run.feed.mood, size: 30)
        VStack(alignment: .leading, spacing: 2) {
          SwiftUI.Text(run.title).font(.headline)
          SwiftUI.Text(run.feed.phaseLabel).font(.caption).foregroundStyle(Theme.accent)
        }
        Spacer()
        Menu {
          Button("Show on glasses") { model.show(.run(run.id)) }
          if run.feed.isBusy { Button("Stop", role: .destructive) { model.stop(runId: run.id) } }
          Button(model.settings.deleteAgentSessions ? "Dismiss and delete" : "Dismiss", role: .destructive) {
            model.dismiss(runId: run.id)
          }
        } label: {
          SwiftUI.Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(Theme.secondary)
        }
      }
      ForEach(run.feed.steps.suffix(4)) { StepRow(step: $0) }
      if !run.feed.text.isEmpty { MarkdownText(text: run.feed.text, size: 15) }
      if let note = run.feed.note { SwiftUI.Text(note).font(.caption).foregroundStyle(Theme.secondary) }
      if let error = run.feed.error { SwiftUI.Text(error).font(.caption).foregroundStyle(.red) }
      if let a = run.feed.approval {
        VStack(alignment: .leading, spacing: 8) {
          SwiftUI.Text("Wants to: \(a.action)").font(.subheadline.weight(.semibold))
          if let code = a.code {
            SwiftUI.Text(code).font(.system(.footnote, design: .monospaced)).foregroundStyle(Theme.accent)
          }
          HStack {
            Button("Allow") { model.decide(runId: run.id, approvalId: a.id, allow: true) }
              .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
            Button("Deny") { model.decide(runId: run.id, approvalId: a.id, allow: false) }
              .buttonStyle(.bordered)
          }
        }
        .padding(12)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
      }
      if run.feed.done {
        HStack {
          TextField("Follow up…", text: $reply).submitLabel(.send).onSubmit(followUp)
          Button(action: followUp) { SwiftUI.Image(systemName: "arrow.up.circle.fill").font(.title2) }
            .tint(Theme.accent).disabled(reply.isEmpty)
        }
      }
    }
    .padding(14)
    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
      .strokeBorder(run.feed.approval != nil ? Theme.accent : Theme.hairline))
  }

  private func followUp() {
    let t = reply
    reply = ""
    model.submit(t, intent: .followUp(runId: run.id))
  }
}
