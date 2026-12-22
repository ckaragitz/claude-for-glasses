import ClaudeKit
import PhotosUI
import SwiftUI

struct HomeView: View {
  @Environment(AppModel.self) private var model
  @State private var draft = ""
  @State private var agentDraft = ""
  @State private var codeDraft = ""
  @State private var showSettings = false
  @State private var pickedPhoto: PhotosPickerItem?
  @FocusState private var typing: Bool
  @State private var sent = 0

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
          HudMirror(snap: model.snapshot, act: model.actions, flash: model.answerLanded)
            .padding(.vertical, 6)
          composer
          if model.chat.done && !model.chat.text.isEmpty { answerActions }
          agentsSection
          if model.codeReady { codeSection }
          if !model.turns.isEmpty { earlier }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 40)
      }
      .scrollDismissesKeyboard(.interactively)
      .background(AmbientBackdrop(energy: energy))
      .overlay { Celebration(trigger: model.celebrations).ignoresSafeArea() }
      .animation(.spring(duration: 0.5, bounce: 0.2), value: model.runs.map(\.id))
      .animation(.spring(duration: 0.4), value: model.turns.count)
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

  /// How much is going on, for the backdrop.
  private var energy: Double {
    if model.runs.contains(where: { $0.feed.approval != nil }) { return 1 }
    if model.chat.isBusy || model.screen == .listening { return 0.8 }
    return model.runs.contains { $0.feed.isBusy } ? 0.5 : 0.1
  }

  private var topBar: some View {
    HStack(spacing: 10) {
      StarburstView(active: model.chat.isBusy || model.runs.contains { $0.feed.isBusy }, size: 26)
      SwiftUI.Text("Claude").font(Theme.title(26))
      Spacer()
      HStack(spacing: 6) {
        PulsingDot(color: statusColor, pulsing: model.glassesStatus == .connected)
        SwiftUI.Text(model.glassesStatus.label).font(.caption.weight(.semibold))
      }
      .foregroundStyle(Theme.secondary)
      .padding(.horizontal, 10).padding(.vertical, 5)
      .background(.ultraThinMaterial, in: Capsule())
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
              .symbolEffect(.pulse, isActive: model.screen == .listening)
              .foregroundStyle(.black).padding(9).background(Theme.accent, in: Circle())
          }
          .accessibilityLabel("Talk on the glasses")
        } else {
          Button(action: send) {
            SwiftUI.Image(systemName: "arrow.up").font(.title3.weight(.bold))
              .symbolEffect(.bounce, value: sent)
              .foregroundStyle(.black).padding(9).background(Theme.accent, in: Circle())
          }
          .accessibilityLabel("Send")
        }
      }
      .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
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
    sent += 1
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

      if !model.runs.contains(where: { !$0.isCode }) {
        SwiftUI.Text("Agents work in a cloud sandbox on your Anthropic account: research, write files, run code. Long jobs keep going while you do.")
          .font(.footnote).foregroundStyle(Theme.secondary)
      }
      ForEach(model.runs.filter { !$0.isCode }) { run in
        RunCard(run: run)
          .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity).combined(with: .offset(y: 20)),
                                  removal: .opacity.combined(with: .scale(scale: 0.95))))
      }
    }
  }

  // MARK: Code (optional)

  private var codeSection: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        SwiftUI.Text("Code").font(Theme.title(22))
        Spacer()
        Pill(text: model.codeLabel, color: Theme.accent)
      }
      HStack(spacing: 10) {
        TextField("Build or fix something…", text: $codeDraft)
          .submitLabel(.go)
          .onSubmit(startCode)
        Button(action: startCode) {
          SwiftUI.Image(systemName: "chevron.left.forwardslash.chevron.right")
            .foregroundStyle(codeDraft.isEmpty ? Theme.secondary : Theme.accent)
        }
        .disabled(codeDraft.isEmpty)
      }
      .padding(14)
      .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

      let pickUp = model.codeSessions.filter { s in !s.busy && !model.runs.contains { $0.id == s.id } }
      if !pickUp.isEmpty {
        SwiftUI.Text("PICK UP WHERE YOU LEFT OFF").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.secondary)
        ForEach(pickUp.prefix(4)) { session in
          Button {
            model.listen(.codePickup(sessionId: session.id))
          } label: {
            HStack(spacing: 12) {
              SwiftUI.Image(systemName: session.origin == .keyboard ? "laptopcomputer" : "eyeglasses")
                .foregroundStyle(Theme.accent).frame(width: 26)
              VStack(alignment: .leading, spacing: 2) {
                SwiftUI.Text(session.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                SwiftUI.Text([session.project, AppModel.ago(session.lastModified)].filter { !$0.isEmpty }.joined(separator: " · "))
                  .font(.caption).foregroundStyle(Theme.secondary)
              }
              Spacer()
              SwiftUI.Image(systemName: "mic.fill").foregroundStyle(Theme.secondary)
            }
            .padding(12)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
          }
          .buttonStyle(.plain)
        }
      }
      ForEach(model.runs.filter(\.isCode)) { run in
        RunCard(run: run)
          .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity).combined(with: .offset(y: 20)),
                                  removal: .opacity.combined(with: .scale(scale: 0.95))))
      }
    }
    .onAppear { model.refreshCodeSessions() }
  }

  private func startCode() {
    let t = codeDraft.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return }
    codeDraft = ""
    model.startCode(t)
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
      ForEach(run.feed.steps.suffix(4)) {
        StepRow(step: $0).transition(.move(edge: .bottom).combined(with: .opacity))
      }
      if !run.feed.text.isEmpty {
        StreamingText(text: run.feed.text, writing: run.feed.phase == .writing && !run.feed.done, size: 15)
      }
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
        .transition(.asymmetric(insertion: .scale(scale: 0.85, anchor: .top).combined(with: .opacity),
                                removal: .scale(scale: 0.9).combined(with: .opacity)))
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
    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.hairline))
    .attentionPulse(run.feed.approval != nil)
    .animation(.spring(duration: 0.45, bounce: 0.3), value: run.feed.approval?.id)
    .animation(.spring(duration: 0.4), value: run.feed.steps.count)
    .animation(.easeInOut, value: run.feed.done)
  }

  private func followUp() {
    let t = reply
    reply = ""
    model.submit(t, intent: .followUp(runId: run.id))
  }
}
